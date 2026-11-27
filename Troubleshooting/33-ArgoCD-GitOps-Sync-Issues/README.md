# Scenario 33: ArgoCD / GitOps Sync Issues

## Symptom
- Application shows `OutOfSync` forever — syncing succeeds, then it flips back to OutOfSync seconds later
- Application is `Synced` but `Degraded` or stuck `Progressing`
- `ComparisonError: rpc error: ... authentication required` / `repository not found`
- `Sync failed: one or more objects failed to apply ... the server could not find the requested resource`
- Replica count keeps flapping between what HPA wants and what Git says
- Someone `kubectl edit`ed a resource and ArgoCD reverted it instantly (or did NOT revert it)

---

## 1. Understand the Architecture

```
Git repo (desired state)
   │  poll every 3m (timeout.reconciliation) or webhook
   ▼
argocd-repo-server        → clones repo, renders manifests (Helm / Kustomize / plain / plugin)
   │
argocd-application-controller
   │  compares RENDERED desired state  vs  LIVE state in cluster (normalized diff)
   │  → Sync status:   Synced | OutOfSync | Unknown
   │  → Health status: Healthy | Progressing | Degraded | Suspended | Missing | Unknown
   ▼
Kubernetes API

Sync status and health are independent:
  Synced + Degraded   → Git was applied, but the app is broken (CrashLoop, failed rollout)
  OutOfSync + Healthy → app runs fine, but live ≠ Git (drift, or a field someone else mutates)

Sync policy:
  automated:            sync when Git changes
    prune: true         delete resources removed from Git
    selfHeal: true      revert live changes made outside Git (kubectl edit)
  syncOptions:          ServerSideApply=true, CreateNamespace=true, RespectIgnoreDifferences=true, PruneLast=true

Ordering:  sync phases PreSync → Sync → PostSync (SyncFail on failure)
           within a phase: sync-wave (lowest first, default 0), then kind order (Namespace, CRD before CR...)
```

---

## 2. Identify the Problem

```bash
argocd app get payments --refresh          # status, conditions, per-resource sync/health
argocd app diff payments                   # exact fields that differ (live vs desired)
argocd app resources payments --orphaned   # resources in namespace not tracked by the app
argocd app history payments

kubectl get application payments -n argocd -o yaml | yq '.status.conditions, .status.operationState'

# Controller / repo-server logs
kubectl logs -n argocd deploy/argocd-repo-server --since=15m | grep -i error
kubectl logs -n argocd sts/argocd-application-controller --since=15m | grep payments
```

| Status | Meaning | First place to look |
|--------|---------|--------------------|
| OutOfSync after every sync | Something mutates the live object | `argocd app diff` |
| Unknown + ComparisonError | Can't render / can't reach repo | repo-server logs, repo creds |
| Synced + Degraded | Workload unhealthy | `kubectl describe` the resource |
| Progressing forever | Rollout never finishes, or no health check for a CRD | rollout status / custom health Lua |
| Sync failed | API rejected an object | operationState.message |

---

## 3. Troubleshooting Strategy

### Step 1: OutOfSync forever — find the mutating field

**Why:** if Git says X and something in the cluster keeps setting Y, Argo will never be Synced.

```bash
argocd app diff payments
# ===== apps/Deployment prod/payments ======
#   replicas: 3          ← Git
# > replicas: 7          ← live, set by HPA
#
# ===== admissionregistration.k8s.io/MutatingWebhookConfiguration ...
# >   caBundle: LS0tLS1...  ← injected by cert-manager cainjector
```

Typical mutators: HPA (`spec.replicas`), cert-manager cainjector (`caBundle`), Istio/Linkerd sidecar injector, Kyverno/Gatekeeper mutate policies, defaulting by the API server (fields with defaults you didn't set), controllers writing to annotations.

**Fix options (in order of preference):**
1. Remove the field from Git — don't set `replicas` in the Deployment when an HPA owns it.
2. `ignoreDifferences` for fields another controller legitimately owns.
3. `ServerSideApply=true` — field-manager aware diffing removes most false diffs caused by defaulting.

```yaml
spec:
  ignoreDifferences:
  - group: apps
    kind: Deployment
    jsonPointers: [/spec/replicas]
  - group: admissionregistration.k8s.io
    kind: MutatingWebhookConfiguration
    jqPathExpressions: ['.webhooks[]?.clientConfig.caBundle']
  - group: "*"
    kind: "*"
    managedFieldsManagers: [kube-controller-manager]   # ignore fields owned by this manager
  syncPolicy:
    syncOptions:
    - RespectIgnoreDifferences=true    # also don't OVERWRITE those fields during sync
    - ServerSideApply=true
```

**What output means:** without `RespectIgnoreDifferences=true`, Argo stops *reporting* the diff but still resets replicas to 3 on every sync → HPA scales back up → flapping.

---

### Step 2: ComparisonError / repo auth

```bash
argocd repo list                     # CONNECTION STATUS: Failed?
argocd repo get https://github.com/org/gitops.git

kubectl get secret -n argocd -l argocd.argoproj.io/secret-type=repository
kubectl get secret -n argocd -l argocd.argoproj.io/secret-type=repo-creds   # credential templates by URL prefix

# Common causes: expired PAT / GitHub App key, SSH known_hosts missing (argocd-ssh-known-hosts-cm),
# private Helm repo / OCI registry creds missing, URL mismatch (https vs ssh, trailing .git),
# repo-server OOMKilled rendering a huge Helm chart, Helm dependency not built.
kubectl get pods -n argocd -l app.kubernetes.io/name=argocd-repo-server   # restarts?
```

---

### Step 3: Synced but Degraded / Progressing forever

```bash
argocd app get payments --show-operation
kubectl get deploy,sts,pods -n prod -l app.kubernetes.io/instance=payments
kubectl rollout status deploy/payments -n prod
kubectl describe pod <pod> -n prod
```
Argo just surfaces health — debug the workload like any failed rollout. For CRDs without a built-in health check (custom operators), Argo may show Progressing/Unknown forever: add a Lua health check under `resource.customizations.health.<group>_<kind>` in `argocd-cm`.

---

### Step 4: Ordering failures (CRD before CR, DB migration before app)

```yaml
# CRD/operator first, CRs later
metadata:
  annotations:
    argocd.argoproj.io/sync-wave: "-1"

# Migration job as PreSync hook
metadata:
  annotations:
    argocd.argoproj.io/hook: PreSync
    argocd.argoproj.io/hook-delete-policy: BeforeHookCreation
```
`the server could not find the requested resource` on a CR → CRD not established yet. Use waves, or `SkipDryRunOnMissingResource=true` on the CR.

---

### Step 5: Ownership conflicts (Argo vs Terraform vs Helm vs another Argo app)

```bash
# Two Applications managing the same object → both show OutOfSync, objects flap
kubectl get deploy payments -n prod -o jsonpath='{.metadata.annotations.argocd\.argoproj\.io/tracking-id}{"\n"}{.metadata.labels.app\.kubernetes\.io/instance}'
argocd app list -o wide | grep prod

kubectl get deploy payments -n prod --show-managed-fields -o yaml | yq '.metadata.managedFields[].manager'
# argocd-controller, helm, terraform-provider-kubernetes ... → more than one writer
```

**Rule:** one owner per object. Terraform owns cloud infra + cluster bootstrap (cluster, node pools, IAM/workload identity, the ArgoCD install itself and the root app). Argo owns everything inside the cluster after that. Pipelines never `helm upgrade` an Argo-managed release — Argo renders Helm via `helm template`, so `helm list` shows nothing for Argo apps.

---

### Step 6: App-of-apps / ApplicationSet issues

```bash
argocd app get root --refresh           # child Applications are just resources of the root
kubectl get applicationset -n argocd
kubectl logs -n argocd deploy/argocd-applicationset-controller | grep -i error
```
Deleting a child app from Git with `prune: true` on the root **deletes the child Application** — and if the child has the `resources-finalizer.argocd.argoproj.io` finalizer, all its workloads too. Protect prod with `Prune=false` on critical resources or `preserveResourcesOnDeletion` in ApplicationSets.

---

### Step 7: ArgoCD Image Updater not updating

```bash
kubectl logs -n argocd deploy/argocd-image-updater | grep payments
# Check: annotations / ImageUpdater CR match the image, allow-tags regex, update strategy
# (semver | latest/newest-build | digest | alphabetical), registry creds, and write-back method:
#   argocd  → writes parameter override into Application (lost if app is re-created from Git)
#   git     → commits .argocd-source-<app>.yaml / kustomization to repo (needs push creds)
```

---

## 4. Root Cause Analysis + Fix

| Root Cause | Evidence | Fix |
|-----------|----------|-----|
| HPA owns replicas | diff on `/spec/replicas` | Remove replicas from Git or ignoreDifferences + RespectIgnoreDifferences |
| Webhook/controller mutation | diff on caBundle, injected fields | ignoreDifferences (jq / managedFieldsManagers), ServerSideApply |
| Repo credentials | ComparisonError, repo Failed | Rotate creds in repo secret / repo-creds template, known_hosts |
| CRD not ready | `could not find the requested resource` | sync-wave on CRD, SkipDryRunOnMissingResource |
| Workload broken | Synced + Degraded | Debug pods/rollout, fix Git, Argo resyncs |
| No custom health | Progressing forever on CR | Lua health check in argocd-cm |
| Two owners | managedFields shows multiple managers | Single owner; remove from one tool |
| selfHeal disabled | manual edits persist | Enable selfHeal (prod), restrict kubectl write via RBAC |
| Image Updater write-back | tag reverts after app re-created | Use `git` write-back |

---

## 5. Fix Commands

```bash
argocd app sync payments --prune                              # manual sync with prune
argocd app sync payments --resource apps:Deployment:payments  # sync one resource
argocd app terminate-op payments                              # kill a stuck sync operation
argocd app set payments --sync-policy automated --self-heal --auto-prune

# Hard refresh — bypass repo-server manifest cache
argocd app get payments --hard-refresh

# Rollback (only works with automated sync disabled — Argo would re-sync to Git otherwise)
argocd app set payments --sync-policy none
argocd app rollback payments <history-id>
# The GitOps way: git revert the commit
```

---

## Prevention
- Never set fields in Git that another controller owns (replicas with HPA)
- `ServerSideApply=true` as default sync option; `RespectIgnoreDifferences=true` whenever using ignoreDifferences
- Webhooks from GitHub/GitLab to Argo instead of 3-minute polling for faster feedback
- Credential templates (`repo-creds`) with GitHub App auth instead of personal PATs
- Projects (`AppProject`) restricting source repos, destinations, and cluster-scoped kinds per team
- Clear ownership boundary documented: Terraform → infra + bootstrap; Argo → in-cluster state
- Alerts on `argocd_app_info{sync_status="OutOfSync"}` and `health_status="Degraded"` lasting > 15m

---

## Interview Answer

**Q: "An ArgoCD application is OutOfSync forever even after syncing. How do you fix it?"**

> "Sync succeeds and then it drifts again, so something in the cluster is mutating the object after Argo applies it. I run `argocd app diff` to see the exact field. The usual suspects are spec.replicas with an HPA, caBundle injected by cert-manager, or fields defaulted by the API server or a mutating webhook. The best fix is to stop declaring the field in Git — no replicas when an HPA exists. Otherwise I add ignoreDifferences for that path, and importantly RespectIgnoreDifferences=true, or Argo will still overwrite the field on every sync and fight the HPA. Switching to server-side apply also removes most defaulting-related false diffs."

**Q: "How do you split responsibilities between Terraform and ArgoCD?"**

> "One owner per object. Terraform owns cloud resources and cluster bootstrap: VPC, EKS/AKS, node groups, IAM roles for workload identity, the Argo install and the root app-of-apps. Argo owns everything inside the cluster from then on. Values that cross the boundary — like an IAM role ARN or a DB endpoint — flow from Terraform outputs into Git (or a config store Argo reads), never by Terraform also applying Kubernetes manifests that Argo manages. Otherwise the two tools fight over the same object and one silently reverts the other."

**Q (hard follow-up): "Prod is broken after a bad commit. You run `argocd app rollback` and seconds later it's back on the broken version. Why, and what's the right move?"**

> "Automated sync is on, and Git is still the desired state — Argo sees live ≠ Git and re-syncs the broken commit. In fact `argocd app rollback` refuses to run while auto-sync is enabled. The GitOps-correct fix is `git revert` of the bad commit; Argo syncs the revert, and history shows exactly what happened. If I need it faster than a PR review, I disable auto-sync for that app, roll back in Argo to stop the bleeding, then revert in Git and re-enable auto-sync. Leaving auto-sync off after the incident is the real risk — the cluster would silently diverge from Git."
