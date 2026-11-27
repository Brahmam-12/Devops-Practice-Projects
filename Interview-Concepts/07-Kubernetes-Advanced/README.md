# Kubernetes Advanced — Interview Concepts

**How to use:** Read the bold one-liner first and say it out loud as your opening answer. Then use the explanation for depth, and rehearse the follow-up trap, because that is where senior interviews are decided. Versions referenced are current as of late 2026 (Kubernetes 1.33–1.35 era).

## Table of Contents

1. [Scheduling](#1-scheduling) — Q1–Q12
2. [Autoscaling (HPA, VPA, CA, Karpenter, KEDA)](#2-autoscaling-hpa-vpa-ca-karpenter-keda) — Q13–Q24
3. [Availability & Disruptions (PDB, drain)](#3-availability--disruptions-pdb-drain) — Q25–Q28
4. [RBAC & Workload Identity](#4-rbac--workload-identity) — Q29–Q38
5. [Admission Control & Policy](#5-admission-control--policy) — Q39–Q46
6. [Pod & Workload Security](#6-pod--workload-security) — Q47–Q51
7. [Networking (NetworkPolicy, CNI, kube-proxy, DNS, Gateway API)](#7-networking-networkpolicy-cni-kube-proxy-dns-gateway-api) — Q52–Q65
8. [Extensibility (CRDs, Operators, Controllers)](#8-extensibility-crds-operators-controllers) — Q66–Q70
9. [Control Plane, etcd & Upgrades](#9-control-plane-etcd--upgrades) — Q71–Q80
10. [Managed Kubernetes, Multi-tenancy, Cost & kubeconfig](#10-managed-kubernetes-multi-tenancy-cost--kubeconfig) — Q81–Q88

---

## 1. Scheduling

### Q1. What is the difference between `nodeSelector` and node affinity?
**Level:** Basic

**`nodeSelector` is a simple exact-match AND on node labels; node affinity is its expressive superset with operators (In, NotIn, Exists, DoesNotExist, Gt, Lt) and both hard (required) and soft (preferred, weighted) rules.**

```yaml
spec:
  nodeSelector:
    kubernetes.io/arch: arm64
  affinity:
    nodeAffinity:
      requiredDuringSchedulingIgnoredDuringExecution:
        nodeSelectorTerms:            # terms are ORed
        - matchExpressions:           # expressions inside a term are ANDed
          - key: topology.kubernetes.io/zone
            operator: In
            values: ["eu-west-1a", "eu-west-1b"]
      preferredDuringSchedulingIgnoredDuringExecution:
      - weight: 80
        preference:
          matchExpressions:
          - key: karpenter.sh/capacity-type
            operator: In
            values: ["spot"]
```

If both `nodeSelector` and `nodeAffinity` are set, **both** must be satisfied.

> **Follow-up trap:** "`nodeSelectorTerms` — AND or OR?" Multiple terms are **OR**; multiple `matchExpressions` inside one term are **AND**. People get this backwards constantly.

### Q2. What does "IgnoredDuringExecution" mean in affinity rules?
**Level:** Basic

**The rule is evaluated only at scheduling time; if node labels change later, already-running pods are not evicted.**

`requiredDuringSchedulingRequiredDuringExecution` was proposed but has never been implemented. If you need running pods moved after labels change, use the **Descheduler** (`RemovePodsViolatingNodeAffinity` plugin) or a `NoExecute` taint.

> **Follow-up trap:** "I relabeled a node and the pods are still there — bug?" No, that is by design. Taints with `NoExecute` are the only built-in mechanism that evicts running pods based on node attributes.

### Q3. Explain pod affinity and anti-affinity and the role of `topologyKey`.
**Level:** Intermediate

**Pod (anti-)affinity schedules a pod relative to other pods' labels, within a topology domain defined by `topologyKey` (a node label such as `kubernetes.io/hostname` or `topology.kubernetes.io/zone`).**

```yaml
affinity:
  podAntiAffinity:
    requiredDuringSchedulingIgnoredDuringExecution:
    - labelSelector:
        matchLabels: { app: api }
      topologyKey: kubernetes.io/hostname   # no two api pods on the same node
  podAffinity:
    preferredDuringSchedulingIgnoredDuringExecution:
    - weight: 100
      podAffinityTerm:
        labelSelector:
          matchLabels: { app: redis }
        topologyKey: topology.kubernetes.io/zone   # same zone as redis
```

Use cases: anti-affinity for HA spread, affinity for co-locating chatty services (latency, cross-AZ data cost).

> **Follow-up trap:** "What happens with required anti-affinity per hostname, 10 replicas, and 6 nodes?" 4 pods stay **Pending** forever. Also, inter-pod affinity is computationally expensive and the docs advise against it in clusters with more than a few hundred nodes. Prefer `topologySpreadConstraints` for spreading.

### Q4. Explain taints and tolerations and the three taint effects.
**Level:** Basic

**Taints on nodes repel pods; tolerations on pods allow (not force) them onto tainted nodes. Effects: `NoSchedule` (hard), `PreferNoSchedule` (soft), `NoExecute` (also evicts running pods that do not tolerate it).**

```bash
kubectl taint nodes gpu-1 nvidia.com/gpu=true:NoSchedule
kubectl taint nodes gpu-1 nvidia.com/gpu=true:NoSchedule-   # remove
```
```yaml
tolerations:
- key: nvidia.com/gpu
  operator: Equal        # or Exists (no value)
  value: "true"
  effect: NoSchedule
- key: node.kubernetes.io/unreachable
  operator: Exists
  effect: NoExecute
  tolerationSeconds: 60  # stay 60s after node becomes unreachable, then evict
```

> **Follow-up trap:** "If a pod tolerates the GPU taint, will it land on the GPU node?" Not necessarily. A toleration only *permits* it. To *attract* the pod you also need node affinity or `nodeSelector`. Dedicated nodes = **taint + toleration + affinity**.

### Q5. How do you build a dedicated node pool (e.g. GPU or a single team) so nothing else lands on it and the workload only lands there?
**Level:** Intermediate

**Taint the pool to keep others out, label it, and give the workload both a toleration (to get in) and a required node affinity/nodeSelector (to stay in).**

```yaml
# node pool: taint team=payments:NoSchedule, label team=payments
spec:
  nodeSelector: { team: payments }
  tolerations:
  - { key: team, operator: Equal, value: payments, effect: NoSchedule }
```

DaemonSets (log agents, CNI) need a toleration too, otherwise the dedicated nodes lose logging and networking. Many system DaemonSets use `operator: Exists` with no key to tolerate everything.

> **Follow-up trap:** "Can a tenant just add the toleration and get onto your expensive pool?" Yes. Taints are not a security boundary. Enforce with an admission policy (Kyverno/Gatekeeper/ValidatingAdmissionPolicy) that only allows the toleration in specific namespaces.

### Q6. Which taints does Kubernetes add automatically, and why do pods take ~5 minutes to move off a dead node?
**Level:** Intermediate

**The node lifecycle controller adds `node.kubernetes.io/not-ready` and `node.kubernetes.io/unreachable` with effect `NoExecute`, and the DefaultTolerationSeconds admission plugin gives every pod a 300-second toleration for them — hence ~5 minutes before eviction.**

Other built-in taints: `memory-pressure`, `disk-pressure`, `pid-pressure`, `network-unavailable`, `unschedulable` (cordon), and `node.cloudprovider.kubernetes.io/uninitialized`.

Tune per workload with explicit `tolerationSeconds` (e.g. 30s for stateless API pods).

> **Follow-up trap:** "StatefulSet pods on a dead node are never rescheduled even after 5 minutes — why?" StatefulSets guarantee at-most-one pod per identity. The pod object is stuck `Terminating` because the kubelet cannot confirm the kill. You must confirm the node is really gone (delete the Node object, or apply the `node.kubernetes.io/out-of-service` taint, which is GA since 1.28) so pods are force-deleted and volumes detached.

### Q7. What are `topologySpreadConstraints` and why are they preferred over anti-affinity for spreading?
**Level:** Advanced

**They spread matching pods evenly across topology domains within an allowed imbalance (`maxSkew`). Unlike anti-affinity, they allow N pods per domain and scale to large clusters.**

```yaml
topologySpreadConstraints:
- maxSkew: 1
  topologyKey: topology.kubernetes.io/zone
  whenUnsatisfiable: DoNotSchedule      # or ScheduleAnyway (soft)
  labelSelector:
    matchLabels: { app: api }
  matchLabelKeys: ["pod-template-hash"] # count only pods of the current ReplicaSet revision
  minDomains: 3                         # treat fewer than 3 zones as skew violation
- maxSkew: 2
  topologyKey: kubernetes.io/hostname
  whenUnsatisfiable: ScheduleAnyway
  labelSelector:
    matchLabels: { app: api }
```

Key fields:
- `matchLabelKeys: [pod-template-hash]` fixes the rolling-update problem where old and new ReplicaSet pods are counted together.
- `nodeAffinityPolicy` / `nodeTaintsPolicy` control whether nodes the pod cannot land on count as domains.
- Cluster-level defaults can be set in the scheduler config.

> **Follow-up trap:** "Does the scheduler rebalance when a zone comes back?" No. Spread is enforced only at scheduling time. After scale-down or zone recovery, distribution can be skewed. The Descheduler's `RemovePodsViolatingTopologySpreadConstraint` fixes it. Also, with `DoNotSchedule` plus a zone with no capacity, pods go Pending, and Cluster Autoscaler must be able to scale *that specific zone*.

### Q8. Explain PriorityClass and preemption.
**Level:** Intermediate

**A PriorityClass gives pods an integer priority. If a high-priority pod cannot be scheduled, the scheduler evicts (preempts) lower-priority pods on a node to make room.**

```yaml
apiVersion: scheduling.k8s.io/v1
kind: PriorityClass
metadata: { name: business-critical }
value: 100000
globalDefault: false
preemptionPolicy: PreemptLowerPriority   # or Never: jumps the queue but never evicts
description: "Revenue path"
```

- Built-ins: `system-cluster-critical` (2000000000) and `system-node-critical` (2000001000). Reserve them for system components.
- Priority also orders the scheduling queue.
- Preemption tries to respect PDBs but **will violate them if there is no other choice** (best-effort).
- Victims get their graceful termination period. The preemptor gets `nominatedNodeName` and waits.

> **Follow-up trap:** "What's the danger of a high globalDefault or giving everything high priority?" Priority inflation: everything is "critical", so preemption becomes random churn. A low-priority batch job can also be preempted repeatedly and starve. Use ResourceQuota with `scopeSelector` on `PriorityClass` to limit who can use high classes.

### Q9. A pod is stuck in Pending. Walk me through every possible cause, not just "not enough CPU".
**Level:** Advanced

**Run `kubectl describe pod` and read the scheduler's `FailedScheduling` event. It lists why each node was rejected: resources, taints, affinity/spread, volume zone, ports, or pod-count limits. If there's no pod at all, look at the ReplicaSet events for quota/admission rejection.**

```bash
kubectl describe pod api-7d9 | sed -n '/Events/,$p'
# 0/6 nodes are available: 2 Insufficient memory, 3 node(s) had untolerated taint {dedicated: gpu},
# 1 node(s) had volume node affinity conflict. preemption: 0/6 nodes are available...
kubectl get events -A --field-selector reason=FailedScheduling
kubectl describe rs api-7d9 # "exceeded quota" -> pod never created
```

| Symptom in event | Cause | Fix |
|---|---|---|
| `Insufficient cpu/memory` | Requests too large compared to **allocatable** (not current usage) | Right-size requests, add nodes, check CA/Karpenter logs |
| `untolerated taint` | Node tainted (also `not-ready`, `unschedulable`/cordon) | Add toleration or use other nodes |
| `didn't match Pod's node affinity/selector` | Label typo, wrong arch, pool removed | Fix labels/affinity |
| `didn't match pod anti-affinity` / `topology spread` | Hard spread with too few domains | Use `ScheduleAnyway`, add zones/nodes |
| `volume node affinity conflict` | EBS/Azure Disk PV is zonal; pod forced into another zone | StorageClass `volumeBindingMode: WaitForFirstConsumer`; zone-aware node groups |
| `unbound immediate PersistentVolumeClaims` | PVC pending (no StorageClass, CSI driver broken) | Check PVC events and the CSI controller |
| `Too many pods` | `maxPods` reached (AWS VPC CNI ENI/IP limit) | Prefix delegation, bigger instances |
| `didn't have free ports` | `hostPort` conflict | Remove hostPort |
| Pod has `schedulingGates` | Waiting for an external controller | Check the controller that owns the gate |

> **Follow-up trap:** "Node shows 40% CPU usage but pod says Insufficient cpu — how?" The scheduler uses the **sum of requests** compared to allocatable, never real usage. Run `kubectl describe node` and look at "Allocated resources". Overprovisioned requests waste the cluster.

### Q10. How does the kube-scheduler actually pick a node?
**Level:** Advanced

**It runs a pipeline of plugins (the scheduling framework): PreFilter, then Filter (remove infeasible nodes), then PostFilter (preemption if none fit), then PreScore/Score (rank feasible nodes), then Reserve/Permit, then Bind (write `spec.nodeName`).**

- Filter plugins: NodeResourcesFit, NodeAffinity, TaintToleration, PodTopologySpread, VolumeBinding, InterPodAffinity.
- Score plugins: NodeResourcesBalancedAllocation, ImageLocality, and NodeResourcesFit with a strategy of `LeastAllocated` (default, spread) or `MostAllocated` (bin-packing, good for cost).
- For big clusters, `percentageOfNodesToScore` stops once enough feasible nodes are found.
- You can run multiple **profiles** or a second scheduler and select it with `spec.schedulerName`.

> **Follow-up trap:** "Kubelet rejected a pod the scheduler placed — possible?" Yes. The kubelet runs its own admission (e.g. `OutOfcpu`, `NodeAffinity` mismatch after a label change, topology manager rejecting). The pod ends in `Failed` with that reason, and the controller creates a new one.

### Q11. The scheduler placed pods badly over time (hot nodes, skewed zones). Why doesn't Kubernetes fix it, and what does?
**Level:** Intermediate

**The scheduler only decides placement once, at creation. Rebalancing needs the Descheduler, which evicts pods that violate policies so the scheduler can place them again.**

Descheduler plugins: `LowNodeUtilization`/`HighNodeUtilization`, `RemoveDuplicates`, `RemovePodsViolatingTopologySpreadConstraint`, `RemovePodsViolatingNodeTaints`, `RemovePodsHavingTooManyRestarts`. It respects PDBs because it uses the Eviction API. Karpenter consolidation is a node-level form of the same idea.

> **Follow-up trap:** "LowNodeUtilization evicted pods but they landed on the same nodes." Descheduler utilization is based on **requests**, and the default scheduler scoring (LeastAllocated) may place them back. Align scheduler scoring with your descheduler strategy.

### Q12. What is the difference between node capacity and allocatable, and how do eviction thresholds work?
**Level:** Intermediate

**Allocatable = capacity − kube-reserved − system-reserved − hard eviction threshold. The scheduler only uses allocatable. When free memory or disk crosses the eviction thresholds, the kubelet evicts pods (BestEffort first, then Burstable over their requests).**

```yaml
# KubeletConfiguration
kubeReserved: { cpu: "100m", memory: "500Mi" }
systemReserved: { cpu: "100m", memory: "300Mi" }
evictionHard: { memory.available: "100Mi", nodefs.available: "10%", imagefs.available: "15%" }
evictionSoft: { memory.available: "300Mi" }
evictionSoftGracePeriod: { memory.available: "1m" }
```

- Node-pressure eviction **does not respect PDBs**. It's involuntary.
- The kernel OOM killer can still fire before the kubelet reacts. That shows as `OOMKilled` (exit 137), not `Evicted`.

> **Follow-up trap:** "Evicted vs OOMKilled?" Evicted = the kubelet chose to remove the pod due to node pressure; the pod status is `Failed` with reason `Evicted`. OOMKilled = the container exceeded **its own memory limit** (cgroup), or the kernel killed it under node OOM, and the container restarts.

---

## 2. Autoscaling (HPA, VPA, CA, Karpenter, KEDA)

### Q13. How does the HPA calculate desired replicas?
**Level:** Intermediate

**`desiredReplicas = ceil(currentReplicas × currentMetricValue / targetValue)`, evaluated every 15s by the controller-manager. A ±10% tolerance band prevents flapping.**

Example: 4 replicas, average CPU 90%, target 60%: ceil(4 × 90/60) = 6.

- CPU utilization % is computed **against requests**, not limits.
- Pods that are not Ready, or that just started (within `--horizontal-pod-autoscaler-cpu-initialization-period`, default 5m), are treated conservatively.
- Missing metrics assume 0% on scale-up and 100% on scale-down, which dampens decisions.

```yaml
apiVersion: autoscaling/v2
kind: HorizontalPodAutoscaler
metadata: { name: api }
spec:
  scaleTargetRef: { apiVersion: apps/v1, kind: Deployment, name: api }
  minReplicas: 3
  maxReplicas: 30
  metrics:
  - type: Resource
    resource:
      name: cpu
      target: { type: Utilization, averageUtilization: 60 }
```

> **Follow-up trap:** "Can I tune the 10% tolerance?" Historically it was a global controller-manager flag only. Per-HPA `tolerance` in `behavior` arrived as an alpha/beta feature (`HPAConfigurableTolerance`, 1.33+), so it depends on your cluster version and feature gates.

### Q14. CPU is clearly high but the HPA is not scaling. What do you check?
**Level:** Advanced

**First run `kubectl describe hpa`. In most cases the target shows `<unknown>` because metrics-server is missing/broken or the pods have no CPU requests. Otherwise the HPA is capped at maxReplicas, held by behavior/stabilization, or new pods are Pending.**

```bash
kubectl get hpa api          # TARGETS: <unknown>/60%  => metrics problem
kubectl describe hpa api     # conditions: AbleToScale, ScalingActive, ScalingLimited
kubectl top pods             # fails => metrics-server not installed / not reachable
kubectl get apiservice v1beta1.metrics.k8s.io   # Available=False?
```

Checklist:
1. **No `resources.requests.cpu`** on *every* container (sidecars included). Utilization cannot be computed: `failed to get cpu utilization: missing request for cpu`.
2. **metrics-server down**, or the kubelet TLS (`--kubelet-insecure-tls` in labs only) / network path from the API server to metrics-server is blocked (common on EKS with custom SGs, and on private clusters).
3. `ScalingLimited`: already at `maxReplicas`.
4. `behavior.scaleUp` policies or a stabilization window slow it down.
5. HPA scaled, but the new pods are **Pending** (no node capacity, so it's a Cluster Autoscaler/Karpenter problem).
6. Target utilization measured against huge requests. Usage of 400m against a 2-CPU request is only 20%.
7. VPA in `Recreate`/`InPlaceOrRecreate` mode fighting the HPA on CPU.
8. The Deployment's `spec.replicas` is managed by GitOps, so ArgoCD keeps resetting it (fix with `ignoreDifferences` on `/spec/replicas`, or remove `replicas` from Git).

> **Follow-up trap:** "Average is 55% so it won't scale, but one pod is pegged at 100%." HPA uses the **average across pods**. Uneven load (sticky sessions, bad load balancing, one hot partition) won't trigger scaling. Fix the distribution or scale on a per-pod metric like RPS or queue lag.

### Q15. metrics-server vs Prometheus — what are the three metrics APIs?
**Level:** Intermediate

**The HPA reads from aggregated APIs: `metrics.k8s.io` (resource CPU/memory, served by metrics-server), `custom.metrics.k8s.io` (per-object metrics from adapters like prometheus-adapter or KEDA), and `external.metrics.k8s.io` (metrics not tied to K8s objects, e.g. SQS depth).**

metrics-server keeps only the latest in-memory sample scraped from the kubelet's `/metrics/resource`. It's for autoscaling and `kubectl top`, **not monitoring**. Prometheus is for monitoring/alerting. To feed it into the HPA you need an adapter.

```yaml
metrics:
- type: Pods
  pods:
    metric: { name: http_requests_per_second }
    target: { type: AverageValue, averageValue: "100" }
- type: External
  external:
    metric:
      name: sqs_messages_visible
      selector: { matchLabels: { queue: orders } }
    target: { type: AverageValue, averageValue: "30" }
```

> **Follow-up trap:** "Can two adapters both serve `external.metrics.k8s.io`?" No. An APIService group/version can only be backed by one service. That's why running prometheus-adapter and KEDA together for external metrics conflicts. Pick one, usually KEDA.

### Q16. Explain the HPA `behavior` field.
**Level:** Advanced

**`behavior` controls scaling velocity per direction: a stabilization window (look back and pick the most conservative recommendation) and policies (max pods or percent per period), combined via `selectPolicy` (Max, Min, Disabled).**

Defaults: scale-up has no stabilization and allows the max of +100% or +4 pods every 15s. Scale-down has a 300s stabilization window and allows 100% removal.

```yaml
behavior:
  scaleUp:
    stabilizationWindowSeconds: 0
    policies:
    - { type: Percent, value: 100, periodSeconds: 30 }
    - { type: Pods, value: 5, periodSeconds: 30 }
    selectPolicy: Max
  scaleDown:
    stabilizationWindowSeconds: 600
    policies:
    - { type: Pods, value: 2, periodSeconds: 60 }
    selectPolicy: Min
```

> **Follow-up trap:** "How do you make an HPA never scale down (e.g. during a sale)?" Set `scaleDown.selectPolicy: Disabled`. To keep a floor temporarily, raise `minReplicas`. Do not delete the HPA and hand-edit replicas.

### Q17. How does HPA behave with multiple metrics?
**Level:** Intermediate

**It computes a desired replica count for each metric independently and takes the maximum.**

So CPU + RPS + queue depth means "scale to satisfy the most demanding signal". If any metric is unavailable, the HPA can still scale **up** based on the others but will not scale **down**.

> **Follow-up trap:** "Memory as an HPA metric?" Usually a bad idea. Many runtimes (JVM, Go GC, caches) don't release memory when load drops, so the HPA scales up and never down. Use memory for VPA, and CPU/RPS/lag for HPA.

### Q18. What is the VPA, what are its components and update modes?
**Level:** Intermediate

**The Vertical Pod Autoscaler recommends and optionally applies CPU/memory requests based on historical usage. It has three components: Recommender (computes), Updater (evicts or resizes), and Admission Controller (rewrites requests on pod creation).**

| `updateMode` | Behavior |
|---|---|
| `Off` | Recommendations only, in `status`. Safest; feed into Goldilocks/right-sizing. |
| `Initial` | Sets requests at pod creation only. |
| `Recreate` | Evicts pods to apply new values. |
| `InPlaceOrRecreate` | Uses in-place pod resize (`resize` subresource, GA in K8s 1.35) where possible, otherwise evicts. |
| `Auto` | Legacy alias, deprecated in recent VPA releases. Use an explicit mode. |

```yaml
apiVersion: autoscaling.k8s.io/v1
kind: VerticalPodAutoscaler
metadata: { name: api }
spec:
  targetRef: { apiVersion: apps/v1, kind: Deployment, name: api }
  updatePolicy: { updateMode: "Off" }
  resourcePolicy:
    containerPolicies:
    - containerName: "*"
      minAllowed: { cpu: 50m, memory: 128Mi }
      maxAllowed: { cpu: "2", memory: 4Gi }
      controlledValues: RequestsOnly
```

> **Follow-up trap:** "VPA keeps limits?" By default it scales limits **proportionally** to preserve the request:limit ratio, which can create huge limits. Use `controlledValues: RequestsOnly` if you want limits fixed.

### Q19. Can HPA and VPA run on the same workload?
**Level:** Intermediate

**Not on the same metric. If both act on CPU, VPA raises requests, which lowers utilization %, so HPA scales in, and the two loops fight. You can combine VPA (Off or memory only) with HPA on custom/external metrics.**

Common production pattern: HPA on RPS/queue lag, VPA in `Off` mode for right-sizing recommendations, applied by humans or GitOps.

> **Follow-up trap:** "What about Multidimensional Pod Autoscaler?" GKE has MPA, and there are community efforts, but on EKS/AKS the standard answer is "separate the metrics".

### Q20. How does the Cluster Autoscaler work, and what blocks scale-down?
**Level:** Advanced

**CA watches for unschedulable pods, simulates which node group (ASG/VMSS/managed node group) could fit them, and increases that group's desired size. It scales down nodes whose requested utilization is below a threshold (default 50%) for 10 minutes, if their pods can be moved elsewhere.**

Things that block scale-down of a node:
- Pods with `cluster-autoscaler.kubernetes.io/safe-to-evict: "false"`.
- Pods not owned by a controller (bare pods).
- Pods with local storage (`emptyDir`/hostPath) in older defaults (`--skip-nodes-with-local-storage`).
- kube-system pods without a PDB (`--skip-nodes-with-system-pods`).
- PDBs that allow 0 disruptions.
- Pods that can't fit elsewhere due to affinity, or due to a zonal PV.
- The node has the `scale-down-disabled` annotation.

Gotchas:
- Node groups must be homogeneous (same instance size). Mixed instance policies need identical CPU/memory.
- Zonal PVs need **one node group per AZ** so CA can scale the right zone.

> **Follow-up trap:** "Does CA look at CPU usage?" No. It only looks at **pending pods** (scale up) and **requests** (scale down). A node at 95% real CPU with low requests will be considered underutilized.

### Q21. Cluster Autoscaler vs Karpenter — when would you pick each?
**Level:** Advanced

**CA scales pre-defined node groups. Karpenter is groupless: it reads pending pods' constraints and launches right-sized instances directly (EC2 Fleet on AWS). It consolidates actively, handles spot interruptions natively, and replaces drifted nodes.**

| | Cluster Autoscaler | Karpenter (v1 API) |
|---|---|---|
| Model | Node groups (ASG/VMSS) | `NodePool` + `EC2NodeClass` (AWS) / `AKSNodeClass` (Azure NAP) |
| Instance choice | Fixed per group | Any type matching requirements, cheapest that fits |
| Speed | ASG round-trip, minutes | Direct API, typically under a minute |
| Scale-down | Underutilized node removal | **Consolidation**: delete *or replace* with cheaper node, `WhenEmpty` or `WhenEmptyOrUnderutilized` |
| Spot | Via mixed ASG | Native interruption queue (SQS + EventBridge), price-capacity-optimized |
| Upgrades | Manual node group roll | **Drift** detection (AMI/config change), `expireAfter` |
| Clouds | All major clouds | AWS (GA), Azure via AKS Node Auto Provisioning, others emerging |

```yaml
apiVersion: karpenter.sh/v1
kind: NodePool
metadata: { name: general }
spec:
  template:
    spec:
      nodeClassRef: { group: karpenter.k8s.aws, kind: EC2NodeClass, name: default }
      requirements:
      - { key: karpenter.sh/capacity-type, operator: In, values: ["spot", "on-demand"] }
      - { key: kubernetes.io/arch, operator: In, values: ["arm64", "amd64"] }
      - { key: karpenter.k8s.aws/instance-category, operator: In, values: ["c", "m", "r"] }
      expireAfter: 720h
  disruption:
    consolidationPolicy: WhenEmptyOrUnderutilized
    consolidateAfter: 1m
    budgets:
    - nodes: "10%"
    - nodes: "0"
      schedule: "0 9 * * mon-fri"
      duration: 8h
  limits: { cpu: "1000" }
```

> **Follow-up trap:** "Karpenter keeps churning my nodes." Consolidation, drift, and `expireAfter` all disrupt nodes. Protect with PDBs, disruption `budgets`, and `karpenter.sh/do-not-disrupt: "true"` on critical pods. Also, Karpenter itself must not run on the nodes it manages: use Fargate or a small managed node group, or EKS Auto Mode, where it is managed for you.

### Q22. What is KEDA and how does it relate to the HPA?
**Level:** Intermediate

**KEDA (Kubernetes Event-Driven Autoscaling) scales workloads on event sources (Kafka lag, SQS, Azure Service Bus, Prometheus queries, cron, etc.). It creates and manages an HPA for you, serves `external.metrics.k8s.io`, and handles scale to and from zero itself.**

```yaml
apiVersion: keda.sh/v1alpha1
kind: ScaledObject
metadata: { name: orders-consumer }
spec:
  scaleTargetRef: { name: orders-consumer }
  minReplicaCount: 0
  maxReplicaCount: 50
  cooldownPeriod: 300
  triggers:
  - type: aws-sqs-queue
    authenticationRef: { name: keda-aws }     # TriggerAuthentication using IRSA/Pod Identity
    metadata:
      queueURL: https://sqs.eu-west-1.amazonaws.com/123456789012/orders
      queueLength: "20"                        # target messages per replica
      awsRegion: eu-west-1
```

`ScaledJob` launches one Job per batch of events, which is better for long-running tasks that must not be killed mid-work by scale-in.

> **Follow-up trap:** "Can I keep my own HPA and add a ScaledObject?" No. Two HPAs on one target fight. KEDA owns the HPA; put CPU triggers inside the ScaledObject instead.

### Q23. Can a plain HPA scale to zero?
**Level:** Intermediate

**Not by default. `minReplicas: 0` requires the alpha `HPAScaleToZero` feature gate and only works with object/external metrics. In practice you use KEDA (or Knative) for 0↔1, with the HPA handling 1↔N.**

At zero replicas there are no pods to produce CPU/RPS metrics, so the waking signal must come from outside (queue depth, or the Knative activator buffering HTTP requests).

> **Follow-up trap:** "Scale-to-zero for an HTTP API?" Cold start latency and dropped first requests. You need something that buffers requests (Knative activator, KEDA HTTP add-on). Otherwise keep `minReplicas >= 2` for HA.

### Q24. Pods scale instantly but new nodes take 3 minutes. How do you absorb spikes?
**Level:** Advanced

**Overprovision with low-priority placeholder ("pause") pods. They reserve headroom; real pods preempt them instantly, and the evicted placeholders go Pending, which triggers node scale-up in the background.**

```yaml
apiVersion: scheduling.k8s.io/v1
kind: PriorityClass
metadata: { name: overprovisioning }
value: -10
preemptionPolicy: Never
---
apiVersion: apps/v1
kind: Deployment
metadata: { name: capacity-buffer }
spec:
  replicas: 3
  selector: { matchLabels: { app: buffer } }
  template:
    metadata: { labels: { app: buffer } }
    spec:
      priorityClassName: overprovisioning
      terminationGracePeriodSeconds: 0
      containers:
      - name: pause
        image: registry.k8s.io/pause:3.10
        resources: { requests: { cpu: "1", memory: 2Gi } }
```

Also: scheduled scaling (KEDA cron trigger, raise `minReplicas` before known events), smaller images / image pre-pull / SOCI lazy loading, warm pools, and faster node boot (Bottlerocket, Karpenter).

> **Follow-up trap:** "Isn't this wasting money?" Yes, deliberately. It's a latency SLO vs cost trade-off. Size the buffer from your spike profile, and scale the buffer proportionally (cluster-proportional-autoscaler) instead of using a fixed count.

---

## 3. Availability & Disruptions (PDB, drain)

### Q25. What is a PodDisruptionBudget and what does it protect against?
**Level:** Basic

**A PDB limits how many pods of an app can be down simultaneously due to *voluntary* disruptions, meaning anything that goes through the Eviction API: drain, CA/Karpenter scale-down, Descheduler, node upgrades. It does not protect against node crashes, OOM, or node-pressure eviction.**

```yaml
apiVersion: policy/v1
kind: PodDisruptionBudget
metadata: { name: api }
spec:
  maxUnavailable: 1          # or minAvailable: 2 / "50%"
  selector:
    matchLabels: { app: api }
  unhealthyPodEvictionPolicy: AlwaysAllow
```

> **Follow-up trap:** "Does `kubectl delete pod` respect the PDB?" No. Direct DELETE bypasses the Eviction API. So does a Deployment rolling update, which is governed by `maxUnavailable`/`maxSurge` in the Deployment strategy, not the PDB.

### Q26. Node drain is hanging forever. Why?
**Level:** Intermediate

**Almost always a PDB that allows zero disruptions. Examples: `minAvailable` equals the replica count, `maxUnavailable: 0`, a single-replica Deployment with `minAvailable: 1`, or pods already unhealthy so the budget is already used up. The Eviction API returns 429 and drain retries forever.**

```bash
kubectl get pdb -A   # look for ALLOWED DISRUPTIONS = 0
kubectl drain node-1 --ignore-daemonsets --delete-emptydir-data --timeout=10m
```

Fixes: run at least 2 replicas, use `maxUnavailable: 1` rather than `minAvailable: 100%`, and set `unhealthyPodEvictionPolicy: AlwaysAllow`. As a last resort, `--disable-eviction` (bypasses PDBs, use with care).

> **Follow-up trap:** "EKS managed node group upgrade failed with PodEvictionFailure." Same root cause. The managed node group tries to evict for ~15 minutes, then fails (unless you use force update). Karpenter respects PDBs and just waits, which can block drift replacement indefinitely.

### Q27. What does `unhealthyPodEvictionPolicy` solve?
**Level:** Advanced

**With the default `IfHealthyBudget`, pods that are Running but not Ready can only be evicted if the budget allows. So a broken app (all pods CrashLooping/not ready) blocks node drains forever. `AlwaysAllow` lets unhealthy pods be evicted regardless. It is GA since 1.31.**

> **Follow-up trap:** "Why not AlwaysAllow by default?" For apps where a not-ready pod still holds important state (e.g. a database replica catching up), evicting it might lose progress. For stateless services, AlwaysAllow is almost always correct.

### Q28. Describe a safe node maintenance/replacement procedure.
**Level:** Intermediate

**Cordon, then drain (respecting PDBs and grace periods), verify workloads are healthy elsewhere, then do maintenance or terminate, then uncordon or replace. On managed clusters, prefer surge-based node pool upgrades or Karpenter drift replacement.**

```bash
kubectl cordon node-1
kubectl drain node-1 --ignore-daemonsets --delete-emptydir-data --grace-period=60 --timeout=15m
kubectl get pods -A -o wide --field-selector spec.nodeName=node-1   # only DaemonSets left
# maintenance ...
kubectl uncordon node-1
```

Prerequisites: replicas ≥ 2, PDBs, topology spread across nodes/zones, readiness probes, `preStop` + `terminationGracePeriodSeconds` for connection draining.

> **Follow-up trap:** "Drain finished but users saw 502s." The pod was removed from Endpoints at the same moment SIGTERM was sent, so the load balancer/ingress was still routing to it. Add a `preStop` sleep (5–15s), or the native `lifecycle.preStop.sleep` action, so the endpoint removal propagates before the app stops accepting connections.


---

## 4. RBAC & Workload Identity

### Q29. Explain Role, ClusterRole, RoleBinding, ClusterRoleBinding — and why you'd bind a ClusterRole with a RoleBinding.
**Level:** Basic

**A Role grants permissions in one namespace; a ClusterRole defines permissions cluster-wide or for cluster-scoped resources. A RoleBinding grants a Role *or ClusterRole* within one namespace; a ClusterRoleBinding grants a ClusterRole across all namespaces.**

Binding a ClusterRole via a RoleBinding is the **reuse pattern**: define `app-deployer` once as a ClusterRole, then grant it per namespace.

```yaml
apiVersion: rbac.authorization.k8s.io/v1
kind: ClusterRole
metadata: { name: app-deployer }
rules:
- apiGroups: ["apps"]
  resources: ["deployments"]
  verbs: ["get", "list", "watch", "create", "update", "patch"]
- apiGroups: [""]
  resources: ["configmaps", "services"]
  verbs: ["get", "list", "create", "update", "patch"]
---
apiVersion: rbac.authorization.k8s.io/v1
kind: RoleBinding
metadata: { name: ci-deployer, namespace: payments }
subjects:
- kind: ServiceAccount
  name: ci
  namespace: cicd
roleRef: { apiGroup: rbac.authorization.k8s.io, kind: ClusterRole, name: app-deployer }
```

> **Follow-up trap:** "Can I change `roleRef` on an existing binding?" No, `roleRef` is immutable. You must delete and recreate the binding (`kubectl auth reconcile` handles this).

### Q30. How do you check what someone is allowed to do?
**Level:** Basic

**Use `kubectl auth can-i`, impersonating the user or ServiceAccount with `--as`.**

```bash
kubectl auth can-i create deployments -n payments
kubectl auth can-i delete pods -n payments --as=system:serviceaccount:cicd:ci
kubectl auth can-i --list -n payments --as=jane@example.com
kubectl auth can-i get secrets --as=bob --as-group=devs
kubectl auth whoami          # who does the API server think I am (GA 1.28+)
```

Tools like `rbac-lookup`, `kubectl-who-can`, and `rakkess` show the reverse ("who can delete secrets?").

> **Follow-up trap:** "can-i says yes but the request still fails." Admission (PSA, Kyverno, quota, webhooks) runs **after** authorization. RBAC allowing an action does not mean admission allows it. Also, in EKS/AKS, cloud IAM mapping (access entries / Azure RBAC) might map you to a different identity than you expect; check `kubectl auth whoami`.

### Q31. Can RBAC deny something? How does Kubernetes prevent privilege escalation through RBAC?
**Level:** Advanced

**RBAC is purely additive: there are no deny rules. Escalation is blocked because you can only create or update a Role/binding granting permissions you already hold, unless you have the special `escalate` (on roles) or `bind` (on bindings) verbs.**

Other sensitive verbs: `impersonate` (act as another user/group/SA) and `approve` on CSRs. A deny-style policy needs admission (ValidatingAdmissionPolicy, Kyverno) or an authorization webhook. RBAC itself stays allow-only.

> **Follow-up trap:** "How would you remove a permission granted by a broad group binding to only one user?" You cannot carve it out in RBAC. Restructure the groups/bindings, or enforce with an admission policy keyed on `request.userInfo`.

### Q32. Which RBAC permissions are effectively cluster-admin in disguise?
**Level:** Advanced

**`create pods` (or deployments/jobs) in a namespace (you can mount any Secret or SA token there and run privileged if PSA allows); `get/list/watch secrets`; `escalate`/`bind`/`impersonate`; `nodes/proxy` (kubelet API, which allows exec into any pod on the node); `create serviceaccounts/token`; write access to webhook configurations; and `*` on `*`.**

Also dangerous:
- `patch` on `nodes` (relabel to attract sensitive pods).
- `update` on `namespaces` (remove PSA labels).
- CRD controllers with broad permissions (ArgoCD's application controller is effectively cluster-admin).

> **Follow-up trap:** "`list secrets` without `get` is safe?" No. `list` returns the full objects, data included. Same for `watch`.

### Q33. How do ServiceAccount tokens work today?
**Level:** Intermediate

**Pods get a short-lived, audience-bound, auto-rotated JWT via a projected volume (the TokenRequest API). Since 1.24, Secrets holding long-lived SA tokens are no longer auto-created, and since 1.29 unused legacy tokens are auto-cleaned.**

```yaml
spec:
  serviceAccountName: api
  automountServiceAccountToken: false   # opt out if the app never calls the API server
  volumes:
  - name: vault-token
    projected:
      sources:
      - serviceAccountToken:
          audience: vault
          expirationSeconds: 3600
          path: token
```

The kubelet refreshes the token at ~80% of its lifetime. Tokens are bound to the pod: if the pod is deleted, the token is invalid.

> **Follow-up trap:** "A CI system outside the cluster needs a token." Don't create a legacy Secret token. Use `kubectl create token ci --duration=1h`, or better, OIDC federation from CI into the cluster (or cloud IAM-based auth such as EKS access entries).

### Q34. What are aggregated ClusterRoles?
**Level:** Advanced

**A ClusterRole with an `aggregationRule` automatically unions the rules of every ClusterRole that matches its label selector. This is how the built-in `admin`/`edit`/`view` roles pick up permissions for CRDs.**

```yaml
apiVersion: rbac.authorization.k8s.io/v1
kind: ClusterRole
metadata:
  name: certmanager-view
  labels:
    rbac.authorization.k8s.io/aggregate-to-view: "true"
rules:
- apiGroups: ["cert-manager.io"]
  resources: ["certificates"]
  verbs: ["get", "list", "watch"]
```

> **Follow-up trap:** "I edited the rules of an aggregated role and the change vanished." The controller overwrites `rules` on aggregated roles. Edit the component roles instead.

### Q35. How do humans authenticate to Kubernetes, and how does that work on EKS and AKS?
**Level:** Intermediate

**Kubernetes has no User objects. It trusts external authenticators (client certs, OIDC tokens, webhook token auth), and the username/groups in the credential are what RBAC binds to.**

- **EKS:** IAM identity → `aws eks get-token` (an exec plugin in kubeconfig) → mapped to a K8s user/group via **access entries** (EKS API, with managed access policies like `AmazonEKSClusterAdminPolicy`). This replaced the error-prone `aws-auth` ConfigMap (still supported but deprecated; use authentication mode `API`).
- **AKS:** Microsoft Entra ID integration with `kubelogin`. Authorization is either K8s RBAC bound to Entra group object IDs, or **Azure RBAC for Kubernetes** (roles like "Azure Kubernetes Service RBAC Cluster Admin"). Disable local accounts (`--disable-local-accounts`) so `--admin` cert credentials can't bypass Entra.
- Upstream also supports **structured authentication config** (multiple OIDC issuers, CEL claim mappings) for self-managed clusters.

```bash
aws eks create-access-entry --cluster-name prod --principal-arn arn:aws:iam::111122223333:role/Dev
aws eks associate-access-policy --cluster-name prod --principal-arn arn:aws:iam::111122223333:role/Dev \
  --policy-arn arn:aws:eks::aws:cluster-access-policy/AmazonEKSViewPolicy \
  --access-scope type=namespace,namespaces=dev
```

> **Follow-up trap:** "Who is cluster-admin on a new EKS cluster?" The IAM principal that created the cluster (when `bootstrapClusterCreatorAdminPermissions` is true). If that was a CI role that has since been deleted, you are locked out. Explicitly add admin access entries in Terraform.

### Q36. How does IRSA (IAM Roles for Service Accounts) work under the hood?
**Level:** Advanced

**The EKS cluster's OIDC issuer signs projected SA tokens. You register that issuer as an IAM OIDC provider, and the IAM role's trust policy allows `sts:AssumeRoleWithWebIdentity` for a specific `system:serviceaccount:<ns>:<sa>` subject. A mutating webhook injects `AWS_ROLE_ARN` and `AWS_WEB_IDENTITY_TOKEN_FILE`, and the AWS SDK exchanges the token for temporary credentials.**

```json
{
  "Effect": "Allow",
  "Principal": { "Federated": "arn:aws:iam::111122223333:oidc-provider/oidc.eks.eu-west-1.amazonaws.com/id/ABC123" },
  "Action": "sts:AssumeRoleWithWebIdentity",
  "Condition": {
    "StringEquals": {
      "oidc.eks.eu-west-1.amazonaws.com/id/ABC123:sub": "system:serviceaccount:payments:api",
      "oidc.eks.eu-west-1.amazonaws.com/id/ABC123:aud": "sts.amazonaws.com"
    }
  }
}
```
```yaml
apiVersion: v1
kind: ServiceAccount
metadata:
  name: api
  namespace: payments
  annotations:
    eks.amazonaws.com/role-arn: arn:aws:iam::111122223333:role/payments-api
```

> **Follow-up trap:** "Pod still uses the node role." Common causes: the pod was created before the SA annotation (restart it); an old SDK that doesn't support web identity; a `StringLike` wildcard `sub` that's too broad; or IMDS not blocked, so the app falls back to node credentials. Set the IMDSv2 hop limit to 1 to block pod access to node credentials.

### Q37. EKS Pod Identity vs IRSA — what changed and when would you still use IRSA?
**Level:** Advanced

**EKS Pod Identity removes the per-cluster OIDC provider and trust-policy editing. An EKS Pod Identity Agent DaemonSet serves credentials, and you create a "pod identity association" (cluster + namespace + SA → role) through the EKS API. Roles trust one service principal, `pods.eks.amazonaws.com`, so the same role is reusable across clusters.**

| | IRSA | EKS Pod Identity |
|---|---|---|
| Setup | OIDC provider per cluster + trust policy per SA | Add-on + `CreatePodIdentityAssociation` |
| Trust policy | Cluster-specific OIDC `sub` | `pods.eks.amazonaws.com` with `sts:AssumeRole` + `sts:TagSession` |
| Cross-cluster reuse | Edit the trust policy per cluster | Same role, new association |
| ABAC | Limited | Session tags (`eks-cluster-name`, `kubernetes-namespace`, ...) |
| Self-managed K8s / Fargate | Works | Not supported (EKS on EC2 only) |

```bash
aws eks create-pod-identity-association --cluster-name prod \
  --namespace payments --service-account api --role-arn arn:aws:iam::111122223333:role/payments-api
```

> **Follow-up trap:** "IRSA has a scaling limit — which one?" IAM OIDC providers per account (default quota 100) and the trust policy size limit when one role serves many clusters. Pod Identity was designed to remove both.

### Q38. How does AKS Workload Identity work?
**Level:** Advanced

**The AKS OIDC issuer signs SA tokens. A user-assigned managed identity (or app registration) has a *federated identity credential* trusting `system:serviceaccount:<ns>:<sa>` from that issuer. A mutating webhook injects `AZURE_CLIENT_ID`, `AZURE_TENANT_ID`, and `AZURE_FEDERATED_TOKEN_FILE`, and the Azure Identity SDK exchanges the token with Entra ID.**

```bash
az aks update -g rg -n aks --enable-oidc-issuer --enable-workload-identity
ISSUER=$(az aks show -g rg -n aks --query oidcIssuerProfile.issuerUrl -o tsv)
az identity federated-credential create --name api-fic --identity-name api-mi -g rg \
  --issuer "$ISSUER" --subject system:serviceaccount:payments:api --audiences api://AzureADTokenExchange
```
```yaml
apiVersion: v1
kind: ServiceAccount
metadata:
  name: api
  namespace: payments
  annotations: { azure.workload.identity/client-id: "<mi-client-id>" }
---
# pod template
metadata:
  labels: { azure.workload.identity/use: "true" }   # required, or the webhook skips the pod
```

The old AAD Pod Identity (NMI/MIC, which intercepted IMDS) is deprecated and replaced by this.

> **Follow-up trap:** "Works in one namespace, fails in another with `AADSTS70021: No matching federated identity record`." The FIC subject is an exact string match on namespace + SA name; there's no wildcard. Also, there's a limit of 20 federated credentials per managed identity.

---

## 5. Admission Control & Policy

### Q39. Describe the lifecycle of an API request to the kube-apiserver.
**Level:** Intermediate

**Authentication, then authorization (RBAC/Node/webhook), then mutating admission (built-ins, MutatingAdmissionPolicy, mutating webhooks), then schema/object validation, then validating admission (built-ins, ValidatingAdmissionPolicy, validating webhooks), then persist to etcd. Controllers and kubelets then react through watches.**

API Priority and Fairness (APF) queues and throttles requests before they're handled. Mutating webhooks can be re-invoked (`reinvocationPolicy: IfNeeded`) if a later mutation changes the object.

> **Follow-up trap:** "Can a validating webhook modify the object?" No. Validating runs after all mutation, on the final object, and can only allow or deny. Ordering between multiple mutating webhooks is not guaranteed, so mutations must be idempotent and commutative.

### Q40. Name important built-in admission controllers and what they do.
**Level:** Intermediate

**NamespaceLifecycle (no objects in terminating or nonexistent namespaces), LimitRanger (defaults/limits), ServiceAccount (auto-mount SA), ResourceQuota (enforce quotas), PodSecurity (PSS enforcement), DefaultStorageClass, DefaultTolerationSeconds, NodeRestriction (kubelets can only modify their own node and pods), Priority, and MutatingAdmissionWebhook / ValidatingAdmissionWebhook / ValidatingAdmissionPolicy (extension points).**

On EKS/AKS you cannot change the apiserver's `--enable-admission-plugins`. You extend with webhooks or CEL policies.

> **Follow-up trap:** "Why does NodeRestriction matter for security?" Without it, a compromised node's kubelet credentials could label other nodes, or modify pods on other nodes, to attract sensitive workloads. It limits blast radius to that node.

### Q41. A mutating/validating webhook goes down. What happens to the cluster?
**Level:** Advanced

**With `failurePolicy: Fail`, every API request matching the webhook's rules is rejected. That can block deployments, pod creation (including the webhook's own pods, which is a deadlock), or even core components. With `Ignore`, requests pass unchecked, which may be a security gap.**

Mitigations:
```yaml
webhooks:
- name: validate.example.com
  failurePolicy: Fail
  timeoutSeconds: 5                 # default 10, max 30
  sideEffects: None
  namespaceSelector:                # never gate kube-system or the webhook's own namespace
    matchExpressions:
    - key: kubernetes.io/metadata.name
      operator: NotIn
      values: ["kube-system", "kyverno"]
  matchConditions:                  # cheap CEL prefilter
  - name: not-node-users
    expression: "!request.userInfo.username.startsWith('system:node:')"
```
Also: run the webhook with ≥ 2 replicas, a PDB, and anti-affinity, and alert on `apiserver_admission_webhook_rejection_count` and webhook latency.

> **Follow-up trap:** "Cluster bricked by a Kyverno/Gatekeeper outage — how do you recover?" Delete (or patch to `Ignore`) the `ValidatingWebhookConfiguration`/`MutatingWebhookConfiguration` objects. Those are not gated by webhooks themselves. Then fix the controller.

### Q42. What is ValidatingAdmissionPolicy and why does it matter?
**Level:** Advanced

**ValidatingAdmissionPolicy (GA in 1.30) runs CEL expressions in-process in the API server: no webhook, no extra pods, no network hop, no availability risk. MutatingAdmissionPolicy (CEL-based mutation) followed and is beta in recent releases.**

```yaml
apiVersion: admissionregistration.k8s.io/v1
kind: ValidatingAdmissionPolicy
metadata: { name: no-latest-tag }
spec:
  failurePolicy: Fail
  matchConstraints:
    resourceRules:
    - apiGroups: ["apps"]
      apiVersions: ["v1"]
      operations: ["CREATE", "UPDATE"]
      resources: ["deployments"]
  validations:
  - expression: >
      object.spec.template.spec.containers.all(c,
        c.image.contains('@sha256:') || (c.image.contains(':') && !c.image.endsWith(':latest')))
    message: "Images must be pinned (no :latest)"
---
apiVersion: admissionregistration.k8s.io/v1
kind: ValidatingAdmissionPolicyBinding
metadata: { name: no-latest-tag }
spec:
  policyName: no-latest-tag
  validationActions: ["Deny"]     # or Warn, Audit
  matchResources:
    namespaceSelector:
      matchLabels: { env: prod }
```

> **Follow-up trap:** "So do we still need Kyverno/Gatekeeper?" For simple validation, maybe not. You still need them for generation (create default NetworkPolicies per namespace), image signature verification, external data lookups, background scanning of existing resources, and reporting. Kyverno can also generate and manage VAPs for you.

### Q43. OPA Gatekeeper vs Kyverno?
**Level:** Intermediate

**Both are admission-webhook policy engines with audit. Gatekeeper uses Rego in ConstraintTemplates, which is powerful and shared with the wider OPA ecosystem (Conftest, etc.). Kyverno uses Kubernetes-native YAML (plus CEL) and adds mutation, generation, image verification, and cleanup policies out of the box.**

| | Gatekeeper | Kyverno |
|---|---|---|
| Language | Rego (CEL also supported in newer versions) | YAML patterns, JMESPath, CEL |
| Validate | Yes | Yes |
| Mutate | Yes (Assign/AssignMetadata) | Yes |
| Generate resources | No | Yes |
| Image signature verify | Via external data provider | Native `verifyImages` (cosign/notary) |
| Shift-left CLI | `gator`, conftest | `kyverno` CLI / `kyverno test` |
| Learning curve | Higher | Lower for K8s teams |

> **Follow-up trap:** "Gatekeeper audit shows 500 violations but nothing is blocked — why?" Audit scans *existing* resources, while enforcement only applies to new create/update requests. Constraints might also have `enforcementAction: dryrun` or `warn`.

### Q44. Write a Kyverno policy that requires resource requests and a `team` label.
**Level:** Intermediate

**Use a ClusterPolicy with `validationFailureAction: Enforce` and pattern-matching rules on Pods. Kyverno auto-generates matching rules for Deployments, StatefulSets, and Jobs (autogen).**

```yaml
apiVersion: kyverno.io/v1
kind: ClusterPolicy
metadata: { name: baseline-workload-rules }
spec:
  validationFailureAction: Enforce
  background: true
  rules:
  - name: require-team-label
    match: { any: [ { resources: { kinds: ["Pod"] } } ] }
    exclude: { any: [ { resources: { namespaces: ["kube-system"] } } ] }
    validate:
      message: "label 'team' is required"
      pattern:
        metadata:
          labels:
            team: "?*"
  - name: require-requests
    match: { any: [ { resources: { kinds: ["Pod"] } } ] }
    validate:
      message: "CPU and memory requests are required"
      pattern:
        spec:
          containers:
          - resources:
              requests:
                memory: "?*"
                cpu: "?*"
```

> **Follow-up trap:** "Deployment created fine but no pods appear." The policy matched only Pods (autogen disabled), so the ReplicaSet controller's pod creation is rejected, and only the ReplicaSet events show it. That's why autogen/controller-level validation gives faster feedback to users.

### Q45. How do you ensure only signed images from your registry run in the cluster?
**Level:** Advanced

**Sign images in CI (cosign keyless via OIDC, or KMS keys), then enforce at admission with Kyverno `verifyImages` or the Sigstore policy-controller. Also restrict registries and require digests, because tags are mutable.**

```yaml
apiVersion: kyverno.io/v1
kind: ClusterPolicy
metadata: { name: verify-signed-images }
spec:
  validationFailureAction: Enforce
  webhookTimeoutSeconds: 15
  rules:
  - name: verify-cosign
    match: { any: [ { resources: { kinds: ["Pod"] } } ] }
    verifyImages:
    - imageReferences: ["123456789012.dkr.ecr.eu-west-1.amazonaws.com/*"]
      mutateDigest: true          # rewrite tag -> digest
      verifyDigest: true
      attestors:
      - entries:
        - keyless:
            issuer: https://token.actions.githubusercontent.com
            subject: "https://github.com/org/repo/.github/workflows/release.yml@refs/heads/main"
            rekor: { url: https://rekor.sigstore.dev }
```

> **Follow-up trap:** "Why must you convert tags to digests?" Time-of-check vs time-of-use: the tag could be re-pointed between verification and the kubelet's pull. Pinning the digest guarantees the verified artifact is the one that runs.

### Q46. ResourceQuota vs LimitRange?
**Level:** Basic

**ResourceQuota caps aggregate resources and object counts in a namespace. LimitRange sets per-container/pod defaults and min/max. Once a quota covers CPU/memory, every pod must declare them, so you pair it with a LimitRange that supplies defaults.**

```yaml
apiVersion: v1
kind: ResourceQuota
metadata: { name: team-a, namespace: team-a }
spec:
  hard:
    requests.cpu: "20"
    requests.memory: 64Gi
    limits.memory: 128Gi
    pods: "200"
    services.loadbalancers: "2"
    persistentvolumeclaims: "20"
---
apiVersion: v1
kind: LimitRange
metadata: { name: defaults, namespace: team-a }
spec:
  limits:
  - type: Container
    default: { memory: 512Mi }
    defaultRequest: { cpu: 100m, memory: 256Mi }
    max: { memory: 8Gi }
```

> **Follow-up trap:** "Quota exceeded — where's the error?" Not on a pod, because the pod is never created. It's in the **ReplicaSet/Job events**: `forbidden: exceeded quota`. The Deployment just shows fewer ready replicas.

---

## 6. Pod & Workload Security

### Q47. What are Pod Security Standards and Pod Security Admission?
**Level:** Intermediate

**PSS defines three profiles: `privileged` (no restrictions), `baseline` (blocks known privilege escalations such as hostNetwork/hostPID, privileged, hostPath, added capabilities), and `restricted` (hardened: non-root, drop ALL caps, seccomp RuntimeDefault, no privilege escalation). PSA is the built-in admission controller that enforces them per namespace via labels. It replaced PodSecurityPolicy, which was removed in 1.25.**

```yaml
apiVersion: v1
kind: Namespace
metadata:
  name: payments
  labels:
    pod-security.kubernetes.io/enforce: restricted
    pod-security.kubernetes.io/enforce-version: latest
    pod-security.kubernetes.io/warn: restricted
    pod-security.kubernetes.io/audit: restricted
```

Modes: `enforce` (reject), `audit` (audit log annotation), `warn` (client warning). Rollout tip: start with `warn` + `audit`, fix the workloads, then switch on `enforce`. Use `kubectl label --dry-run=server` on the namespace to see which existing pods would violate.

> **Follow-up trap:** "Namespace enforces restricted but a Deployment with root containers was created successfully." PSA `enforce` applies to **Pods**. Workload objects only get `warn`/`audit`. The Deployment is accepted, and the ReplicaSet fails to create pods. Check RS events.

### Q48. Write a hardened securityContext and explain each field.
**Level:** Intermediate

**Run as non-root with a fixed UID, read-only root filesystem, no privilege escalation, drop all capabilities, and use the runtime's default seccomp profile.**

```yaml
spec:
  securityContext:                  # pod level
    runAsNonRoot: true              # kubelet refuses to start if the image runs as UID 0
    runAsUser: 10001
    runAsGroup: 10001
    fsGroup: 10001                  # group ownership for mounted volumes
    fsGroupChangePolicy: OnRootMismatch
    seccompProfile: { type: RuntimeDefault }
  containers:
  - name: app
    securityContext:                # container level overrides pod level
      allowPrivilegeEscalation: false   # sets no_new_privs; blocks setuid binaries
      readOnlyRootFilesystem: true
      capabilities:
        drop: ["ALL"]
        add: ["NET_BIND_SERVICE"]   # only if binding <1024
    volumeMounts:
    - { name: tmp, mountPath: /tmp } # writable scratch with a read-only rootfs
  volumes:
  - name: tmp
    emptyDir: { sizeLimit: 100Mi }
```

Also consider `hostUsers: false` (user namespaces, beta and enabled by default in recent releases), so root in the container maps to an unprivileged UID on the host.

> **Follow-up trap:** "`runAsNonRoot: true` but the image uses `USER appuser` (a name) — the pod fails with `CreateContainerConfigError`." The kubelet cannot verify that a *username* is non-root. Use a numeric `USER 10001` in the Dockerfile, or set `runAsUser`.

### Q49. Why are `privileged: true`, `hostPath`, `hostNetwork`, and `hostPID` dangerous?
**Level:** Intermediate

**Each one breaks a namespace or cgroup boundary. Privileged gives all capabilities and device access (trivial host escape). hostPath can mount `/` or the container runtime socket. hostPID allows seeing and ptracing host processes. hostNetwork exposes node-local services and IMDS and bypasses NetworkPolicy.**

Legitimate uses: CNI agents, CSI node plugins, monitoring/log agents. Isolate them in dedicated, tightly controlled namespaces with PSA `privileged`, and keep all app namespaces at `restricted`.

> **Follow-up trap:** "We need Docker-in-Docker for CI builds." Mounting `/var/run/docker.sock` or running privileged DinD is a host takeover vector. Use rootless BuildKit, remote builders, or managed build services. (The original Kaniko project was archived in 2025, so don't name it as the default answer without caveats.)

### Q50. Pods with a large volume take minutes to start. Why, and what's the fix?
**Level:** Advanced

**With `fsGroup` set, the kubelet recursively `chown`/`chmod`s every file on the volume at each mount. On volumes with millions of files that takes minutes. Set `fsGroupChangePolicy: OnRootMismatch` so it only recurses when the root directory's ownership is wrong.**

Some CSI drivers also handle fsGroup themselves (`fsGroupPolicy` on the CSIDriver object).

> **Follow-up trap:** "Pod stuck `ContainerCreating` with `Multi-Attach error`." That's a different issue: a ReadWriteOnce EBS/Azure Disk is still attached to the old node (usually after a node failure). Wait for the attach/detach controller's 6-minute force detach, or mark the old node out-of-service.

### Q51. Are Kubernetes Secrets secure? How do you harden them?
**Level:** Intermediate

**Secrets are only base64-encoded, and they're stored in etcd in plaintext unless encryption at rest is configured. Anyone with `get`/`list` on secrets, or who can create pods in the namespace, can read them.**

Hardening:
1. **Encryption at rest with KMS v2.** EKS supports envelope encryption with an AWS KMS key (and applies default envelope encryption on current platform versions). AKS supports KMS with Azure Key Vault.
2. Tight RBAC: no `list secrets` for humans, and separate namespaces.
3. Source secrets from an external manager: **External Secrets Operator** or the **Secrets Store CSI Driver** (AWS Secrets Manager / Azure Key Vault) with workload identity.
4. Never put secrets in Git, Helm values, or env vars visible in `kubectl describe` (prefer mounted files).
5. Audit logging on secret access.

```yaml
# kube-apiserver --encryption-provider-config (self-managed)
apiVersion: apiserver.config.k8s.io/v1
kind: EncryptionConfiguration
resources:
- resources: ["secrets"]
  providers:
  - kms: { apiVersion: v2, name: aws-kms, endpoint: unix:///var/run/kmsplugin/socket.sock }
  - identity: {}
```

> **Follow-up trap:** "I enabled encryption at rest — are the existing secrets encrypted?" No. Only newly written objects are. Rewrite them all: `kubectl get secrets -A -o json | kubectl replace -f -`.

---

## 7. Networking (NetworkPolicy, CNI, kube-proxy, DNS, Gateway API)

### Q52. What is the Kubernetes networking model?
**Level:** Basic

**Every pod gets its own IP. All pods can reach all other pods on any node without NAT. Agents on a node can reach all pods on that node. Kubernetes defines the model; the CNI plugin implements it.**

Three layers of networking: pod-to-pod (CNI), pod-to-Service (kube-proxy or eBPF replacement, virtual IPs), and external-to-Service (NodePort / LoadBalancer / Ingress / Gateway).

> **Follow-up trap:** "So the network is flat and open by default — is that a security problem?" Yes. Without NetworkPolicies, any compromised pod can reach every other pod, including databases in other namespaces. Default-deny per namespace is a baseline control.

### Q53. How do NetworkPolicies work?
**Level:** Intermediate

**NetworkPolicies are namespaced allow-lists that select pods by label. Once any policy selects a pod for a direction (Ingress/Egress), all traffic in that direction is denied except what some policy allows. Policies are additive (unioned), and they only work if the CNI enforces them.**

```yaml
apiVersion: networking.k8s.io/v1
kind: NetworkPolicy
metadata: { name: api-allow-frontend, namespace: payments }
spec:
  podSelector:
    matchLabels: { app: api }
  policyTypes: ["Ingress"]
  ingress:
  - from:
    - namespaceSelector:
        matchLabels: { kubernetes.io/metadata.name: web }
      podSelector:
        matchLabels: { app: frontend }
    ports:
    - { protocol: TCP, port: 8080 }
```

Replies to allowed connections are automatically allowed (policies are stateful).

> **Follow-up trap:** "I applied a NetworkPolicy and nothing changed." Your CNI doesn't enforce policies (Flannel alone; AWS VPC CNI before enabling its network policy agent; AKS kubenet without Calico). The API accepts the object silently.

### Q54. Write a namespace default-deny and explain the most common mistake.
**Level:** Intermediate

**Select all pods with an empty `podSelector` and declare both policy types with no rules. The classic mistake is default-denying egress without allowing DNS, which breaks every name lookup.**

```yaml
apiVersion: networking.k8s.io/v1
kind: NetworkPolicy
metadata: { name: default-deny-all, namespace: payments }
spec:
  podSelector: {}
  policyTypes: ["Ingress", "Egress"]
---
apiVersion: networking.k8s.io/v1
kind: NetworkPolicy
metadata: { name: allow-dns, namespace: payments }
spec:
  podSelector: {}
  policyTypes: ["Egress"]
  egress:
  - to:
    - namespaceSelector:
        matchLabels: { kubernetes.io/metadata.name: kube-system }
      podSelector:
        matchLabels: { k8s-app: kube-dns }
    ports:
    - { protocol: UDP, port: 53 }
    - { protocol: TCP, port: 53 }
```

> **Follow-up trap:** "DNS works on most nodes but fails on some after default-deny." If NodeLocal DNSCache is used, pods talk to a link-local IP (169.254.20.10) on the node, not to CoreDNS pods. Allow egress to that via `ipBlock`. Also, TCP/53 is needed for large responses.

### Q55. What is the difference between these two NetworkPolicy `from` blocks?
**Level:** Advanced

**A single list item containing both `namespaceSelector` and `podSelector` means AND (pods with that label *in* those namespaces). Two separate list items means OR (any pod in those namespaces, *or* matching pods in the policy's own namespace).**

```yaml
# AND: frontend pods in the web namespace
- from:
  - namespaceSelector: { matchLabels: { team: web } }
    podSelector: { matchLabels: { app: frontend } }

# OR: ALL pods in team=web namespaces, OR frontend pods in THIS namespace
- from:
  - namespaceSelector: { matchLabels: { team: web } }
  - podSelector: { matchLabels: { app: frontend } }
```

One YAML dash is the difference between a tight rule and a wide-open one.

> **Follow-up trap:** "`podSelector` alone in `from` — which namespace?" Only the policy's own namespace. To match pods in *any* namespace, use `namespaceSelector: {}` together with `podSelector` in the same item.

### Q56. What can't standard NetworkPolicy do, and what fills the gaps?
**Level:** Advanced

**No explicit deny rules, no priorities, no cluster-wide policies, no L7 (HTTP path/method), no FQDN-based egress, no logging, and no targeting of Services (only pods/CIDRs). CNI-specific CRDs (CiliumNetworkPolicy, Calico GlobalNetworkPolicy) or a service mesh AuthorizationPolicy fill these.**

- Cilium: L7 HTTP/gRPC/Kafka rules, `toFQDNs` (DNS-aware egress), cluster-wide policies, Hubble flow logs.
- Calico: ordered policies with Deny/Log, GlobalNetworkPolicy, host endpoint protection.
- Upstream: the SIG-Network policy API project (AdminNetworkPolicy / BaselineAdminNetworkPolicy, being consolidated into ClusterNetworkPolicy) adds cluster-admin tier policies with deny. It is alpha, as out-of-tree CRDs.

```yaml
apiVersion: cilium.io/v2
kind: CiliumNetworkPolicy
metadata: { name: allow-github-only, namespace: ci }
spec:
  endpointSelector: { matchLabels: { app: runner } }
  egress:
  - toEndpoints:
    - matchLabels: { "k8s:io.kubernetes.pod.namespace": kube-system, k8s-app: kube-dns }
    toPorts:
    - ports: [{ port: "53", protocol: ANY }]
      rules: { dns: [{ matchPattern: "*" }] }
  - toFQDNs: [{ matchName: "github.com" }, { matchPattern: "*.githubusercontent.com" }]
```

> **Follow-up trap:** "Why can't I just use an ipBlock for an external SaaS?" Cloud SaaS IPs change constantly. You need FQDN policies (Cilium/Calico Enterprise), an egress gateway/proxy, or a mesh egress gateway.

### Q57. Compare the major CNI plugins.
**Level:** Intermediate

**The choice is between overlay vs VPC-native IPs, iptables vs eBPF datapath, and what policy/observability features you get.**

| CNI | Pod IPs | Datapath | Highlights |
|---|---|---|---|
| **AWS VPC CNI** | Real VPC IPs from node ENIs | Native VPC routing | No overlay; SGs for pods; NetworkPolicy via its eBPF agent; IP exhaustion risk |
| **Azure CNI (node subnet / pod subnet)** | VNet IPs | Native VNet | Pods directly addressable; heavy IP planning |
| **Azure CNI Overlay** | Private overlay CIDR | Overlay | Saves VNet IPs; recommended default for most AKS |
| **Azure CNI powered by Cilium** | Overlay or VNet | eBPF | Cilium dataplane, policy, and performance on AKS |
| **Calico** | Overlay (VXLAN/IPIP) or BGP-routed | iptables, nftables or eBPF | Mature policy, BGP peering, used for policy on top of VPC CNI |
| **Cilium** | Overlay or native | eBPF | kube-proxy replacement, L7 policy, Hubble, mesh, ClusterMesh |
| **Flannel** | Overlay | Simple | No NetworkPolicy enforcement on its own |

> **Follow-up trap:** "Can you run Cilium on EKS?" Yes, either in chaining mode on top of the VPC CNI (VPC IPAM, Cilium policy/observability) or as the full CNI with ENI/cluster-pool IPAM. In full mode you take over support that AWS would otherwise give for the VPC CNI add-on.

### Q58. EKS: pods are Pending with "Too many pods" or IPs are exhausted. Explain and fix.
**Level:** Advanced

**With the AWS VPC CNI, each pod consumes a real VPC IP from secondary IPs on the node's ENIs. The instance type's ENI × IPs-per-ENI limit sets `maxPods`, and the subnet size limits the whole cluster.**

Fixes:
1. **Prefix delegation** (`ENABLE_PREFIX_DELEGATION=true`): assigns /28 prefixes per ENI slot, giving roughly 16× more IPs per node. It needs contiguous /28 free blocks in the subnet (fragmentation can break it).
2. **Custom networking** with a secondary VPC CIDR (e.g. 100.64.0.0/16) via `ENIConfig` per AZ, so pods use a different, bigger range than nodes.
3. Tune warm pools: `WARM_IP_TARGET` / `MINIMUM_IP_TARGET` instead of a whole warm ENI per node.
4. IPv6 clusters (effectively no exhaustion).
5. Set `maxPods` correctly in the node bootstrap/Karpenter config when changing modes.

```bash
kubectl set env daemonset aws-node -n kube-system ENABLE_PREFIX_DELEGATION=true WARM_PREFIX_TARGET=1
kubectl get node -o jsonpath='{.items[*].status.allocatable.pods}'
```

> **Follow-up trap:** "We enabled prefix delegation and existing nodes still show max pods 29." `maxPods` is set at node bootstrap. Existing nodes must be replaced. Also, a t3.medium-type instance hitting 110 pods may run out of CPU/memory long before IPs. Max pods is not a capacity plan.

### Q59. Explain the networking options in AKS.
**Level:** Intermediate

**kubenet (legacy, being retired: pods on a private CIDR with UDRs), Azure CNI node subnet (pods take VNet IPs pre-allocated per node), Azure CNI with dynamic pod subnet allocation, Azure CNI Overlay (pods on a private overlay CIDR, which saves VNet space), and Azure CNI powered by Cilium (eBPF dataplane over overlay or VNet). You can also bring your own CNI.**

Network policy engines: Azure Network Policy Manager, Calico, or Cilium (with the Cilium dataplane).

> **Follow-up trap:** "With Overlay, can on-prem reach pod IPs directly?" No. Pod IPs aren't routable in the VNet; traffic leaving the cluster is SNATed to the node IP. If external systems must reach pods directly, use VNet-routable pod IPs (node subnet or pod subnet) or expose via Services/Gateways.

### Q60. kube-proxy iptables vs IPVS vs nftables vs eBPF — what's the difference?
**Level:** Advanced

**kube-proxy turns Services into packet-forwarding rules. iptables mode uses sequential rule chains (O(n) updates, and big rule sets slow everything down at large scale). IPVS uses kernel hash tables with real LB algorithms. nftables mode (GA in 1.33) is the modern successor with incremental updates. eBPF datapaths (Cilium kube-proxy replacement) remove kube-proxy entirely and do service lookup in BPF maps at the socket/TC level.**

| Mode | Lookup | Scale behavior | Notes |
|---|---|---|---|
| iptables | Linear chains, random probability per endpoint | Rule sync slows with 10k+ services | Still the most common default |
| IPVS | Hash table | Good at scale; rr, lc, sh algorithms | Upstream has deprecated IPVS mode (1.35) in favor of nftables |
| nftables | Maps/sets | Fast incremental updates | Requires a newer kernel; the future default |
| eBPF (Cilium) | BPF maps | Best at scale, socket-level LB, DSR, Maglev | kube-proxy not deployed at all |

```bash
kubectl -n kube-system get cm kube-proxy -o yaml | grep mode
iptables-save | grep KUBE-SVC | head
```

> **Follow-up trap:** "Why can't I ping a ClusterIP?" A ClusterIP is a virtual IP that only exists as NAT/forwarding rules for the defined ports and protocols. Nothing answers ICMP. Test with `curl` or `nc` on the service port instead.

### Q61. Explain `externalTrafficPolicy`, `internalTrafficPolicy`, and topology-aware routing.
**Level:** Advanced

**`externalTrafficPolicy: Cluster` (default) lets any node forward to any pod (an extra hop, and the client source IP is SNATed away). `Local` only routes to pods on the receiving node, which preserves the client IP and avoids the hop, but nodes without pods fail LB health checks and load can be uneven. `internalTrafficPolicy: Local` does the same for in-cluster traffic. `trafficDistribution: PreferClose` prefers same-zone endpoints to cut cross-AZ latency and cost.**

```yaml
apiVersion: v1
kind: Service
metadata: { name: api }
spec:
  type: LoadBalancer
  externalTrafficPolicy: Local
  trafficDistribution: PreferClose
  selector: { app: api }
  ports: [{ port: 443, targetPort: 8443 }]
```

On EKS with the AWS Load Balancer Controller, IP target mode (`service.beta.kubernetes.io/aws-load-balancer-nlb-target-type: ip`) sends LB traffic straight to pod IPs, which bypasses this hop entirely.

> **Follow-up trap:** "We set `Local` and some pods get 3× more traffic." The LB balances across *nodes*, not pods. A node with 3 pods gets the same share as a node with 1. Spread pods evenly (topology spread) or use IP-target LBs.

### Q62. Explain CoreDNS, `ndots:5`, and why external DNS lookups are slow from pods.
**Level:** Advanced

**A pod's `/etc/resolv.conf` has search domains (`<ns>.svc.cluster.local`, `svc.cluster.local`, `cluster.local`, plus the node's) and `options ndots:5`. Any name with fewer than 5 dots is first tried with every search suffix. So `api.stripe.com` produces 4–5 failed queries (times two for A and AAAA) before the real lookup.**

```text
search payments.svc.cluster.local svc.cluster.local cluster.local eu-west-1.compute.internal
nameserver 10.100.0.10
options ndots:5
```

Fixes:
- Use FQDNs with a trailing dot: `api.stripe.com.`
- Lower ndots per pod:
```yaml
spec:
  dnsConfig:
    options:
    - { name: ndots, value: "2" }
```
- **NodeLocal DNSCache** (a node-level cache that also avoids conntrack issues).
- Scale CoreDNS (replicas or cluster-proportional-autoscaler), and enable the `autopath` plugin carefully (it needs `pods verified`, which costs memory).

Intermittent 5s DNS timeouts are classically the **conntrack race on UDP** with parallel A/AAAA queries from the same socket. Mitigate with NodeLocal DNSCache, `single-request-reopen` (glibc), or TCP for DNS.

> **Follow-up trap:** "Why is the default 5 at all?" So that any partial in-cluster name (up to `svc.ns.svc.cluster`, 4 dots) goes through the search list first. If you lower ndots to 1, `myservice.mynamespace` (1 dot) is tried as an absolute external name first: one wasted upstream query, then it still resolves via the search list. ndots 2 is a common compromise for apps that use `service.namespace` names.

### Q63. "Pod A can't reach Pod B." Walk through your debugging.
**Level:** Advanced

**Go layer by layer: DNS, then Service/Endpoints, then pod IP direct, then NetworkPolicy, then node/CNI and cloud security groups, then the app itself (listening address, port, readiness).**

```bash
# 1. DNS
kubectl exec -it a -- nslookup b.ns-b.svc.cluster.local
# 2. Service has endpoints? (empty => selector mismatch or pods not Ready)
kubectl get svc b -n ns-b -o wide
kubectl get endpointslices -n ns-b -l kubernetes.io/service-name=b
# 3. Hit the pod IP directly (bypasses Service/kube-proxy)
kubectl exec -it a -- curl -sv http://<podIP>:8080/healthz
# 4. Hit the Service
kubectl exec -it a -- curl -sv http://b.ns-b:80
# 5. App listening on 0.0.0.0, not 127.0.0.1? Right targetPort?
kubectl debug -it b --image=nicolaka/netshoot --target=b -- ss -lntp
# 6. NetworkPolicies on BOTH sides (egress of A, ingress of B)
kubectl get netpol -n ns-a; kubectl get netpol -n ns-b
# 7. Cross-node only? => CNI/overlay/SG issue
kubectl get pods -o wide   # same node works, different node fails?
hubble observe --from-pod ns-a/a --to-pod ns-b/b    # Cilium
```

Classic root causes: selector/label mismatch (empty endpoints); `targetPort` wrong or named port mismatch; app bound to localhost; readiness failing; NetworkPolicy egress missing; on EKS, security groups for pods or node SG blocking the port; MTU mismatch with overlays (small requests work, large ones hang); mesh mTLS STRICT with a non-meshed client.

> **Follow-up trap:** "Pod IP works, Service name doesn't." That's DNS or Service/kube-proxy, not the CNI: check CoreDNS health, the Service's port vs targetPort, and whether kube-proxy (or the Cilium agent) is running on the source node.

### Q64. Ingress vs Gateway API — why is the industry moving to Gateway API?
**Level:** Intermediate

**Ingress is a minimal L7 HTTP API where everything beyond host/path routing lives in controller-specific annotations. Gateway API (GA since v1.0) is a role-oriented, portable, expressive replacement: GatewayClass (infra provider), Gateway (platform team: listeners, TLS), and Routes (app teams: HTTPRoute, GRPCRoute, TLSRoute, TCPRoute), with native header matching, traffic weighting, and cross-namespace delegation.**

```yaml
apiVersion: gateway.networking.k8s.io/v1
kind: Gateway
metadata: { name: public, namespace: infra }
spec:
  gatewayClassName: istio          # or aws-alb / azure-alb (AGC) / cilium / envoy-gateway / nginx
  listeners:
  - name: https
    protocol: HTTPS
    port: 443
    hostname: "*.example.com"
    tls:
      certificateRefs: [{ name: wildcard-tls }]
    allowedRoutes:
      namespaces:
        from: Selector
        selector: { matchLabels: { gateway-access: "true" } }
---
apiVersion: gateway.networking.k8s.io/v1
kind: HTTPRoute
metadata: { name: api, namespace: payments }
spec:
  parentRefs: [{ name: public, namespace: infra }]
  hostnames: ["api.example.com"]
  rules:
  - matches: [{ path: { type: PathPrefix, value: /v2 } }]
    backendRefs:
    - { name: api-v2, port: 80, weight: 90 }
    - { name: api-v3, port: 80, weight: 10 }
```

Context for 2026: the community **ingress-nginx** controller was retired (best-effort maintenance ended March 2026), which pushed many teams to migrate to Gateway API implementations (or other Ingress controllers). The Ingress API itself is frozen but not removed.

> **Follow-up trap:** "Is Ingress deprecated?" The Ingress *API* is stable and frozen, not removed. What was retired is the *ingress-nginx project*. Don't confuse the two. Migration tooling such as `ingress2gateway` helps translate.

### Q65. How does Gateway API handle cross-namespace references safely?
**Level:** Advanced

**Route-to-Gateway attachment is controlled by the Gateway's `allowedRoutes`. Route-to-backend (or Gateway-to-Secret) references across namespaces require a `ReferenceGrant` in the *target* namespace, so the owner of the target opts in.**

```yaml
apiVersion: gateway.networking.k8s.io/v1beta1
kind: ReferenceGrant
metadata: { name: allow-infra-gw-to-certs, namespace: certs }
spec:
  from:
  - { group: gateway.networking.k8s.io, kind: Gateway, namespace: infra }
  to:
  - { group: "", kind: Secret }
```

For service mesh (east-west traffic), the **GAMMA** initiative lets HTTPRoutes attach to a `Service` as `parentRef`, which Istio, Linkerd, and Cilium implement.

> **Follow-up trap:** "HTTPRoute applied, no traffic, no error." Check `kubectl describe httproute`: status `Accepted: False` with reason `NotAllowedByListeners` (allowedRoutes namespace mismatch) or `ResolvedRefs: False` with `RefNotPermitted` (missing ReferenceGrant). Gateway API surfaces errors in status, not as API rejections.

---

## 8. Extensibility (CRDs, Operators, Controllers)

### Q66. What is a CRD and what makes a good one?
**Level:** Intermediate

**A CustomResourceDefinition registers a new API type with the API server, which stores, validates, and serves it like a built-in object. A good CRD has a structural OpenAPI schema, CEL validation rules, a status subresource, and a versioning/conversion strategy.**

```yaml
apiVersion: apiextensions.k8s.io/v1
kind: CustomResourceDefinition
metadata: { name: databases.platform.example.com }
spec:
  group: platform.example.com
  scope: Namespaced
  names: { kind: Database, plural: databases, singular: database, shortNames: [db] }
  versions:
  - name: v1
    served: true
    storage: true                 # exactly ONE version is the storage version
    subresources: { status: {} }
    additionalPrinterColumns:
    - { name: Ready, type: string, jsonPath: ".status.conditions[?(@.type=='Ready')].status" }
    schema:
      openAPIV3Schema:
        type: object
        properties:
          spec:
            type: object
            required: [engine, sizeGb]
            properties:
              engine: { type: string, enum: [postgres, mysql] }
              sizeGb: { type: integer, minimum: 10 }
            x-kubernetes-validations:
            - rule: "self.sizeGb <= 1000 || self.engine == 'postgres'"
              message: "mysql limited to 1000 GB"
            - rule: "self.engine == oldSelf.engine"
              message: "engine is immutable"
```

Multiple versions need a **conversion webhook** (unless the schemas are identical, in which case the default `None` strategy works).

> **Follow-up trap:** "I deleted a CRD — what happened to the custom resources?" They are **all deleted** with it (cascading). Deleting a CRD like `certificates.cert-manager.io` or Argo CD's `applications` by accident is a major outage. Protect CRDs (e.g. Helm `keep` policy, admission rules, and backups).

### Q67. Explain the controller reconcile loop. Why "level-triggered"?
**Level:** Advanced

**A controller watches resources through informers (a local cache fed by list+watch), enqueues object keys into a rate-limited work queue, and a `Reconcile(key)` function compares desired state (spec) with actual state, takes action, and updates status. It's level-triggered: it acts on the current state, not on the event that happened, so missed events, restarts, and duplicates are harmless.**

Design rules:
- Reconcile must be **idempotent**. It can run many times for the same object.
- Never assume the event type. Re-read state from the cache and reconcile it.
- Return `requeue`/`RequeueAfter` for polling external systems. Errors get exponential backoff.
- Periodic resync catches drift that produces no events.
- Leader election (Lease objects) for HA replicas, so only one reconciles at a time.

```go
func (r *DatabaseReconciler) Reconcile(ctx context.Context, req ctrl.Request) (ctrl.Result, error) {
    var db platformv1.Database
    if err := r.Get(ctx, req.NamespacedName, &db); err != nil {
        return ctrl.Result{}, client.IgnoreNotFound(err)
    }
    // ensure finalizer, compare desired vs actual, create/update children with ownerRefs
    // update db.Status.Conditions and db.Status.ObservedGeneration = db.Generation
    return ctrl.Result{RequeueAfter: 5 * time.Minute}, nil
}
```

> **Follow-up trap:** "Why not just react to the create event and call the cloud API?" Edge-triggered logic breaks when the controller is down during the event, when the external call fails halfway, or when someone changes the resource out of band. Level-triggered reconciliation converges no matter what happened in between.

### Q68. A namespace is stuck in `Terminating`. Why, and how do you fix it properly?
**Level:** Advanced

**Something inside still has a finalizer that no controller is removing, or an aggregated API (APIService) is unavailable so the namespace controller can't list all resource types. Fix the cause rather than force-removing finalizers.**

```bash
kubectl get ns stuck -o json | jq '.status.conditions'
# NamespaceDeletionDiscoveryFailure => broken APIService
kubectl get apiservice | grep False
# NamespaceContentRemaining / NamespaceFinalizersRemaining => list what's left:
kubectl api-resources --verbs=list --namespaced -o name \
  | xargs -n1 kubectl get -n stuck --ignore-not-found --show-kind
kubectl get <res> -n stuck -o jsonpath='{.metadata.finalizers}'
```

Finalizers exist to clean up external things (cloud LBs, PVs, DNS records). Removing them by hand (`kubectl patch ... -p '{"metadata":{"finalizers":null}}' --type=merge`) **orphans** those external resources.

Garbage collection: `ownerReferences` make children get deleted with parents. Propagation policies are `Background` (default), `Foreground` (children first, with the `foregroundDeletion` finalizer), and `Orphan`.

> **Follow-up trap:** "The controller that owns the finalizer was uninstalled first." This is the most common cause: e.g. uninstalling the AWS Load Balancer Controller before deleting Ingresses leaves Ingresses stuck *and* ALBs orphaned. Deletion order matters, so delete CRs before their operator.

### Q69. What are `generation`, `observedGeneration`, and conditions used for?
**Level:** Advanced

**`metadata.generation` increments on every spec change. A controller writes `status.observedGeneration` when it has processed that generation. If they differ, the status is stale. Conditions (`type`, `status`, `reason`, `message`, `lastTransitionTime`) are the standard way to report state.**

This is how `kubectl rollout status`, Argo CD health checks, Helm `--wait` (kstatus), and Flux decide whether a resource is actually reconciled, not just accepted.

> **Follow-up trap:** "Why must status be a subresource?" With `/status` enabled, users updating spec can't overwrite status, controllers updating status don't bump generation, and RBAC can separate who writes spec vs status.

### Q70. When should you write an Operator, and when shouldn't you?
**Level:** Intermediate

**Write an operator when you must encode operational knowledge that needs continuous reconciliation: stateful lifecycle (backups, failover, upgrades), or a platform API that abstracts many resources. Don't write one for things Helm/Kustomize templating, a CronJob, or an existing operator already covers.**

Tooling: Kubebuilder / Operator SDK (Go, controller-runtime), plus Kopf (Python), Java Operator SDK, or Crossplane compositions for infra-as-APIs without writing code.

Operator maturity: install, then upgrades, then full lifecycle (backup/restore), then deep insights, then autopilot (auto-tuning and healing).

> **Follow-up trap:** "What's the operational cost?" You now own a distributed system: RBAC scope (operators often run cluster-wide with broad permissions), CRD version upgrades and conversion, webhooks that can block the API, and an on-call burden. Prefer mature community operators (CloudNativePG, Strimzi, cert-manager) over home-grown ones.

---

## 9. Control Plane, etcd & Upgrades

### Q71. What happens, component by component, when you run `kubectl apply -f deployment.yaml`?
**Level:** Intermediate

**kubectl sends the object to the API server (authn, authz, admission), which persists it in etcd. The Deployment controller creates a ReplicaSet, the ReplicaSet controller creates Pods, the scheduler binds each Pod to a node, and the kubelet on that node pulls images and starts containers via the CRI runtime. Then the CNI wires networking, probes run, and EndpointSlices get the pod IP once it's Ready.**

```
kubectl -> kube-apiserver -> etcd
             ^ watch
  controller-manager (Deployment -> ReplicaSet -> Pods)
  kube-scheduler     (Pod.spec.nodeName = node-3)
  kubelet@node-3     -> containerd (CRI) -> runc ; CNI ADD ; CSI mount
  EndpointSlice controller -> kube-proxy / eBPF on every node
```

Everything communicates only through the API server. No component talks to etcd except the API server.

> **Follow-up trap:** "Is `kubectl apply` client-side or server-side?" Default `apply` is client-side (the last-applied annotation, three-way merge in kubectl). `--server-side` uses field managers and conflict detection. GitOps tools and Helm 4 now default to or prefer server-side apply.

### Q72. Explain etcd quorum. Why 3 or 5 members, never 4?
**Level:** Intermediate

**etcd uses Raft. Writes need a majority (quorum = floor(n/2)+1). 3 members tolerate 1 failure, 5 tolerate 2. 4 members still only tolerate 1 failure (quorum is 3), while adding more write latency and another failure point, so even numbers buy nothing.**

| Members | Quorum | Failures tolerated |
|---|---|---|
| 1 | 1 | 0 |
| 3 | 2 | 1 |
| 4 | 3 | 1 |
| 5 | 3 | 2 |
| 7 | 4 | 3 (rarely worth the write latency) |

Lose quorum and etcd becomes **read-only** for consistent reads/writes, so the API server can't write: no new pods, no scaling, no updates. Running workloads keep running.

> **Follow-up trap:** "We span 3 members across 2 AZs (2+1). Is that HA?" Losing the AZ with 2 members loses quorum. Spread across **3 failure domains** (1 per AZ).

### Q73. How do you back up and restore etcd?
**Level:** Advanced

**Take periodic snapshots with `etcdctl snapshot save` against one healthy member. Restore with `etcdutl snapshot restore` into a fresh data directory on *every* member (creating a new cluster), with the API servers stopped. Then start etcd and the API servers.**

```bash
# Backup (kubeadm cluster)
ETCDCTL_API=3 etcdctl --endpoints=https://127.0.0.1:2379 \
  --cacert=/etc/kubernetes/pki/etcd/ca.crt \
  --cert=/etc/kubernetes/pki/etcd/server.crt \
  --key=/etc/kubernetes/pki/etcd/server.key \
  snapshot save /backup/etcd-$(date +%F-%H%M).db
etcdutl snapshot status /backup/etcd-2026-11-27-0300.db -w table

# Restore (each member, with its own name/peer URL)
etcdutl snapshot restore /backup/etcd-2026-11-27-0300.db \
  --data-dir /var/lib/etcd-restored \
  --name cp1 --initial-advertise-peer-urls https://10.0.0.11:2380 \
  --initial-cluster cp1=https://10.0.0.11:2380,cp2=https://10.0.0.12:2380,cp3=https://10.0.0.13:2380
# point the etcd static pod manifest hostPath at /var/lib/etcd-restored, restart kubelet
```

`etcdctl snapshot restore` is deprecated in favor of `etcdutl` (etcd 3.5+).

> **Follow-up trap:** "We're on EKS/AKS — how do we back up etcd?" You can't. The provider manages etcd. You back up **Kubernetes objects and volumes** (Velero, or AKS Backup / AWS Backup for EKS), and treat Git (GitOps) as the source of truth so you can rebuild the cluster. Also: an etcd backup does not include PV data.

### Q74. etcd is slow or the API server reports "database space exceeded". What do you do?
**Level:** Advanced

**etcd is extremely sensitive to disk fsync latency (it wants p99 WAL fsync under ~10ms, so use SSDs and dedicated disks). "mvcc: database space exceeded" means the backend hit its quota (default 2 GiB, recommended max 8 GiB), raising a `NOSPACE` alarm that makes the cluster read-only. Fix it with compaction, then defragmentation, then disarming the alarm.**

```bash
etcdctl endpoint status -w table          # DB size, leader, raft index
rev=$(etcdctl endpoint status -w json | jq '.[0].Status.header.revision')
etcdctl compaction $rev
etcdctl defrag --endpoints=<one member at a time>   # blocks that member while running
etcdctl alarm disarm
```

Root causes of growth: huge numbers of Events, giant ConfigMaps/Secrets (e.g. Helm release secrets with many revisions, so set `--history-max`), and runaway CRs from a buggy controller.

Key metrics: `etcd_disk_wal_fsync_duration_seconds`, `etcd_disk_backend_commit_duration_seconds`, `etcd_server_leader_changes_seen_total`, `etcd_mvcc_db_total_size_in_bytes`.

> **Follow-up trap:** "Frequent leader elections." Usually disk latency or network latency between members (cross-region etcd is a bad idea), or a noisy neighbor on the same disk. Raising the heartbeat/election timeouts masks it but doesn't fix it.

### Q75. How is a highly available control plane built?
**Level:** Intermediate

**Run 3+ control plane nodes across failure domains with a load balancer in front of the API servers. etcd is either stacked (an etcd member on each control plane node, which is simpler) or external (a separate etcd cluster, which isolates failures). The scheduler and controller-manager run active/passive via leader election on Lease objects. The API servers are active/active.**

```bash
kubectl get lease -n kube-system kube-scheduler kube-controller-manager
kubeadm init --control-plane-endpoint "k8s-api.internal:6443" --upload-certs
kubeadm join k8s-api.internal:6443 --control-plane --certificate-key <key> ...
```

> **Follow-up trap:** "Kubeadm cluster suddenly says `x509: certificate has expired`." kubeadm-issued certs are valid for 1 year and get renewed on `kubeadm upgrade`. If you never upgrade, they expire. Run `kubeadm certs check-expiration` and `kubeadm certs renew all`, then restart the static pods. Managed services rotate these for you.

### Q76. The control plane is completely down. What still works?
**Level:** Intermediate

**Running pods keep running and serving traffic. The kubelet restarts crashed containers locally, and existing Service rules on nodes keep forwarding. But nothing is reconciled: no scheduling, no rescheduling from failed nodes, no scaling, no new deployments, no endpoint updates when pods die, and no API-based discovery or token refresh beyond cached values.**

> **Follow-up trap:** "So is a control plane outage harmless?" No. Endpoints go stale. If a node dies during the outage, its pods stay in Service endpoints and receive traffic that fails. Projected SA tokens and anything needing the API (operators, cert renewals, webhooks) degrade over time.

### Q77. How do you upgrade a Kubernetes cluster safely?
**Level:** Advanced

**One minor version at a time: read the changelog and remove deprecated APIs first, back up, upgrade the control plane, then add-ons (CNI, CoreDNS, kube-proxy, CSI, ingress/mesh, operators) to compatible versions, then node pools (surge or blue/green), validating at each step.**

Pre-flight:
1. Check deprecated/removed API usage (Q79).
2. Verify add-on and operator compatibility matrices (Istio, Karpenter, cert-manager, ArgoCD, the CSI drivers).
3. PDBs sane (no `ALLOWED DISRUPTIONS 0`), replicas ≥ 2.
4. Upgrade the non-prod cluster first and soak.

```bash
# kubeadm
kubeadm upgrade plan
kubeadm upgrade apply v1.35.x        # first control plane
kubeadm upgrade node                 # other CPs, then each worker (drain, upgrade kubelet, uncordon)

# EKS
aws eks update-cluster-version --name prod --kubernetes-version 1.35
aws eks update-nodegroup-version --cluster-name prod --nodegroup-name ng-1   # or Karpenter drift via AMI alias
# AKS
az aks upgrade -g rg -n aks --kubernetes-version 1.35.x --control-plane-only
az aks nodepool upgrade -g rg --cluster-name aks -n np1 --kubernetes-version 1.35.x --max-surge 33%
```

Alternative for high risk: **blue/green clusters**: build a new cluster on the new version, deploy via GitOps, and shift traffic (DNS/Global LB). Rollback = shift back.

> **Follow-up trap:** "Can I roll back a control plane upgrade?" On EKS/AKS, no. Control plane upgrades are one-way. That's why non-prod rehearsal and blue/green cluster strategies exist. Node pools can be rolled back by recreating them on the old version (within skew limits).

### Q78. What is the Kubernetes version skew policy?
**Level:** Intermediate

**In HA, kube-apiservers may differ by at most 1 minor. kube-controller-manager, kube-scheduler, and cloud-controller-manager may be up to 1 minor *older* than the API server (never newer). kubelet and kube-proxy may be up to 3 minors older (since 1.28; it was 2 before), never newer. kubectl is supported within ±1 minor of the API server.**

That's why the control plane goes first and nodes follow, and why you can't jump from 1.31 to 1.34 in one hop: you go 1.31 → 1.32 → 1.33 → 1.34, with nodes upgraded within the 3-minor window.

> **Follow-up trap:** "Can nodes run a newer kubelet than the API server?" No, never. If you bake a new AMI with a newer kubelet before upgrading the control plane, nodes may fail to register or behave unpredictably.

### Q79. How do you find and fix deprecated or removed APIs before an upgrade?
**Level:** Advanced

**Scan manifests/charts in Git (pluto, kubent, kubeconform with the target schema), check what clients actually call (the `apiserver_requested_deprecated_apis` metric and audit logs), and use provider tools (EKS cluster upgrade insights, AKS deprecated API detection). Then migrate manifests to the new `apiVersion`.**

```bash
pluto detect-files -d ./manifests --target-versions k8s=v1.35.0
pluto detect-helm -o wide
kubectl get --raw /metrics | grep apiserver_requested_deprecated_apis
aws eks list-insights --cluster-name prod --filter categories=UPGRADE_READINESS
```

Historical removals to know: `extensions/v1beta1` Ingress (1.22), `policy/v1beta1` PodSecurityPolicy (1.25), `batch/v1beta1` CronJob (1.25), `autoscaling/v2beta2` HPA (1.26), `flowcontrol.apiserver.k8s.io/v1beta2` (1.29).

> **Follow-up trap:** "The objects in etcd use the old version — are they broken after upgrade?" No. Stored objects are converted by the API server and readable via the new version. What breaks is **clients and manifests** still requesting the removed version, especially Helm release metadata: `helm upgrade` fails because the stored release manifest references a removed API. Fix with the `helm-mapkubeapis` plugin.

### Q80. What is API Priority and Fairness, and why do clusters get `429 Too Many Requests`?
**Level:** Advanced

**APF (GA in 1.29) classifies API requests into FlowSchemas and PriorityLevelConfigurations. Each level gets a share of the API server's concurrency, with fair queuing between flows, so a misbehaving client (a buggy operator doing tight-loop LISTs) can't starve the kubelets or the controllers. When a level's queues are full, requests get 429.**

```bash
kubectl get flowschemas
kubectl get prioritylevelconfigurations
kubectl get --raw /debug/api_priority_and_fairness/dump_priority_levels
# metrics: apiserver_flowcontrol_rejected_requests_total, apiserver_flowcontrol_current_inqueue_requests
```

> **Follow-up trap:** "Our CI tool is getting 429s. Should we raise the API server's max-inflight?" First find the noisy client (audit logs, the APF metrics by flow_schema). Usually it's unpaginated LISTs without informers. You can give that client its own FlowSchema to isolate it. On managed clusters, you can't tune max-inflight anyway.

---

## 10. Managed Kubernetes, Multi-tenancy, Cost & kubeconfig

### Q81. EKS vs AKS vs self-managed Kubernetes — compare them.
**Level:** Intermediate

**Managed services run and upgrade the control plane and etcd for you and integrate cloud IAM, networking, and load balancers. Self-managed (kubeadm, Talos, Rancher/RKE2, Cluster API) gives full control (API server flags, etcd access) at the cost of owning HA, backups, certs, and upgrades.**

| | EKS | AKS | Self-managed |
|---|---|---|---|
| Control plane cost | Hourly per cluster; much higher in extended support | Free tier (no SLA), Standard (SLA, paid), Premium (LTS) | Your VMs |
| Identity | IAM via access entries; Pod Identity / IRSA | Entra ID + Azure RBAC; Workload Identity | OIDC/certs, your choice |
| Default CNI | AWS VPC CNI | Azure CNI (Overlay recommended) / Cilium | Any |
| Node provisioning | Managed node groups, Karpenter, Fargate, **EKS Auto Mode** | VMSS node pools, **Node Auto Provisioning** (Karpenter-based), **AKS Automatic** | Your automation |
| Version support | ~14 months standard + 12 months extended | ~12 months; LTS (2 years) on Premium | As long as you patch |
| Upgrades | CP one-click/API; nodes separate | Auto-upgrade channels, planned maintenance windows, node image channels | kubeadm/CAPI |
| etcd access | No | No | Yes |

> **Follow-up trap:** "Is the managed control plane 'free of responsibility'?" No. Shared responsibility: you still own node OS patching (unless using Auto Mode/managed node images with auto-upgrade), add-on versions, upgrades (EKS will auto-upgrade you after extended support ends), RBAC, network policies, and workload security.

### Q82. What is EKS Auto Mode and AKS Automatic, and what's the trade-off?
**Level:** Intermediate

**Both are "more managed" offerings that operate the data plane too. EKS Auto Mode runs Karpenter-based compute, the VPC CNI, EBS CSI, the load balancer controller, and Pod Identity as AWS-managed components, on Bottlerocket-based nodes with a limited node lifetime (21-day max). AKS Automatic is a preconfigured AKS with Node Auto Provisioning, Cilium, Workload Identity, safeguards (policy), and auto-upgrades on by default.**

Trade-off: far less undifferentiated operation work, but less flexibility. No custom AMIs/SSH-tinkered nodes, opinionated defaults, add-on versions controlled by the provider, and some additional per-node management fee.

> **Follow-up trap:** "Auto Mode replaced my nodes over the weekend." That's by design. Nodes have a max lifetime and get replaced for patching. Your workloads must tolerate disruption (PDBs, replicas, graceful shutdown). Use NodePool disruption budgets to control when.

### Q83. AKS: system vs user node pools, and how do AKS upgrades work?
**Level:** Intermediate

**System pools host critical add-ons (CoreDNS, metrics-server, konnectivity) and must exist (at least one, Linux). User pools run applications. Taint the system pool with `CriticalAddonsOnly=true:NoSchedule` so apps don't land there.**

Upgrade levers:
- **Auto-upgrade channel:** `none`, `patch`, `stable`, `rapid`, `node-image`.
- **Node OS auto-upgrade channel:** `NodeImage`, `SecurityPatch`, `Unmanaged`, `None`.
- **Planned maintenance** windows (`aksManagedAutoUpgradeSchedule`, `aksManagedNodeOSUpgradeSchedule`).
- `--max-surge` per pool (extra nodes during upgrade), `--drain-timeout`, and `--node-soak-duration`.

> **Follow-up trap:** "Upgrade stuck/failed on one pool." Same PDB issue as EKS: an eviction blocked by a zero-allowed PDB. Also check quota (surge nodes need vCPU quota and subnet IPs; with Azure CNI node subnet, surge needs extra IPs for all the new pods too).

### Q84. How do you design multi-tenancy in Kubernetes?
**Level:** Advanced

**Decide soft vs hard isolation. Soft multi-tenancy (trusted internal teams) uses namespace-per-team plus RBAC, ResourceQuota/LimitRange, default-deny NetworkPolicy, PSA restricted, admission policies, and optionally dedicated node pools. Hard multi-tenancy (untrusted tenants) needs a separate control plane: virtual clusters (vCluster) or a cluster per tenant, plus sandboxed runtimes (gVisor, Kata) if they run untrusted code.**

Namespace-as-a-service checklist per tenant namespace:
- RoleBinding to the tenant group (`edit` ClusterRole, never `admin` over RBAC unless needed).
- ResourceQuota + LimitRange.
- Default-deny NetworkPolicy + allow DNS + allow ingress controller.
- PSA `restricted`.
- Kyverno/Gatekeeper: allowed registries, no `LoadBalancer` services, required labels, no hostPath.
- Cost allocation labels (team, cost-center).
- Optional: Capsule (tenant CRD over many namespaces), Hierarchical Namespaces, or vCluster.

Shared things that break isolation: CRDs are cluster-scoped (tenants can't install their own versions), cluster-wide operators, the DNS (tenants can enumerate services), node kernel (container escapes), and noisy neighbors on disk/network IO.

> **Follow-up trap:** "Why not just give each team their own cluster?" Clean isolation but cluster sprawl: N× control plane cost, N× upgrades, N× add-ons. That's fine with strong automation (Cluster API, Terraform modules, ArgoCD ApplicationSets with a cluster generator), painful without.

### Q85. How do you reduce Kubernetes cost?
**Level:** Advanced

**Right-size requests (the biggest lever, since you pay for requested capacity), bin-pack and consolidate nodes (Karpenter), use spot for stateless/fault-tolerant workloads, use cheaper architectures (Graviton/Ampere arm64), scale non-prod to zero off-hours, cut cross-AZ and NAT data transfer, and make cost visible per team (OpenCost/Kubecost, cloud cost allocation tags/split cost allocation data).**

```bash
# find the waste: requests vs actual usage
kubectl top pods -A --sort-by=cpu
kubectl get vpa -A -o custom-columns=NS:.metadata.namespace,NAME:.metadata.name,CPU:.status.recommendation.containerRecommendations[0].target.cpu
```

Tactics:
- VPA in `Off` mode or Goldilocks for request recommendations; review quarterly.
- Karpenter `WhenEmptyOrUnderutilized` consolidation, with diversified spot instance families.
- `MostAllocated` scheduler scoring for bin-packing (self-managed).
- KEDA scale-to-zero for workers; kube-downscaler/cron for dev namespaces at night.
- Topology-aware routing and `trafficDistribution: PreferClose` to cut inter-AZ charges. VPC endpoints instead of NAT for ECR/S3.
- Delete orphaned PVs/LBs, and use gp3 instead of gp2.
- Savings Plans / Reserved Instances for the steady baseline.

> **Follow-up trap:** "We removed all CPU limits to save money — good idea?" Removing CPU *limits* avoids CFS throttling and is a common, defensible practice when requests are accurate (CPU is compressible, so contention is shared by requests). Memory limits should stay, since memory is not compressible. Cost is driven by **requests**, not limits.

### Q86. How do you run spot instances safely in Kubernetes?
**Level:** Intermediate

**Only for workloads that tolerate interruption. Diversify across many instance types and AZs, handle the 2-minute interruption notice (AWS; Azure gives ~30 seconds), and make pods shut down gracefully with replicas spread across nodes and PDBs. Keep a baseline on on-demand capacity.**

- AWS: Karpenter with an interruption SQS queue (or the AWS Node Termination Handler for node groups); `price-capacity-optimized` allocation; rebalance recommendations.
- Azure: spot node pools (`--priority Spot --eviction-policy Delete`), with taint `kubernetes.azure.com/scalesetpriority=spot:NoSchedule` that workloads must tolerate.
- Stateful sets and singletons stay on on-demand (node affinity `capacity-type: on-demand`).

> **Follow-up trap:** "terminationGracePeriodSeconds is 300 on spot — fine?" No. The instance disappears after ~2 minutes (AWS) or ~30 seconds (Azure) regardless. Graceful shutdown must finish well inside the notice window.

### Q87. Explain kubeconfig structure, contexts, and credential plugins.
**Level:** Basic

**A kubeconfig has `clusters` (API endpoint + CA), `users` (credentials), and `contexts` (cluster + user + default namespace). `current-context` picks the active one. Multiple files can be merged through the `KUBECONFIG` env var.**

```yaml
apiVersion: v1
kind: Config
clusters:
- name: prod-eks
  cluster: { server: https://ABC.gr7.eu-west-1.eks.amazonaws.com, certificate-authority-data: LS0t... }
users:
- name: prod-eks-user
  user:
    exec:                                   # short-lived token via exec plugin, no static secrets
      apiVersion: client.authentication.k8s.io/v1beta1
      command: aws
      args: ["eks", "get-token", "--cluster-name", "prod", "--region", "eu-west-1"]
contexts:
- name: prod
  context: { cluster: prod-eks, user: prod-eks-user, namespace: payments }
current-context: prod
```
```bash
aws eks update-kubeconfig --name prod --alias prod
az aks get-credentials -g rg -n aks && kubelogin convert-kubeconfig -l azurecli
export KUBECONFIG=~/.kube/config:~/.kube/staging.yaml
kubectl config get-contexts
kubectl config use-context prod
kubectl config set-context --current --namespace=payments
kubectl config view --minify --flatten > single.yaml
```

> **Follow-up trap:** "How do you avoid running a command against prod by accident?" Separate kubeconfig files per environment (not one merged file), prompt indicators (kube-ps1), read-only default roles for humans in prod with elevated access via just-in-time groups, and GitOps so humans rarely need write access at all.

### Q88. Requests, limits, QoS classes, and CPU throttling — how do they interact?
**Level:** Advanced

**Requests reserve capacity for scheduling and set the CPU share weight. Limits cap usage: CPU over the limit is throttled (CFS quota), memory over the limit is OOMKilled. The QoS class follows from them: Guaranteed (requests = limits for every container, CPU and memory), Burstable (some requests set), BestEffort (nothing set). Under node pressure, eviction order is BestEffort, then Burstable pods exceeding requests, then Guaranteed last.**

```bash
kubectl get pod api -o jsonpath='{.status.qosClass}'
# throttling evidence (cAdvisor/Prometheus):
# rate(container_cpu_cfs_throttled_periods_total[5m]) / rate(container_cpu_cfs_periods_total[5m])
```

Throttling hits multi-threaded apps hard: a 1-CPU limit with 8 threads can burn the whole 100ms quota in 12.5ms and then stall for the rest of the period, causing p99 latency spikes at "low" average CPU.

In-place pod resize (GA in 1.35) lets you change CPU/memory on running pods without a restart (per `resizePolicy`), which is useful for VPA and for startup-heavy JVMs.

> **Follow-up trap:** "Guaranteed QoS means my pod can't be OOMKilled?" Wrong. It still gets OOMKilled if it exceeds its own memory limit. Guaranteed only means it's the last to be *evicted* under node pressure and gets a favorable `oom_score_adj`. It's also required for exclusive CPU pinning with the static CPU manager policy (with integer CPU requests).
