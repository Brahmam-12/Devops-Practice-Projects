# Scenario 40: Cluster Upgrade Failures (EKS / AKS)

## Symptom
- After control plane upgrade: ArgoCD/Helm deploys fail with `no matches for kind "Ingress" in version "extensions/v1beta1"` or `resource mapping not found`
- `helm upgrade` fails: `unable to build kubernetes objects from current release manifest`
- Node group upgrade stuck for hours; EKS reports `PodEvictionFailure`; AKS `UpgradeFailed` / drain timeout
- After upgrade: pods can't resolve DNS, no pod IPs assigned, or nodes `NotReady`
- Upgrade "half done" — control plane on new version, some nodes old

---

## 1. Understand the Architecture

```
Upgrade order (one MINOR version at a time — 1.31 → 1.32 → 1.33, never skip):

  1. Pre-checks: deprecated APIs, addon compatibility, PDBs, capacity, backups
  2. Control plane (EKS/AKS managed)          ← ONE-WAY. Cannot be downgraded.
  3. Core add-ons: VPC CNI / Azure CNI, CoreDNS, kube-proxy, CSI drivers
  4. Data plane: managed node groups / node pools (surge: new node → cordon → drain old → delete)
                  Karpenter: update EC2NodeClass AMI selector → drift replaces nodes
  5. Workloads/controllers: ingress controller, cert-manager, Istio, autoscaler versions

Version skew policy:
  kubelet      ≤ kube-apiserver, up to 3 minors older (since 1.28; was 2)  — never newer
  kube-proxy   same rules as kubelet
  kubectl      ± 1 minor of apiserver
  Cluster Autoscaler must match the cluster minor version
```

**Why upgrades fail in practice:** the API server stops serving a removed API version, so anything still sending it — Helm charts, raw manifests in Git, operators, and Helm's own stored release manifest — breaks immediately after step 2, and you can't go back.

Notable removals: `extensions/v1beta1` & `networking.k8s.io/v1beta1` Ingress (1.22), PodSecurityPolicy + `policy/v1beta1` PDB + `batch/v1beta1` CronJob (1.25), `autoscaling/v2beta2` HPA (1.26), `flowcontrol.apiserver.k8s.io/v1beta2` (1.29), `v1beta3` (1.32). Also dockershim removed (1.24) and EKS stopped publishing Amazon Linux 2 AMIs from 1.33 (AL2023/Bottlerocket).

---

## 2. Identify the Failure

```bash
kubectl version                          # server vs client
kubectl get nodes -o wide                # kubelet versions per node, NotReady?
aws eks describe-update --name prod --update-id <id>      # status + errors
aws eks list-insights --cluster-name prod                  # EKS Upgrade Insights: deprecated API usage, skew
az aks show -g rg -n prod --query "{cp:kubernetesVersion,state:provisioningState,pools:agentPoolProfiles[].{n:name,v:orchestratorVersion,s:provisioningState}}"
kubectl get events -A --field-selector reason=FailedEviction
```

---

## 3. Troubleshooting Strategy

### Step 1: Find deprecated/removed APIs BEFORE upgrading

**Why:** This is the failure that can't be rolled back.

```bash
# Scan live cluster + Helm releases
kubent                                   # kube-no-trouble
pluto detect-helm -o wide --target-versions k8s=v1.33.0
pluto detect-files -d ./manifests        # scan Git repo in CI

# API server metric: who is still calling deprecated APIs
kubectl get --raw /metrics | grep apiserver_requested_deprecated_apis
```
**Output meaning:** Any hit for a version removed in the target release must be migrated first. Note: `kubectl get ingress` showing objects doesn't mean they're stored in the old version — the API server converts; what matters is what *clients* send. That's why the metric / EKS Upgrade Insights (which reads audit logs) is more reliable than scanning live objects.

---

### Step 2: Helm release stuck after upgrade

```bash
helm upgrade myapp ./chart -n prod
# Error: UPGRADE FAILED: unable to build kubernetes objects from current release manifest:
#   resource mapping not found for name: "myapp" ... kind "Ingress" in version "extensions/v1beta1"
```
**Why:** Helm diffs against the *stored* previous manifest (in a Secret), which references the removed API.

```bash
helm plugin install https://github.com/helm/helm-mapkubeapis
helm mapkubeapis myapp -n prod --dry-run
helm mapkubeapis myapp -n prod
```

---

### Step 3: Node group / node pool upgrade stuck

```bash
kubectl get pdb -A
# ALLOWED DISRUPTIONS = 0  ← blocks drain forever
kubectl get pods -A -o wide --field-selector spec.nodeName=<old-node>
```
**Output meaning:** Common blockers:
- PDB with `minAvailable: 1` on a single-replica Deployment, or `maxUnavailable: 0`.
- Pods whose PDB can never be satisfied because replicas are unhealthy (CrashLooping pods still count against budget unless `unhealthyPodEvictionPolicy: AlwaysAllow`).
- Pods with local storage / no controller (bare pods) / long `terminationGracePeriodSeconds`.
- No capacity for rescheduled pods: AZ-bound EBS PVCs needing a node in the same AZ, insufficient IPs in subnet for surge nodes, quota on vCPUs.

EKS managed node groups retry eviction ~15 minutes then fail with `PodEvictionFailure` (unless `--force`, which ignores PDBs). AKS drains with a timeout (`drainTimeoutInMinutes`, default 30) and fails the upgrade if PDBs block it — or with `undrainableNodeBehavior: Cordon` leaves blocked nodes cordoned for you to handle.

---

### Step 4: Add-ons broken after upgrade

```bash
aws eks describe-addon-versions --kubernetes-version 1.33 --addon-name vpc-cni \
  --query 'addons[].addonVersions[0:3].addonVersion'
aws eks list-addons --cluster-name prod
kubectl get ds aws-node kube-proxy -n kube-system -o wide
kubectl get deploy coredns -n kube-system -o jsonpath='{.spec.template.spec.containers[0].image}'
kubectl logs -n kube-system ds/aws-node --tail=50
```
**Output meaning:** kube-proxy version older than the skew allows → Service routing issues; old CoreDNS → config incompatibilities; VPC CNI is upgraded one minor at a time and an outdated one fails IP assignment (`failed to assign an IP address to container`). Self-managed (non-"EKS add-on") installs are NOT upgraded automatically — you own them. On AKS, CoreDNS/kube-proxy/CNI are managed but custom CoreDNS ConfigMaps (`coredns-custom`) still need verification.

---

### Step 5: Workload controllers and webhooks

```bash
kubectl get validatingwebhookconfigurations,mutatingwebhookconfigurations
kubectl get apiservices | grep False
```
**Output meaning:** An old admission webhook (Istio, OPA Gatekeeper, cert-manager) incompatible with the new version, or its pods down with `failurePolicy: Fail`, blocks all creates — including the replacement pods during node upgrade. A `False` APIService (e.g. metrics-server) breaks HPA and namespace deletion. Check each controller's compatibility matrix (ingress-nginx, Istio, Karpenter, Cluster Autoscaler, CSI drivers).

---

## 4. Root Cause Analysis

| Root Cause | Evidence | Fix |
|-----------|----------|-----|
| Removed API still used | `no matches for kind`, pluto/kubent hits | Migrate manifests to new apiVersion |
| Helm release references removed API | `current release manifest` error | `helm mapkubeapis` |
| PDB blocks drain | ALLOWED DISRUPTIONS 0, PodEvictionFailure | Scale up replicas, fix PDB, `unhealthyPodEvictionPolicy` |
| No surge capacity | new nodes not created, subnet IPs/quota | Free IPs, raise quota, smaller surge |
| Outdated add-ons | DNS/IP/Service failures after upgrade | Upgrade CNI, CoreDNS, kube-proxy to matched versions |
| Version skew exceeded | nodes 4 minors behind | Upgrade nodes before next CP bump |
| Webhook incompatible / down | creates rejected cluster-wide | Upgrade controller first; fix failurePolicy |
| AMI/OS change (AL2 → AL2023) | user-data/bootstrap fails, nodes don't join | Migrate to nodeadm config / Bottlerocket |

---

## 5. Fix Commands

```bash
# EKS: control plane then node group
aws eks update-cluster-version --name prod --kubernetes-version 1.33
aws eks update-addon --cluster-name prod --addon-name coredns --addon-version <ver> --resolve-conflicts PRESERVE
aws eks update-nodegroup-version --cluster-name prod --nodegroup-name ng-1 \
  # optionally --force (ignores PDBs — last resort)
aws eks update-nodegroup-config --cluster-name prod --nodegroup-name ng-1 \
  --update-config maxUnavailablePercentage=33

# AKS: check available versions, control plane only, then pools with surge
az aks get-upgrades -g rg -n prod -o table
az aks upgrade -g rg -n prod --kubernetes-version 1.33.x --control-plane-only
az aks nodepool update -g rg --cluster-name prod -n np1 --max-surge 33%
az aks nodepool upgrade -g rg --cluster-name prod -n np1 --kubernetes-version 1.33.x

# Unblock a drain safely (temporarily)
kubectl scale deploy myapp -n prod --replicas=2
kubectl patch pdb myapp -n prod -p '{"spec":{"unhealthyPodEvictionPolicy":"AlwaysAllow"}}'
```

---

## Rollback Reality

- **Control plane: no downgrade** on EKS or AKS. etcd is migrated to the new storage versions.
- Node groups: can roll back by creating a new node group on the old (still skew-compatible) version and draining to it.
- For high-risk upgrades (multiple minors behind, major CNI/mesh changes) use **blue/green clusters**: build a new cluster on the target version with Terraform, sync workloads with ArgoCD (ApplicationSet targeting the new cluster), shift traffic via DNS weights / Front Door / Global Accelerator, keep the old cluster until stable. Stateful data stays outside the cluster (RDS, managed disks with snapshots, Velero backups) to make this feasible.

---

## Prevention
- Upgrade at least every ~4 months to stay inside standard support (EKS extended support costs extra per cluster-hour; AKS LTS needs Premium tier).
- Run pluto/kubent in CI on every manifest and chart; fail builds on APIs removed in N+1/N+2.
- Rehearse in dev/staging with production-like PDBs and add-ons; read the release notes and EKS/AKS upgrade insights.
- Manage add-on versions in Terraform alongside `cluster_version`.
- Configure PDBs sensibly (`maxUnavailable: 1`, replicas ≥ 2), `unhealthyPodEvictionPolicy: AlwaysAllow`.
- Have Velero backups and IaC to recreate the cluster.

---

## Interview Answer

**Q: "How do you upgrade an EKS cluster from 1.31 to 1.33 in production?"**

> "One minor at a time — 1.32 first. Before touching anything I scan for removed APIs with pluto and kubent and check EKS Upgrade Insights, migrate any manifests and fix Helm release secrets with mapkubeapis. I check add-on and controller compatibility — VPC CNI, CoreDNS, kube-proxy, CSI, ingress controller, Karpenter, Istio — and that PDBs allow disruption. Then upgrade the control plane, then the add-ons, then node groups with surge so capacity never drops, watching drain progress. Rehearse in staging first. Since the control plane can't be downgraded, for risky jumps I prefer a blue/green cluster: provision the new one with Terraform, deploy with ArgoCD, shift traffic gradually."

**Q: "The control plane upgrade succeeded but now half of your deployments fail with 'no matches for kind'. You can't downgrade. What now?"** (hard follow-up)

> "Running workloads keep running — only create/update calls using the removed version fail. So it's a deploy outage, not a traffic outage. I'd patch the manifests in Git to the new apiVersion — for Ingress that also means the v1 schema with `pathType` and `service.name/port` — and run `helm mapkubeapis` on affected releases so Helm can diff again. If it's a third-party chart, upgrade the chart to a version supporting the new API. Then add pluto to CI so it can't recur. The lesson in the postmortem is that the API scan should have been a gate."

**Q: "A node group upgrade has been stuck for an hour. What's happening?"**

> "Almost always a drain blocked by a PodDisruptionBudget — `kubectl get pdb -A` shows ALLOWED DISRUPTIONS 0, typically a single-replica deployment with minAvailable 1, or unhealthy pods consuming the budget. Other causes are no capacity for evicted pods — PVCs pinned to an AZ, subnet out of IPs for surge nodes, vCPU quota — or a webhook rejecting the replacement pods. I fix the root cause, like scaling to two replicas, rather than using `--force`, which ignores PDBs and can take an app down."
