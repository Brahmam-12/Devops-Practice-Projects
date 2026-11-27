# Kubernetes Core — Interview Concepts

**How to use:** Read the **bold one-liner** for each question out loud first. That is your opening answer. Use the explanation to go deeper if the interviewer pushes. The **Follow-up trap** line is the question that usually comes next, so have an answer ready. Advanced scheduling, RBAC, CNI/networking deep-dives and autoscaling (HPA/VPA/Karpenter) are covered in `07-*`. They are only mentioned briefly here.

## Table of Contents

1. [Basics](#basics): Q1 to Q40 (architecture, every component, the `kubectl apply` flow, Pods, workload controllers, Services, Ingress/Gateway, ConfigMaps/Secrets, namespaces, labels)
2. [Intermediate](#intermediate): Q41 to Q75 (probes, requests/limits, QoS, quotas, storage, init/sidecar containers, rollouts and rollback, lifecycle, restart policies, CrashLoopBackOff, static pods, kubectl cheat sheet)
3. [Advanced / Tricky](#advanced--tricky): Q76 to Q96 (termination race, StatefulSet internals, Jobs in depth, traffic policies, GC and finalizers, etcd, admission, node failure, in-place resize)

---

## Basics

### Q1. What is Kubernetes and what problem does it solve?
**Level:** Basic

**Kubernetes is a container orchestrator: a declarative, API-driven control plane that continuously reconciles the cluster's actual state toward the desired state you declare. It handles scheduling, self-healing, scaling, service discovery, rollouts and configuration across a fleet of nodes.**

The core idea is the **reconciliation loop**: observe, diff, act, repeat. You don't tell Kubernetes "start 3 containers". You declare "there should be 3 replicas", and controllers keep making that true when nodes die, pods crash or someone deletes something.

> **Follow-up trap:** "Is Kubernetes a PaaS?" No. It doesn't build code, provide middleware or provision databases by itself. It is a platform for building platforms, extended through CRDs, operators and controllers.

### Q2. Describe the Kubernetes architecture.
**Level:** Basic

**The control plane holds the cluster's brain and state: kube-apiserver, etcd, kube-scheduler, kube-controller-manager and cloud-controller-manager. Worker nodes run the workloads with kubelet, a container runtime (containerd/CRI-O) and kube-proxy (or an eBPF replacement), plus CNI and CSI plugins.**

```
                 ┌────────────── Control plane ──────────────┐
 kubectl ──────► │ kube-apiserver ◄──► etcd                   │
                 │   ▲   ▲   ▲                                │
                 │   │   │   └── kube-controller-manager      │
                 │   │   └────── kube-scheduler               │
                 │   └────────── cloud-controller-manager     │
                 └───┼────────────────────────────────────────┘
                     │ (watch / update via HTTPS)
        ┌────────────┴─────────────┐
        ▼                          ▼
   Node: kubelet → CRI → containerd → runc     kube-proxy, CNI, CSI node plugin
```

**Every component talks only to the API server.** Nothing else touches etcd. The scheduler, controllers and kubelets are API clients that *watch* for changes.

On managed services (EKS, AKS, GKE) the provider runs and hides the control plane. You manage the nodes (or use Fargate/virtual nodes/Auto Mode).

> **Follow-up trap:** "Does the kubelet talk to etcd?" No. Only the API server talks to etcd. That makes the API server the single point of authentication, authorization, admission and validation.

### Q3. What does kube-apiserver do?
**Level:** Basic

**It is the front door and the only component that reads and writes etcd. It exposes the REST API, then authenticates, authorizes (RBAC), runs admission (mutating, then schema validation, then validating), persists objects to etcd, and serves *watches* to every controller and kubelet.**

- Stateless and horizontally scalable (run several behind a load balancer for HA).
- Handles versioning and conversion between API versions (`apps/v1`), optimistic concurrency (`resourceVersion`), and server-side apply field ownership.
- API Priority and Fairness protects it from noisy clients.

```bash
kubectl get --raw /readyz?verbose
kubectl api-resources
kubectl api-versions
```

> **Follow-up trap:** "If the API server is down, do running pods stop?" No. Existing pods keep running and kubelets keep containers alive. But nothing new can be scheduled, scaled, healed by controllers or changed, and Service endpoints won't update.

### Q4. What is etcd, and why does it need an odd number of members?
**Level:** Basic

**etcd is a strongly consistent, distributed key-value store and the source of truth for all cluster state. It uses the Raft consensus algorithm: writes need a majority (quorum) of members. With an odd number, you get the most failure tolerance per member.**

| Members | Quorum | Tolerated failures |
|---|---|---|
| 1 | 1 | 0 |
| 3 | 2 | 1 |
| 4 | 3 | 1 (no gain over 3) |
| 5 | 3 | 2 |

- Keep etcd on fast SSDs, because latency-sensitive fsyncs dominate its performance.
- Back it up (`etcdctl snapshot save`). The default database size quota is 2 GB (8 GB is a common recommended maximum).
- Objects are stored under `/registry/...`.
- Secrets are stored in plaintext (base64 in the manifest only) unless encryption at rest is configured (Q37).

> **Follow-up trap:** "What happens if etcd loses quorum?" The API server can't write: no new pods, no updates. Running workloads continue. Recovery means restoring members or restoring from a snapshot (Q91).

### Q5. What does kube-scheduler do?
**Level:** Basic

**It watches for pods with no `nodeName` and assigns each to a node in two phases. Filtering removes nodes that can't run the pod (insufficient requests, taints, node selectors/affinity, volume zone, ports). Scoring ranks the remaining nodes (spread, image locality, balanced resources). It then *binds* the pod by writing `spec.nodeName`.**

- It schedules on **requests**, not actual usage.
- It does not start containers. The kubelet on the chosen node does that.
- Pluggable via the scheduling framework (profiles and plugins). Deeper topics (affinity, taints, topology spread, priority and preemption) are in file 07.

> **Follow-up trap:** "Pod is Pending with `0/5 nodes are available: 3 Insufficient cpu, 2 node(s) had untolerated taint`." Read the event: it lists every filter that failed per node. The fix depends on the reason: scale nodes (or check the autoscaler), reduce requests, add tolerations, or fix PVC zone affinity.

### Q6. What does kube-controller-manager do?
**Level:** Basic

**It runs the built-in controllers in one binary: Deployment, ReplicaSet, StatefulSet, DaemonSet, Job, CronJob, Node lifecycle, EndpointSlice, Namespace, ServiceAccount/token, garbage collector, PV binder and more. Each one is a loop that watches objects and acts to move actual state toward desired state.**

Example: the ReplicaSet controller sees `replicas: 3` with 2 matching pods, so it creates 1 pod. The scheduler and kubelet take it from there.

HA control planes run several controller managers, with only one active at a time via leader election (a Lease object).

> **Follow-up trap:** "Which controller notices a dead node?" The **node lifecycle controller**. It marks the node `NotReady`/`Unknown`, applies `node.kubernetes.io/unreachable` / `not-ready` NoExecute taints, and pods get evicted after their toleration (default 300s) expires (Q92).

### Q7. What is the cloud-controller-manager?
**Level:** Basic

**It runs the cloud-specific control loops that were split out of the core: the node controller (labels nodes with zone and instance type, deletes nodes whose VM is gone), the route controller, and the service controller, which creates cloud load balancers for `type: LoadBalancer` Services.**

On EKS/AKS it is managed for you. In practice, LoadBalancer handling is often done by add-ons instead: the **AWS Load Balancer Controller** (NLB/ALB) on EKS, and the Azure cloud provider plus the Application Gateway for Containers controller on AKS.

> **Follow-up trap:** "Service `type: LoadBalancer` stuck at `<pending>` EXTERNAL-IP." The cloud controller or LB controller isn't running or lacks IAM permissions, subnets are missing their required tags (EKS: `kubernetes.io/role/elb`), quotas are hit, or the cluster is on-prem with no LB implementation (use MetalLB).

### Q8. What does the kubelet do?
**Level:** Basic

**The kubelet is the node agent. It registers the node, watches the API server for pods bound to its node, tells the container runtime (via CRI) to pull images and start containers, mounts volumes (via CSI), runs probes, reports pod and node status, enforces resource limits via cgroups, and evicts pods under node pressure.**

- It also manages **static pods** from a local manifest directory (Q74).
- It sends node heartbeats through Lease objects in `kube-node-lease`, plus NodeStatus updates.
- It does **not** manage containers that weren't created through Kubernetes.

```bash
journalctl -u kubelet -f              # on the node
kubectl get --raw /api/v1/nodes/<node>/proxy/stats/summary
```

> **Follow-up trap:** "Node is NotReady. First thing to check?" Whether the kubelet is running and can reach the API server (`systemctl status kubelet`, `journalctl -u kubelet`), the container runtime's health, disk/memory pressure, expired certificates, and CNI readiness ("network plugin not ready").

### Q9. What does kube-proxy do, and does every cluster need it?
**Level:** Basic

**kube-proxy runs on each node and implements Service virtual IPs. It watches Services and EndpointSlices and programs packet-forwarding rules (iptables, IPVS or nftables) so traffic to a ClusterIP:port is DNATed to a healthy backend pod IP. It is not in the data path as a proxy process. The kernel does the forwarding.**

| Mode | Notes |
|---|---|
| `iptables` | Long-time default; random backend selection; rule updates get slow at very large scale |
| `ipvs` | Hash-table based, more LB algorithms. Now deprecated upstream in favor of nftables |
| `nftables` | GA since K8s 1.33; better performance/scalability; the recommended direction |

eBPF CNIs (**Cilium** kube-proxy replacement; Azure CNI Powered by Cilium on AKS) can replace kube-proxy entirely. Details are in file 07.

> **Follow-up trap:** "Can you ping a ClusterIP?" Usually not. The VIP exists only as DNAT rules for the specific ports, not as an interface that answers ICMP. Test with `curl`/`nc` against the port instead.

### Q10. What is the container runtime and CRI?
**Level:** Basic

**The Container Runtime Interface (CRI) is the gRPC API between the kubelet and the container runtime. containerd and CRI-O implement it, and they call a low-level OCI runtime (runc, crun, gVisor, Kata) to create containers. Docker Engine was supported through dockershim, which was removed in v1.24.**

- `RuntimeClass` selects alternative runtimes per pod (gVisor for untrusted workloads, for example).
- Node-level debugging: `crictl ps`, `crictl logs <id>`, `crictl inspectp <pod-id>`, `crictl images`.

> **Follow-up trap:** "Images built with `docker build` still run on containerd?" Yes, because both use OCI image format. See the Docker file (Q46 there).

### Q11. Walk through exactly what happens when you run `kubectl apply -f deployment.yaml`.
**Level:** Basic

**kubectl sends the object to the API server, which authenticates, authorizes, admits, validates and stores it in etcd. Then a chain of controllers, each watching the API, reacts: the Deployment controller creates a ReplicaSet, the ReplicaSet controller creates Pods, the scheduler binds them to nodes, the kubelet starts the containers via CRI/CNI/CSI, readiness passes, and EndpointSlices get updated so Services route traffic.**

Step by step:
1. **kubectl** reads the file and, via kubeconfig, picks the cluster and credentials. By default it uses client-side apply: it computes a 3-way merge patch (last-applied annotation, live object, file). With `--server-side`, the API server computes the merge using field managers. kubectl then sends `PATCH` (or `POST` if the object doesn't exist).
2. **API server:**
   - **Authentication**: client cert, OIDC token, or the EKS/AKS IAM/Entra token webhook.
   - **Authorization**: RBAC checks whether this identity can patch deployments in this namespace.
   - **Mutating admission**: defaults, mutating webhooks (Istio sidecar injection happens on the *Pod*, later), LimitRanger defaults.
   - **Schema validation**.
   - **Validating admission**: ValidatingAdmissionPolicy (CEL), Kyverno/Gatekeeper webhooks, ResourceQuota.
   - **Persist to etcd** with a new `resourceVersion`, then respond `200/201`.
3. **Deployment controller** (watch event) sees a new or changed pod template hash and creates or scales a **ReplicaSet** according to the strategy.
4. **ReplicaSet controller** creates **Pod** objects. Each Pod create goes through admission again (sidecar injection, PSA, quota).
5. **Scheduler** sees pods with no `nodeName`, filters and scores nodes, and writes a **Binding**.
6. **kubelet** on that node sees the bound pod and:
   - asks the CRI runtime to create the **pod sandbox** (pause container, network namespace),
   - the **CNI** plugin assigns the pod IP,
   - **CSI** attaches and mounts volumes,
   - it pulls images and runs **init containers** in order, then starts app containers (native sidecars first),
   - it runs startup, then liveness and readiness probes.
7. kubelet reports pod status. When the pod is **Ready**, the **EndpointSlice controller** adds the pod IP, and **kube-proxy/CNI** on every node updates its forwarding rules. Ingress/Gateway controllers update their upstreams.
8. The Deployment controller keeps rolling (maxSurge/maxUnavailable) until all replicas are updated and available, then marks the rollout complete.

> **Follow-up trap:** "`kubectl apply` returned success. Does that mean the app is running?" No. It means the object was *persisted*. Scheduling, image pulls and probes happen asynchronously afterwards. Use `kubectl rollout status deploy/x --timeout=5m` in pipelines to gate on the real outcome.

### Q12. What happens when you `kubectl delete pod`?
**Level:** Basic

**The API server sets `deletionTimestamp` (it doesn't remove the pod yet). The pod shows Terminating and, in parallel, is removed from EndpointSlices. The kubelet runs `preStop` hooks, then sends SIGTERM (the image's STOPSIGNAL), waits up to `terminationGracePeriodSeconds` (default 30), sends SIGKILL, and finally the object is deleted. If the pod is owned by a ReplicaSet, a replacement is created right away.**

```bash
kubectl delete pod api-7c9f --grace-period=0 --force   # last resort; skips confirmation that containers stopped
```

> **Follow-up trap:** "Why do users see 502s during a rollout even with graceful shutdown?" Endpoint removal and SIGTERM happen *concurrently*. Load balancers and kube-proxy may still send traffic for a few seconds after the app starts shutting down. Add a `preStop` sleep (Q76).

### Q13. What is a Pod, and why does Kubernetes use Pods instead of containers?
**Level:** Basic

**A Pod is the smallest deployable unit: one or more containers that are always co-scheduled on the same node and share a network namespace (one IP, shared localhost and port space), optionally an IPC/PID namespace, and volumes. It models a "logical host" for tightly coupled processes such as an app plus its sidecar.**

```yaml
apiVersion: v1
kind: Pod
metadata:
  name: web
  labels: { app: web }
spec:
  containers:
  - name: app
    image: nginx:1.27
    ports: [{ containerPort: 80 }]
```

- Pods are **ephemeral and disposable**. They aren't "repaired": the controller replaces them with a new pod, new name and new IP.
- You almost never create bare pods. Use a controller (Deployment and so on) so they get recreated.

> **Follow-up trap:** "Two containers in one pod both listen on port 8080." Conflict. They share one network namespace, so ports must be unique within the pod.

### Q14. What do containers in the same Pod share, and what don't they share?
**Level:** Basic

**Shared: network namespace (IP, ports, localhost), volumes declared in the pod, IPC namespace, and optionally the PID namespace (`shareProcessNamespace: true`). Not shared: the root filesystem (each container has its own image layers), cgroup resource limits (set per container), and the PID namespace by default.**

The **pause (sandbox) container** holds the network namespace, and app containers join it. That is why a container restart doesn't change the pod IP.

> **Follow-up trap:** "How do two containers share files?" Through a shared `emptyDir` volume mounted in both containers, not through each other's filesystems.

### Q15. What is a ReplicaSet?
**Level:** Basic

**A ReplicaSet keeps a specified number of identical pod replicas running, matched by a label selector. If pods die, it creates new ones. If there are too many, it deletes some.**

```yaml
apiVersion: apps/v1
kind: ReplicaSet
spec:
  replicas: 3
  selector: { matchLabels: { app: api } }
  template:
    metadata: { labels: { app: api } }
    spec: { containers: [{ name: api, image: api:1.4 }] }
```

The ReplicaSet "adopts" *any* pod matching its selector that has no controller owner, even pods you created by hand.

> **Follow-up trap:** "If I edit the image in a ReplicaSet, do running pods update?" No. A ReplicaSet only acts on *count*. Existing pods keep the old image until they are deleted. That is why Deployments exist.

### Q16. What is a Deployment?
**Level:** Basic

**A Deployment manages ReplicaSets to provide declarative updates for stateless apps: rolling updates, rollback, scaling, and pause/resume. Each pod template change creates a new ReplicaSet (identified by `pod-template-hash`), and the Deployment shifts replicas from old to new according to its strategy.**

```yaml
apiVersion: apps/v1
kind: Deployment
metadata: { name: api }
spec:
  replicas: 3
  revisionHistoryLimit: 5
  selector: { matchLabels: { app: api } }
  strategy:
    type: RollingUpdate
    rollingUpdate: { maxSurge: 25%, maxUnavailable: 0 }
  template:
    metadata: { labels: { app: api } }
    spec:
      containers:
      - name: api
        image: registry/api:1.4.2
        ports: [{ containerPort: 8080 }]
        readinessProbe: { httpGet: { path: /ready, port: 8080 } }
        resources:
          requests: { cpu: 100m, memory: 256Mi }
          limits:   { memory: 256Mi }
```

> **Follow-up trap:** "Does scaling (`kubectl scale`) create a new revision?" No. Only changes to `spec.template` create a new ReplicaSet and revision. Replicas, strategy and other fields don't.

### Q17. Why create Deployments instead of ReplicaSets directly?
**Level:** Basic

**A ReplicaSet can't do rolling updates or rollbacks. Changing its template doesn't touch existing pods. A Deployment orchestrates multiple ReplicaSets to transition versions gradually, and it keeps history for `rollout undo`.**

> **Follow-up trap:** "Can a Deployment's selector be changed?" In `apps/v1` the selector is **immutable** after creation. Changing it means deleting and recreating the Deployment. Watch out for this when renaming labels in Helm charts.

### Q18. What is a StatefulSet?
**Level:** Basic

**A StatefulSet manages stateful pods that need a stable identity: predictable ordinal names (`db-0`, `db-1`), stable per-pod DNS via a headless Service (`db-0.db.ns.svc.cluster.local`), stable per-pod storage via `volumeClaimTemplates` (one PVC per pod that follows it on rescheduling), and ordered deploy, scale and update.**

```yaml
apiVersion: apps/v1
kind: StatefulSet
metadata: { name: db }
spec:
  serviceName: db            # headless service (clusterIP: None) must exist
  replicas: 3
  selector: { matchLabels: { app: db } }
  template:
    metadata: { labels: { app: db } }
    spec:
      containers:
      - name: pg
        image: postgres:17
        volumeMounts: [{ name: data, mountPath: /var/lib/postgresql/data }]
  volumeClaimTemplates:
  - metadata: { name: data }
    spec:
      accessModes: ["ReadWriteOnce"]
      storageClassName: gp3
      resources: { requests: { storage: 20Gi } }
```

Use it for databases, Kafka, ZooKeeper, Elasticsearch and etcd. In production, many teams prefer an **operator** (CloudNativePG, Strimzi) or a managed service (RDS, Azure Database), because a StatefulSet doesn't handle replication, failover or backups.

> **Follow-up trap:** "Does a StatefulSet make my database highly available?" No. It only gives stable identity and storage. Replication, leader election and failover are the application's or operator's job.

### Q19. What are the differences between a Deployment and a StatefulSet?
**Level:** Basic

**A Deployment treats pods as interchangeable cattle: random names, shared or no storage, parallel rollout. A StatefulSet gives each pod a sticky identity: an ordinal name, its own PVC, stable DNS, and ordered create, scale-down and update.**

| | Deployment | StatefulSet |
|---|---|---|
| Pod names | `api-7c9f8d-x2k4p` (random) | `db-0`, `db-1` (ordinal, stable) |
| Network identity | Via Service only | Per-pod DNS through a headless Service |
| Storage | Shared PVC (needs RWX for >1 replica) or none | `volumeClaimTemplates`: one PVC per pod, kept on reschedule |
| Creation / scale order | Parallel | Ordered 0→N-1 (or `podManagementPolicy: Parallel`) |
| Scale down | Arbitrary pods | Highest ordinal first |
| Rolling update | maxSurge/maxUnavailable via ReplicaSets | One pod at a time, highest ordinal first; `partition` for canary; `maxUnavailable` (newer) |
| Underlying object | ReplicaSet | Manages pods directly (ControllerRevisions for history) |
| PVC on delete | n/a | Kept by default (`persistentVolumeClaimRetentionPolicy`) |
| Use case | Stateless web/API | Databases, brokers, quorum systems |

> **Follow-up trap:** "Can a Deployment with a RWO PVC run 3 replicas?" Only if all pods land on the same node, because RWO allows mount by one *node*. Otherwise pods get stuck in ContainerCreating with Multi-Attach errors. Use a StatefulSet, or RWX storage (EFS, Azure Files).

### Q20. What is a DaemonSet?
**Level:** Basic

**A DaemonSet ensures that one copy of a pod runs on every node, or on every node matching a selector or affinity. New nodes get it automatically. Use it for node-level agents: log shippers (Fluent Bit), monitoring (node-exporter, Datadog/Dynatrace agents), CNI plugins, CSI node plugins, kube-proxy.**

```yaml
apiVersion: apps/v1
kind: DaemonSet
spec:
  selector: { matchLabels: { app: fluent-bit } }
  updateStrategy: { type: RollingUpdate, rollingUpdate: { maxUnavailable: 1 } }
  template:
    metadata: { labels: { app: fluent-bit } }
    spec:
      tolerations: [{ operator: Exists }]   # run on tainted nodes too (e.g. control plane / GPU)
      containers: [{ name: fb, image: fluent/fluent-bit:4.0 }]
```

> **Follow-up trap:** "DaemonSet pods missing on some nodes." Those nodes have taints the DaemonSet doesn't tolerate, a nodeSelector or affinity mismatch, or not enough resources (DaemonSet pods are scheduled by the default scheduler and can be Pending).

### Q21. What is a Job?
**Level:** Basic

**A Job runs pods until a specified number complete successfully (exit 0), then stops. It retries failures up to `backoffLimit`. Use it for batch work: DB migrations, reports, one-off data processing.**

```yaml
apiVersion: batch/v1
kind: Job
metadata: { name: migrate }
spec:
  backoffLimit: 3
  activeDeadlineSeconds: 600
  ttlSecondsAfterFinished: 3600       # auto-cleanup
  template:
    spec:
      restartPolicy: Never             # Job pods must be Never or OnFailure
      containers:
      - name: migrate
        image: api:1.4.2
        command: ["./migrate", "up"]
```

More detail on completions, parallelism, indexed jobs and failure policies in Q83.

> **Follow-up trap:** "`restartPolicy: Never` vs `OnFailure` in a Job?" `Never`: each failure creates a *new pod* (failed pods stay around for logs). `OnFailure`: the kubelet restarts the container in the *same* pod (logs of earlier attempts may be lost). Both count toward `backoffLimit`.

### Q22. What is a CronJob, and what are its key settings?
**Level:** Basic

**A CronJob creates Jobs on a cron schedule. The key settings are `schedule`, `timeZone`, `concurrencyPolicy` (Allow/Forbid/Replace), `startingDeadlineSeconds`, `successfulJobsHistoryLimit`/`failedJobsHistoryLimit`, and `suspend`.**

```yaml
apiVersion: batch/v1
kind: CronJob
metadata: { name: nightly-report }
spec:
  schedule: "0 2 * * *"
  timeZone: "Asia/Kolkata"           # GA since 1.27; otherwise controller-manager TZ (usually UTC)
  concurrencyPolicy: Forbid          # skip if previous still running
  startingDeadlineSeconds: 300
  successfulJobsHistoryLimit: 3
  failedJobsHistoryLimit: 3
  jobTemplate:
    spec:
      backoffLimit: 2
      template:
        spec:
          restartPolicy: OnFailure
          containers: [{ name: report, image: reports:2.1 }]
```

> **Follow-up trap:** "CronJob stopped scheduling with 'too many missed start times'." If the controller misses more than 100 schedules (controller downtime, suspended for a long time) and there is no `startingDeadlineSeconds`, it stops creating jobs. Set `startingDeadlineSeconds` to bound the lookback window. Also, jobs must be **idempotent**: a CronJob can occasionally create two jobs, or none.

### Q23. What is a Service and why is it needed?
**Level:** Basic

**Pods are ephemeral and their IPs change. A Service gives a stable virtual IP and DNS name (`api.prod.svc.cluster.local`) that load-balances to the current set of healthy (Ready) pods matching its label selector.**

```yaml
apiVersion: v1
kind: Service
metadata: { name: api }
spec:
  selector: { app: api }
  ports:
  - name: http
    port: 80          # service port
    targetPort: 8080  # container port (number or named port)
```

> **Follow-up trap:** "Service exists but has no endpoints." The selector doesn't match the pod labels (typo, or wrong label on the template), the pods aren't Ready (readiness failing), or the namespace is wrong. Check `kubectl get endpointslices -l kubernetes.io/service-name=api` and compare labels with `kubectl get pods --show-labels`.

### Q24. What is a ClusterIP Service?
**Level:** Basic

**ClusterIP is the default Service type. It gets a virtual IP reachable only from inside the cluster, implemented by kube-proxy/eBPF rules on every node. Use it for internal service-to-service traffic.**

DNS: `<svc>.<ns>.svc.cluster.local` resolves to the ClusterIP. From the same namespace, `<svc>` alone works.

> **Follow-up trap:** "How do you reach a ClusterIP service from your laptop for debugging?" `kubectl port-forward svc/api 8080:80`. This tunnels through the API server to *one* pod. It isn't load-balanced.

### Q25. What is a NodePort Service?
**Level:** Basic

**NodePort exposes the Service on a static port (default range 30000 to 32767) on *every* node's IP. Traffic to `<anyNodeIP>:<nodePort>` is forwarded to the Service and then to the pods. It also creates a ClusterIP.**

```yaml
spec:
  type: NodePort
  ports: [{ port: 80, targetPort: 8080, nodePort: 30080 }]
```

It is rarely used directly in cloud production. It is a building block for LoadBalancer and for some ingress setups.

> **Follow-up trap:** "Traffic hits a node with no pod for that service. What happens?" With `externalTrafficPolicy: Cluster` (default), it is forwarded to a pod on another node (extra hop, source IP SNATed). With `Local`, the node drops it, so the LB health checks must exclude it (Q85).

### Q26. What is a LoadBalancer Service?
**Level:** Basic

**`type: LoadBalancer` asks the cloud integration to provision an external L4 load balancer (an NLB on AWS, an Azure Load Balancer on AKS) that forwards to the Service. It creates a NodePort and ClusterIP as well, unless the LB targets pod IPs directly (EKS NLB `ip` target mode).**

```yaml
apiVersion: v1
kind: Service
metadata:
  name: api
  annotations:
    service.beta.kubernetes.io/aws-load-balancer-type: external          # AWS LB Controller
    service.beta.kubernetes.io/aws-load-balancer-nlb-target-type: ip
    service.beta.kubernetes.io/aws-load-balancer-scheme: internet-facing
    # AKS internal LB: service.beta.kubernetes.io/azure-load-balancer-internal: "true"
spec:
  type: LoadBalancer
  selector: { app: api }
  ports: [{ port: 443, targetPort: 8443 }]
```

> **Follow-up trap:** "Why not a LoadBalancer per microservice?" Cost (one cloud LB each), IP sprawl, and no L7 routing or TLS consolidation. Use one Ingress/Gateway (L7) in front of ClusterIP services.

### Q27. What is an ExternalName Service?
**Level:** Basic

**An ExternalName Service is a DNS alias. Cluster DNS returns a CNAME to an external hostname (`mydb.abc.us-east-1.rds.amazonaws.com`). There is no proxying, no ClusterIP, no selector and no ports.**

```yaml
spec:
  type: ExternalName
  externalName: mydb.abc123.us-east-1.rds.amazonaws.com
```

It lets apps use a stable in-cluster name (`db.prod.svc`) and switch the target without code changes.

> **Follow-up trap:** "ExternalName for HTTPS to an external API fails TLS." The client connects using the Service name, so the TLS SNI and Host header won't match the certificate. Use the real hostname, or an egress gateway.

### Q28. What is a headless Service?
**Level:** Basic

**A headless Service is a Service with `clusterIP: None`. There is no virtual IP and no kube-proxy load-balancing: DNS returns the **individual pod IPs** (A/AAAA records) directly. With StatefulSets it also creates per-pod DNS records (`db-0.db.ns.svc.cluster.local`).**

```yaml
spec:
  clusterIP: None
  selector: { app: db }
  ports: [{ port: 5432 }]
```

Use it for StatefulSet identity, client-side load balancing (gRPC), and peer discovery in clustered systems.

> **Follow-up trap:** "`publishNotReadyAddresses: true` — why?" Clustered apps (etcd, Cassandra) need to discover peers *before* they are Ready in order to form a quorum.

### Q29. What are Endpoints and EndpointSlices?
**Level:** Basic

**They are the objects that list the actual backend pod IPs and ports for a Service, maintained by controllers from the selector plus pod readiness. EndpointSlices (GA since 1.21) shard backends into slices of up to 100 by default and carry topology info (zone, node). They replaced the single large Endpoints object, which didn't scale. The legacy Endpoints API is deprecated (since 1.33) but still mirrored.**

```bash
kubectl get endpointslices -l kubernetes.io/service-name=api -o wide
```

Each endpoint carries `ready`, `serving` and `terminating` conditions. That allows graceful draining of terminating pods.

> **Follow-up trap:** "Why did the switch to EndpointSlices matter?" With a 5,000-pod Service, any one pod change rewrote and re-sent the entire Endpoints object to every node, which put heavy load on the API server and network. Slices update only the slice that changed.

### Q30. How do you point a Service at something outside the cluster without ExternalName?
**Level:** Basic

**Create a Service *without a selector* and manage the EndpointSlice (or legacy Endpoints) yourself, pointing at external IPs. You get a real ClusterIP that forwards to those IPs.**

```yaml
apiVersion: v1
kind: Service
metadata: { name: legacy-db }
spec:
  ports: [{ port: 5432 }]
---
apiVersion: discovery.k8s.io/v1
kind: EndpointSlice
metadata:
  name: legacy-db-1
  labels: { kubernetes.io/service-name: legacy-db }
addressType: IPv4
ports: [{ port: 5432 }]
endpoints: [{ addresses: ["10.20.30.40"] }]
```

> **Follow-up trap:** "ExternalName vs selector-less Service?" ExternalName = DNS CNAME to a hostname, no proxying. Selector-less = a real ClusterIP that proxies to IPs you list (no health checks, unless you manage them).

### Q31. What is an Ingress, and what is an Ingress controller?
**Level:** Basic

**An Ingress is an API object with L7 HTTP(S) routing rules (host and path to Service, plus TLS). By itself it does nothing. An **Ingress controller** (AWS Load Balancer Controller, Traefik, HAProxy, Istio, Application Gateway for Containers, NGINX-based controllers) watches Ingress objects and configures a proxy or cloud load balancer to implement them.**

```yaml
apiVersion: networking.k8s.io/v1
kind: Ingress
metadata:
  name: web
  annotations:
    alb.ingress.kubernetes.io/scheme: internet-facing
    alb.ingress.kubernetes.io/target-type: ip
spec:
  ingressClassName: alb
  tls: [{ hosts: [app.example.com], secretName: app-tls }]
  rules:
  - host: app.example.com
    http:
      paths:
      - { path: /api, pathType: Prefix, backend: { service: { name: api, port: { number: 80 } } } }
      - { path: /,    pathType: Prefix, backend: { service: { name: web, port: { number: 80 } } } }
```

**2026 context:** the community **ingress-nginx** controller (kubernetes/ingress-nginx) was **retired**. Best-effort maintenance ended in March 2026, so there are no further releases or security fixes. Teams are migrating to Gateway API implementations or to other controllers (F5/NGINX Inc.'s own controller is a separate project).

> **Follow-up trap:** "Why does Ingress rely so heavily on annotations?" The Ingress spec only covers host, path and TLS. Rewrites, timeouts, auth, canary weights and header matching were all vendor annotations, so manifests weren't portable. That is the main motivation for the Gateway API.

### Q32. What is the Gateway API, and how does it compare with Ingress?
**Level:** Basic

**The Gateway API (`gateway.networking.k8s.io`, GA since late 2023) is the successor to Ingress. It is role-oriented (GatewayClass for the infra provider, Gateway for platform/ops, HTTPRoute/GRPCRoute for app teams) and expressive: header matching, traffic splitting, redirects and rewrites are in the spec, not annotations. It supports multiple protocols and cross-namespace routing with explicit ReferenceGrants.**

| | Ingress | Gateway API |
|---|---|---|
| Protocols | HTTP/HTTPS | HTTP, gRPC, TLS, TCP/UDP (some still experimental) |
| Advanced routing | Vendor annotations | Native: headers, query, methods, weights, mirrors |
| Roles | One object | GatewayClass → Gateway → Routes (separation of concerns) |
| Cross-namespace | Limited | Routes attach to shared Gateways; ReferenceGrant |
| Portability | Low | High (conformance tests) |
| Status | Frozen (no new features) | Actively developed; mesh support (GAMMA) |

```yaml
apiVersion: gateway.networking.k8s.io/v1
kind: HTTPRoute
metadata: { name: api, namespace: team-a }
spec:
  parentRefs: [{ name: shared-gw, namespace: infra }]
  hostnames: ["app.example.com"]
  rules:
  - matches: [{ path: { type: PathPrefix, value: /api } }]
    backendRefs:
    - { name: api-v1, port: 80, weight: 90 }
    - { name: api-v2, port: 80, weight: 10 }   # canary
```

Implementations include Envoy Gateway, Istio, Cilium, NGINX Gateway Fabric, Kong, Traefik, the AWS Gateway API controller (VPC Lattice) and Azure Application Gateway for Containers.

> **Follow-up trap:** "Is Ingress deprecated?" The Ingress *API* is GA and not removed, but it is feature-frozen. New work goes into Gateway API. Don't confuse "the Ingress API" with "the ingress-nginx controller", which is retired.

### Q33. What is a ConfigMap and how do pods consume it?
**Level:** Basic

**A ConfigMap stores non-sensitive configuration as key/value pairs or files, decoupled from the image. Pods consume it as env vars (`env.valueFrom` / `envFrom`), as mounted files (a volume), or as command args. The size limit is 1 MiB.**

```yaml
apiVersion: v1
kind: ConfigMap
metadata: { name: api-config }
data:
  LOG_LEVEL: info
  app.yaml: |
    featureX: true
---
spec:
  containers:
  - name: api
    envFrom: [{ configMapRef: { name: api-config } }]
    volumeMounts: [{ name: cfg, mountPath: /etc/api }]
  volumes:
  - name: cfg
    configMap: { name: api-config, items: [{ key: app.yaml, path: app.yaml }] }
```

`immutable: true` protects against accidental change and reduces kubelet watch load.

> **Follow-up trap:** "I updated the ConfigMap but the app still uses old values." See Q36: env vars never update, and volumes update eventually (except subPath). You typically trigger a rollout with a checksum annotation in Helm, a hashed ConfigMap name from Kustomize `configMapGenerator`, or Reloader.

### Q34. What is a Secret? Is it encrypted?
**Level:** Basic

**A Secret holds sensitive data (passwords, tokens, TLS keys), consumed like a ConfigMap. Values are base64-*encoded*, which is not encryption: anyone with `get secret` RBAC, or etcd access without encryption at rest, can read them. Kubernetes only provides isolation through RBAC, tmpfs mounts on nodes, and optional encryption at rest.**

```bash
kubectl create secret generic db --from-literal=password='S3cr3t!'
kubectl get secret db -o jsonpath='{.data.password}' | base64 -d     # trivially decoded
```

Types:
- `Opaque`
- `kubernetes.io/tls`
- `kubernetes.io/dockerconfigjson` (imagePullSecrets)
- `kubernetes.io/service-account-token` (legacy)

Hardening:
- Encryption at rest with KMS (Q37).
- Tight RBAC: no `list`/`watch` on secrets for app identities. `list` returns their contents.
- Pull secrets from an external manager (**External Secrets Operator**, **Secrets Store CSI Driver** with AWS Secrets Manager / Azure Key Vault).
- Never commit raw Secret YAML to Git. Use Sealed Secrets or SOPS for GitOps.

> **Follow-up trap:** "Anyone who can create a pod in the namespace can read every Secret in it." True: they can mount any Secret into a pod they create. Namespace boundaries plus RBAC on *pod creation* matter as much as RBAC on secrets.

### Q35. How should a Secret be mounted: env var or volume?
**Level:** Basic

**Prefer volume mounts. They are tmpfs-backed, update when the Secret changes (no subPath), and don't leak into child processes, crash dumps, `/proc/<pid>/environ` or debug logs the way env vars can. Env vars are simpler, but they are fixed at container start.**

```yaml
volumeMounts: [{ name: db, mountPath: /etc/secrets/db, readOnly: true }]
volumes: [{ name: db, secret: { secretName: db, defaultMode: 0400 } }]
```

> **Follow-up trap:** "Rotated the DB password in the Secret. Does the app pick it up?" Only if it re-reads the file (volume mount). Env-based apps need a restart. Plan rotation with dual credentials or a reload.

### Q36. How do ConfigMap and Secret updates propagate to running pods?
**Level:** Basic

**Env vars: never. They are read only at container start. Volume mounts: updated automatically after the kubelet sync period plus cache TTL (typically within about a minute) through an atomic symlink swap. subPath mounts: never updated. Immutable ConfigMaps/Secrets: can't change at all, so you create a new one.**

| Consumption | Updates live? |
|---|---|
| `env` / `envFrom` | No (restart needed) |
| Volume mount | Yes (eventually, ~60s+) |
| `subPath` volume mount | **No** |
| `immutable: true` | n/a (create new object) |

The app must also *re-read* the file (watch it, or reload on SIGHUP). Many apps read config once at startup.

> **Follow-up trap:** "How do you force a rollout on config change in Helm?" Add `checksum/config: {{ include (print $.Template.BasePath "/configmap.yaml") . | sha256sum }}` as a pod template annotation. The template changes, so a new ReplicaSet rolls out.

### Q37. How does encryption at rest for Secrets work?
**Level:** Basic

**The API server encrypts Secret (and other configured resource) data before writing to etcd, based on an `EncryptionConfiguration`. Production uses the **KMS v2** provider (GA since 1.29), with envelope encryption: data encryption keys wrapped by a key-encryption key held in an external KMS such as AWS KMS or Azure Key Vault.**

```yaml
apiVersion: apiserver.config.k8s.io/v1
kind: EncryptionConfiguration
resources:
- resources: ["secrets"]
  providers:
  - kms: { apiVersion: v2, name: aws-kms, endpoint: unix:///var/run/kmsplugin/socket.sock }
  - identity: {}          # fallback to read old unencrypted data
```

- **EKS:** envelope encryption with a KMS key (enabled by default on newer clusters with AWS-owned keys; use a customer-managed key for control).
- **AKS:** KMS etcd encryption with Azure Key Vault.
- After enabling, existing Secrets are only encrypted once rewritten: `kubectl get secrets -A -o json | kubectl replace -f -`.

> **Follow-up trap:** "With encryption at rest, can a cluster-admin still read secrets?" Yes. The API server decrypts them for any authorized client. Encryption at rest protects etcd disks and backups, not the API.

### Q38. What are namespaces? Which resources are not namespaced?
**Level:** Basic

**Namespaces are logical partitions of one cluster, providing scope for names, RBAC, ResourceQuotas, LimitRanges, NetworkPolicies and Pod Security levels. They are not a hard security boundary by themselves: nodes, the kernel and cluster-scoped resources are shared.**

Default namespaces: `default`, `kube-system`, `kube-public`, `kube-node-lease`.

Cluster-scoped (not namespaced) resources: Nodes, PersistentVolumes, StorageClasses, Namespaces, ClusterRoles/ClusterRoleBindings, CRDs, IngressClass/GatewayClass, PriorityClasses, webhook configurations, CSIDrivers, RuntimeClasses.

```bash
kubectl api-resources --namespaced=false
kubectl config set-context --current --namespace=team-a
```

> **Follow-up trap:** "Can pods in namespace A talk to namespace B?" Yes, by default. Namespaces don't isolate the network. You need NetworkPolicies (default deny plus allow rules) and a CNI that enforces them (file 07).

### Q39. What are labels, selectors and annotations? How do they differ?
**Level:** Basic

**Labels are identifying key/value pairs used for *selection and grouping*: Services, ReplicaSets, NetworkPolicies, affinity and `kubectl -l` all select on labels. Annotations are non-identifying metadata for tools and humans (build info, controller config, checksums). They can be large and are never used in selectors.**

```yaml
metadata:
  labels:
    app.kubernetes.io/name: api
    app.kubernetes.io/version: "1.4.2"
    app.kubernetes.io/part-of: payments
    env: prod
  annotations:
    kubernetes.io/change-cause: "bump to 1.4.2"
    prometheus.io/scrape: "true"
```

Selectors:
- **Equality-based:** `env=prod`, `tier!=frontend`
- **Set-based:** `env in (prod,staging)`, `!canary`, `matchExpressions`

```bash
kubectl get pods -l 'app=api,env in (prod,staging)'
kubectl label pod api-x debug=true
kubectl annotate deploy api owner=team-a
```

> **Follow-up trap:** "Remove a label from a running pod owned by a ReplicaSet. What happens?" The ReplicaSet no longer counts it and creates a replacement. The relabeled pod becomes an orphan that keeps running (and drops out of the Service if the label was in its selector). This is a known trick for quarantining a pod for debugging.

### Q40. What is the difference between imperative and declarative management? apply vs create vs replace vs server-side apply?
**Level:** Basic

**Imperative means telling the cluster *what to do* (`kubectl create`, `scale`, `set image`, `edit`). Declarative means describing the *desired state* in files and letting `kubectl apply` (or GitOps) converge to it. Declarative is reviewable, repeatable and drift-detectable, so it is the production standard.**

| Command | Behavior |
|---|---|
| `kubectl create -f` | Create; error if it exists |
| `kubectl apply -f` | Create or patch (3-way merge using the last-applied annotation) |
| `kubectl apply --server-side` | The API server merges and tracks **field ownership** (managedFields); conflicts if another manager owns a field |
| `kubectl replace -f` | Full replace (must exist); `--force` deletes and recreates |
| `kubectl patch` | Targeted strategic/merge/JSON patch |
| `kubectl edit` | Imperative live edit (drift from Git!) |

Argo CD and Flux use (or can use) server-side apply. It avoids the 256 KB last-applied annotation limit on large CRDs and handles multiple managers, such as the HPA owning `replicas`.

> **Follow-up trap:** "Your Deployment has `replicas: 3` in Git and an HPA scales it to 10. Every sync resets it to 3." Remove `replicas` from the manifest when an HPA manages it, or configure Argo CD `ignoreDifferences` on `/spec/replicas`.

---

## Intermediate

### Q41. What are the three probe types?
**Level:** Intermediate

**Startup probe: "has the app finished starting?" Until it succeeds, liveness and readiness are disabled, and if it fails past its threshold, the container is restarted. Liveness probe: "is the process stuck?" On failure the kubelet *restarts* the container. Readiness probe: "can it serve traffic right now?" On failure the pod is *removed from Service endpoints*, with no restart.**

```yaml
containers:
- name: api
  startupProbe:
    httpGet: { path: /healthz, port: 8080 }
    failureThreshold: 30        # 30 × 10s = up to 5 min to start
    periodSeconds: 10
  livenessProbe:
    httpGet: { path: /healthz, port: 8080 }
    periodSeconds: 10
    timeoutSeconds: 2
    failureThreshold: 3
  readinessProbe:
    httpGet: { path: /ready, port: 8080 }
    periodSeconds: 5
    failureThreshold: 2
```

Mechanisms: `httpGet` (2xx/3xx = success), `tcpSocket`, `exec` (exit 0), and `grpc` (gRPC health protocol).

| | On failure | Runs |
|---|---|---|
| startup | Restart container | First, until it succeeds once |
| liveness | Restart container | After startup succeeds, all the time |
| readiness | Remove from endpoints | After startup succeeds, all the time |

> **Follow-up trap:** "Which probe runs first?" The **startup probe**, if one is defined. Liveness and readiness don't begin until it has succeeded once. Without a startup probe, liveness and readiness both start after `initialDelaySeconds`.

### Q42. Why might a liveness probe make things worse?
**Level:** Intermediate

**A badly designed liveness probe *causes* outages. If it checks dependencies (DB, downstream APIs), one dependency blip makes every pod fail liveness and restart at once, which creates a cascading failure. If its timeout is too short for slow responses under load, it kills busy pods exactly when you need them.**

Rules:
- Liveness checks only "is this process alive and not deadlocked" (a cheap in-process endpoint).
- Dependency checks belong in readiness, if anywhere, and even there carefully (all pods going unready means 100% outage).
- Use a startup probe for slow starters instead of a big `initialDelaySeconds` on liveness.
- No liveness probe at all is often better than a bad one.

> **Follow-up trap:** "Pods restart every few minutes under peak load, logs show nothing." The liveness timeout (default 1s) is being exceeded because the app is CPU-throttled or GC-pausing. Increase `timeoutSeconds`/`failureThreshold`, fix resources, or make the endpoint lighter.

### Q43. What exactly happens when a readiness probe fails?
**Level:** Intermediate

**The kubelet marks the container (and so the pod) `Ready=False`. The EndpointSlice controller marks the endpoint not ready, so kube-proxy, Ingress and LB stop routing new traffic to it. The container is *not* restarted. When the probe succeeds again, the pod is added back.**

Side effects:
- A Deployment rollout counts unready pods as unavailable, so rollouts stall instead of shipping a broken version (good).
- PodDisruptionBudgets count only healthy pods.
- Pods with no readiness probe are Ready as soon as their containers start, so traffic can arrive before the app listens.

> **Follow-up trap:** "All pods unready means what to users?" The Service has zero ready endpoints. Clients get connection refused or 503 from the ingress. Readiness that depends on a shared dependency turns a partial failure into a total one.

### Q44. What are resource requests and limits?
**Level:** Intermediate

**Requests are what the scheduler *reserves* for the container: the pod is only placed on a node with that much unreserved capacity, and requests also set the CPU weight under contention. Limits are the hard cap enforced by cgroups at runtime: exceeding the CPU limit causes throttling, and exceeding the memory limit causes an OOMKill.**

```yaml
resources:
  requests: { cpu: "250m", memory: "256Mi" }   # 250 millicores = 0.25 core
  limits:   { cpu: "1",    memory: "512Mi" }
```

| | Request | Limit |
|---|---|---|
| Used by scheduler | Yes | No |
| CPU enforcement | Proportional share (`cpu.weight`) | CFS quota → throttling |
| Memory enforcement | Eviction ranking / QoS | OOMKill (exit 137) |
| Affects QoS | Yes | Yes |

Common guidance:
- Always set requests (the scheduler, HPA and bin-packing depend on them).
- Set the memory limit, often equal to the memory request.
- Many teams omit CPU limits to avoid throttling, relying on requests for fair sharing. Others require them for multi-tenancy. Explain the trade-off.

> **Follow-up trap:** "HPA isn't scaling even though CPU is high." HPA utilization is a percentage *of requests*. With no CPU request, it can't compute it (`<unknown>`). Also check that metrics-server is running. Details in file 07.

### Q45. What happens when a container exceeds its CPU limit versus its memory limit?
**Level:** Intermediate

**CPU is compressible: the container is throttled by the CFS quota in each 100ms period, so it gets slower and latency spikes, but it isn't killed. Memory is incompressible: exceeding the memory limit triggers the kernel OOM killer in that cgroup. The container is killed (`OOMKilled`, exit 137) and restarted per `restartPolicy`.**

```bash
kubectl describe pod api-x | grep -A5 "Last State"    # Reason: OOMKilled, Exit Code: 137
kubectl top pod api-x --containers
```

Separately, when a *node* runs low on memory, the kubelet **evicts** pods (by QoS and usage vs requests) before the kernel OOM kills things (Q48).

> **Follow-up trap:** "OOMKilled but the app's heap is well under the limit." The limit covers *all* memory in the cgroup: heap plus non-heap, native buffers, thread stacks, sidecar-free page cache that can't be reclaimed, and tmpfs `emptyDir` (memory-backed volumes count against the pod's memory).

### Q46. What are the QoS classes?
**Level:** Intermediate

**Kubernetes assigns each pod a Quality of Service class from its requests and limits. Guaranteed: every container has CPU and memory requests equal to limits. Burstable: at least one request or limit set, but not Guaranteed. BestEffort: no requests or limits at all. Under node memory pressure, BestEffort pods are evicted first and Guaranteed pods last.**

| QoS | Rule | Eviction priority | oom_score_adj |
|---|---|---|---|
| Guaranteed | requests == limits for CPU *and* memory, every container | Last | -997 |
| Burstable | Anything in between | Middle (by usage above request) | 2 to 999 |
| BestEffort | Nothing set | First | 1000 |

```bash
kubectl get pod api-x -o jsonpath='{.status.qosClass}'
```

Guaranteed pods with integer CPU requests can get **exclusive cores** with the CPU Manager `static` policy (latency-sensitive workloads).

> **Follow-up trap:** "Set only limits and no requests. What QoS?" Kubernetes defaults requests to equal the limits. If you set both CPU and memory limits on every container, the pod becomes **Guaranteed**.

### Q47. What is a ResourceQuota?
**Level:** Intermediate

**A ResourceQuota caps the total resource consumption and object counts per namespace: sum of requests and limits, number of pods, Services, LoadBalancers, PVCs, storage per StorageClass and so on. Admission rejects creates that would exceed it.**

```yaml
apiVersion: v1
kind: ResourceQuota
metadata: { name: team-a, namespace: team-a }
spec:
  hard:
    requests.cpu: "20"
    requests.memory: 40Gi
    limits.memory: 60Gi
    pods: "100"
    services.loadbalancers: "2"
    persistentvolumeclaims: "20"
    gp3.storageclass.storage.k8s.io/requests.storage: 500Gi
```

> **Follow-up trap:** "After adding a CPU quota, Deployments create no pods and there are no errors in `kubectl get pods`." With a compute quota in place, every pod *must* specify those requests or limits, or it is rejected. The error appears on the **ReplicaSet's events** (`kubectl describe rs`), not on the pods (they were never created). Add a LimitRange to provide defaults.

### Q48. What is a LimitRange?
**Level:** Intermediate

**A LimitRange sets per-container (or per-pod or per-PVC) defaults and min/max constraints within a namespace. It injects default requests and limits into containers that don't specify them, and rejects ones outside the allowed range.**

```yaml
apiVersion: v1
kind: LimitRange
metadata: { name: defaults, namespace: team-a }
spec:
  limits:
  - type: Container
    defaultRequest: { cpu: 100m, memory: 128Mi }
    default:        { cpu: 500m, memory: 512Mi }   # default *limits*
    max:            { cpu: "2",  memory: 2Gi }
    min:            { cpu: 50m,  memory: 64Mi }
  - type: PersistentVolumeClaim
    max: { storage: 50Gi }
```

> **Follow-up trap:** "ResourceQuota vs LimitRange?" Quota = namespace *total*. LimitRange = *per object* defaults and bounds. They are typically used together.

### Q49. What are the common volume types?
**Level:** Intermediate

**Volumes are declared at the pod level and mounted into containers. Common types: `emptyDir` (scratch, lives as long as the pod), `configMap`/`secret`/`downwardAPI`/`projected` (inject data), `persistentVolumeClaim` (durable storage), `hostPath` (node filesystem, dangerous), and `ephemeral` (generic ephemeral volume, a per-pod PVC from a StorageClass).**

```yaml
volumes:
- name: scratch
  emptyDir: { sizeLimit: 1Gi }                  # node disk
- name: cache
  emptyDir: { medium: Memory, sizeLimit: 256Mi } # tmpfs, counts toward memory limit
- name: data
  persistentVolumeClaim: { claimName: data-pvc }
- name: combined
  projected:
    sources:
    - configMap: { name: app-config }
    - secret: { name: app-secret }
    - serviceAccountToken: { audience: vault, expirationSeconds: 3600, path: token }
```

`hostPath` lets a pod read or write the node's files (e.g. `/var/run/containerd/containerd.sock`), which is a privilege escalation path. Pod Security `baseline`/`restricted` blocks it.

> **Follow-up trap:** "Is emptyDir data lost when the container restarts?" No. emptyDir survives *container* restarts within the same pod. It is deleted when the *pod* is removed from the node.

### Q50. Explain PV, PVC and StorageClass.
**Level:** Intermediate

**A PersistentVolume (PV) is a piece of storage in the cluster (a cluster-scoped object representing an EBS volume, an Azure Disk, an NFS share). A PersistentVolumeClaim (PVC) is a namespaced *request* for storage (size, access mode, class). A StorageClass describes *how* to dynamically provision PVs (CSI driver, parameters, reclaim policy, binding mode).**

```yaml
apiVersion: storage.k8s.io/v1
kind: StorageClass
metadata: { name: gp3 }
provisioner: ebs.csi.aws.com          # AKS: disk.csi.azure.com
parameters: { type: gp3, encrypted: "true" }
reclaimPolicy: Delete
volumeBindingMode: WaitForFirstConsumer
allowVolumeExpansion: true
---
apiVersion: v1
kind: PersistentVolumeClaim
metadata: { name: data }
spec:
  accessModes: ["ReadWriteOnce"]
  storageClassName: gp3
  resources: { requests: { storage: 20Gi } }
```

Flow: PVC created → (dynamic provisioning) CSI creates the disk and the PV → PV *bound* 1:1 to the PVC → pod mounts the PVC → kubelet/CSI attaches and mounts it on the node.

> **Follow-up trap:** "PVC stuck in Pending." Possible causes: no default StorageClass or a misspelled name; CSI driver not installed or lacking IAM permissions (the EBS CSI driver needs its IAM role); `WaitForFirstConsumer` is waiting for a pod (normal!); capacity or quota exhausted; or a static PV whose size, mode or class doesn't match.

### Q51. Why use `volumeBindingMode: WaitForFirstConsumer`?
**Level:** Intermediate

**With `Immediate`, the disk is provisioned as soon as the PVC is created, in a random zone. The pod may then need to run in a different zone, and since zonal disks (EBS, Azure Disk) can't attach cross-zone, the pod is stuck Pending. `WaitForFirstConsumer` delays provisioning until a pod is scheduled, so the disk is created in the pod's zone.**

> **Follow-up trap:** "StatefulSet pod rescheduled after its node died and is Pending with `volume node affinity conflict`." The pod's existing PV is pinned to zone A, and there is no capacity or node left in zone A. Make sure each zone has node capacity (node groups or Karpenter per zone), or use regional/replicated storage.

### Q52. What are the PV access modes?
**Level:** Intermediate

**ReadWriteOnce (RWO): mounted read-write by a single *node* (multiple pods on that node can share it). ReadOnlyMany (ROX): read-only by many nodes. ReadWriteMany (RWX): read-write by many nodes. ReadWriteOncePod (RWOP, GA 1.29): read-write by exactly one *pod* in the whole cluster.**

| Mode | Typical backends |
|---|---|
| RWO | AWS EBS, Azure Disk, GCE PD |
| ROX | Disks from snapshots, NFS |
| RWX | AWS EFS, Azure Files, FSx, NFS, CephFS |
| RWOP | CSI block volumes needing strict single-writer |

> **Follow-up trap:** "RWO means one pod, right?" No. It means one **node**. Two pods on the same node can both mount it read-write. Use RWOP for a strict single-pod guarantee.

### Q53. What are the reclaim policies?
**Level:** Intermediate

**The reclaim policy decides what happens to the PV and its backing storage when the PVC is deleted. `Delete` (default for dynamically provisioned PVs) deletes the cloud disk too. `Retain` keeps the PV (status `Released`) and the data for manual recovery. `Recycle` (basic scrub) is deprecated.**

```bash
kubectl patch pv pvc-1234 -p '{"spec":{"persistentVolumeReclaimPolicy":"Retain"}}'
```

To reuse a Released PV, clear `spec.claimRef` (or create a new PV pointing to the same disk) and bind a new PVC to it.

> **Follow-up trap:** "Someone ran `kubectl delete ns prod`. Is the database data gone?" If the StorageClass used `Delete`, yes: deleting the namespace deletes the PVCs, which deletes the PVs and the disks. Use `Retain` for critical data, snapshots/Velero backups, and deletion protection.

### Q54. What is CSI and why does it matter?
**Level:** Intermediate

**The Container Storage Interface is the standard plugin API that lets storage vendors ship drivers out-of-tree: a controller plugin handles provisioning, attach, snapshot and resize, and a node plugin (DaemonSet) handles mounting. In-tree cloud volume plugins have been migrated to CSI and removed, so on EKS you must install the EBS (and EFS) CSI drivers, while AKS ships Azure Disk and Files CSI built in.**

CSI features: dynamic provisioning, `VolumeSnapshot`, volume expansion, cloning, raw block volumes, topology.

> **Follow-up trap:** "EKS cluster upgraded and new PVCs don't provision." Common cause: the EBS CSI driver add-on is missing or has no IAM role (IRSA/Pod Identity). The `kubernetes.io/aws-ebs` in-tree provisioner no longer exists.

### Q55. What are init containers?
**Level:** Intermediate

**Init containers run to completion, sequentially and in order, *before* any app containers start. Each must exit 0 for the next to run. If one fails, the kubelet retries it per `restartPolicy`. Use them for setup tasks: waiting for dependencies, running migrations, fetching config, setting file permissions.**

```yaml
spec:
  initContainers:
  - name: wait-for-db
    image: busybox:1.37
    command: ['sh', '-c', 'until nc -z db 5432; do echo waiting; sleep 2; done']
  - name: migrate
    image: api:1.4.2
    command: ["./migrate", "up"]
  containers:
  - name: api
    image: api:1.4.2
```

Init containers can use different images and tools, and different security context or secrets, than the app. They don't support liveness or readiness probes (except native sidecars, Q56).

> **Follow-up trap:** "Pod stuck at `Init:0/2` or `Init:CrashLoopBackOff`." The first init container hasn't finished or keeps failing. Read its logs: `kubectl logs pod/x -c wait-for-db`. Also, running migrations in an init container across N replicas means N concurrent migrations. Use a pre-deploy Job (Helm hook, Argo CD PreSync) instead.

### Q56. What are native sidecar containers?
**Level:** Intermediate

**A native sidecar is an init container with `restartPolicy: Always`. It starts in init order *before* the app containers (and can have a startup probe that gates them), then keeps running alongside them for the pod's lifetime. It is shut down *after* the app containers terminate. The feature has been GA since Kubernetes 1.33.**

```yaml
spec:
  initContainers:
  - name: log-shipper
    image: fluent/fluent-bit:4.0
    restartPolicy: Always            # ← makes it a sidecar
    startupProbe: { tcpSocket: { port: 2020 } }
  - name: migrate                    # regular init container still runs after sidecars before it start
    image: api:1.4.2
    command: ["./migrate"]
  containers:
  - name: api
    image: api:1.4.2
```

Problems it solves compared with old-style sidecars (just a second container in `containers`):
1. **Jobs never complete**, because the old sidecar (istio-proxy, cloud-sql-proxy) keeps running after the main container exits. Native sidecars are terminated automatically when the main containers finish.
2. **Startup races**: the app starts before the proxy is ready, so the first requests fail. Native sidecars start first and are gated on their startup probe.
3. **Shutdown order**: the old sidecar could die before the app finished draining. Native sidecars stop after the app containers, in reverse order.
4. Native sidecars can be used by init containers that follow them (a proxy available to a migration init step).

Istio supports native sidecar injection, which is the default on supported K8s versions in recent Istio releases.

> **Follow-up trap:** "Do native sidecars count toward pod resource requests?" Yes. Their requests are *added* to the app containers' (they run concurrently). Regular init containers only count as the max of init vs app, since they run sequentially. So the effective pod request goes up.

### Q57. What are the multi-container pod patterns?
**Level:** Intermediate

**Sidecar: extends or enhances the main container (log shipper, service-mesh proxy, secret refresher, config reloader). Ambassador: proxies outbound connections on the app's behalf (local DB proxy such as cloud-sql-proxy, or a local Redis cluster router). Adapter: transforms the app's output into a standard format (a Prometheus exporter that converts app metrics). Plus init containers for setup.**

Guideline: use multiple containers in one pod only when they must share lifecycle, network or disk and scale together. Otherwise use separate Deployments.

> **Follow-up trap:** "Why not put the app and its database in one pod?" They scale differently, have different lifecycles and failure modes, and a DB needs stable storage. Restarting or scaling the app would also affect the DB.

### Q58. How do maxSurge and maxUnavailable control a rolling update?
**Level:** Intermediate

**maxSurge is how many pods *above* the desired replica count may exist during the update, which adds capacity. maxUnavailable is how many pods *below* desired may be unavailable, which removes capacity. Both accept a number or a percentage (default 25% each, surge rounds up and unavailable rounds down). They cannot both be 0.**

With `replicas: 4`:

| maxSurge / maxUnavailable | Behavior |
|---|---|
| 25% / 25% (default) | Up to 5 pods total, min 3 available |
| 1 / 0 | Zero-downtime, cautious: add 1 new, wait Ready, remove 1 old (needs spare capacity) |
| 0 / 1 | No extra capacity needed: kill 1 old, then start 1 new (capacity dips) |
| 100% / 0 | Blue/green-like: bring up all new, then remove all old (double resources briefly) |

```yaml
strategy:
  type: RollingUpdate
  rollingUpdate: { maxSurge: 1, maxUnavailable: 0 }
minReadySeconds: 10
progressDeadlineSeconds: 600
```

"Available" means Ready for at least `minReadySeconds`. Without a readiness probe, "Ready" just means started, so rolling updates can ship broken pods.

> **Follow-up trap:** "Rollout with maxUnavailable 0 is stuck forever." The new pods never become Ready (bad image, failing readiness) or can't schedule (no room for the surge pod, quota). Old pods remain, so the service is safe. After `progressDeadlineSeconds`, the Deployment's `Progressing` condition becomes False (`ProgressDeadlineExceeded`). Kubernetes does **not** auto-rollback. Your pipeline or Argo Rollouts must act on it.

### Q59. What deployment strategies exist (Recreate, RollingUpdate, blue/green, canary)?
**Level:** Intermediate

**Native Deployments support only `RollingUpdate` (the default) and `Recreate` (kill all old pods, then start new ones, which means downtime; useful when two versions can't run together, such as an RWO volume or incompatible schema). Blue/green and canary are built with extra tooling: two Deployments plus a Service selector switch, Gateway API/Ingress weights, or Argo Rollouts/Flagger with automated metric analysis.**

| Strategy | How in K8s | Downtime | Rollback speed |
|---|---|---|---|
| Recreate | `strategy.type: Recreate` | Yes | Redeploy |
| Rolling | Default | No (with readiness) | `rollout undo` (rolling back) |
| Blue/green | Two Deployments, switch Service selector or route | No | Instant (flip back) |
| Canary | Weighted routes (Gateway/mesh), Argo Rollouts/Flagger | No | Instant, automated on bad metrics |

> **Follow-up trap:** "How do you make rollouts *safe*, not just zero-downtime?" Readiness probes, `maxUnavailable: 0`, PodDisruptionBudgets, preStop and graceful shutdown, backward-compatible DB migrations (expand/contract), canary with automated analysis on SLO metrics (error rate, latency) and auto-abort, and rollback by Git revert in GitOps.

### Q60. How do you roll back a Deployment?
**Level:** Intermediate

**`kubectl rollout undo deployment/api` scales the previous ReplicaSet back up (a rolling update in reverse). `--to-revision=N` targets a specific revision. History is kept as old ReplicaSets scaled to 0, limited by `revisionHistoryLimit` (default 10).**

```bash
kubectl rollout status deploy/api --timeout=5m
kubectl rollout history deploy/api
kubectl rollout history deploy/api --revision=3
kubectl rollout undo deploy/api --to-revision=3
kubectl rollout pause deploy/api     # batch several changes
kubectl rollout resume deploy/api
kubectl rollout restart deploy/api   # re-create pods with same spec (adds restartedAt annotation)
```

`CHANGE-CAUSE` in the history comes from the `kubernetes.io/change-cause` annotation. The old `--record` flag is deprecated.

> **Follow-up trap:** "In GitOps with Argo CD, should you use `kubectl rollout undo`?" No. Argo CD sees drift and syncs back to what Git says (or self-heals). Roll back by **reverting the Git commit** (or use Argo CD's rollback with auto-sync paused). Keep Git as the source of truth.

### Q61. What do minReadySeconds and progressDeadlineSeconds do?
**Level:** Intermediate

**`minReadySeconds` (default 0) is how long a new pod must stay Ready, with no container crashing, before it counts as *available*. It slows rollouts slightly to catch pods that crash shortly after starting. `progressDeadlineSeconds` (default 600) is how long a rollout can go without progress before the Deployment reports `ProgressDeadlineExceeded`.**

> **Follow-up trap:** "Does exceeding progressDeadlineSeconds roll back?" No. It only sets a condition, and `kubectl rollout status` exits non-zero. Automation must decide what to do.

### Q62. Give a kubectl cheat sheet of the most-used commands.
**Level:** Intermediate

**Know get/describe/logs/exec/apply/delete, rollout, scale, port-forward, top, events, debug, and output formatting with `-o wide|yaml|jsonpath` plus `-l` selectors.**

| Command | What it does |
|---|---|
| `kubectl get pods -A -o wide` | All pods, all namespaces, with node/IP |
| `kubectl get all -n prod` | Common objects in a namespace (not *all* kinds) |
| `kubectl get pods -l app=api --show-labels` | Filter by label |
| `kubectl get pod x -o yaml` | Full live object |
| `kubectl get pods -o jsonpath='{.items[*].status.podIP}'` | Extract fields |
| `kubectl get pods --field-selector status.phase=Pending` | Filter by field |
| `kubectl get pods -w` | Watch changes |
| `kubectl describe pod x` | Spec + status + **events** (first stop for debugging) |
| `kubectl get events -n prod --sort-by=.lastTimestamp` | Recent events |
| `kubectl events --for pod/x` | Events for one object |
| `kubectl logs x -c app` / `-f` / `--previous` / `--since=10m` | Container logs; `--previous` = crashed instance |
| `kubectl logs -l app=api --all-containers --prefix` | Logs from many pods |
| `kubectl exec -it x -c app -- sh` | Shell into container |
| `kubectl debug -it x --image=busybox --target=app` | Ephemeral debug container |
| `kubectl debug node/n1 -it --image=ubuntu` | Debug pod on a node (host at /host) |
| `kubectl port-forward svc/api 8080:80` | Local tunnel |
| `kubectl apply -f dir/ [--server-side] [--dry-run=server]` | Declarative create/update |
| `kubectl diff -f dir/` | Preview changes vs live |
| `kubectl delete -f file.yaml` / `kubectl delete pod x` | Delete |
| `kubectl create deploy api --image=api:1 --dry-run=client -o yaml` | Generate YAML skeleton |
| `kubectl expose deploy api --port 80 --target-port 8080` | Create Service |
| `kubectl scale deploy api --replicas=5` | Scale |
| `kubectl set image deploy/api api=api:1.5` | Imperative image change |
| `kubectl rollout status/history/undo/restart deploy/api` | Rollout management |
| `kubectl top nodes` / `kubectl top pods --containers` | Usage (needs metrics-server) |
| `kubectl cordon/uncordon n1` | Mark (un)schedulable |
| `kubectl drain n1 --ignore-daemonsets --delete-emptydir-data` | Evict pods for maintenance (respects PDBs) |
| `kubectl taint nodes n1 key=val:NoSchedule` | Add taint (`key-` to remove) |
| `kubectl label` / `kubectl annotate` | Edit metadata |
| `kubectl explain deploy.spec.strategy --recursive` | Built-in API docs |
| `kubectl api-resources` | All kinds, short names, namespaced? |
| `kubectl auth can-i create pods --as system:serviceaccount:ns:sa` | RBAC check |
| `kubectl config get-contexts` / `use-context` | Switch cluster |
| `kubectl cp ns/pod:/path ./local` | Copy files (needs `tar` in container) |
| `kubectl wait --for=condition=available deploy/api --timeout=120s` | Block until a condition holds |

> **Follow-up trap:** "`kubectl get all` doesn't show my Ingress, ConfigMaps or PVCs." `all` is a fixed category of common workload kinds. Name kinds explicitly: `kubectl get ing,cm,pvc,secret -n prod`.

### Q63. What are the Pod lifecycle phases?
**Level:** Intermediate

**`Pending`: accepted, but not all containers are running yet (scheduling, image pull, init containers, volume attach). `Running`: bound to a node, at least one container running or restarting. `Succeeded`: all containers exited 0 and won't restart. `Failed`: all containers terminated and at least one failed. `Unknown`: the node can't be contacted.**

`kubectl get pods` STATUS shows more detailed reasons than the phase: `ContainerCreating`, `Init:0/2`, `CrashLoopBackOff`, `ImagePullBackOff`, `Terminating`, `Completed`, `Evicted`, `OOMKilled`.

Pod **conditions**: `PodScheduled`, `PodReadyToStartContainers`, `Initialized`, `ContainersReady`, `Ready`.

> **Follow-up trap:** "STATUS says `CrashLoopBackOff`. What's the phase?" Usually `Running`, since the pod is bound and the container is restarting. CrashLoopBackOff is a container *waiting reason*, not a phase. `Terminating` isn't a phase either: it is shown when `deletionTimestamp` is set.

### Q64. What are the container states?
**Level:** Intermediate

**Each container is in one of three states. `Waiting` has a reason such as ContainerCreating, ImagePullBackOff, ErrImagePull, CrashLoopBackOff or CreateContainerConfigError. `Running` has a startedAt time. `Terminated` has an exitCode, a reason (Completed, Error, OOMKilled) and start/finish times. `lastState` keeps the previous termination, which is crucial for diagnosing crashes.**

```bash
kubectl get pod x -o jsonpath='{.status.containerStatuses[*].lastState.terminated}'
```

> **Follow-up trap:** "`CreateContainerConfigError`?" The container spec references something missing, usually a ConfigMap or Secret (or a key in it) that doesn't exist, or `runAsNonRoot` can't be verified. `describe` shows which one.

### Q65. What does `restartPolicy` do, and how does it interact with controllers?
**Level:** Intermediate

**`restartPolicy` (pod-level: `Always` (default), `OnFailure`, `Never`) tells the kubelet whether to restart containers *in place* on the same node when they exit. Deployments, ReplicaSets, StatefulSets and DaemonSets require `Always`. Jobs require `OnFailure` or `Never`. Restarts use exponential backoff (10s, 20s, 40s ... capped at 5 min, reset after the container has run successfully for 10 min).**

- The pod-level policy is distinct from the per-container `restartPolicy: Always` that marks a native sidecar.
- Newer Kubernetes versions add container-level restart *rules* (alpha/beta) for finer control, such as restarting in place on specific exit codes.

> **Follow-up trap:** "Kubelet restarts containers. Does it ever move a pod to another node?" Never. The kubelet only restarts containers in place. Rescheduling elsewhere happens only when a *controller* creates a new pod after the old one is deleted or evicted.

### Q66. What does CrashLoopBackOff mean, and how do you debug it?
**Level:** Intermediate

**CrashLoopBackOff means the container keeps starting and exiting, so the kubelet is waiting an exponentially growing backoff delay (up to 5 min) before the next restart. It is a symptom, not a cause. The cause is in the previous container's logs, its exit code, and the events.**

Debug path:
```bash
kubectl describe pod api-x          # Last State: Terminated, Reason, Exit Code; Events
kubectl logs api-x -c api --previous   # logs from the crashed instance
kubectl get pod api-x -o jsonpath='{.status.containerStatuses[0].lastState}'
kubectl get events --sort-by=.lastTimestamp | tail -30
```

| Exit code / reason | Likely cause |
|---|---|
| 1 / Error | App exception: bad config, missing env var or Secret key, can't reach DB |
| 137 / OOMKilled | Memory limit too low or a leak |
| 137 / not OOM | Liveness probe killed it (check events: "Liveness probe failed") |
| 127 | Command not found: wrong `command`, missing binary, wrong arch |
| 126 | Permission denied on entrypoint (non-root + file mode) |
| 0 / Completed | Process exits normally: a batch command or daemonizing process under a Deployment |
| 139 | Segfault: binary/arch/libc mismatch |
| `exec format error` | amd64 image on an arm64 node, or the reverse |

To inspect a container that dies too quickly:
- Override the command to sleep: `kubectl debug pod/api-x -it --copy-to=api-debug --container=api -- sh`
- Or temporarily set `command: ["sleep","3600"]` and exec in.

> **Follow-up trap:** "`kubectl logs` is empty." The app crashes before logging (missing binary, bad args, permissions). Use `--previous`, check `describe` for the exit code and message (`terminationMessagePath`), and check whether a *liveness probe* is killing a healthy but slow-starting app. Add a startup probe.

### Q67. What do ImagePullBackOff and ErrImagePull mean?
**Level:** Intermediate

**The kubelet couldn't pull the image (ErrImagePull) and is backing off before retrying (ImagePullBackOff). Common causes: wrong image name or tag, missing registry auth (no imagePullSecret, or node IAM lacking ECR/ACR pull permissions), Docker Hub rate limiting, private registry unreachable (no NAT or VPC endpoint), or no manifest for the node's architecture.**

```bash
kubectl describe pod x | grep -A10 Events
# "manifest unknown" → tag doesn't exist
# "unauthorized"/"403" → auth (imagePullSecrets, IRSA/node role, AKS attach-acr)
# "toomanyrequests" → Docker Hub rate limit
# "i/o timeout" → network/egress/VPC endpoints for ECR (ecr.api, ecr.dkr, s3)
# "no match for platform" → missing arm64/amd64 image
```

> **Follow-up trap:** "Private EKS cluster with no NAT can't pull from ECR." It needs VPC interface endpoints for `ecr.api` and `ecr.dkr`, *plus* an S3 gateway endpoint, because image layers are served from S3.

### Q68. Why would a pod stay Pending? (brief; scheduling details in 07)
**Level:** Intermediate

**Pending means the pod was accepted but isn't running yet. Usually it is unscheduled because no node passes the filters: insufficient CPU/memory *requests*, untolerated taints, nodeSelector/affinity mismatch, PVC unbound or in the wrong zone, ResourceQuota (although quota errors usually block creation instead), or the cluster autoscaler/Karpenter can't add a suitable node. If it is scheduled but stuck, look at image pull or volume attach.**

```bash
kubectl describe pod x      # Events: "0/6 nodes are available: 2 Insufficient memory, 4 node(s) had untolerated taint..."
kubectl get pvc
```

> **Follow-up trap:** "Node has 3 GB free (from `kubectl top`) but the pod requesting 1 GB is Pending." The scheduler uses the sum of *requests* (allocatable minus requested), not actual usage. `kubectl describe node` → "Allocated resources" shows the real headroom.

### Q69. What happens when a node fails or becomes NotReady?
**Level:** Intermediate

**The kubelet stops renewing its Lease. After `node-monitor-grace-period` (default 40s in many versions, configurable) the node lifecycle controller marks it `NotReady/Unknown` and adds `NoExecute` taints. Pods tolerate `not-ready`/`unreachable` for 300s by default, then are marked for deletion. Controllers then create replacements elsewhere. StatefulSet pods are *not* replaced until the old pod is confirmed gone.**

So the default recovery time for Deployment pods is roughly 5+ minutes. Tune it with per-pod `tolerationSeconds` on the `node.kubernetes.io/unreachable` toleration.

> **Follow-up trap:** "StatefulSet pod on a dead node stays Terminating forever." The kubelet can't confirm the container stopped, and the StatefulSet guarantees at-most-one pod per identity, so it won't create `db-0` elsewhere. You must confirm the node is really dead and then delete the Node object, force-delete the pod, or use the **non-graceful node shutdown** taint `node.kubernetes.io/out-of-service`.

### Q70. What is the Downward API?
**Level:** Intermediate

**The Downward API exposes pod and container metadata to the container itself, via env vars or files: pod name, namespace, IP, node name, service account, labels, annotations, and resource requests and limits. No API call is needed.**

```yaml
env:
- name: POD_NAME
  valueFrom: { fieldRef: { fieldPath: metadata.name } }
- name: NODE_NAME
  valueFrom: { fieldRef: { fieldPath: spec.nodeName } }
- name: MEM_LIMIT
  valueFrom: { resourceFieldRef: { containerName: app, resource: limits.memory } }
```

> **Follow-up trap:** "Can labels be exposed as env vars?" Not individual ones via env vars, except through a downward API *volume* (`metadata.labels` as a file). That file updates when labels change. Env vars don't.

### Q71. How do ServiceAccounts and their tokens work for pods?
**Level:** Intermediate

**Every pod runs as a ServiceAccount (`default` if none is specified). The kubelet mounts a short-lived, audience-bound, auto-rotated **projected token** at `/var/run/secrets/kubernetes.io/serviceaccount/token` (via the TokenRequest API). Since 1.24, long-lived token Secrets are no longer auto-created. Cloud identity (EKS IRSA / Pod Identity, AKS Workload Identity) federates these tokens to IAM or Entra roles.**

```yaml
spec:
  serviceAccountName: api
  automountServiceAccountToken: false   # if the app never calls the K8s API
```

RBAC for ServiceAccounts is covered in file 07.

> **Follow-up trap:** "Why disable automount?" If an attacker gets RCE in the pod, a mounted token lets them call the API server with whatever RBAC that ServiceAccount has. Most apps never need it.

### Q72. What is `imagePullPolicy` and how does the `:latest` tag affect it?
**Level:** Intermediate

**`Always` checks the registry on every container start (it only downloads changed layers, by digest). `IfNotPresent` uses the cached image if the node has it. `Never` uses only local images. The default is `Always` if the tag is `:latest` or omitted, and `IfNotPresent` otherwise.**

> **Follow-up trap:** "We re-pushed `api:1.4` with a fix, and some pods run the old code." Nodes with a cached `1.4` and `IfNotPresent` didn't re-pull. A mutable tag means inconsistent fleets. Use unique immutable tags or digests.

### Q73. What are ephemeral containers and `kubectl debug`?
**Level:** Intermediate

**Ephemeral containers (GA 1.25) are temporary containers added to a *running* pod for troubleshooting. They are useful when the app image is distroless with no shell. They can't have ports, probes or resources, and they are never restarted. `kubectl debug` also copies pods with modifications, or starts a privileged debug pod on a node.**

```bash
kubectl debug -it api-x --image=nicolaka/netshoot --target=api     # share process ns of 'api'
kubectl debug api-x -it --copy-to=api-dbg --set-image=api=api:debug
kubectl debug node/ip-10-0-1-5 -it --image=ubuntu                  # node fs at /host
kubectl debug -it api-x --image=busybox --profile=netadmin           # capability profiles
```

> **Follow-up trap:** "Can you remove an ephemeral container?" No. It stays in the pod spec (in terminated state) until the pod is deleted.

### Q74. What are static pods?
**Level:** Intermediate

**Static pods are managed directly by the kubelet from manifest files in a local directory (`staticPodPath`, usually `/etc/kubernetes/manifests`), not by the API server or controllers. The kubelet creates a read-only **mirror pod** in the API so you can see them. kubeadm runs the control plane itself (apiserver, etcd, scheduler, controller-manager) as static pods.**

```bash
ls /etc/kubernetes/manifests/     # kube-apiserver.yaml, etcd.yaml, ...
# edit file → kubelet restarts the component; delete file → pod removed
```

Mirror pod names have the node name as a suffix (`kube-apiserver-cp1`).

> **Follow-up trap:** "`kubectl delete pod kube-apiserver-cp1` and it comes right back." Deleting the mirror pod does nothing, because the kubelet owns it. Edit or remove the manifest file on the node. You also won't see these files on EKS/AKS, since the control plane is managed.

### Q75. What are PodDisruptionBudgets? (brief; more in 07)
**Level:** Intermediate

**A PDB limits *voluntary* disruptions (drain, cluster upgrades, autoscaler scale-down, Karpenter consolidation) by requiring `minAvailable` or allowing at most `maxUnavailable` pods of a selector to be down at once. The Eviction API refuses evictions that would violate it. PDBs do not protect against involuntary failures such as node crashes or OOM.**

```yaml
apiVersion: policy/v1
kind: PodDisruptionBudget
metadata: { name: api }
spec:
  maxUnavailable: 1
  selector: { matchLabels: { app: api } }
```

> **Follow-up trap:** "Node drain hangs forever." A PDB with `minAvailable` equal to the replica count (or `maxUnavailable: 0`), or a single-replica app with `minAvailable: 1`, can never be evicted. Fix the PDB or the replica count. `unhealthyPodEvictionPolicy: AlwaysAllow` helps when pods are crash-looping.

---

## Advanced / Tricky

### Q76. Why do you get 502s or connection resets during rolling updates even with graceful shutdown, and how do you fix it?
**Level:** Advanced

**Pod termination is asynchronous and parallel. When a pod is deleted, the kubelet starts preStop and SIGTERM *at the same time* as the endpoint removal propagates through the EndpointSlice controller, kube-proxy on every node, and Ingress/cloud LB target deregistration. For a few seconds, traffic still arrives at a pod that is already shutting down.**

Fix (all of these together):
```yaml
spec:
  terminationGracePeriodSeconds: 45
  containers:
  - name: api
    lifecycle:
      preStop:
        sleep: { seconds: 10 }        # native sleep action (GA since 1.34); older: exec ["sleep","10"]
    readinessProbe: { httpGet: { path: /ready, port: 8080 }, periodSeconds: 5 }
```

1. A `preStop` sleep of 5 to 15s keeps serving while the endpoint removal propagates.
2. The app handles SIGTERM: it stops accepting new connections, finishes in-flight requests, closes keep-alives, then exits.
3. `terminationGracePeriodSeconds` must be greater than the preStop time plus the drain time. **The grace period includes the preStop time.**
4. For AWS ALB/NLB in IP mode: align the deregistration delay and use the AWS LB Controller's pod readiness gates. Set connection-draining equivalents on Azure.
5. `maxUnavailable: 0` plus readiness probes, so new pods are ready before old ones go.

> **Follow-up trap:** "Why not just make the app stop accepting traffic on SIGTERM immediately?" Because clients and kube-proxy may still route to it for a few seconds after SIGTERM. Closing the listener at once turns those requests into connection refused errors. Keep serving briefly, then drain.

### Q77. How do StatefulSet updates work (partition, OnDelete, maxUnavailable)?
**Level:** Advanced

**With the default `RollingUpdate`, the controller updates pods one at a time in *reverse ordinal order* (N-1 down to 0), waiting for each to be Running and Ready. `partition: K` updates only ordinals ≥ K, which gives canary or staged rollouts. `OnDelete` updates a pod only when you delete it manually, so you control the order (common for databases). `maxUnavailable` for StatefulSets allows parallel updates in newer versions.**

```yaml
updateStrategy:
  type: RollingUpdate
  rollingUpdate: { partition: 2 }   # with 3 replicas: only db-2 gets the new version
podManagementPolicy: OrderedReady   # or Parallel (for create/scale, not updates)
```

> **Follow-up trap:** "StatefulSet rollout stuck: pod `db-2` is broken on the new revision. Fixing the template doesn't help." Known behavior: with `OrderedReady`, the controller can wait forever for the broken pod to become Ready. After reverting the template, you may need to **delete the stuck pod manually** so it is recreated from the corrected revision.

### Q78. What happens to StatefulSet PVCs when you scale down or delete it?
**Level:** Advanced

**By default the PVCs are **retained**: scaling 5→3 leaves `data-db-3` and `data-db-4` in place, and deleting the StatefulSet keeps all of them, so data survives and is re-attached on scale up. `persistentVolumeClaimRetentionPolicy` (GA 1.32) lets you set `whenDeleted` and `whenScaled` to `Delete`.**

```yaml
persistentVolumeClaimRetentionPolicy:
  whenDeleted: Retain
  whenScaled: Delete
```

> **Follow-up trap:** "You can't change `volumeClaimTemplates` (e.g. grow the size) on a StatefulSet." The field is mostly immutable. To grow storage: patch each PVC directly (if the StorageClass has `allowVolumeExpansion`), then recreate the StatefulSet with `--cascade=orphan` and the updated template, so pods aren't deleted. Newer Kubernetes work aims to allow template edits.

### Q79. Can you delete a Deployment or StatefulSet without deleting its pods? Explain cascading deletion.
**Level:** Advanced

**Yes: `kubectl delete deploy api --cascade=orphan` removes the owner but leaves its dependents (ReplicaSets and pods) running as orphans. Normally deletion cascades through `ownerReferences` via the garbage collector, in `background` mode (default: delete the owner now, dependents later) or `foreground` mode (dependents first, owner deleted last, using the `foregroundDeletion` finalizer).**

```bash
kubectl delete sts db --cascade=orphan        # keep pods running, e.g. to recreate STS with new template
kubectl delete deploy api --cascade=foreground
kubectl get rs -o jsonpath='{.items[*].metadata.ownerReferences}'
```

> **Follow-up trap:** "I recreated the Deployment with the same selector after orphaning. What happens to the orphan pods?" The new ReplicaSet may adopt matching orphans or create new ones, depending on the pod-template-hash. Orphaned ReplicaSets with a matching selector get adopted by the new Deployment.

### Q80. What are finalizers, and why is a namespace stuck in Terminating?
**Level:** Advanced

**Finalizers are keys in `metadata.finalizers` that block actual deletion until a controller performs cleanup and removes them (examples: `kubernetes.io/pv-protection`, `foregroundDeletion`, LB controller finalizers that delete the cloud LB). The object sits with `deletionTimestamp` set until the list is empty. A namespace stays Terminating when some object inside it has a finalizer whose controller is gone or failing, or when an aggregated API (like a broken metrics-server APIService) can't be queried.**

```bash
kubectl get ns stuck -o json | jq '.status.conditions'      # tells you what's blocking
kubectl api-resources --verbs=list --namespaced -o name | xargs -n1 kubectl get -n stuck --ignore-not-found
kubectl get apiservice | grep False                           # broken aggregated APIs
# last resort for one object (understand the leak you're causing):
kubectl patch <kind> <name> -n stuck -p '{"metadata":{"finalizers":null}}' --type=merge
```

> **Follow-up trap:** "Why not always just remove finalizers?" You skip the cleanup they guard. That orphans cloud load balancers, EBS volumes, DNS records or Argo CD-managed resources, and those keep costing money or keep stale state.

### Q81. How does Kubernetes handle concurrent updates (resourceVersion, optimistic concurrency, watches)?
**Level:** Advanced

**Every object has a `resourceVersion` (from the etcd revision). Updates are optimistic: if you PUT with a stale resourceVersion, the API server returns `409 Conflict` and the client must re-read and retry. Controllers use *list + watch* via informers (local caches that receive change events) instead of polling, which keeps load low and reactions fast.**

- Server-side apply adds field-level **ownership** (`managedFields`), so two managers (e.g. Helm and the HPA) can co-own an object safely, and conflicts are explicit.
- Controllers are **level-triggered**: they reconcile toward the full desired state, not just the last event. A missed event therefore isn't fatal.

> **Follow-up trap:** "Why does 'edge vs level triggered' matter?" A level-triggered controller recomputes the diff from the current state on every resync or event, so it self-heals after restarts or missed watch events. That is the core reliability property of Kubernetes.

### Q82. What are admission controllers? Mutating vs validating, webhooks vs ValidatingAdmissionPolicy.
**Level:** Advanced

**Admission controllers intercept API requests *after* authentication and authorization but *before* persistence. Mutating ones change the object (inject sidecars, set defaults). Validating ones accept or reject it (policies). Built-ins include LimitRanger, ResourceQuota, PodSecurity, NamespaceLifecycle and ServiceAccount. External logic plugs in via webhooks (Kyverno, Gatekeeper, Istio injection) or in-process CEL policies: **ValidatingAdmissionPolicy** (GA 1.30) and MutatingAdmissionPolicy (newer).**

```yaml
apiVersion: admissionregistration.k8s.io/v1
kind: ValidatingAdmissionPolicy
metadata: { name: require-limits }
spec:
  failurePolicy: Fail
  matchConstraints:
    resourceRules: [{ apiGroups: ["apps"], apiVersions: ["v1"], operations: ["CREATE","UPDATE"], resources: ["deployments"] }]
  validations:
  - expression: "object.spec.template.spec.containers.all(c, has(c.resources.limits) && has(c.resources.limits.memory))"
    message: "all containers need a memory limit"
```

Order: mutating admission → schema validation → validating admission.

> **Follow-up trap:** "Webhook with `failurePolicy: Fail` goes down. What happens?" Every matching API request is rejected, which can block deploys or even block fixing the webhook itself. Exclude `kube-system` and the webhook's own namespace, run it HA, set short timeouts, or prefer in-process CEL policies.

### Q83. Explain Job completions, parallelism, indexed jobs, podFailurePolicy and successPolicy.
**Level:** Advanced

**`completions` is how many successful pods are needed. `parallelism` is how many run at once. `completionMode: Indexed` gives each pod an index (`JOB_COMPLETION_INDEX`) for static work partitioning. `backoffLimit`/`backoffLimitPerIndex` cap retries. `podFailurePolicy` decides per exit code or condition whether to fail fast, ignore (e.g. preemption), or count the failure. `successPolicy` declares success early, once specific indexes succeed.**

```yaml
apiVersion: batch/v1
kind: Job
spec:
  completions: 10
  parallelism: 3
  completionMode: Indexed
  backoffLimitPerIndex: 2
  podFailurePolicy:
    rules:
    - action: FailJob
      onExitCodes: { containerName: worker, operator: In, values: [42] }   # non-retryable bug
    - action: Ignore
      onPodConditions: [{ type: DisruptionTarget }]                         # node drain/preemption
  template:
    spec:
      restartPolicy: Never
      containers: [{ name: worker, image: worker:1 }]
```

> **Follow-up trap:** "Job retries a non-retryable error 6 times and wastes an hour." The default `backoffLimit` is 6. Use `podFailurePolicy` `FailJob` on known fatal exit codes, plus `activeDeadlineSeconds` as an overall timeout.

### Q84. What are Service DNS records and the pod DNS config? Why can `ndots:5` hurt?
**Level:** Advanced

**CoreDNS serves records such as `svc.ns.svc.cluster.local` → ClusterIP, headless → pod IPs, `pod-0.svc.ns.svc.cluster.local` for StatefulSets, and SRV records for named ports. Pod `/etc/resolv.conf` has search domains (`ns.svc.cluster.local svc.cluster.local cluster.local`) and `ndots:5`. Any name with fewer than 5 dots is tried against every search domain first, so `api.github.com` causes several NXDOMAIN lookups before the real one.**

Mitigations:
- Use FQDNs with a trailing dot (`api.github.com.`).
- Lower `ndots` via `dnsConfig.options`.
- Use NodeLocal DNSCache.
- Scale CoreDNS.

```yaml
dnsConfig:
  options: [{ name: ndots, value: "2" }]
```

Deeper DNS and CNI troubleshooting is in file 07.

> **Follow-up trap:** "Intermittent 5-second DNS delays." Classic conntrack race with UDP (parallel A/AAAA queries), DNS timeouts, or CoreDNS throttled by its CPU limit. Use NodeLocal DNSCache, the `single-request-reopen` option (glibc), and check CoreDNS metrics.

### Q85. What do `externalTrafficPolicy` and `internalTrafficPolicy` do?
**Level:** Advanced

**`externalTrafficPolicy: Cluster` (default) lets any node accept NodePort/LB traffic and forward it to any pod. The load is even, but there is an extra hop and the client source IP is SNATed (lost). `Local` routes only to pods on the receiving node: it preserves the client IP with no extra hop, but nodes without pods fail the LB health check (`healthCheckNodePort`) and load can be uneven. `internalTrafficPolicy: Local` keeps in-cluster traffic on the same node (e.g. to a node-local DaemonSet agent).**

`spec.trafficDistribution: PreferClose` (GA 1.33) prefers topologically close (same-zone) endpoints, which cuts cross-AZ data transfer cost. Newer versions add more explicit same-zone/same-node options.

> **Follow-up trap:** "We need the real client IP in app logs behind an NLB." Use `externalTrafficPolicy: Local`, or NLB IP target mode with client IP preservation, or proxy protocol. Behind an L7 ALB/Ingress, read `X-Forwarded-For`.

### Q86. What is sessionAffinity on a Service?
**Level:** Advanced

**`sessionAffinity: ClientIP` makes kube-proxy send connections from the same client IP to the same pod for `timeoutSeconds` (default 10800s, i.e. 3h). It is L4 only, so there are no cookies. Behind a NAT or ingress, all clients look like the same IP, which makes it ineffective or skewed.**

> **Follow-up trap:** "Need sticky sessions for a web app." Use cookie-based affinity at the L7 layer (Ingress/Gateway/mesh), or better, make the app stateless with sessions in Redis.

### Q87. Why do long-lived connections (gRPC, HTTP/2) not load-balance across pods?
**Level:** Advanced

**kube-proxy balances *connections* at L4, not requests. gRPC and HTTP/2 multiplex all requests over one long-lived connection, so a client pins to a single pod. New pods added by a scale-up get no traffic from existing clients.**

Fixes:
- L7 load balancing with a service mesh (Istio/Linkerd) or a Gateway with GRPCRoute.
- Client-side LB with a headless Service and periodic re-resolution.
- `MaxConnectionAge` on the server so clients reconnect.

> **Follow-up trap:** "HPA scaled from 3 to 10 pods but latency didn't improve." The new pods get no traffic because of connection pinning. Check per-pod RPS.

### Q88. Is a Kubernetes namespace a security boundary? What actually provides multi-tenancy?
**Level:** Advanced

**Not by itself. A namespace is a naming and policy scope. Soft multi-tenancy combines namespaces with RBAC, NetworkPolicies (default deny), ResourceQuota/LimitRange, Pod Security Admission (`restricted`), separate ServiceAccounts and cloud identities, and node isolation via taints and affinity for sensitive tenants. Hard multi-tenancy usually means separate clusters, virtual clusters (vCluster), or sandboxed runtimes (gVisor/Kata).**

Details on RBAC, NetworkPolicy and PSA are in file 07.

> **Follow-up trap:** "What can still leak across namespaces?" The shared kernel (container escapes), node-level resources, cluster-scoped objects, DNS enumeration, noisy neighbors (I/O, network), and anyone with cluster-wide RBAC.

### Q89. What are API groups, versions and CRDs?
**Level:** Advanced

**Resources are organized into API groups (`apps`, `batch`, `networking.k8s.io`, core `""`) with versions (`v1alpha1` → `v1beta1` → `v1`). Deprecated versions are removed after a deprecation period. Custom Resource Definitions (CRDs) add new resource types (e.g. `Certificate`, `Application`, `Rollout`). A controller or operator watching those types turns them into actions: the operator pattern.**

```bash
kubectl api-resources --api-group=apps
kubectl get crd
kubectl explain application.spec --api-version=argoproj.io/v1alpha1
```

Upgrade hygiene: check for removed APIs before upgrading (`kubent`, `pluto`, EKS upgrade insights, AKS deprecated-API detection).

> **Follow-up trap:** "After a cluster upgrade, Helm fails with 'no matches for kind ... in version ...'." The manifest uses an API version that was removed (e.g. `policy/v1beta1` PodDisruptionBudget, `autoscaling/v2beta2`). Update the manifests. For Helm release metadata stuck on old APIs, use the `helm-mapkubeapis` plugin.

### Q90. How is a highly available control plane built?
**Level:** Advanced

**Run 3 (or 5) control-plane nodes across failure zones. kube-apiserver is active-active behind a load balancer. kube-scheduler and kube-controller-manager are active-passive through leader election (Leases). etcd is a 3- or 5-member Raft cluster, either stacked on the control-plane nodes or external. Managed services (EKS, AKS with the uptime SLA / Standard tier) do this for you.**

> **Follow-up trap:** "Why not 2 control-plane nodes?" etcd with 2 members has quorum 2, so it tolerates zero failures. That is *worse* availability than 1 member, because either failure breaks writes.

### Q91. How do you back up and restore etcd?
**Level:** Advanced

**Take periodic snapshots with `etcdctl snapshot save` (with TLS certs), store them off-cluster, and test restores. To restore, run `etcdutl snapshot restore` into a new data directory on each member, then point etcd at it and restart the control plane. On managed K8s you can't reach etcd, so back up *resources and volumes* with Velero (plus Git as the source of truth via GitOps).**

```bash
ETCDCTL_API=3 etcdctl --endpoints=https://127.0.0.1:2379 \
  --cacert=/etc/kubernetes/pki/etcd/ca.crt \
  --cert=/etc/kubernetes/pki/etcd/server.crt \
  --key=/etc/kubernetes/pki/etcd/server.key \
  snapshot save /backup/etcd-$(date +%F).db
etcdutl snapshot status /backup/etcd-2026-11-27.db -w table
etcdutl snapshot restore /backup/etcd-2026-11-27.db --data-dir /var/lib/etcd-restored
```

> **Follow-up trap:** "Does an etcd snapshot back up your PV data?" No. It holds only API objects, not the disk contents. Back up the volumes with CSI snapshots or Velero with a file system backup.

### Q92. How do node heartbeats and taint-based eviction work?
**Level:** Advanced

**Each kubelet renews a `Lease` in `kube-node-lease` (every ~10s) and periodically updates NodeStatus. If renewals stop for the grace period, the node lifecycle controller sets the Ready condition to Unknown and adds `node.kubernetes.io/unreachable:NoExecute` (or `not-ready`). The DefaultTolerationSeconds admission plugin gives every pod a 300s toleration for these taints, so pods are evicted 5 minutes later.**

Also relevant: **node-pressure eviction** by the kubelet itself (memory.available, nodefs.available, pid.available thresholds), which evicts pods by QoS and usage *before* the kernel OOM killer acts.

```yaml
tolerations:
- { key: node.kubernetes.io/unreachable, operator: Exists, effect: NoExecute, tolerationSeconds: 30 }
```

> **Follow-up trap:** "Evicted pods pile up with status `Evicted`." Kubelet-evicted pods remain as Failed objects for inspection until garbage collected. Clean them up, and fix the root cause: disk pressure from logs or images, or missing memory requests.

### Q93. What is in-place pod resize?
**Level:** Advanced

**In-place pod vertical scaling (GA in Kubernetes 1.35) lets you change a running container's CPU and memory requests and limits *without* recreating the pod, through the pod's `resize` subresource. Per-resource `resizePolicy` says whether a change needs a container restart (often memory for some runtimes) or not (`NotRequired`, typical for CPU).**

```yaml
containers:
- name: api
  resizePolicy:
  - { resourceName: cpu, restartPolicy: NotRequired }
  - { resourceName: memory, restartPolicy: RestartContainer }
```
```bash
kubectl patch pod api-x --subresource resize --patch \
  '{"spec":{"containers":[{"name":"api","resources":{"requests":{"cpu":"800m"},"limits":{"cpu":"800m"}}}]}}'
```

The pod's QoS class can't change through a resize. VPA can use it (the `InPlaceOrRecreate` update mode) to rightsize without evictions. Autoscaling details are in file 07.

> **Follow-up trap:** "Does resizing a pod update the Deployment?" No. The pod spec diverges from the template, and the next rollout or recreate uses the template values again.

### Q94. What is the difference between Deployment, StatefulSet, DaemonSet, Job and CronJob, in one table?
**Level:** Advanced

**Pick the controller by workload shape: interchangeable long-running pods → Deployment. Long-running pods with sticky identity and storage → StatefulSet. One per node → DaemonSet. Run to completion → Job. Run to completion on a schedule → CronJob.**

| Controller | Pod identity | Storage | Scaling | Update | Use for |
|---|---|---|---|---|---|
| Deployment | Random | Shared/none | `replicas` (HPA) | Rolling/Recreate via ReplicaSets | Stateless APIs, web |
| StatefulSet | Ordinal, stable DNS | PVC per pod | Ordered | Reverse-ordinal, partition, OnDelete | DBs, Kafka, quorum |
| DaemonSet | One per node | Usually hostPath/none | Follows nodes | Rolling (maxUnavailable/maxSurge) or OnDelete | Agents, CNI, CSI, logging |
| Job | Random (or indexed) | Any | parallelism/completions | Immutable template | Migrations, batch |
| CronJob | Creates Jobs | Any | n/a | Next run uses new template | Scheduled tasks, backups |

> **Follow-up trap:** "Can you run a single-replica database with a Deployment plus a PVC?" Yes, with `strategy: Recreate`. With RollingUpdate, the new pod can't attach the RWO volume while the old pod still holds it on another node, so it deadlocks with a Multi-Attach error.

### Q95. How do you observe what Kubernetes is doing when something "just doesn't work"? Give a general debugging method.
**Level:** Advanced

**Work top-down through the chain of controllers in Q11: does the object exist and is it valid → did the controller create its children (ReplicaSet → pods)? → is the pod scheduled (events)? → are the containers running (state, lastState, exit code, logs `--previous`)? → is it Ready (probes)? → do EndpointSlices list it? → does Service/DNS resolve? → does Ingress/Gateway route? → are NetworkPolicies or the mesh blocking?**

```bash
kubectl get deploy,rs,pods -l app=api -o wide
kubectl describe rs <newest-rs>                 # quota/admission errors show here
kubectl describe pod <pod>                       # scheduling + container events
kubectl logs <pod> -c <c> --previous
kubectl get endpointslices -l kubernetes.io/service-name=api
kubectl run tmp --rm -it --image=nicolaka/netshoot -- bash   # curl api.ns.svc:80, dig, nc
kubectl get events -A --field-selector type=Warning --sort-by=.lastTimestamp
```

> **Follow-up trap:** "Deployment shows 0/3 ready and `kubectl get pods` shows nothing." No pods were created at all, so the ReplicaSet is failing *admission*: quota, LimitRange, PodSecurity, or a webhook denial. `kubectl describe rs` shows the reason.

### Q96. A pod's labels changed and it stopped receiving traffic, but it's still Running and Ready. Explain.
**Level:** Advanced

**Services select pods by labels on every reconciliation. If someone (or a tool) changes a pod's labels so they no longer match the Service selector, the EndpointSlice controller drops it, even though it is healthy. If the label was in the ReplicaSet selector, the ReplicaSet also disowns it and creates a replacement, leaving an orphan pod running outside any controller.**

Prevention:
- Manage labels only through templates (GitOps).
- Restrict `patch pods` RBAC.
- Use admission policies to block label edits on controller-owned pods.

> **Follow-up trap:** "How do you find orphan pods?" Look for pods with no `ownerReferences`: `kubectl get pods -A -o json | jq -r '.items[] | select(.metadata.ownerReferences==null) | "\(.metadata.namespace)/\(.metadata.name)"'`. Static/mirror pods also appear, owned by the Node.
