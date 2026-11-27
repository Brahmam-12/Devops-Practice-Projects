# Scenario 38: CronJob / Job Failures

## Symptom
- Nightly backup CronJob "didn't run" — no Job created at the expected time
- CronJob fires at the wrong hour (off by 5:30 / 1 hour after DST)
- Job shows `Failed` with `BackoffLimitExceeded` or `DeadlineExceeded`
- Jobs pile up / run concurrently and corrupt data
- Finished Jobs and pods disappear before you can read logs — or never get cleaned up (thousands of completed pods)

---

## 1. Understand the Architecture

```
CronJob controller (in kube-controller-manager, checks every ~10s)
   │ schedule: "0 2 * * *"  +  timeZone: "Asia/Kolkata"
   │ concurrencyPolicy / startingDeadlineSeconds / suspend
   ▼
Job (batch/v1)  ── backoffLimit, activeDeadlineSeconds, completions, parallelism,
   │               podFailurePolicy, ttlSecondsAfterFinished
   ▼
Pod(s)  ── restartPolicy: OnFailure | Never   (Always is NOT allowed for Jobs)
```

| Field | Default | What it does |
|---|---|---|
| `timeZone` | controller-manager's TZ (UTC on EKS/AKS) | IANA zone for schedule (GA in 1.27). `CRON_TZ=` inside schedule is rejected |
| `suspend` | false | Stops new Jobs; running Jobs continue |
| `concurrencyPolicy` | Allow | `Forbid` skips new run if previous still running; `Replace` kills old one |
| `startingDeadlineSeconds` | unset | How late a missed run may still start; also bounds the missed-schedule count window |
| `successfulJobsHistoryLimit` / `failedJobsHistoryLimit` | 3 / 1 | Jobs kept for inspection |
| `backoffLimit` | 6 | Pod failures before Job is Failed (retries back off 10s, 20s, 40s… capped at 6m) |
| `activeDeadlineSeconds` | unset | Wall-clock cap for whole Job; wins over backoffLimit |
| `ttlSecondsAfterFinished` | unset | Auto-delete Job (and pods) N seconds after finish |
| `podFailurePolicy` | unset | Fail fast / ignore / count by exit code or pod condition (needs `restartPolicy: Never`) |

**The 100 missed schedules rule:** if the controller counts more than 100 missed start times since `lastScheduleTime` (e.g. controller was down, CronJob suspended long, or clock jumped), it logs `too many missed start times (> 100)` and does not start the Job. Setting `startingDeadlineSeconds` limits the window counted, so this only happens if >100 schedules fall inside it.

---

## 2. Identify the Failure

```bash
kubectl get cronjob -n ops
# NAME     SCHEDULE    TIMEZONE       SUSPEND  ACTIVE  LAST SCHEDULE  AGE
# backup   0 2 * * *   <none>         False    0       26h            40d

kubectl describe cronjob backup -n ops      # Events: SawCompletedJob, MissSchedule, FailedNeedsStart...
kubectl get jobs -n ops --sort-by=.metadata.creationTimestamp
kubectl describe job <job> -n ops           # Conditions: Failed reason=BackoffLimitExceeded / DeadlineExceeded
kubectl get pods -n ops -l job-name=<job>   # pods and their status
kubectl logs -n ops -l job-name=<job> --previous --tail=100
```

---

## 3. Troubleshooting Strategy

### Step 1: Did the CronJob create a Job at all?

**Why:** "Didn't run" splits into two different problems — scheduling vs execution.

```bash
kubectl get cronjob backup -n ops -o jsonpath='{.status.lastScheduleTime}{"\n"}{.status.lastSuccessfulTime}{"\n"}'
kubectl get events -n ops --field-selector involvedObject.name=backup --sort-by=.lastTimestamp
```
**Output meaning:** `lastScheduleTime` updated but no successful time → Job was created and failed (go to Step 4). Not updated → scheduling problem (Steps 2–3).

---

### Step 2: Schedule, timezone, suspend

```bash
kubectl get cronjob backup -n ops -o yaml | grep -E 'schedule|timeZone|suspend|concurrencyPolicy|startingDeadlineSeconds'
```
Checks:
- `0 2 * * *` without `timeZone` = 02:00 **UTC** on managed clusters → 07:30 IST. Set `timeZone: Asia/Kolkata`.
- DST zones: a 02:30 run in a zone that jumps 02:00→03:00 is skipped once; one that repeats an hour may run once (not twice) — avoid scheduling in the DST transition hour.
- Day-of-month AND day-of-week both set → standard cron ORs them (`0 0 1 * 1` = 1st of month OR every Monday).
- `suspend: true` left over from a maintenance window (or ArgoCD keeps re-applying it from Git).
- GitOps tools showing a "Suspended" CronJob that someone patched manually → drift reverted.

---

### Step 3: Concurrency, deadlines, missed schedules

```bash
kubectl get jobs -n ops -l <cronjob-labels> -o wide   # Is one still Running?
kubectl logs -n kube-system -l component=kube-controller-manager | grep -i cronjob   # self-managed only
```
**Output meaning:**
- `concurrencyPolicy: Forbid` + previous run hung forever → every new run is skipped silently. Fix the hang AND add `activeDeadlineSeconds`.
- `startingDeadlineSeconds: 10` + controller busy/slow → runs counted as missed. Keep it ≥ 60–300s.
- Cluster restored / controller down for days with a `*/1` schedule → >100 missed → stuck. Set `startingDeadlineSeconds` (e.g. 200) so only recent misses count.

---

### Step 4: Job created but pods failing

```bash
kubectl describe job <job> -n ops
kubectl get pods -n ops -l job-name=<job> -o custom-columns=NAME:.metadata.name,PHASE:.status.phase,EXIT:.status.containerStatuses[0].state.terminated.exitCode,REASON:.status.containerStatuses[0].state.terminated.reason
```
**Output meaning:**
- `BackoffLimitExceeded` → pod failed `backoffLimit+1` times; read logs of the failed pods. Exit 137 = OOM/SIGKILL, 143 = SIGTERM (deadline), 1 = app error.
- `DeadlineExceeded` → `activeDeadlineSeconds` reached; pods were killed even if retries remained.
- Pods `Pending` → quota (`count/jobs.batch`, CPU), node selector, PVC; the Job is not failing, it never started (check `kubectl describe pod`).
- No pods to inspect → `restartPolicy: OnFailure` restarts the container in-place, and when the Job fails its pods are deleted; with `ttlSecondsAfterFinished: 0` everything vanishes instantly. Use `Never` + a reasonable TTL for debuggability, and ship logs to a central store.

---

### Step 5: Idempotency and side effects

- `concurrencyPolicy: Allow` (default) + job runtime > interval → overlapping runs (double billing emails, duplicate DB writes).
- Jobs can run **more than once** for one schedule (controller restarts, pod retried after partial success). Jobs must be idempotent; use locks or `Forbid`.
- `Replace` kills the running job mid-write — dangerous for migrations/backups.

---

## 4. Root Cause Analysis

| Root Cause | Evidence | Fix |
|-----------|----------|-----|
| Wrong timezone | Runs at UTC time | Set `spec.timeZone` |
| Suspended | `SUSPEND True` | `suspend: false` (in Git if GitOps) |
| Previous run hung + Forbid | Active=1 for hours, no new jobs | `activeDeadlineSeconds`, fix hang |
| >100 missed schedules | controller log "too many missed start times" | Set `startingDeadlineSeconds`, recreate |
| startingDeadlineSeconds too small | events show missed schedule | Raise to minutes |
| App failing | `BackoffLimitExceeded`, exit 1 | Fix app/config/secret |
| Deadline too short | `DeadlineExceeded`, exit 143 | Raise deadline or speed up job |
| Pods never scheduled | Pending, quota events | Fix quota/resources/affinity |
| Retries wasted on non-retryable errors | 7 identical failures | `podFailurePolicy` FailJob on exit code |
| Completed pods piling up | thousands of Completed pods | `ttlSecondsAfterFinished`, history limits |

---

## 5. Fix Commands

```bash
# Trigger a run now (test without waiting for schedule)
kubectl create job backup-manual-$(date +%s) --from=cronjob/backup -n ops

# Unsuspend
kubectl patch cronjob backup -n ops -p '{"spec":{"suspend":false}}'

# Kill a hung run blocking Forbid
kubectl delete job <hung-job> -n ops
```

```yaml
apiVersion: batch/v1
kind: CronJob
metadata: { name: backup, namespace: ops }
spec:
  schedule: "0 2 * * *"
  timeZone: "Asia/Kolkata"
  concurrencyPolicy: Forbid
  startingDeadlineSeconds: 300
  successfulJobsHistoryLimit: 3
  failedJobsHistoryLimit: 3
  jobTemplate:
    spec:
      backoffLimit: 3
      activeDeadlineSeconds: 3600
      ttlSecondsAfterFinished: 86400
      podFailurePolicy:
        rules:
        - action: FailJob            # config error: don't retry
          onExitCodes: { containerName: backup, operator: In, values: [2] }
        - action: Ignore             # node drained/preempted: don't count toward backoffLimit
          onPodConditions: [{ type: DisruptionTarget }]
      template:
        spec:
          restartPolicy: Never
          containers:
          - name: backup
            image: registry/backup:1.4.2
            resources: { requests: { cpu: 200m, memory: 256Mi }, limits: { memory: 512Mi } }
```

---

## Prevention
- Always set `timeZone`, `concurrencyPolicy`, `startingDeadlineSeconds`, `activeDeadlineSeconds`, `ttlSecondsAfterFinished`.
- Alert on staleness, not just failure: `time() - kube_cronjob_status_last_successful_time > 26*3600` (kube-state-metrics). A job that never runs never fails.
- Dead-man's-switch (heartbeat ping to Healthchecks/Cronitor/Alertmanager watchdog) at the end of critical jobs.
- Make jobs idempotent; use `podFailurePolicy` to avoid retrying deterministic failures.
- Use PDB-free, `safe-to-evict` annotations carefully — long jobs get killed by node drains/Karpenter consolidation; `podFailurePolicy` Ignore on `DisruptionTarget` handles it.

---

## Interview Answer

**Q: "A nightly CronJob didn't run last night. How do you troubleshoot?"**

> "First I separate 'not scheduled' from 'scheduled but failed' using `lastScheduleTime` vs `lastSuccessfulTime` and the Jobs list. If no Job was created I check `suspend`, the schedule and `timeZone` — without timeZone it's the controller's zone, UTC on EKS/AKS — then `concurrencyPolicy: Forbid` with a previous run still hanging, and `startingDeadlineSeconds` being too small. If the Job was created I `describe job` for BackoffLimitExceeded vs DeadlineExceeded and read the failed pod logs and exit codes. I'd also trigger it manually with `kubectl create job --from=cronjob/...` to reproduce. Long-term I alert on time since last success, because a job that never starts never fires a failure alert."

**Q: "What's the '100 missed schedules' problem and how do you prevent it?"** (hard follow-up)

> "When the controller evaluates a CronJob, it counts schedule times missed since lastScheduleTime. If more than 100 were missed — for example a every-minute job whose controller was down for two hours, or a cluster restored from backup — it refuses to start and logs 'too many missed start times'. Setting `startingDeadlineSeconds` bounds the counting window to the last N seconds, so only recent misses count and the CronJob recovers on its own."

**Q: "Why prefer `restartPolicy: Never` over `OnFailure` for Jobs?"**

> "With OnFailure the kubelet restarts the container inside the same pod, so you lose earlier attempts' state and logs, and when the Job hits its backoff limit the pods get deleted. With Never each attempt is a new pod I can inspect, and it's required for `podFailurePolicy`, which lets me fail fast on a deterministic exit code and ignore disruptions like node drains instead of burning retries. The trade-off is more pod objects, handled by `ttlSecondsAfterFinished`."
