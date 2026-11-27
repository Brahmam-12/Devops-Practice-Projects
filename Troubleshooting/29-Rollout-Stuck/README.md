# Scenario 29: Deployment Rollout Stuck

## Symptom
- `kubectl rollout status deployment/api` hangs, then fails: `error: deployment "api" exceeded its progress deadline`
- Mixed versions running: some pods on the old ReplicaSet, some on the new one, for a long time
- CI/CD deploy step times out; Helm reports `timed out waiting for the condition`
- ArgoCD app shows `Progressing` forever, then `Degraded`
- No outage (old pods still serving) — or partial outage if the new pods took traffic

---

## 1. Understand the Architecture

```
Deployment → owns ReplicaSets (one per pod-template hash)
  Rolling update:
    scale up new RS by up to maxSurge
    wait for new pods to be READY (and stay ready for minReadySeconds)
    scale down old RS by up to maxUnavailable
    repeat until new RS = replicas, old RS = 0

  Defaults: maxSurge 25%, maxUnavailable 25%, progressDeadlineSeconds 600
  Both maxSurge and maxUnavailable = 0 is invalid.

  replicas: 4, maxSurge: 1, maxUnavailable: 0
    → max 5 pods total, never fewer than 4 ready
    → if the new pod NEVER becomes ready, rollout stops after 1 new pod:
       4 old ready + 1 new unready. Safe, but stuck.

  progressDeadlineSeconds:
    If no progress (no new pod becoming ready) for N seconds,
    condition Progressing=False, reason=ProgressDeadlineExceeded.
    Kubernetes does NOT roll back automatically. It only reports.
```

---

## 2. Identify the Symptom

```bash
kubectl rollout status deployment/api -n production --timeout=60s
# Waiting for deployment "api" rollout to finish: 1 out of 4 new replicas have been updated...
# error: deployment "api" exceeded its progress deadline

kubectl get deploy api -n production -o jsonpath='{range .status.conditions[*]}{.type}={.status} {.reason}: {.message}{"\n"}{end}'
# Available=True MinimumReplicasAvailable: Deployment has minimum availability.
# Progressing=False ProgressDeadlineExceeded: ReplicaSet "api-7d4b9c" has timed out progressing.

kubectl get rs -n production -l app=api
# NAME          DESIRED   CURRENT   READY   AGE
# api-7d4b9c    1         1         0       12m    ← new RS, pod never ready
# api-5f8a21    4         4         4       9d     ← old RS still serving
```

---

## 3. Troubleshooting Strategy

### Step 1: What state are the NEW pods in?
**What:** Look at pods of the new ReplicaSet only.
**Why:** The rollout is stuck because new pods don't become Ready. Their state names the next runbook.

```bash
NEW_HASH=$(kubectl get rs -n production -l app=api --sort-by=.metadata.creationTimestamp \
  -o jsonpath='{.items[-1:].metadata.labels.pod-template-hash}')
kubectl get pods -n production -l app=api,pod-template-hash=$NEW_HASH -o wide
```

| New pod state | Go to |
|---------------|-------|
| `ImagePullBackOff` | Scenario 26 |
| `Pending` | Scenario 27 |
| `CrashLoopBackOff` | Scenario 02 |
| `Running` but `0/1` READY | Step 2 (readiness) |
| No new pod exists at all | Step 3 (quota / admission) |

---

### Step 2: Readiness never passes
**What:** Read probe failures on the new pod.
**Why:** The new version may have changed the health path/port, need longer startup, or depend on a config/secret/migration that isn't there.

```bash
kubectl describe pod <new-pod> -n production | grep -E -A2 "Readiness|Unhealthy"
# Warning Unhealthy Readiness probe failed: Get "http://10.0.3.22:8080/ready": dial tcp: connect: connection refused

kubectl logs <new-pod> -n production
kubectl diff -f deploy.yaml   # or: helm diff / argocd app diff — what changed in the template?
```

Also check `minReadySeconds`: a pod that flaps ready/unready within that window never counts as available.

---

### Step 3: New ReplicaSet can't create pods (quota, admission)
**What:** Check ReplicaSet events.
**Why:** maxSurge needs **extra** capacity. If the namespace quota is exactly full, the surge pod is rejected and the rollout makes zero progress.

```bash
kubectl describe rs api-7d4b9c -n production | sed -n '/Events/,$p'
# Warning FailedCreate replicaset-controller Error creating: pods "api-7d4b9c-x" is forbidden:
#   exceeded quota: compute-quota, requested: requests.cpu=500m, used: requests.cpu=8, limited: requests.cpu=8

# Other admission rejections: Kyverno/Gatekeeper/Pod Security Admission
# Error creating: ... violates PodSecurity "restricted:latest": allowPrivilegeEscalation != false
```

**Fix pattern for a full quota:** `maxSurge: 0, maxUnavailable: 1` — replace in place without needing extra quota (temporarily one fewer pod).

---

### Step 4: Is it paused, or is something else fighting it?
**What:** Check for paused rollouts, HPA interaction and GitOps controllers.
**Why:** A paused Deployment never progresses; ArgoCD self-heal or another controller may keep reverting changes.

```bash
kubectl get deploy api -n production -o jsonpath='{.spec.paused}{"\n"}'   # true → paused
kubectl get hpa -n production
kubectl get deploy api -n production -o yaml | yq '.metadata.managedFields[].manager'
# kubectl-client-side-apply, argocd-controller, helm, kube-controller-manager...
```

---

### Step 5: Where does a PDB fit in? (common misconception)
**What:** Understand what a PodDisruptionBudget actually blocks.
**Why:** Interviewers ask this to catch people out.

```
PDB is enforced only by the EVICTION API:
  kubectl drain, cluster autoscaler scale-down, Karpenter consolidation, node upgrades.
A Deployment rolling update DELETES pods via the ReplicaSet — it does NOT use eviction
  → PDB does NOT block or slow a Deployment rollout. maxUnavailable controls that.

Where PDB DOES cause "stuck":
  - Node group / AKS / EKS upgrade hangs because drain can't evict:
      PDB minAvailable: 100%  or  maxUnavailable: 0
      or PDB minAvailable: 2 with replicas: 2
      or all pods unhealthy → disruptionsAllowed: 0
  - Combined incident: rollout is stuck (new pods unready) → PDB has 0 allowed disruptions
      → node drain during the same window also hangs.
```

```bash
kubectl get pdb -n production
# NAME      MIN AVAILABLE   MAX UNAVAILABLE   ALLOWED DISRUPTIONS
# api-pdb   N/A             0                 0          ← blocks every drain forever
```

`spec.unhealthyPodEvictionPolicy: AlwaysAllow` lets drains evict pods that are already unhealthy, avoiding deadlocks with broken pods.

---

## 4. Root Cause Analysis + Fix

| Root Cause | Evidence | Fix |
|-----------|----------|-----|
| New image broken / missing | New pods ImagePullBackOff / CrashLoopBackOff | `rollout undo`, fix image, redeploy |
| Readiness never passes | `Unhealthy` readiness events, Running 0/1 | Fix probe/path/config; add startupProbe for slow starts |
| Missing config / secret for new version | Logs show missing env, `CreateContainerConfigError` | Create the ConfigMap/Secret first, then deploy |
| Quota blocks surge pod | RS `FailedCreate: exceeded quota` | Raise quota or use `maxSurge: 0, maxUnavailable: 1` |
| Admission policy rejects pod | RS `FailedCreate ... forbidden` | Fix securityContext / policy violation |
| No capacity for surge | New pod Pending `Insufficient cpu` | Scale nodes, lower surge |
| Rollout paused | `spec.paused: true` | `kubectl rollout resume` |
| progressDeadline too short | Slow-starting apps hit deadline while healthy | Increase `progressDeadlineSeconds` |
| PDB blocking node drain (not rollout) | `ALLOWED DISRUPTIONS 0`, drain hangs | Fix PDB values / unhealthy pods |

---

## 5. Fix Commands

```bash
# History and what changed
kubectl rollout history deployment/api -n production
kubectl rollout history deployment/api -n production --revision=7

# Roll back (previous or specific revision)
kubectl rollout undo deployment/api -n production
kubectl rollout undo deployment/api -n production --to-revision=6
kubectl rollout status deployment/api -n production --timeout=5m

# Record why (replacement for the removed --record flag)
kubectl annotate deployment/api -n production kubernetes.io/change-cause="api v2.4.1 hotfix" --overwrite

# Pause / resume (batch several template changes into one rollout)
kubectl rollout pause deployment/api -n production
kubectl rollout resume deployment/api -n production

# Quota-safe strategy
kubectl patch deployment api -n production \
  -p '{"spec":{"strategy":{"rollingUpdate":{"maxSurge":0,"maxUnavailable":1}}}}'

# Helm: fail and roll back automatically
helm upgrade api ./chart -n production --wait --timeout 10m --atomic   # Helm 4: --rollback-on-failure
helm history api -n production && helm rollback api 6 -n production

# ArgoCD: roll back properly (auto-sync must be off, or Git must be reverted)
git revert <bad-commit> && git push       # preferred: Git stays the source of truth
argocd app rollback api <history-id>      # requires auto-sync disabled
```

---

## 6. Prevention

| Measure | What it prevents |
|---------|-----------------|
| `maxUnavailable: 0` + readiness probes | Broken version taking capacity away |
| `startupProbe` for slow starters | Long boot misread as failed readiness |
| `kubectl rollout status --timeout` / `helm --wait` in pipeline, fail the job | Silent half-finished deploys |
| Progressive delivery (Argo Rollouts / Flagger) with metric analysis + auto-abort | Bad versions reaching 100% of traffic |
| Deploy config/secrets/migrations before code; backward-compatible schema changes | New pods failing on missing dependencies; unsafe rollback |
| `revisionHistoryLimit` kept ≥ a few revisions | Nothing left to roll back to |
| PDB with `maxUnavailable: 1` (not 0) + `unhealthyPodEvictionPolicy: AlwaysAllow` | Node upgrades blocked forever |

---

## Interview Answer

**Q: "A rollout is stuck. What do you do?"**

> "First `kubectl rollout status` and the Deployment conditions — `ProgressDeadlineExceeded` means no new pod became ready within progressDeadlineSeconds. Then I look at the new ReplicaSet's pods only. ImagePullBackOff, Pending, CrashLoop or Running-but-not-ready each send me to the matching runbook. If there are no new pods at all, I describe the ReplicaSet — FailedCreate usually means quota or an admission policy, and quota bites because maxSurge needs extra room. If users are affected, I roll back first with `kubectl rollout undo` — or a Git revert in a GitOps setup — and debug from the failed revision afterwards."

**Q: "Does Kubernetes roll back automatically when the progress deadline is exceeded? Does a PDB slow down a rolling update?"**

> "No to both. ProgressDeadlineExceeded only sets a condition — the Deployment stays half-rolled until a human, Helm `--atomic`, or a progressive-delivery controller like Argo Rollouts acts on it. And PDBs are only checked by the eviction API — drains, autoscaler scale-down, node upgrades. A Deployment rollout deletes pods through the ReplicaSet, so the PDB isn't consulted; maxUnavailable is what limits disruption during a rollout. Where PDBs cause trouble is node upgrades: a PDB with zero allowed disruptions makes the drain hang."

**Q (hard follow-up): "You ran `kubectl rollout undo` during an incident and five minutes later the broken version was back. Why? And what's different about a StatefulSet?"**

> "The cluster is managed by ArgoCD with self-heal on, and Git still holds the bad image tag. The controller detected drift and synced it back. The correct rollback in GitOps is a `git revert` of the change, or disabling auto-sync before `argocd app rollback`. For StatefulSets with the default OrderedReady policy and RollingUpdate, if the updated pod is broken, reverting the template isn't enough: the controller waits for that pod to become Ready before doing anything else, so it stays stuck. You have to revert the template and then delete the broken pod manually so it's recreated from the reverted revision."
