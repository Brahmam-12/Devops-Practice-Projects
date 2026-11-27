# Scenario 27: Pod Pending / Unschedulable

## Symptom
- `kubectl get pods` shows `Pending` for minutes, no node assigned (`NODE <none>`)
- Event: `FailedScheduling ... 0/6 nodes are available: ...`
- Deployment shows fewer ready replicas than desired; HPA scaled up but new pods never run
- Sometimes the pod is not even created (quota) — Deployment is "stuck" with no Pending pod at all

---

## 1. Understand the Architecture

```
Pod created → kube-scheduler picks it from the queue
  FILTER (hard rules — any failure removes the node):
    NodeResourcesFit    → sum of REQUESTS (not actual usage) ≤ node allocatable
    TaintToleration     → pod tolerates all NoSchedule/NoExecute taints
    NodeAffinity        → nodeSelector / requiredDuringScheduling...
    PodTopologySpread   → whenUnsatisfiable: DoNotSchedule
    InterPodAffinity    → required (anti-)affinity
    VolumeBinding/Zone  → PV must be reachable from the node's zone
    NodePorts, max pods per node ...
  SCORE (soft preferences) → pick best node
  If no node passes FILTER → PostFilter = PREEMPTION (evict lower-priority pods)
  Still nothing → pod stays Pending; cluster autoscaler/Karpenter sees it and may add a node

Pending also happens BEFORE the scheduler:
  schedulingGates set        → STATUS shows SchedulingGated
  Quota / LimitRange reject  → pod is never created (admission error on the ReplicaSet)
```

**Allocatable ≠ Capacity:** allocatable = capacity − kube-reserved − system-reserved − eviction threshold. DaemonSets also consume requests on every node.

---

## 2. Identify the Symptom

```bash
kubectl get pods -n production --field-selector=status.phase=Pending -o wide
kubectl describe pod <pod> -n production | sed -n '/Events/,$p'

# Warning  FailedScheduling  default-scheduler  0/6 nodes are available:
#   2 Insufficient cpu, 1 Insufficient memory,
#   2 node(s) had untolerated taint {dedicated: gpu},
#   1 node(s) didn't match Pod's node affinity/selector.
#   preemption: 0/6 nodes are available: 3 No preemption victims found for incoming pod,
#   3 Preemption is not helpful for scheduling.
```

The message is a **per-node tally** — every node is listed under exactly one reason. Read it like a checklist.

| Message fragment | Category |
|------------------|----------|
| `Insufficient cpu` / `Insufficient memory` / `Insufficient nvidia.com/gpu` | Requests don't fit |
| `had untolerated taint {...}` | Missing toleration |
| `didn't match Pod's node affinity/selector` | nodeSelector / affinity |
| `didn't match pod topology spread constraints` | Topology spread `DoNotSchedule` |
| `didn't match pod anti-affinity rules` | Required anti-affinity (e.g. 1 replica per node, more replicas than nodes) |
| `had volume node affinity conflict` | PV in a different zone than the node |
| `pod has unbound immediate PersistentVolumeClaims` | PVC not bound / no StorageClass / provisioner failing |
| `Too many pods` | Node at max-pods |
| `node(s) were unschedulable` | Node cordoned |

---

## 3. Troubleshooting Strategy

### Step 1: Insufficient CPU / memory
**What:** Compare pod requests with node allocatable minus already-requested.
**Why:** The scheduler uses requests. A node at 10% CPU usage can still be "full".

```bash
kubectl get pod <pod> -n production -o jsonpath='{.spec.containers[*].resources}'
kubectl describe node <node> | sed -n '/Allocatable/,/Events/p'
# Allocated resources:
#   Resource  Requests      Limits
#   cpu       3850m (97%)   6 (151%)
#   memory    14Gi (93%)    20Gi (133%)

kubectl top nodes   # actual usage — often much lower than requests → over-requesting
```

**What output means:** Requests near 100% but low real usage → right-size requests (VPA recommendations). A single pod requesting more than any node's allocatable → it can **never** schedule; needs a bigger instance type.

---

### Step 2: Taints, tolerations, nodeSelector, affinity
**What:** Check the node's taints/labels against the pod's tolerations/selectors.
**Why:** One typo in a label value makes every node ineligible.

```bash
kubectl get nodes -o custom-columns=NAME:.metadata.name,TAINTS:.spec.taints[*].key,ARCH:.metadata.labels.kubernetes\.io/arch,ZONE:.metadata.labels.topology\.kubernetes\.io/zone
kubectl get nodes --show-labels | grep -i <expected-label>
kubectl get pod <pod> -n production -o yaml | yq '.spec | {nodeSelector, affinity, tolerations, topologySpreadConstraints}'
```

Remember: a toleration only **allows** a pod onto a tainted node; it does not attract it. To dedicate nodes you need taint + toleration + nodeSelector/affinity.

---

### Step 3: PVC and zone binding
**What:** Check PVC status and the PV's zone.
**Why:** EBS volumes and Azure Disks are zonal. A pod bound to a PV in `eu-west-1a` can only run on a node in `eu-west-1a`.

```bash
kubectl get pvc -n production
kubectl describe pvc data-db-0 -n production       # provisioning errors, waiting for first consumer
kubectl get sc -o custom-columns=NAME:.metadata.name,BINDING:.volumeBindingMode,PROVISIONER:.provisioner
kubectl get pv <pv> -o jsonpath='{.spec.nodeAffinity}'
```

```
volumeBindingMode: Immediate
  → PV provisioned in a random zone BEFORE the scheduler picks a node
  → pod may then need a node in a zone with no capacity → "volume node affinity conflict"
volumeBindingMode: WaitForFirstConsumer   (use this for zonal block storage)
  → scheduler picks the node first, then the volume is created in that node's zone
```

A StatefulSet whose pod moved to a new node group with no nodes in the PV's zone stays Pending until a node exists in that zone (autoscaler node groups must be per-AZ for this to work).

---

### Step 4: ResourceQuota and LimitRange
**What:** Check namespace quota and defaults.
**Why:** Quota rejection happens at admission — **no Pending pod exists**; the error is on the ReplicaSet.

```bash
kubectl describe resourcequota -n production
#  Resource         Used   Hard
#  requests.cpu     19500m 20
#  pods             50     50     ← full

kubectl describe rs -n production -l app=api | grep -A3 FailedCreate
# Warning FailedCreate ... exceeded quota: compute-quota, requested: requests.cpu=1, used: requests.cpu=19500m, limited: requests.cpu=20

kubectl get limitrange -n production -o yaml
```

A quota on `requests.cpu` also **requires** every pod to declare CPU requests (or get them from a LimitRange default); otherwise creation is rejected. A LimitRange default can silently inject large requests that then don't fit any node.

---

### Step 5: Max pods per node / IP exhaustion (EKS)
**What:** Check the pod count limit and IP availability.
**Why:** With the AWS VPC CNI each pod gets a real VPC IP; small instances run out of IPs before CPU.

```bash
kubectl get node <node> -o jsonpath='{.status.allocatable.pods}'
kubectl get pods -A --field-selector spec.nodeName=<node> --no-headers | wc -l

# Default max pods (no prefix delegation) = ENIs × (IPv4 per ENI − 1) + 2
#   t3.medium: 3 × (6 − 1) + 2 = 17   (DaemonSets eat several of these)
```

Two different failure modes:
- Node at `max-pods` → scheduler event `Too many pods` → pod **Pending**.
- Subnet out of free IPs → pod **is** scheduled but stuck in `ContainerCreating` with `failed to assign an IP address to container`. Fix: prefix delegation (`ENABLE_PREFIX_DELEGATION=true`), larger/secondary subnets (custom networking with 100.64.0.0/10), or IPv6.

AKS equivalent: Azure CNI (non-overlay) pre-allocates `maxPods` IPs per node from the subnet; Azure CNI Overlay avoids subnet exhaustion.

---

### Step 6: Why didn't the autoscaler add a node?
**What:** Check Cluster Autoscaler / Karpenter decisions.
**Why:** The autoscaler only adds a node if it simulates that the pod **would** fit on a new node from some group.

```bash
kubectl describe pod <pod> -n production | grep -i -E "TriggeredScaleUp|NotTriggerScaleUp"
# Normal NotTriggerScaleUp cluster-autoscaler pod didn't trigger scale-up:
#   2 max node group size reached, 1 node(s) didn't match Pod's node affinity/selector

kubectl -n kube-system get configmap cluster-autoscaler-status -o yaml
kubectl -n kube-system logs deploy/cluster-autoscaler --since=15m | grep -i <pod>

# Karpenter
kubectl get nodepools,nodeclaims
kubectl -n kube-system logs deploy/karpenter --since=15m | grep -i -E "could not schedule|incompatible|limit"
```

Common reasons: ASG/node pool at max size; no node group satisfies the selector/taints; PV zone has no node group (single multi-AZ ASG); Karpenter NodePool `limits` reached or `requirements` exclude every instance type; EC2 capacity/quota errors (`InsufficientInstanceCapacity`, vCPU service quota).

---

## 4. Root Cause Analysis + Fix

| Root Cause | Evidence | Fix |
|-----------|----------|-----|
| Requests too large / cluster full | `Insufficient cpu/memory` | Right-size requests, add nodes, bigger instance type |
| Missing toleration | `untolerated taint` | Add toleration (and affinity if dedicated nodes) |
| Label mismatch | `didn't match node affinity/selector` | Fix selector or label nodes |
| Required anti-affinity / spread too strict | `anti-affinity` / `topology spread` | Use `preferred...` or `ScheduleAnyway`, add nodes/zones |
| PV zone conflict | `volume node affinity conflict` | `WaitForFirstConsumer`, per-AZ node groups |
| PVC unbound | `unbound immediate PersistentVolumeClaims` | Fix StorageClass name / CSI driver / IAM for CSI |
| Quota exceeded | RS `FailedCreate: exceeded quota` | Raise quota or reduce requests |
| Max pods per node | `Too many pods` | Prefix delegation, larger instances |
| Autoscaler can't help | `NotTriggerScaleUp` | Raise max size, add matching node group/NodePool |
| Node cordoned | `were unschedulable` | `kubectl uncordon` after maintenance |
| Scheduling gate | STATUS `SchedulingGated` | Controller that owns the gate must remove it |

---

## 5. Fix Commands

```bash
# Right-size requests
kubectl set resources deployment/api -n production -c api --requests=cpu=250m,memory=256Mi

# Add a toleration
kubectl patch deployment api -n production --type=json -p='[{"op":"add","path":"/spec/template/spec/tolerations","value":[{"key":"dedicated","operator":"Equal","value":"gpu","effect":"NoSchedule"}]}]'

# Label a node / uncordon
kubectl label node <node> workload=api
kubectl uncordon <node>

# Raise EKS managed node group max
aws eks update-nodegroup-config --cluster-name prod --nodegroup-name ng-a \
  --scaling-config minSize=3,maxSize=12,desiredSize=5

# AKS node pool autoscaler range
az aks nodepool update -g rg --cluster-name aks-prod -n user1 \
  --update-cluster-autoscaler --min-count 3 --max-count 12

# Enable prefix delegation on VPC CNI
kubectl set env daemonset aws-node -n kube-system ENABLE_PREFIX_DELEGATION=true
```

---

## 6. Prevention

| Measure | What it prevents |
|---------|-----------------|
| Requests based on real usage (VPA recommender, Goldilocks) | Cluster "full" at 20% utilisation |
| `WaitForFirstConsumer` for all zonal StorageClasses | PV/zone deadlocks |
| Per-AZ node groups (CA) or multi-AZ Karpenter NodePools | Autoscaler unable to satisfy zonal pods |
| PriorityClasses for critical workloads | Critical pods Pending while batch jobs hold capacity |
| Alert on `kube_pod_status_phase{phase="Pending"}` > N minutes | Silent capacity problems |
| Quota dashboards + alerts at 80% | Surprise `exceeded quota` during deploys |
| Prefix delegation / CNI overlay | IP exhaustion on small nodes |

---

## Interview Answer

**Q: "A pod has been Pending for 20 minutes. How do you debug it?"**

> "Pending with no node means the scheduler couldn't place it, so I read the FailedScheduling event in `kubectl describe pod` — it gives a per-node breakdown of reasons. Insufficient CPU or memory means requests don't fit allocatable; I compare with `kubectl describe node` allocated resources, remembering the scheduler uses requests, not usage. Untolerated taint or affinity mismatch means a label or toleration problem. Volume node affinity conflict means a zonal disk in a zone where I have no node — I'd switch the StorageClass to WaitForFirstConsumer. On EKS 'Too many pods' points to the ENI-based max-pods limit. Then I check why the autoscaler didn't help — the NotTriggerScaleUp event usually says max size reached or no node group matches."

**Q: "The Deployment wants 5 replicas, only 3 are running, but there are no Pending pods. Where are the other 2?"**

> "They were never created. That's admission rejection — almost always a ResourceQuota or LimitRange. The scheduler never sees them. I'd `kubectl describe rs` for the current ReplicaSet and look for FailedCreate with 'exceeded quota', then `kubectl describe resourcequota` in the namespace."

**Q (hard follow-up): "Cluster Autoscaler is running and the pod is Pending for Insufficient cpu, yet no node is added. Nodes are not at max size. Why?"**

> "CA only scales a group if its simulation says the pod would fit on a fresh node from that group. So: the pod requests more than a single node of that instance type can offer after DaemonSets and reserved resources; the pod has a nodeSelector, toleration or zone requirement (often from its PV) that no node group's template satisfies; the node group's labels/taints aren't visible to CA when scaling from zero because the ASG lacks the `k8s.io/cluster-autoscaler/node-template/...` tags; or the cloud refused — insufficient instance capacity or vCPU quota — which shows in CA logs and ASG activity history, not in the pod events."
