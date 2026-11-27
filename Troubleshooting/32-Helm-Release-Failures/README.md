# Scenario 32: Helm Release Failures

## Symptom
- Pipeline fails: `Error: UPGRADE FAILED: another operation (install/upgrade/rollback) is in progress`
- `helm list` shows the release in `pending-upgrade` / `pending-install` / `failed`
- `Error: UPGRADE FAILED: cannot patch "api" with kind Deployment: ... field is immutable`
- `Error: INSTALLATION FAILED: template: app/templates/deployment.yaml:24:20: executing ... nil pointer evaluating interface {}.image`
- `Error: UPGRADE FAILED: pre-upgrade hooks failed: job db-migrate failed: BackoffLimitExceeded`
- `--wait` times out: `context deadline exceeded` even though the chart rendered fine

---

## 1. Understand the Architecture

```
helm upgrade --install api ./chart -f values-prod.yaml --set image.tag=1.4.2

  1. Load chart + merge values         (client side)
  2. Render templates → YAML            (client side, Go templates + Sprig)
  3. Run pre-upgrade hooks              (Jobs etc., annotated helm.sh/hook)
  4. 3-way merge patch: old manifest (from release) vs live state vs new manifest
  5. Apply to API server
  6. --wait / --atomic: wait for Deployments/StatefulSets/Jobs to be ready
  7. Run post-upgrade hooks
  8. Store release record as a Secret:  sh.helm.release.v1.api.v14  (namespace of release)

Release state machine:
  pending-install / pending-upgrade / pending-rollback → deployed | failed
  If the helm process is KILLED in steps 3-7 (CI runner cancelled, timeout, OOM),
  the release stays "pending-*" forever → every next helm command refuses to run.

Values precedence (lowest → highest):
  chart values.yaml  <  parent chart values (for subcharts)  <  -f file1  <  -f file2  <  --set / --set-string / --set-file
  Later -f files win over earlier ones. --reuse-values / --reset-then-reuse-values change the base.
```

---

## 2. Identify the Failure Type

```bash
helm list -n prod -a                       # -a shows pending/failed, not just deployed
# NAME  NAMESPACE  REVISION  STATUS           CHART       APP VERSION
# api   prod       14        pending-upgrade  api-2.3.0   1.4.2

helm history api -n prod --max 10
# REVISION  STATUS      DESCRIPTION
# 12        superseded  Upgrade complete
# 13        deployed    Upgrade complete
# 14        pending-upgrade  Preparing upgrade      ← stuck

helm status api -n prod --show-resources
kubectl get secret -n prod -l owner=helm,name=api     # the release records
```

| Error text | Category |
|-----------|----------|
| `another operation ... is in progress` | Stuck release lock (pending-*) |
| `template: ... nil pointer` / `parse error` / `YAML parse error on` | Rendering error |
| `field is immutable` | Immutable field changed (selector, StatefulSet volumeClaimTemplates, Job template, Service clusterIP) |
| `hooks failed` / `BackoffLimitExceeded` | Hook Job failed |
| `context deadline exceeded` with `--wait` | Pods never became Ready (image pull, probes, CrashLoop) |
| `rendered manifests contain a resource that already exists ... invalid ownership metadata` | Resource exists but not owned by this release |
| `no matches for kind "X" in version "Y"` | CRD missing or API removed in this K8s version |

---

## 3. Troubleshooting Strategy

### Step 1: Stuck in pending-upgrade

**Why:** Helm uses the latest release record's status as a lock. A killed process leaves it pending.

```bash
# 1. Make sure nothing is actually running (another pipeline, Argo, a colleague)
# 2. Roll back to the last good revision — the cleanest way to unlock
helm rollback api 13 -n prod --wait

# If rollback also refuses, delete ONLY the stuck release record (not the app)
kubectl delete secret sh.helm.release.v1.api.v14 -n prod
helm history api -n prod      # latest is now v13 deployed → upgrade will work

# Helm 3.x 'upgrade --install' on a release whose FIRST install failed:
# status=failed with no deployed revision → helm uninstall api (careful: deletes resources)
```

**What output means:** after deleting the record, `helm history` should end on a `deployed` revision.

---

### Step 2: Rendering errors — reproduce locally

```bash
helm lint ./chart -f values-prod.yaml --strict
helm template api ./chart -f values-prod.yaml --set image.tag=1.4.2 --debug > out.yaml
# --debug prints the broken YAML even when rendering fails → see the exact line

# Validate against the real cluster's API (CRDs, removed APIs, admission webhooks, lookup())
helm upgrade --install api ./chart -n prod -f values-prod.yaml --dry-run=server

# See what will change before you apply (helm-diff plugin)
helm diff upgrade api ./chart -n prod -f values-prod.yaml

# Which values are actually in effect?
helm get values api -n prod            # user-supplied
helm get values api -n prod --all      # merged with chart defaults
helm get manifest api -n prod          # what Helm last applied
```

**Common causes:** `.Values.image.tag` missing in one env file (nil pointer → use `required` or `default`), wrong indentation from `toYaml` without `nindent`, a number rendered as float (`1.10` → `1.1`; use `--set-string` or quote), `--set` with commas/dots not escaped.

---

### Step 3: Immutable field errors

```bash
# Deployment spec.selector, StatefulSet spec.volumeClaimTemplates / serviceName,
# Job spec.template, Service spec.clusterIP, PVC storageClassName are immutable.

kubectl get deploy api -n prod -o jsonpath='{.spec.selector}'
helm template api ./chart -f values-prod.yaml | yq 'select(.kind=="Deployment") | .spec.selector'
# Different → someone changed labels used in selector (e.g. added version label to selectorLabels)
```

**Fix:** revert the selector change (best). If the change is required: delete the object with `--cascade=orphan` so pods keep running, then upgrade so Helm recreates it and adopts the pods.

```bash
kubectl delete deploy api -n prod --cascade=orphan
helm upgrade api ./chart -n prod -f values-prod.yaml --wait
```

---

### Step 4: Failed hooks

```bash
kubectl get jobs -n prod -l app.kubernetes.io/instance=api
kubectl logs job/api-db-migrate -n prod
kubectl describe job api-db-migrate -n prod

# Hook annotations that matter
# helm.sh/hook: pre-upgrade,pre-install
# helm.sh/hook-weight: "-5"                       ← lower runs first
# helm.sh/hook-delete-policy: before-hook-creation,hook-succeeded
```

**What output means:** without `before-hook-creation`, the next upgrade fails with `jobs.batch "api-db-migrate" already exists`. Failed hook = release marked failed; the main manifests from that upgrade were never applied (pre-hook) — or were (post-hook).

---

### Step 5: --wait timeout

```bash
kubectl get pods -n prod -l app.kubernetes.io/instance=api
kubectl describe pod <new-pod> -n prod     # ImagePullBackOff? probe failures? Pending?
kubectl rollout status deploy/api -n prod
```
Helm is only the messenger here — debug it as a normal rollout failure. `--atomic` (Helm 3) / `--rollback-on-failure` (Helm 4) rolls back automatically on timeout.

---

### Step 6: CRDs and ownership

```bash
# CRDs in crds/ are installed ONCE on install, NEVER upgraded or deleted by Helm.
# New CRD fields after a chart bump → apply CRDs out-of-band first:
kubectl apply --server-side -f chart/crds/

# "invalid ownership metadata" → adopt existing resource into the release
kubectl annotate deploy api -n prod meta.helm.sh/release-name=api meta.helm.sh/release-namespace=prod --overwrite
kubectl label deploy api -n prod app.kubernetes.io/managed-by=Helm --overwrite
```

---

## 4. Root Cause Analysis + Fix

| Root Cause | Evidence | Fix |
|-----------|----------|-----|
| Helm process killed mid-upgrade | status `pending-upgrade`, no helm running | `helm rollback` or delete stuck `sh.helm.release.v1.*` secret |
| Concurrent deploys | two pipeline runs at same time | Pipeline concurrency lock per env (`concurrency:` in GHA, exclusive lock check in ADO) |
| Template bug / missing value | `helm template --debug` fails | `required`, `default`, schema in `values.schema.json` |
| Immutable field changed | `field is immutable` | Revert, or delete with `--cascade=orphan` and re-upgrade |
| Hook Job left over / failing | `already exists` / `BackoffLimitExceeded` | `before-hook-creation` delete policy, fix migration |
| Pods not Ready within timeout | `context deadline exceeded` | Debug rollout; use `--atomic`/`--rollback-on-failure` |
| CRD outdated | `unknown field` / `no matches for kind` | Apply CRDs separately before upgrade |
| Deprecated API in old manifest | upgrade fails after K8s upgrade | `helm mapkubeapis` plugin to rewrite release record |
| Wrong values applied | `helm get values --all` shows unexpected value | Fix `-f` order; avoid `--reuse-values` in CI |

---

## 5. Fix Commands

```bash
# Safe, idempotent CI deploy
helm upgrade --install api ./chart -n prod --create-namespace \
  -f values.yaml -f values-prod.yaml --set-string image.tag="$GIT_SHA" \
  --atomic --wait --timeout 10m --history-max 10

# Roll back to previous revision
helm rollback api 0 -n prod --wait     # 0 = previous revision

# Clean up a stuck release record
kubectl get secret -n prod -l owner=helm,name=api,status=pending-upgrade
kubectl delete secret -n prod -l owner=helm,name=api,status=pending-upgrade
```

---

## Prevention
- `helm lint --strict` + `helm template` + `--dry-run=server` + `helm diff` in the PR pipeline
- `values.schema.json` to fail fast on missing/wrong-type values
- One deployer per release: pipeline concurrency group per environment; never deploy the same release from both CI and ArgoCD
- `--atomic` + `--timeout` so a failed upgrade never leaves a half-applied release
- Never put version/build labels in `selectorLabels`
- Manage CRDs separately (own chart or `kubectl apply --server-side`), not in `crds/` for anything that evolves
- `--history-max` so release secrets don't pile up (each is up to ~1MB)

---

## Interview Answer

**Q: "Helm upgrade fails with 'another operation is in progress'. What do you do?"**

> "Helm stores each revision as a Secret and uses the latest one's status as a lock. That error means the latest revision is stuck in pending-upgrade, usually because a CI job was cancelled or timed out while Helm was waiting. First I confirm nothing else is deploying. Then `helm history` to find the last deployed revision and `helm rollback` to it, which clears the pending state. If rollback refuses, I delete just the stuck release secret, sh.helm.release.v1.<name>.v<N>, which doesn't touch running resources. To prevent it, I add pipeline concurrency per environment and use --atomic with a timeout shorter than the CI job timeout so Helm cleans up itself."

**Q: "How do you catch Helm errors before they hit production?"**

> "helm lint --strict and helm template in the PR to catch rendering errors, a values.schema.json for type checking, then helm upgrade --dry-run=server against the target cluster, which validates against real CRDs and admission webhooks — client-side template can't. helm diff shows exactly what will change, which is what reviewers should approve."

**Q (hard follow-up): "You changed the chart and now the Deployment upgrade fails with 'spec.selector: field is immutable'. You can't take downtime. How do you fix it?"**

> "First choice is to revert the selector change — selectors should only contain stable labels like app.kubernetes.io/name and instance, never version. If the new selector is genuinely needed, I delete the Deployment with --cascade=orphan, which removes the Deployment object but leaves the ReplicaSet and pods serving traffic. Then helm upgrade recreates the Deployment with the new selector; it creates a new ReplicaSet and rolls out, and I clean up the orphaned ReplicaSet afterwards. The Service keeps routing as long as its selector matches both old and new pods. Alternatively, deploy under a new Deployment name and shift traffic — blue/green within the chart."
