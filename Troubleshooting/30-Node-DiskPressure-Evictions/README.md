# Scenario 30: Node DiskPressure / Pod Evictions

## Symptom
- Many pods show `Evicted` (or `Error` / `ContainerStatusUnknown`) with status `Failed`
- `kubectl describe node` shows `DiskPressure=True` (or `MemoryPressure` / `PIDPressure`)
- New pods won't schedule on the node: `node(s) had untolerated taint {node.kubernetes.io/disk-pressure: }`
- Events: `The node was low on resource: ephemeral-storage. Threshold quantity: ..., available: ...`
- Image pulls fail with `no space left on device`

---

## 1. Understand the Architecture

```
kubelet monitors eviction SIGNALS every ~10s:
  memory.available     default hard threshold  < 100Mi
  nodefs.available     (kubelet root, /var/lib/kubelet, logs, emptyDir)   < 10%
  nodefs.inodesFree                                                        < 5%
  imagefs.available    (container runtime images + writable layers)       < 15%
  imagefs.inodesFree
  pid.available        (PIDs remaining)
  (separate imagefs/containerfs only if the runtime is on a different disk)

Threshold crossed →
  1. Node condition set: DiskPressure / MemoryPressure / PIDPressure = True
  2. Taint added: node.kubernetes.io/disk-pressure:NoSchedule (etc.)
  3. kubelet tries to RECLAIM node-level resources first:
       disk → delete dead containers, garbage-collect unused images
  4. Still above threshold → EVICT pods, ranked by:
       a) is usage above its requests?   b) PriorityClass   c) usage relative to requests
       For disk: largest ephemeral-storage consumers go first.

Hard threshold → pod killed immediately, NO graceful termination
Soft threshold → only after evictionSoftGracePeriod, honours evictionMaxPodGracePeriod

Separately, image GC runs on its own:
  imageGCHighThresholdPercent 85 → delete unused images until imageGCLowThresholdPercent 80
```

**Evicted pods are not restarted.** The pod object stays `Failed/Evicted`; its controller (Deployment/ReplicaSet) creates a **new** pod, likely on another node. Evicted pod objects pile up until the pod GC threshold (kube-controller-manager `--terminated-pod-gc-threshold`, default 12500) — so they clutter `kubectl get pods` for a long time.

---

## 2. Identify the Symptom

```bash
kubectl get nodes
kubectl describe node <node> | sed -n '/Conditions/,/Addresses/p'
# DiskPressure   True   KubeletHasDiskPressure   kubelet has disk pressure
kubectl describe node <node> | grep -i taints

kubectl get pods -A --field-selector=status.phase=Failed | grep -i evicted
kubectl get pod <evicted-pod> -n production -o jsonpath='{.status.message}{"\n"}'
# The node was low on resource: ephemeral-storage. Threshold quantity: 4Gi, available: 3.1Gi.
# Container app was using 6Gi, request is 0, has larger consumption of ephemeral-storage.

kubectl get events -A --field-selector reason=Evicted --sort-by=.lastTimestamp | tail -20
kubectl get events -A --field-selector involvedObject.kind=Node | grep -i -E "pressure|FreeDiskSpaceFailed|ImageGC"
```

| Pressure | Typical eviction message |
|----------|--------------------------|
| Disk (nodefs) | `low on resource: ephemeral-storage` |
| Disk (inodes) | `low on resource: inodes` |
| Image filesystem | `FreeDiskSpaceFailed`, image GC failures, pull `no space left on device` |
| Memory | `low on resource: memory` |
| PIDs | `low on resource: pids` |
| Pod's own limit | `Pod ephemeral local storage usage exceeds the total limit of containers 2Gi` |

---

## 3. Troubleshooting Strategy

### Step 1: Get onto the node and see what is filling the disk
**What:** Measure disk and inode usage per directory.
**Why:** The fix depends entirely on *what* is using the space.

```bash
kubectl debug node/<node> -it --image=ubuntu:24.04
chroot /host

df -h /  /var/lib/containerd  /var/lib/kubelet
df -i /                                           # inode exhaustion: IUse% near 100% with free space left
du -xh --max-depth=1 /var/lib | sort -h | tail
du -xh --max-depth=2 /var/log | sort -h | tail
du -sh /var/log/pods/* 2>/dev/null | sort -h | tail       # container stdout logs per pod
du -sh /var/lib/kubelet/pods/*/volumes/kubernetes.io~empty-dir/* 2>/dev/null | sort -h | tail
journalctl --disk-usage
```

---

### Step 2: Container images and dead containers
**What:** Check image filesystem and GC behaviour.
**Why:** Large images + frequent deploys + many unique tags fill the image disk faster than GC reclaims.

```bash
crictl images | wc -l
crictl imagefsinfo
crictl ps -a --state exited | wc -l
journalctl -u kubelet --since "1 hour ago" | grep -i -E "image_gc|garbage|eviction"
crictl rmi --prune        # remove all images not used by any container
```

Image GC can only delete **unused** images. If the disk is full of images used by running pods, GC can't help — you need a bigger disk or smaller images.

---

### Step 3: Logs filling the disk
**What:** Identify which log source is growing.
**Why:** Three different log paths behave differently.

```
stdout/stderr → /var/log/pods/...  rotated by kubelet:
    containerLogMaxSize (default 10Mi) × containerLogMaxFiles (default 5)
    → bounded, but a very chatty app can still grow fast between rotation checks

App writing log FILES inside the container (/app/logs/app.log)
    → goes into the container WRITABLE LAYER → counts as ephemeral storage
    → NOT rotated by Kubernetes. Grows until eviction.

Node daemons → journald / /var/log/messages → needs SystemMaxUse in journald.conf
```

Deleted-but-still-open files keep consuming space (`du` and `df` disagree):

```bash
lsof +L1 2>/dev/null | sort -k7 -n | tail      # files deleted but held open by a process
```

---

### Step 4: emptyDir and ephemeral-storage per pod
**What:** Find pods using large local scratch space.
**Why:** emptyDir, the writable layer and container logs all count as pod ephemeral-storage.

```bash
kubectl get --raw "/api/v1/nodes/<node>/proxy/stats/summary" \
  | jq -r '.pods[] | [.podRef.namespace, .podRef.name, (.["ephemeral-storage"].usedBytes/1048576|floor|tostring)+"Mi"] | @tsv' \
  | sort -k3 -h | tail

kubectl get pod <pod> -n production -o yaml | yq '.spec.volumes[] | select(.emptyDir)'
```

- `emptyDir.sizeLimit` exceeded → that pod is evicted.
- `resources.limits.ephemeral-storage` exceeded → that pod is evicted (and only it — good containment).
- `emptyDir: {medium: Memory}` uses tmpfs — counts against the **memory** limit, not disk.

---

### Step 5: MemoryPressure and PIDPressure
**What:** Check the non-disk pressure signals.
**Why:** Same eviction machinery, different cause.

```bash
kubectl top nodes
kubectl describe node <node> | grep -A6 "Allocated resources"   # limits >> allocatable = overcommit
cat /proc/sys/kernel/pid_max ; ps -eLf | wc -l                  # thread/PID count
kubectl get --raw "/api/v1/nodes/<node>/proxy/configz" | jq '.kubeletconfig | {evictionHard, podPidsLimit, systemReserved, kubeReserved}'
```

**MemoryPressure eviction vs OOMKilled:** eviction is kubelet's decision at node level (pod `Failed`, reason `Evicted`, replaced by a new pod). OOMKilled is the kernel killing a container that exceeded its **own** limit (exit 137, container restarted in the same pod — see Scenario 08). If node memory runs out faster than kubelet's 10s polling, the kernel OOM killer fires first, using `oom_score_adj` derived from QoS class.

---

## 4. Root Cause Analysis + Fix

| Root Cause | Evidence | Fix |
|-----------|----------|-----|
| App logs to files inside container | Large writable layer, `/var/lib/containerd` growing | Log to stdout, or emptyDir with `sizeLimit` + rotation |
| Chatty stdout logs | `/var/log/pods` large | Lower log level; tune `containerLogMaxSize/MaxFiles` |
| Too many / too large images | `imagefs` high, GC failures | Smaller images, bigger disk, prune; tune GC thresholds |
| emptyDir scratch data unbounded | Large `empty-dir` dirs | `sizeLimit`, ephemeral-storage requests/limits |
| Inode exhaustion | `df -i` 100%, `df -h` not full | Find many-small-files dir (cache, node_modules, tmp); clean |
| Deleted files held open | `df` ≫ `du`, `lsof +L1` | Restart the holding process/pod |
| Node disk too small | Healthy workloads still fill disk | Larger root/data volume via launch template / AKS `--node-osdisk-size` |
| journald unbounded | `journalctl --disk-usage` large | `SystemMaxUse=` in journald.conf |
| Memory overcommit | Limits ≫ allocatable, MemoryPressure | Requests = realistic usage; Guaranteed QoS for critical pods |
| Fork bomb / thread leak | PIDPressure, high thread count | `podPidsLimit` in kubelet config |

---

## 5. Fix Commands

```bash
# Immediate relief on the node
crictl rmi --prune
journalctl --vacuum-size=500M

# Move workloads off while you clean (respects PDBs)
kubectl cordon <node>
kubectl drain <node> --ignore-daemonsets --delete-emptydir-data --timeout=10m

# Clean up Evicted / Failed pod objects (cluster-wide)
kubectl delete pods -A --field-selector=status.phase=Failed

# Set ephemeral-storage requests/limits on a workload
kubectl set resources deployment/api -n production -c api \
  --requests=ephemeral-storage=1Gi --limits=ephemeral-storage=2Gi

# EKS managed node group: bigger disk (new nodes only; via launch template blockDeviceMappings)
# AKS: new node pool with bigger OS disk, then migrate
az aks nodepool add -g rg --cluster-name aks-prod -n user2 --node-osdisk-size 256
```

Kubelet config (EKS AL2023 via nodeadm `NodeConfig`, AKS via custom node configuration):

```yaml
evictionHard:
  memory.available: "200Mi"
  nodefs.available: "10%"
  nodefs.inodesFree: "5%"
  imagefs.available: "15%"
evictionSoft:
  nodefs.available: "15%"
evictionSoftGracePeriod:
  nodefs.available: "2m"
imageGCHighThresholdPercent: 75
imageGCLowThresholdPercent: 60
containerLogMaxSize: "20Mi"
containerLogMaxFiles: 3
podPidsLimit: 4096
```

---

## 6. Prevention

| Measure | What it prevents |
|---------|-----------------|
| ephemeral-storage requests + limits on every container (LimitRange default) | One pod evicting the whole node |
| `emptyDir.sizeLimit` | Unbounded scratch space |
| Log to stdout only; central log shipping | Unrotated files in writable layer |
| Alerts: `kube_node_status_condition{condition="DiskPressure",status="true"}`, node_exporter `node_filesystem_avail_bytes`, `node_filesystem_files_free` | Finding out from evictions |
| Right-sized root/data volumes; Bottlerocket separate data volume | Images and logs competing with OS |
| Soft eviction thresholds before hard | Abrupt kills with no graceful shutdown |
| PriorityClasses + Guaranteed QoS for critical pods | Critical workloads evicted first |
| Small images (multi-stage, distroless) | Image disk churn |

---

## Interview Answer

**Q: "Lots of pods are showing Evicted. What's going on and what do you do?"**

> "Evicted means kubelet killed the pod because the node crossed an eviction threshold — disk, inodes, memory or PIDs. The pod's status message says which resource and which container was the biggest consumer. I describe the node to confirm DiskPressure or MemoryPressure, then get onto the node with `kubectl debug node` and check `df -h`, `df -i` and `du` on `/var/lib/containerd`, `/var/log/pods` and the kubelet emptyDir paths. Usual causes are apps writing log files into the container filesystem, unbounded emptyDir, or too many large images. Immediate fix: prune images, cordon and drain if needed, and delete the Failed pod objects, since evicted pods are never restarted — the controller creates replacements. Permanent fix: ephemeral-storage limits and emptyDir sizeLimit so a single pod gets evicted instead of the whole node going under pressure, plus disk alerts before the kubelet threshold."

**Q: "What's the difference between a pod being evicted for MemoryPressure and being OOMKilled?"**

> "OOMKilled is the kernel enforcing the container's own memory limit — exit code 137, same pod, container restarted. Node-pressure eviction is the kubelet protecting the node: when node available memory drops below `memory.available`, it picks victims — pods using more than their requests first, then by priority, then by usage relative to request — and fails the whole pod. BestEffort and Burstable pods above their requests go first; Guaranteed pods last. If memory drops faster than the kubelet polls, the kernel OOM killer acts first at node level, choosing by oom_score_adj, which also follows QoS."

**Q (hard follow-up): "`df -h` shows 40% free, but pods are evicted with DiskPressure and new files fail with 'no space left on device'. Explain."**

> "Two candidates. First, inode exhaustion — `df -i` will show IUse 100%; millions of small files from a cache, a tmp directory or an image with huge node_modules use up the inodes, and kubelet's `nodefs.inodesFree` signal triggers DiskPressure. Second, the signal is on a different filesystem than the one I checked — if containerd's imagefs is on a separate volume, `imagefs.available` can be the one under pressure while root looks fine. A third, related case where `df` and `du` disagree is deleted files still held open by a process — `lsof +L1` finds them, and the space comes back only when that process restarts."
