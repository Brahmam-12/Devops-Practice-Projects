# SRE, Deployments & Architecture — Interview Concepts

**How to use:** Each answer opens with a bold one-liner you can say in 15 seconds. Expand with the explanation and numbers only if they ask, and rehearse the follow-up traps. For system-design prompts (Section 7), practise talking through the structure out loud: requirements → architecture → trade-offs → failure modes. For behavioural questions (Section 8), replace the skeletons with your own real stories. Never invent experience.

## Table of Contents

1. [Basics: DevOps Culture, SRE and SLOs](#1-basics-devops-culture-sre-and-slos) (Q1–Q12)
2. [Intermediate: Incident Management and On-Call](#2-intermediate-incident-management-and-on-call) (Q13–Q20)
3. [Intermediate: Deployment Strategies](#3-intermediate-deployment-strategies) (Q21–Q32)
4. [Advanced: Reliability, HA and Disaster Recovery](#4-advanced-reliability-ha-and-disaster-recovery) (Q33–Q42)
5. [Advanced: Distributed Systems Patterns](#5-advanced-distributed-systems-patterns) (Q43–Q58)
6. [Chaos Engineering, Capacity Planning and Load Testing](#6-chaos-engineering-capacity-planning-and-load-testing) (Q59–Q63)
7. [System Design Prompts (Full Answers)](#7-system-design-prompts-full-answers) (Q64–Q66)
8. [Behavioural Questions (STAR)](#8-behavioural-questions-star) (Q67–Q81)

---

## 1. Basics: DevOps Culture, SRE and SLOs

### Q1. What is DevOps? Explain CALMS.
**Level:** Basic

**DevOps is a culture and set of practices that unites development and operations around shared ownership of delivering and running software. It uses automation, fast feedback and measurement to ship changes quickly *and* reliably. CALMS (Culture, Automation, Lean, Measurement, Sharing) is a framework for assessing it.**

| Pillar | Meaning | Concrete practice |
|---|---|---|
| Culture | Shared ownership, blamelessness, collaboration | "You build it, you run it", blameless postmortems |
| Automation | Remove manual, error-prone work | CI/CD, IaC, automated tests, GitOps |
| Lean | Small batches, limit WIP, remove waste | Trunk-based development, small PRs, value-stream mapping |
| Measurement | Decide with data | DORA metrics, SLOs, cost per service |
| Sharing | Knowledge and tooling across teams | Inner source, shared runbooks, guilds, platform docs |

> **Follow-up trap:** "So DevOps is a team/job title?" A separate "DevOps team" that sits between dev and ops can recreate the silo with a new name. The anti-pattern is a team that receives tickets to deploy other people's code. A platform team that provides self-service capabilities is the healthy evolution.

### Q2. What are the DORA metrics?
**Level:** Basic

**The DORA metrics measure software delivery performance. Throughput: deployment frequency and lead time for changes. Stability: change failure rate and time to restore service (now "failed deployment recovery time"). Recent DORA reports add rework rate as a fifth metric.**

| Metric | Definition | Elite (approximate, recent reports) |
|---|---|---|
| Deployment frequency | How often you deploy to prod | On demand (multiple per day) |
| Lead time for changes | Commit → running in prod | < 1 day |
| Change failure rate | % of deployments causing degradation needing remediation | ~0–15% |
| Failed deployment recovery time | Time to recover from a failed change | < 1 hour |
| Rework rate (added 2024) | Share of deployments that are unplanned fixes for user-facing bugs | Low |

Key insight from the research: speed and stability are **not** a trade-off. Elite performers are better at both, because small, frequent changes are easier to test, review and roll back.

How to measure: deployment events from CI/CD, commit timestamps from git, incident and rollback data from the incident tool. Tools: DORA's Four Keys, Sleuth, LinearB, Backstage plugins, GitLab/ADO analytics.

> **Follow-up trap:** "Let's set a target of 10 deploys/day per team." Turning DORA metrics into targets invites gaming (Goodhart's law): splitting deploys, redefining failure. Use them as trends to find bottlenecks, not as individual performance KPIs.

### Q3. DevOps vs SRE vs Platform Engineering — what is the difference?
**Level:** Basic

**DevOps is the philosophy (break silos, shared ownership, automation). SRE is a concrete implementation that applies software engineering to operations, with SLOs, error budgets, toil limits and blameless postmortems ("class SRE implements interface DevOps"). Platform engineering builds an internal developer platform (IDP) with golden paths, so that product teams can self-serve infrastructure, CI/CD and observability with low cognitive load.**

| | DevOps | SRE | Platform Engineering |
|---|---|---|---|
| Focus | Culture and delivery flow | Reliability of production services | Developer experience and self-service |
| Key tools/artefacts | CI/CD, IaC, collaboration | SLOs, error budgets, incident mgmt, capacity planning | IDP (Backstage/Port), templates, paved-road modules, Crossplane/Terraform modules |
| Success metric | DORA metrics | SLO attainment, toil %, MTTR | Adoption, time-to-first-deploy, developer satisfaction |
| Customer | The org | End users (via services) | Internal developers (platform as a product) |

> **Follow-up trap:** "Are they competing?" No, they are complementary. A typical modern org has platform teams building the paved road, SRE practices (often embedded) guarding reliability, and DevOps culture across all of them.

### Q4. What is an Internal Developer Platform and a "golden path"?
**Level:** Intermediate

**An IDP is a self-service layer (portal + APIs + automation) over infrastructure and tooling. A golden path is the opinionated, supported, pre-approved way to do a common task, e.g. "create a new service" scaffolds the repo, CI/CD, Helm chart, observability, SLOs and security scans in minutes.**

Components: service catalog (Backstage), scaffolder templates, IaC modules / Crossplane compositions, GitOps (Argo CD), secrets/identity integration, scorecards (production readiness), and docs.

> **Follow-up trap:** "Golden path = mandatory?" Ideally it is optional but so convenient that teams choose it. Teams can deviate, but then they own the extra burden. Mandates without usability lead to shadow platforms.

### Q5. Define SLI, SLO and SLA, with examples.
**Level:** Basic

**An SLI is a measurement of user-experienced service behaviour (good events ÷ valid events). An SLO is the internal target for that SLI over a window (99.9% over 28 days). An SLA is an external contract with consequences (credits) if a looser target is missed.**

| Term | Example |
|---|---|
| SLI | Proportion of HTTP requests to `/checkout` that return non-5xx within 300 ms, measured at the load balancer |
| SLO | 99.9% of checkout requests are good over a rolling 28 days |
| SLA | 99.5% monthly availability, otherwise 10% service credit |

Rules:
- SLO is stricter than SLA, so you get warned before contractual breach.
- Measure as close to the user as practical (LB/ingress, synthetic, RUM).
- Few SLOs per service (2–4): availability, latency, sometimes freshness/correctness/throughput for pipelines.

> **Follow-up trap:** "Why not target 100%?" It is impossible (users' networks and devices are below 100%), infinitely expensive, and it freezes change. The SLO defines "reliable enough", and everything above it is budget for velocity.

### Q6. Do the error budget math: 99.9% vs 99.95% vs 99.99%.
**Level:** Intermediate

**Error budget = 1 − SLO. For time-based availability over 30 days (43,200 minutes): 99.9% → 43.2 min, 99.95% → 21.6 min, 99.99% → 4.32 min of allowed downtime.**

| SLO | Budget | Per 30 days | Per year (365d) |
|---|---|---|---|
| 99% | 1% | 7h 12m | 3d 15h 36m |
| 99.5% | 0.5% | 3h 36m | 1d 19h 48m |
| 99.9% | 0.1% | 43m 12s | 8h 45m 36s |
| 99.95% | 0.05% | 21m 36s | 4h 22m 48s |
| 99.99% | 0.01% | 4m 19s | 52m 34s |
| 99.999% | 0.001% | 26s | 5m 15s |

**Request-based worked example:** SLO 99.9% over 28 days. Traffic is 50M requests per 28 days. Budget = 0.001 × 50,000,000 = **50,000 failed requests allowed**.
- An incident caused 12,000 errors → 24% of budget consumed.
- A bad deploy then fails 2% of requests for 2 hours at 20 req/s: 20 × 7,200 = 144,000 requests × 0.02 = **2,880 errors** → another 5.8%.
- Total ≈ 30% consumed. Remaining 70% → keep shipping.

**Burn rate:** if errors are running at 1.44% while the budget allows 0.1%, burn rate = 14.4. At that rate a 28/30-day budget is gone in about 2 days (30 / 14.4 ≈ 2.1 days), and 2% of it is gone in 1 hour, which is why 14.4× over 1h is a classic paging threshold.

> **Follow-up trap:** "Three serial dependencies each at 99.9% — what can your service promise?" Availability multiplies: 0.999³ ≈ 99.7%. You cannot offer a higher SLO than your critical-path dependencies allow, unless you add redundancy or degrade gracefully.

### Q7. What is an error budget policy?
**Level:** Intermediate

**It is a pre-agreed document (signed off by product + engineering) saying what happens as the budget is consumed. For example, if the 28-day budget is exhausted, freeze feature releases except reliability fixes and security patches until the SLO recovers, and require a postmortem for any single incident that used more than 20% of the budget.**

Its value: it turns reliability vs velocity arguments into a data-driven, pre-negotiated decision instead of a fight during an incident.

> **Follow-up trap:** "Budget is untouched at the end of the quarter — good job?" Possibly the SLO is too loose, or you are under-investing in velocity (too cautious, too slow). Unused budget can be "spent" on riskier experiments, chaos tests, or faster rollouts.

### Q8. How do you choose a good SLO?
**Level:** Intermediate

**Start from user journeys and what users actually notice, use historical performance as a baseline, set it slightly below current performance, review it quarterly, and only make it stricter if the business needs it and you can afford it.**

Steps: identify critical user journeys (login, search, checkout) → pick SLIs (availability, latency at p95/p99 thresholds) → measure for 2–4 weeks → set achievable SLOs → wire burn-rate alerts → review with product.

> **Follow-up trap:** "Use the average latency as the SLI?" No. Averages hide tail pain. Use "% of requests faster than X ms" (a threshold-based SLI), which is also directly budgetable.

### Q9. What is toil and how do you reduce it?
**Level:** Basic

**Toil is operational work that is manual, repetitive, automatable, tactical, has no lasting value, and grows linearly with service size (e.g. manually restarting pods, rotating certs by hand, handling repeat tickets). Google SRE caps toil at about 50% of an SRE's time, and the rest goes to engineering that reduces future toil.**

How: measure it (ticket tags, time tracking), rank by frequency × time × risk, automate the top items (self-healing, runbook automation, self-service portals), remove the cause rather than automating the symptom (fix the memory leak instead of scripting restarts).

> **Follow-up trap:** "Is on-call toil?" Incident response is not toil by definition when it requires judgement, but repetitive, predictable pages are a toil signal, and the fix belongs in the backlog.

### Q10. How do you run a healthy on-call rotation?
**Level:** Intermediate

**Use a sustainable rotation size (at least 6–8 people for a single-site 24/7 rotation, or follow-the-sun), primary + secondary, actionable alerts only, runbooks, clear escalation paths, handoffs, compensation/time off, and regular review of page load.**

Targets: at most ~2 incidents per 12-hour shift (Google SRE). Track pages per shift, out-of-hours pages, time to acknowledge. Hold weekly on-call reviews: which alerts were noise, and what to automate.

> **Follow-up trap:** "The person who wrote the code should always be paged." Ownership yes, but routing every page to individuals burns people out. Pages go to the owning team's rotation, with escalation to experts.

### Q11. What is production readiness review?
**Level:** Intermediate

**It is a checklist gate before a service takes production traffic (or before SRE takes over support): SLOs defined, dashboards and alerts, runbooks, on-call ownership, capacity tested, backups and DR tested, security reviewed, dependencies documented, graceful degradation, rollback plan.**

Automate it via scorecards in the IDP (Backstage Tech Insights, Cortex, OpsLevel).

> **Follow-up trap:** "A PRR checklist slows teams down." Making it part of the golden path (pre-filled by templates) makes most items automatic, so the review focuses on the non-standard risks.

### Q12. What are value stream mapping and flow metrics?
**Level:** Intermediate

**Value stream mapping traces a change from idea to production, recording process time vs wait time at each step, to find the real bottlenecks. Typically most of the lead time is waiting (approval queues, environment provisioning, manual testing), not doing.**

> **Follow-up trap:** "We bought a faster CI runner but lead time didn't move." If 3 days are spent waiting for a change advisory board, a 10-minute build saving is irrelevant. Optimise the constraint (Theory of Constraints).

---

## 2. Intermediate: Incident Management and On-Call

### Q13. Describe the incident management lifecycle.
**Level:** Basic

**Detect → triage/declare (severity) → mobilise roles → mitigate (restore service first) → resolve → communicate throughout → postmortem → follow-up actions tracked to completion.**

Key principle: **mitigate first, root cause later**. Roll back, fail over, scale, disable a feature flag, or shed load before you start investigating the exact bug.

> **Follow-up trap:** "We found the root cause after 2 hours, then fixed it." If a rollback was available at minute 10, that is 110 minutes of avoidable impact. Interviewers want to hear "stop the bleeding first".

### Q14. What are the incident roles?
**Level:** Basic

**Incident Commander (coordinates and decides, does not debug), Operations/Technical lead (hands on keyboard), Communications lead (status page, stakeholders), Scribe (timeline). Subject-matter experts are pulled in as needed.**

Based on the Incident Command System (ICS) adapted by Google/PagerDuty. In small incidents one person may hold several roles, but the IC should hand off hands-on work as soon as the incident grows.

> **Follow-up trap:** "The most senior engineer should be IC." Not necessarily. The IC needs coordination skills and a clear head, and the most senior engineer is often more valuable debugging. Role clarity matters more than seniority.

### Q15. How do you define severity levels?
**Level:** Basic

**Define severity by user and business impact, not by technical cause, so anyone can classify quickly.**

| Sev | Definition | Response |
|---|---|---|
| SEV1 | Critical: full outage of a core journey, data loss/breach, major revenue impact | Page immediately, IC + comms, exec updates every 30 min, status page |
| SEV2 | Major: significant degradation or a subset of customers affected | Page on-call, IC, updates hourly |
| SEV3 | Minor: limited impact, workaround exists | Business hours, ticket |
| SEV4 | Cosmetic / no customer impact | Backlog |

> **Follow-up trap:** "Under-declare to avoid noise?" Declare high and downgrade later. A declared SEV1 that turns out to be a SEV3 is cheap. A SEV1 run as a SEV3 is expensive.

### Q16. What makes a postmortem blameless and effective?
**Level:** Basic

**A blameless postmortem assumes people acted reasonably given the information and tools they had. It asks "what about the system allowed this?" rather than "who did it?", so people share the full truth, and it produces owned, prioritised action items that change the system.**

Template:
1. Summary and impact (duration, users affected, SLO budget consumed, revenue).
2. Timeline (detection, escalation, mitigation, resolution, with timestamps).
3. Contributing factors (technical, process, organisational). Usually several, rarely a single "root cause".
4. What went well / what went poorly / where we got lucky.
5. Action items: owner, priority, due date, tracked in the backlog (prevent, detect faster, mitigate faster).
6. Lessons learned, shared widely.

> **Follow-up trap:** "Root cause: human error, action: be more careful." That is the classic failed postmortem. Human error is a symptom. Ask why the system let a single command take down prod (no guardrail, no review, no dry run, confusing UI) and fix that.

### Q17. 5 Whys vs contributing-factor analysis?
**Level:** Intermediate

**5 Whys is quick but linear, so it tends to converge on a single root cause and stops at the first plausible answer. Complex-systems thinking (contributing factors, timeline analysis, "how did it make sense at the time") recognises that incidents come from several interacting conditions.**

> **Follow-up trap:** Use 5 Whys as a starting tool, but branch it at each level. Several "whys" often have more than one answer.

### Q18. Define MTTD, MTTA, MTTR and MTBF.
**Level:** Basic

**MTTD (detect) = time from failure start to detection. MTTA (acknowledge) = alert to human acknowledgement. MTTR (repair/restore/recover) = failure start (or detection) to service restored. MTBF = average operating time between failures. Availability ≈ MTBF ÷ (MTBF + MTTR).**

Worked example: MTBF = 720 h (one failure per month), MTTR = 1 h → availability = 720/721 = 99.86%. Halving MTTR to 30 min → 99.93%. Reducing MTTR is usually cheaper than increasing MTBF, which is why fast detection, rollback and automation pay off.

> **Follow-up trap:** "MTTR is a great KPI." Means are skewed by outliers and incident counts are small, so it is noisy. Also clarify which "R" (repair, recover, restore, respond) and the start point. Many orgs report percentiles or use DORA's failed deployment recovery time instead.

### Q19. What should a good runbook contain?
**Level:** Basic

**Alert meaning and user impact, how to verify it is real, dashboards and log/trace queries, step-by-step diagnosis, safe mitigation commands (with expected output), escalation contacts, and rollback steps. It is linked from the alert annotation and reviewed after each use.**

Trend: executable runbooks (Rundeck, SSM Automation, Azure Automation, Jupyter-style notebooks) and auto-remediation for well-understood issues.

> **Follow-up trap:** "If a runbook is fully mechanical, why is a human doing it?" Automate it. Runbooks should hold the judgement steps.

### Q20. How do you communicate during a major incident?
**Level:** Intermediate

**Use a single incident channel/bridge, regular timed updates in a fixed format (impact, current status, next steps, next update time) even when there is no news, a public status page for customers, and a separate stakeholder channel so executives do not distract responders.**

> **Follow-up trap:** "No new information, so skip the update." Silence breeds escalation and side-channel pings that interrupt responders. "No change, still investigating X, next update at 14:30" is a valid update.

---

## 3. Intermediate: Deployment Strategies

### Q21. Compare deployment strategies.
**Level:** Basic

**Recreate (stop all, start new: downtime, simplest), Rolling (replace instances gradually), Blue-Green (full parallel environment, instant switch), Canary (small % of traffic first, analyse, then expand), A/B (route by user attributes to test business hypotheses), Shadow (mirror traffic to the new version, discard responses), plus Feature Flags (decouple deploy from release).**

| Strategy | Downtime | Rollback speed | Extra cost | Risk exposure | Complexity | Good for |
|---|---|---|---|---|---|---|
| Recreate | Yes | Slow (redeploy) | None | 100% at once | Very low | Dev, singleton/stateful apps that cannot run two versions |
| Rolling | No | Medium (roll back gradually) | Low (surge) | Grows gradually, no traffic control | Low (K8s default) | Most stateless services |
| Blue-Green | No | Instant (switch back) | 2× infra during release | 100% at switch | Medium | Strict rollback needs, big releases |
| Canary | No | Fast (shift weight to 0) | Small | 1–10% first | High (traffic split + metrics analysis) | High-traffic critical services |
| A/B testing | No | Fast | Small | Segment | High | Product experiments (conversion), not release safety |
| Shadow / dark | No | N/A (no user impact) | Up to 2× | None to users | High (side effects!) | Rewrites, performance validation |
| Feature flags | No | Instant (toggle) | Flag service | Targeted users | Medium (flag debt) | Decoupling release from deploy, kill switches |

> **Follow-up trap:** "Canary vs A/B — same thing?" Same mechanics (traffic split), different intent. Canary asks "is this version *healthy*?" (error rate, latency, automated rollback). A/B asks "does this version perform *better for the business*?", needs statistical significance, and runs much longer.

### Q22. How does a Kubernetes rolling update work, and what are `maxSurge` and `maxUnavailable`?
**Level:** Intermediate

**The Deployment controller creates a new ReplicaSet and scales it up while scaling the old one down, within `maxSurge` (extra pods above desired) and `maxUnavailable` (pods allowed below desired). Readiness probes gate progress, so a new pod counts as available only when it is Ready (and `minReadySeconds` has passed).**

```yaml
spec:
  replicas: 10
  minReadySeconds: 10
  progressDeadlineSeconds: 600
  strategy:
    type: RollingUpdate
    rollingUpdate:
      maxSurge: 25%          # up to 13 pods during rollout
      maxUnavailable: 0      # never drop below 10 ready: zero-downtime, needs spare capacity
```

Rollback: `kubectl rollout undo deployment/checkout --to-revision=3`. Status: `kubectl rollout status`.

> **Follow-up trap:** "Rollout is stuck." With `maxUnavailable: 0`, if new pods never become Ready (bad probe, crash, cannot schedule because of no capacity for the surge), the rollout stalls. After `progressDeadlineSeconds` it is marked `ProgressDeadlineExceeded`, but **Kubernetes does not automatically roll back**. Your pipeline/Argo Rollouts must do that.

### Q23. How do you achieve zero downtime during pod termination?
**Level:** Advanced

**Handle SIGTERM gracefully (stop accepting new work, finish in-flight requests), add a short `preStop` delay so load balancers/kube-proxy/ingress remove the endpoint before the app stops, set `terminationGracePeriodSeconds` longer than the drain time, and protect capacity with PodDisruptionBudgets.**

```yaml
spec:
  terminationGracePeriodSeconds: 45
  containers:
    - name: app
      lifecycle:
        preStop:
          sleep: { seconds: 10 }     # native sleep action (K8s 1.30+); older: exec ["sleep","10"]
      readinessProbe:
        httpGet: { path: /ready, port: 8080 }
        periodSeconds: 5
```

Why: on deletion, endpoint removal and SIGTERM happen **in parallel**. Without the preStop delay, the app may exit while the ingress/LB still sends traffic, causing 502s. With AWS ALB in IP mode also tune the target group deregistration delay and consider pod readiness gates.

> **Follow-up trap:** "My app is PID 1 in a shell-form CMD and ignores SIGTERM." The shell does not forward signals, so the app is SIGKILLed after the grace period and drops connections. Use exec-form `ENTRYPOINT ["/app"]` or `tini`.

### Q24. Explain blue-green deployment in detail, including pitfalls.
**Level:** Intermediate

**Run two identical production environments. Blue serves live traffic. Green gets the new version, is tested in place, then traffic switches atomically (load balancer target group, DNS, K8s Service selector, Argo Rollouts `activeService`). Blue is kept warm for instant rollback, then retired.**

```yaml
# Argo Rollouts blue-green
apiVersion: argoproj.io/v1alpha1
kind: Rollout
spec:
  strategy:
    blueGreen:
      activeService: checkout-active
      previewService: checkout-preview
      autoPromotionEnabled: false
      prePromotionAnalysis:
        templates: [{ templateName: smoke-tests }]
      scaleDownDelaySeconds: 600
```

Pitfalls:
- **Database**: both versions share one database, so schema changes must be backward compatible (expand/contract, Q29).
- **DNS switching**: TTL caching means traffic shifts slowly and rollback is not instant. Prefer an LB/target-group swap.
- Long-lived connections (websockets) and in-flight jobs on blue.
- 2× capacity cost, and the risk of "green" drifting from "blue" in config.

> **Follow-up trap:** "Rollback is instant, so blue-green is zero-risk." Not if green already wrote data in a new format, sent emails, or ran migrations. Switching back the traffic does not switch back side effects.

### Q25. How do you implement automated canary analysis?
**Level:** Advanced

**Shift a small weight to the canary via the service mesh/ingress (Istio, Gateway API, NGINX, ALB weighted target groups), compare canary metrics (error rate, latency, saturation, business KPIs) against thresholds or against the baseline, and automatically promote in steps or abort and roll back. Tools: Argo Rollouts, Flagger, Spinnaker/Kayenta, AWS CodeDeploy, Azure Front Door/App Service slots.**

```yaml
apiVersion: argoproj.io/v1alpha1
kind: Rollout
metadata: { name: checkout }
spec:
  strategy:
    canary:
      canaryService: checkout-canary
      stableService: checkout-stable
      trafficRouting:
        istio: { virtualService: { name: checkout-vs, routes: [primary] } }
      steps:
        - setWeight: 5
        - pause: { duration: 10m }
        - analysis: { templates: [{ templateName: success-rate }] }
        - setWeight: 25
        - pause: { duration: 10m }
        - setWeight: 50
        - pause: { duration: 10m }
---
apiVersion: argoproj.io/v1alpha1
kind: AnalysisTemplate
metadata: { name: success-rate }
spec:
  metrics:
    - name: success-rate
      interval: 1m
      failureLimit: 2
      successCondition: result[0] >= 0.99
      provider:
        prometheus:
          address: http://prometheus.monitoring:9090
          query: |
            sum(rate(istio_requests_total{destination_service_name="checkout-canary",response_code!~"5.."}[2m]))
            / sum(rate(istio_requests_total{destination_service_name="checkout-canary"}[2m]))
```

> **Follow-up trap:** "5% canary for 10 minutes at 2 req/s — is that analysis meaningful?" No. That is about 60 requests to the canary, so a few errors swing the ratio wildly. Canary needs enough traffic for statistical power. For low-traffic services, use longer bakes, synthetic load, or blue-green with smoke tests.

### Q26. What is shadow (traffic mirroring) deployment and what is the danger?
**Level:** Advanced

**Production requests are copied asynchronously to the new version and its responses are discarded. You can compare latency, errors and response diffs (Diffy-style) under real load with zero user impact (Istio `mirror` / `mirrorPercentage`).**

Danger: **side effects**. A mirrored "POST /charge" charges the card twice, sends a second email, or writes to the shared database. You need idempotent or read-only endpoints, stubbed downstream writes, or a separate data store for the shadow.

> **Follow-up trap:** "Shadow traffic doubles load on downstream dependencies." Yes. Account for that in capacity, or mirror only a percentage.

### Q27. What are feature flags and how do they change deployments?
**Level:** Intermediate

**Feature flags put new code paths behind runtime toggles, which separates *deploy* (code is in prod, dark) from *release* (users see it). You get trunk-based development, gradual rollouts by percentage/segment, instant kill switches, and experiments without redeploying.**

Types: release toggles (short-lived), experiment toggles, ops toggles/kill switches (long-lived), permission toggles. Tools: LaunchDarkly, Unleash, Flagsmith, AWS AppConfig, Azure App Configuration, ConfigCat. OpenFeature is the CNCF vendor-neutral SDK standard.

> **Follow-up trap:** "Any downside?" Flag debt: stale flags create a combinatorial testing explosion and hidden code paths. The Knight Capital 2012 loss (about $440M in 45 minutes) involved a repurposed old flag that reactivated dead code on a server that was not updated. Give flags owners and expiry dates, and remove them after rollout.

### Q28. Rollback vs roll-forward — when do you choose each?
**Level:** Intermediate

**Roll back when the previous version is known good and the change is cleanly reversible (no irreversible data or schema changes). It is the default mitigation, and it is fast. Roll forward (ship a fix) when rollback is impossible or riskier (destructive migration ran, data format changed, external API contract changed) or the fix is trivial and the pipeline is fast.**

Decision factors: Was there a non-backward-compatible migration? Is data already written in the new format? How fast can a fix pass the full pipeline? Is the problem understood?

> **Follow-up trap:** "We always roll forward because our pipeline is 10 minutes." Under pressure, a "quick fix" is often wrong and adds another failure. Roll back first unless it is impossible. Diagnosing calmly beats debugging live.

### Q29. How do you handle database schema changes with zero-downtime deployments?
**Level:** Advanced

**Use expand/contract (parallel change): make backward-compatible additive changes first, deploy code that works with both old and new schemas, migrate data, switch reads, and remove the old schema in a later release once no running version needs it.**

Example: renaming column `name` to `full_name`:
1. **Expand**: add `full_name` (nullable). Deploy v2 that writes both columns and reads `name`.
2. **Migrate**: backfill `full_name` in batches (throttled, to avoid lock and replica lag).
3. **Switch**: deploy v3 that reads `full_name` and still writes both.
4. **Contract**: deploy v4 that stops writing `name`. Later, drop `name`.

Every step is individually deployable and rollback-safe. Watch out for locking DDL (Postgres `ADD COLUMN ... DEFAULT` is fast from v11+, but `CREATE INDEX` needs `CONCURRENTLY`; MySQL uses online DDL / gh-ost / pt-online-schema-change).

Tools: Flyway, Liquibase, Atlas, Alembic. Run migrations as a separate pipeline step or a K8s Job / Argo CD PreSync hook, **not** in every pod's startup (race conditions with N replicas).

> **Follow-up trap:** "Why not run migrations in an init container?" Every replica races to migrate, and a failed migration during a rollout leaves a half-migrated schema while old pods still run. Run them once, explicitly, with locking (Flyway/Liquibase use a lock table).

### Q30. What is progressive delivery?
**Level:** Intermediate

**Progressive delivery extends continuous delivery with controlled, gradual exposure (canaries, feature flags, ring/region-by-region rollouts) and automated, metric-driven promotion or rollback, so the blast radius of a bad change stays small.**

Ring deployment example: internal users → 1% → one region → 25% → all regions, with bake time and automated health gates between rings. This is how large cloud providers deploy. The July 2024 CrowdStrike incident is a widely cited example of what happens when a content update skips staged rollout.

> **Follow-up trap:** "Config changes don't need progressive rollout." Config and data pushes cause a large share of major outages. They deserve the same staged rollout and validation as code.

### Q31. How do you deploy stateful applications safely?
**Level:** Advanced

**StatefulSets update pods one at a time in reverse ordinal order, with stable identity and storage. Use `partition` for canary-like staged updates, make sure the application handles leader election and replication during restarts, and prefer operators (CloudNativePG, Strimzi, the Redis operator) that encode safe upgrade procedures. Better still, use managed databases.**

```yaml
updateStrategy:
  type: RollingUpdate
  rollingUpdate:
    partition: 2    # only pods with ordinal >= 2 get updated
```

> **Follow-up trap:** "Blue-green a database?" Rarely practical because data diverges. Use replication-based switchover (e.g. RDS Blue/Green Deployments for engine upgrades, which uses logical replication with a switchover) and accept a short write freeze.

### Q32. What gates belong in a deployment pipeline to production?
**Level:** Intermediate

**Automated quality and security gates (tests, scans, policy), environment promotion of the same immutable artefact, deploy-time health checks with automatic rollback, and change controls proportional to risk (approvals for prod, freeze windows, error-budget gating).**

Build once, promote everywhere: the same image digest goes dev → staging → prod, with config injected per environment. Never rebuild per environment.

> **Follow-up trap:** "Manual approval makes prod safer." A manual click on a large batch of changes gives little assurance (rubber-stamping). Automated verification and small batches are safer. Keep human approval for high-risk changes and compliance, and make it informed (show the diff, test results, risk score).

---

## 4. Advanced: Reliability, HA and Disaster Recovery

### Q33. High availability vs fault tolerance vs disaster recovery?
**Level:** Basic

**HA keeps the service mostly up through redundancy and fast automatic failover. A brief blip is acceptable, e.g. multi-AZ with a load balancer. Fault tolerance keeps working with *no* interruption when a component fails (fully redundant, active-active, often more expensive). DR is the ability to recover after a large-scale event (region loss, data corruption, ransomware) within defined RTO/RPO.**

| | HA | Fault tolerance | DR |
|---|---|---|---|
| Handles | Instance/AZ failure | Component failure with zero impact | Region loss, corruption, deletion, ransomware |
| Interruption | Seconds–minutes | None | Minutes–hours (per RTO) |
| Example | Multi-AZ RDS failover (~1–2 min), ASG across AZs | Aurora storage 6 copies over 3 AZs, RAID, active-active clusters | Cross-region backups, pilot light, warm standby |

> **Follow-up trap:** "We have multi-AZ replication, so we don't need backups." Replication faithfully replicates `DROP TABLE` and ransomware encryption. HA is not backup. You need point-in-time, immutable, ideally cross-account backups.

### Q34. Define RTO and RPO, and map them to DR strategies.
**Level:** Intermediate

**RTO (Recovery Time Objective) is the maximum acceptable time to restore service. RPO (Recovery Point Objective) is the maximum acceptable data loss, measured in time. Lower RTO/RPO costs more, so strategies range from backup/restore to multi-site active-active.**

| Strategy | RTO | RPO | Cost | How |
|---|---|---|---|---|
| Backup & restore | Hours–day | Hours (last backup) | $ | Backups copied cross-region. Rebuild infra with IaC, then restore |
| Pilot light | 10s of minutes–hours | Minutes | $$ | Core data replicated (DB replica), infra defined but scaled to zero/minimal, scale up on failover |
| Warm standby | Minutes | Seconds–minutes | $$$ | Scaled-down full copy running, scale up + switch DNS |
| Multi-site active-active | ~0 / seconds | ~0 (near-zero, depends on replication) | $$$$ | Both regions serve traffic, data replicated (Aurora Global, Cosmos DB, DynamoDB global tables) |

Worked example: a payments ledger with RPO 0 needs synchronous replication (with a latency cost) or a strongly consistent multi-region database. A marketing CMS with RPO 24h is fine with nightly backups.

> **Follow-up trap:** "Our RTO is 1 hour — when did you last test it?" An untested DR plan is a hope. Run regular DR drills (game days, AWS Resilience Hub / Fault Injection Service, Azure Site Recovery test failover) and measure the actual RTO. Also: the DR plan must not depend on the failed region (e.g. a CI/CD system, IdP, DNS or secrets hosted only there).

### Q35. How do you calculate availability of serial and parallel components?
**Level:** Intermediate

**Serial (all must work): multiply availabilities. Parallel/redundant (any one suffices): 1 − product of the unavailabilities.**

- Serial: LB 99.99% × app 99.95% × DB 99.95% = 0.9999 × 0.9995 × 0.9995 ≈ **99.89%**.
- Parallel: two independent app instances at 99% each: 1 − (0.01 × 0.01) = **99.99%**.
- Two regions at 99.9% each, active-active: 1 − (0.001)² = 99.9999% *in theory*.

> **Follow-up trap:** "So two regions give six nines?" Only if failures are independent. Shared dependencies (global DNS, the IdP, a global control plane, the same bad deploy pushed to both, correlated config) break independence. Real-world gains are much smaller, and the failover mechanism itself can fail.

### Q36. Multi-AZ vs multi-region — when is multi-region worth it?
**Level:** Intermediate

**Multi-AZ protects against data-centre-level failures with low latency between zones (synchronous replication is feasible), and it is the default for production. Multi-region protects against regional outages and serves global latency or data residency needs, but it adds big complexity: data replication and consistency, failover orchestration, cost, and testing.**

Go multi-region when: the SLO needs more than a single region realistically provides (~99.95–99.99%), regulations require it, there is a global user base with latency requirements, or the business impact of a region outage justifies the cost.

> **Follow-up trap:** "Active-passive multi-region is cheap insurance." Only if you test failover regularly. Untested passive regions rot (stale AMIs, expired certs, quota limits too low to scale up, missing secrets).

### Q37. Vertical vs horizontal scaling?
**Level:** Basic

**Vertical scaling (scale up) adds CPU/RAM to one machine: simple, no code change, but bounded by the biggest instance, often needs a restart, and remains a single point of failure. Horizontal scaling (scale out) adds more instances behind a load balancer: near-unbounded and resilient, but requires stateless design or data partitioning.**

Kubernetes analogues: HPA (horizontal pods), VPA (vertical pod resources; in-place pod resize is beta/default-on in recent versions), Cluster Autoscaler / Karpenter / AKS Node Auto-Provisioning (nodes).

> **Follow-up trap:** "Can HPA and VPA run on the same deployment?" Not on the same metric (CPU/memory), because they fight. Use VPA in recommendation mode, or HPA on custom metrics with VPA on resources.

### Q38. What does "stateless" mean, and how do you make a service stateless?
**Level:** Basic

**A stateless instance keeps no client or session state in local memory or disk between requests. Any instance can serve any request, so instances can be added, removed or replaced freely.**

Move state out: sessions → Redis/DB or signed tokens (JWT); uploads → object storage (S3/Blob); caches → shared cache (with local cache as an optimisation only); scheduled jobs → a distributed scheduler or leader election; config → env/config service.

> **Follow-up trap:** "We use sticky sessions, so it is fine." Sticky sessions hide state. When that instance dies or scales in, users lose sessions, and load becomes uneven. Use them as a performance optimisation only, never for correctness.

### Q39. What is the 12-factor app? Which factors matter most for Kubernetes?
**Level:** Basic

**Twelve-Factor is a methodology for cloud-native, portable, scalable apps: I Codebase, II Dependencies, III Config, IV Backing services, V Build/release/run, VI Processes (stateless), VII Port binding, VIII Concurrency, IX Disposability, X Dev/prod parity, XI Logs, XII Admin processes.**

Most relevant for Kubernetes:
- **III Config in environment** → ConfigMaps/Secrets/env, same image for every environment.
- **V Strict build/release/run separation** → immutable images + per-environment config = release.
- **VI Stateless processes** → horizontal scaling.
- **IX Disposability** → fast startup, graceful SIGTERM shutdown.
- **XI Logs as event streams** → write to stdout, the platform collects them.
- **XII Admin processes** → K8s Jobs for migrations, not SSH.

Modern additions people mention: API-first, telemetry, security/identity ("Beyond the Twelve-Factor App"). Heroku open-sourced the manifesto in 2024 for community updates.

> **Follow-up trap:** "Config in env vars means secrets in env vars?" The principle is config separated from code, varying per deploy. Secrets are better delivered as mounted files or through a secrets manager (see the DevSecOps file).

### Q40. How do you design for graceful degradation?
**Level:** Intermediate

**Identify critical vs non-critical dependencies, and when a non-critical one fails, serve a reduced experience (cached data, defaults, hidden features) instead of failing the whole request. Use timeouts, circuit breakers, fallbacks, and load shedding that prioritises critical traffic.**

Example: if the recommendation service is down, the product page shows "popular items" from cache instead of returning a 500. Under overload, shed analytics or background traffic first, and keep checkout.

> **Follow-up trap:** "Fallbacks everywhere?" Fallback code paths are rarely exercised, so they are often broken when needed. Test them with chaos experiments. Sometimes "fail fast with a clear error" is better than a complex fallback.

### Q41. What is cell-based architecture / blast-radius reduction?
**Level:** Advanced

**Partition the system into independent, identical cells (each a full stack serving a subset of customers), with a thin routing layer mapping customers to cells. A failure or bad deploy affects only one cell's customers. Combined with shuffle sharding, two customers rarely share every cell.**

> **Follow-up trap:** "What's the hardest part?" The routing layer must be extremely simple and reliable (it is now the shared component), and you need cell-aware deployments, observability and migration tooling.

### Q42. How do you test backups and DR?
**Level:** Intermediate

**Restore regularly and automatically into an isolated environment and verify data integrity and application function. Run scheduled DR failover drills measuring actual RTO/RPO. Keep backups immutable and in a separate account/subscription (AWS Backup Vault Lock, Azure immutable vaults) to survive ransomware or a compromised admin.**

> **Follow-up trap:** "Backup job reports success every night." Success means the job ran, not that the data is restorable. Many teams discover at restore time that backups were empty, incomplete, or encrypted with a key that no longer exists.

---

## 5. Advanced: Distributed Systems Patterns

### Q43. Microservices vs monolith — how do you decide?
**Level:** Intermediate

**Microservices trade operational complexity (network calls, distributed data, observability, deployment tooling) for independent deployability and scaling by team. Pick them when multiple teams are blocked by a shared codebase and release train, not as a default. A well-structured modular monolith is often the right start.**

| | Monolith / modular monolith | Microservices |
|---|---|---|
| Deployment | One unit | Independent per service |
| Team scaling | Contention beyond a few teams | Teams own services end to end |
| Data | One DB, ACID transactions | DB per service, eventual consistency, sagas |
| Failure modes | Process crash | Partial failures, network latency, cascading failures |
| Ops cost | Low | High (CI/CD per service, mesh, tracing, platform team) |
| Debugging | Stack trace | Distributed tracing needed |

> **Follow-up trap:** "We split into 40 services but they all deploy together and share one database." That is a **distributed monolith**: all the costs of microservices with none of the benefits. Service boundaries should follow business capabilities/bounded contexts, with owned data.

### Q44. What does an API gateway do, and how is it different from a service mesh and a load balancer?
**Level:** Intermediate

**An API gateway is the north-south entry point for external clients: routing, authn/z (JWT/OAuth validation), rate limiting/quotas, request transformation, API versioning, caching, and developer keys/analytics. A service mesh handles east-west, service-to-service traffic (mTLS, retries, traffic splitting, telemetry). A load balancer distributes connections (L4) or requests (L7) across backends.**

Examples: AWS API Gateway, Azure API Management, Kong, Apigee, Envoy Gateway, NGINX. Kubernetes **Gateway API** standardises ingress/gateway configuration (GatewayClass, Gateway, HTTPRoute), and ingress-nginx is being retired (announced for March 2026), which pushes migrations to Gateway API implementations.

> **Follow-up trap:** "Put business logic in the gateway?" No. Gateways that aggregate and transform heavily become a bottleneck that every team must change (the ESB anti-pattern). Use the Backend-for-Frontend pattern for client-specific aggregation.

### Q45. Explain caching layers and caching strategies.
**Level:** Intermediate

**Cache at every layer where reads repeat: browser/client → CDN/edge → API gateway → application (local in-memory) → distributed cache (Redis/Memcached) → database buffer pool. Choose a strategy per data type: cache-aside, read-through, write-through, write-behind, plus TTL-based expiry.**

| Strategy | How | Pros | Cons |
|---|---|---|---|
| Cache-aside (lazy) | App reads cache. On miss, reads DB and populates the cache | Simple, cache only holds hot data | Miss penalty, stale until TTL/invalidation |
| Read-through | Cache library loads from DB on miss | Simpler app code | Tighter coupling |
| Write-through | Write to cache and DB synchronously | Cache always fresh | Write latency, caches cold data |
| Write-behind | Write to cache, async flush to DB | Fast writes | Data loss risk on cache failure |

> **Follow-up trap:** "What is a cache stampede (thundering herd) and how do you prevent it?" A hot key expires, and thousands of requests miss at once and hammer the DB. Prevent it with request coalescing/single-flight (one fetch, others wait), probabilistic early refresh, TTL jitter, and serving stale while revalidating.

### Q46. Why is cache invalidation hard, and what approaches exist?
**Level:** Advanced

**Because the cache and the source of truth update separately. Races between concurrent writes and reads can leave stale data in the cache indefinitely. Approaches: short TTLs (bounded staleness), delete-on-write (not update-on-write), event-driven invalidation via CDC, and versioned keys.**

Classic race: reader misses → reads old value from DB → writer updates DB → writer deletes cache key → reader writes the *old* value into the cache → stale until TTL. Mitigations: always have a TTL, delayed double delete, versioned or lease-based sets (Memcached leases), or CDC-driven invalidation (Debezium).

> **Follow-up trap:** "Use a 0 TTL for consistency?" Then you have no cache. Decide the acceptable staleness per data type with the business (prices: seconds; product descriptions: hours).

### Q47. Message queues vs event streams — SQS/Service Bus vs Kafka/Kinesis/Event Hubs?
**Level:** Intermediate

**Queues distribute tasks: each message is consumed by one worker and deleted after ack (SQS, RabbitMQ, Azure Service Bus queues). Streams are durable, ordered, replayable logs partitioned for scale. Many consumer groups read independently at their own offsets (Kafka, Kinesis, Event Hubs).**

| | Queue (SQS / Service Bus) | Log/stream (Kafka / Kinesis / Event Hubs) |
|---|---|---|
| Consumption | Competing consumers, message deleted after ack | Consumer groups track offsets, data retained |
| Replay | No (DLQ only) | Yes (re-read from offset/time) |
| Ordering | FIFO queues / sessions (with throughput limits) | Per partition |
| Scaling consumers | Add workers freely | Max parallelism = partition count |
| Use | Job/task processing, decoupling, load levelling | Event sourcing, analytics, CDC, fan-out to many consumers |

Why use either: decoupling, absorbing traffic spikes (load levelling), retries, and asynchronous workflows.

> **Follow-up trap:** "Kafka consumer lag keeps growing even though we added 10 more pods." If the topic has 6 partitions, only 6 consumers in a group get work, and the rest sit idle. Scale partitions (carefully, since keyed ordering changes) or speed up per-message processing. Use KEDA scaling on lag, capped at the partition count.

### Q48. Explain delivery semantics: at-most-once, at-least-once, exactly-once.
**Level:** Advanced

**At-most-once: may lose messages, never duplicates (ack before processing). At-least-once: never loses, may duplicate (ack after processing). This is the practical default. Exactly-once end-to-end is achieved by at-least-once delivery + idempotent processing, or transactional systems within a boundary (Kafka transactions for read-process-write inside Kafka).**

> **Follow-up trap:** "SQS FIFO / Kafka gives exactly-once, so my consumer needn't be idempotent?" Their guarantees cover the broker within a window or boundary. Your side effects (DB writes, external API calls, emails) are outside it. A crash after the side effect but before the ack causes redelivery, so consumers must be idempotent.

### Q49. What is idempotency and how do you implement it?
**Level:** Intermediate

**An operation is idempotent if performing it several times has the same effect as performing it once. You implement it with client-generated idempotency keys stored with the result, natural unique constraints, conditional writes, or upserts, so retries and redeliveries are safe.**

```text
POST /payments
Idempotency-Key: 7f3c9a1e-...      # client generates once per logical operation

Server:
  BEGIN
    INSERT INTO idempotency_keys(key, request_hash, status) VALUES (...)   -- unique constraint
    -- conflict → return the stored response (or 409 if the request body differs)
    perform charge, store response
  COMMIT
```

HTTP: GET, PUT and DELETE are idempotent by definition. POST is not, unless you add keys (as Stripe does).

> **Follow-up trap:** "Check whether the key exists, then insert — idempotent?" Check-then-act is a race: two concurrent retries both see "not exists". Rely on an atomic unique constraint or conditional write (DynamoDB `attribute_not_exists`).

### Q50. Explain retries with exponential backoff and jitter. What are retry storms?
**Level:** Intermediate

**Retry only transient failures (timeouts, 503, 429, connection resets) on idempotent operations, with exponentially growing waits, randomised by jitter so clients do not retry in sync, a maximum number of attempts, and an overall deadline. Uncoordinated retries at every layer multiply load and turn a small blip into an outage (a retry storm).**

```text
sleep = random(0, min(cap, base * 2^attempt))      # "full jitter"
base=100ms, cap=10s → attempt 0: 0–100ms, 1: 0–200ms, 2: 0–400ms, ...
```

Retry amplification: 3 layers each retrying 3 times = 3 × 3 × 3 = **27×** load on the bottom service at exactly the moment it is struggling.

Mitigations: retry at one layer only (usually the edge or the client SDK), **retry budgets** (e.g. retries ≤ 10% of requests, as Envoy/Finagle support), honour `Retry-After`, and combine with circuit breakers.

> **Follow-up trap:** "Retry a POST that timed out?" A timeout does not mean the operation failed. It may have succeeded. Without an idempotency key you risk double charging.

### Q51. Explain the circuit breaker pattern.
**Level:** Intermediate

**A circuit breaker wraps calls to a dependency and tracks failures. When the failure rate crosses a threshold it *opens*, failing fast (or using a fallback) without calling the dependency. After a cool-down it goes *half-open* to let trial requests through, and closes again if they succeed.**

States: **Closed** (normal, counting failures) → **Open** (fail fast for N seconds) → **Half-open** (limited probes) → Closed or Open again.

Benefits: protects the struggling dependency so it can recover, frees caller threads/connections (avoids cascading failure), and gives fast responses.

Implementations: Resilience4j (Java), Polly (.NET), Envoy/Istio outlier detection + connection pool limits (`DestinationRule`).

```yaml
apiVersion: networking.istio.io/v1
kind: DestinationRule
spec:
  host: inventory
  trafficPolicy:
    connectionPool:
      tcp: { maxConnections: 100 }
      http: { http1MaxPendingRequests: 50, maxRequestsPerConnection: 10 }
    outlierDetection:
      consecutive5xxErrors: 5
      interval: 10s
      baseEjectionTime: 30s
      maxEjectionPercent: 50
```

> **Follow-up trap:** "Istio outlier detection is a circuit breaker?" It ejects individual unhealthy *hosts* from the pool. That is per-instance, not "the whole dependency is down". Connection pool limits give the fail-fast overload protection. Application-level breakers can also provide fallbacks, which the mesh cannot.

### Q52. What are timeouts, bulkheads and load shedding?
**Level:** Intermediate

**Timeouts bound how long you wait, and every network call needs one, shorter than the caller's own deadline (deadline propagation). Bulkheads isolate resources (separate thread/connection pools per dependency) so that one slow dependency cannot exhaust everything. Load shedding rejects excess work early (429/503) to keep serving what you can within capacity.**

Timeout budget example: the client gives 2s. The gateway sets 1.8s, the service gives the DB 300ms and inventory 500ms, with no retries beyond the remaining budget.

> **Follow-up trap:** "Default HTTP client timeout is infinite in many libraries." A dependency that hangs (rather than fails) then ties up every thread, and the whole service freezes. That is the most common cascading-failure cause.

### Q53. What is rate limiting and which algorithms exist?
**Level:** Intermediate

**Rate limiting caps request rates per client/key to protect capacity and enforce fairness. Algorithms: token bucket (allows bursts up to the bucket size, refills at a steady rate; the most common), leaky bucket (smooths the output rate), fixed window (simple, but bursty at window edges), and sliding window log/counter (more accurate).**

Distributed rate limiting needs a shared store (Redis + Lua, Envoy global rate limit service) or approximate local limits per instance (limit ÷ replicas). Return `429 Too Many Requests` with `Retry-After`.

> **Follow-up trap:** "Fixed window of 100/min — can a client send 200 in 2 seconds?" Yes: 100 at 00:59 and 100 at 01:00. Sliding windows or token buckets fix this.

### Q54. How do you scale a relational database — read replicas, partitioning, sharding?
**Level:** Advanced

**In order of complexity: optimise queries and indexes, then vertical scaling, then connection pooling (PgBouncer/RDS Proxy), then caching, then read replicas for read-heavy load, then partitioning tables within one DB, then functional split (separate DBs per service), and only then horizontal sharding across database instances, which adds the most complexity.**

- **Read replicas**: async replication, so there is **replication lag**: read-your-writes problems (a user updates their profile and sees the old one). Route reads that need freshness to the primary, or use session stickiness/LSN tracking.
- **Partitioning** (Postgres declarative partitioning by range/list/hash): helps with large tables, maintenance and archival, but it is still one server.
- **Sharding**: data split by a shard key across instances. Choosing the key is the critical decision (even distribution, query locality). Problems: cross-shard joins/transactions, resharding, hot shards (a celebrity tenant). Options: Citus, Vitess, application-level sharding, or a distributed SQL database (Aurora Limitless, CockroachDB, Spanner, YugabyteDB, Cosmos DB for PostgreSQL).

> **Follow-up trap:** "Shard by `created_at`?" All new writes hit the newest shard, a classic hot spot. Shard by a high-cardinality, evenly distributed key used in most queries (`tenant_id`, `user_id`), often hashed.

### Q55. Explain the CAP theorem (and PACELC).
**Level:** Intermediate

**CAP: in a distributed data store, during a network partition (P) you must choose between consistency (C: every read sees the latest write or an error) and availability (A: every request gets a non-error response). Partitions are not optional, so the real choice is CP or AP *during a partition*. PACELC adds: Else (no partition), you trade Latency vs Consistency.**

| System | Partition behaviour | Else |
|---|---|---|
| Single-primary Postgres with sync replica | CP (may refuse writes) | Favours C |
| DynamoDB / Cassandra (default settings) | AP (eventual consistency, tunable) | Favours L |
| etcd / ZooKeeper / Consul (Raft/ZAB quorum) | CP (minority side unavailable) | C |
| Cosmos DB | Tunable: 5 consistency levels from strong to eventual | Tunable |
| Spanner | CP (TrueTime, effectively highly available) | C, with latency |

> **Follow-up trap:** "Choose CA?" A CA system only exists if partitions never happen, i.e. a single node. In any networked distributed system you cannot opt out of P. Also, CAP's "consistency" means linearizability, not the C in ACID.

### Q56. Why does etcd need an odd number of members?
**Level:** Intermediate

**Raft needs a majority quorum, floor(n/2)+1, to commit writes. 3 members tolerate 1 failure, 5 tolerate 2. Going 3 → 4 raises the quorum to 3 without tolerating any extra failure, so even counts add cost and latency with no extra resilience.**

| Members | Quorum | Failures tolerated |
|---|---|---|
| 1 | 1 | 0 |
| 3 | 2 | 1 |
| 4 | 3 | 1 |
| 5 | 3 | 2 |
| 7 | 4 | 3 |

> **Follow-up trap:** "Put 2 etcd members in AZ-a and 1 in AZ-b?" Losing AZ-a loses quorum. Spread 3 members across 3 AZs.

### Q57. What are the Saga and Outbox patterns?
**Level:** Advanced

**A saga replaces a distributed transaction with a sequence of local transactions, each with a compensating action on failure (orchestrated by a coordinator, or choreographed via events). The transactional outbox writes the business change and the outgoing event in the same local DB transaction, then a relay (polling or CDC with Debezium) publishes the event, which prevents "DB committed but the event was lost" (dual-write) bugs.**

Example saga: Order created → reserve inventory → charge payment → (payment fails) → compensate: release inventory → cancel order.

> **Follow-up trap:** "Why not just publish to Kafka right after the DB commit?" If the process crashes between the commit and the publish, the event is lost, and if you publish first and the commit fails, you have a phantom event. That is the dual-write problem the outbox solves. Consumers still need idempotency, because the relay is at-least-once.

### Q58. What are consistency models you should know?
**Level:** Advanced

**Strong (linearizable): reads see the latest committed write. Sequential/causal: operations respect order or causality. Read-your-writes / monotonic reads: session guarantees. Eventual: replicas converge if writes stop.**

Practical framing: pick per use case. Account balances need strong consistency. Social feed counters can be eventual. Most user-facing flows need at least read-your-writes.

> **Follow-up trap:** "S3 is eventually consistent." Outdated. Since December 2020, S3 provides strong read-after-write consistency for all PUTs and DELETEs.

---

## 6. Chaos Engineering, Capacity Planning and Load Testing

### Q59. What is chaos engineering and how do you start safely?
**Level:** Intermediate

**Chaos engineering is disciplined experimentation: inject realistic failures (instance/pod kill, AZ outage, latency, dependency errors, CPU/memory stress, DNS failure) to verify a hypothesis about the system's steady-state behaviour, and find weaknesses before real incidents do.**

Process:
1. Define **steady state** with metrics (SLIs: success rate, p99).
2. **Hypothesis**: "If one AZ's nodes are lost, checkout success stays ≥ 99.9% and recovers within 5 minutes."
3. Smallest **blast radius** first: dev/staging, one pod, a small percentage of traffic. Have abort conditions (stop if SLO burn > X).
4. Run, observe, compare.
5. Fix weaknesses, automate the experiment, expand scope (eventually prod, during business hours with people watching).

Tools: AWS Fault Injection Service (FIS), Azure Chaos Studio, Chaos Mesh, LitmusChaos, Gremlin, Steadybit, Toxiproxy. **Game days** run scenarios with teams to also practise people and process.

> **Follow-up trap:** "Chaos engineering means randomly breaking prod." No. It is controlled, hypothesis-driven, with a minimal blast radius, abort switches and monitoring. Breaking prod without observability is just causing outages.

### Q60. How do you do capacity planning?
**Level:** Intermediate

**Model demand (organic growth trend + known events + seasonality) against measured per-instance capacity (from load tests) at a target utilisation that leaves headroom for failure (N+1, or N+2 across AZs) and for autoscaling lag. Then provision, reserve and budget accordingly, and review regularly.**

Worked example:
- Peak today: 3,000 RPS. Expected growth 40% over the next 12 months, plus a 2× marketing event → plan for 3,000 × 1.4 × 2 = **8,400 RPS**.
- Load test: one pod handles 250 RPS at p99 < 300 ms at ~70% CPU.
- Pods needed: 8,400 / 250 = 34 pods. Add AZ failure tolerance: spread over 3 AZs, so losing one AZ leaves 2/3 capacity → 34 × 1.5 = **51 pods** at peak.
- Nodes: if 8 pods fit per node (by requests) → 7 nodes per AZ (≈ 21 total), plus surge headroom for rolling updates.
- Check downstream limits: DB connections (51 pods × 20 pool = 1,020 connections, which needs a proxy/pooler), API quotas, cloud service quotas (vCPU limits per region), and NAT/IP addresses in subnets.

> **Follow-up trap:** "Autoscaling means no capacity planning." Autoscaling needs headroom to react (new nodes take minutes), quotas high enough, and downstream systems (databases, third-party APIs) that may not autoscale at all.

### Q61. What types of performance/load tests exist?
**Level:** Basic

**Load test (expected peak), stress test (beyond peak to find the breaking point and failure mode), spike test (sudden surge), soak/endurance test (hours at normal load, to find leaks and degradation), and scalability test (does capacity grow linearly with instances?).**

```javascript
// k6 example: ramp up, hold, check SLO-style thresholds
import http from 'k6/http';
import { check, sleep } from 'k6';
export const options = {
  stages: [
    { duration: '5m', target: 500 },
    { duration: '20m', target: 500 },
    { duration: '5m', target: 0 },
  ],
  thresholds: {
    http_req_failed: ['rate<0.001'],
    http_req_duration: ['p(99)<300'],
  },
};
export default function () {
  const res = http.get('https://staging.example.com/api/products');
  check(res, { 'status 200': (r) => r.status === 200 });
  sleep(1);
}
```

Tools: k6 (Grafana), JMeter, Gatling, Locust, Azure Load Testing (JMeter/Locust), Distributed Load Testing on AWS.

> **Follow-up trap:** "Load test showed 5,000 RPS, prod fell over at 2,000." Common causes: unrealistic test data (all cache hits, one user ID), the test bypassed the CDN/WAF/auth, a prod-only dependency, coordinated omission in the tool (the closed model hides latency), or a smaller environment that does not scale linearly.

### Q62. What is Little's Law and how do you use it?
**Level:** Advanced

**L = λ × W: average concurrency in a system = arrival rate × average time in the system. Use it to size thread pools, connection pools and concurrency limits.**

Example: 400 RPS, average latency 250 ms → 400 × 0.25 = **100 concurrent requests** in flight. If each holds a DB connection for 50 ms, DB concurrency is 400 × 0.05 = 20 connections, so a pool of ~30 per fleet (with headroom) is enough. Note that if latency doubles to 500 ms during a slowdown, concurrency doubles to 200 and may exhaust the thread pools, which is how latency turns into an outage.

> **Follow-up trap:** "Doubling pool size fixes timeouts?" If the bottleneck is the database, more concurrent connections increases contention and makes latency worse. Find the constraint first.

### Q63. What is the Universal Scalability Law / why doesn't scaling stay linear?
**Level:** Advanced

**Throughput gains from adding instances diminish because of contention (serialised parts of the work, as in Amdahl's law) and coherency costs (coordination between nodes, e.g. locks, cache invalidation, consensus). Past a point, adding nodes can even reduce throughput.**

> **Follow-up trap:** "Add more pods" does not help when every pod contends on the same DB row, lock or a single-partition queue. Redesign the hot spot (partition the key, batch, queue).

---

## 7. System Design Prompts (Full Answers)

> **How to structure any design answer (about 35–45 minutes):** (1) Clarify requirements and scale (2–5 min). (2) State assumptions and non-functional requirements: SLOs, security, compliance, cost. (3) High-level architecture. (4) Deep-dive on 2–3 components. (5) Failure modes and trade-offs. (6) How you would roll it out and measure success. Talk through the trade-offs out loud. Interviewers grade reasoning, not one "right" diagram.

### Q64. Design a CI/CD platform for 100 microservices.
**Level:** Advanced

**Build a self-service, templated platform: one reusable pipeline definition (versioned templates) used by every repo, build once into a signed, immutable artefact, GitOps-based promotion across environments with progressive delivery and automated rollback, security and policy gates built in, ephemeral autoscaled runners, and DORA/SLO metrics. Teams own their services, and the platform team owns the paved road.**

**1. Clarify requirements**
- 100 services, ~15–20 teams, polyglot (Java, Go, Node, Python), Kubernetes (EKS/AKS) in dev/staging/prod, maybe multiple regions.
- Goals: lead time < 1 day, deploy on demand, change failure rate < 15%, MTTR < 1h. Compliance: audit trail, separation of duties.
- Scale: ~300–500 builds/day, peaks at business hours.

**2. Architecture**

```
 Dev → PR (GitHub/Azure Repos)
        │  CI (GitHub Actions / ADO / GitLab) using shared reusable workflow templates @v3
        │   lint → unit tests → SAST/SCA/secret/IaC scans → build (BuildKit, cache) →
        │   image scan → SBOM → sign (cosign keyless) → push by digest (ECR/ACR)
        ▼
  Merge to main → CI opens PR to GitOps "env repo" bumping digest (or Argo CD Image Updater)
        ▼
  Argo CD (ApplicationSets per cluster/env) syncs → Argo Rollouts canary w/ Prometheus analysis
        │   Kyverno admission: verify signature, PSA restricted, required labels/limits
        ▼
  dev (auto) → staging (auto + integration/DAST) → prod (approval for high-risk, ring rollout per region)
        ▼
  Observability: deploy annotations, SLO burn alerts → auto-rollback; DORA metrics dashboard
```

**3. Key design decisions**
- **Repo strategy**: polyrepo per service (independent ownership), or a monorepo with path-based triggers and build graph tooling (Bazel/Nx/Turborepo). Either works. Polyrepo needs strong templates and Renovate to keep templates current.
- **Pipeline as reusable templates**: GitHub reusable workflows / ADO `extends` templates, semantically versioned. Service repos contain ~10 lines that reference `platform/pipelines/.github/workflows/service.yml@v3`. With ADO `extends` + required template checks you can also *enforce* that pipelines use the approved template.
- **Build once, promote the digest**: environment config lives in Helm values / Kustomize overlays in the GitOps repo, never baked into the image.
- **GitOps (pull-based)** with Argo CD: clusters pull desired state, there are no cluster credentials in CI, a git-based audit trail, drift detection, and rollback = git revert. ApplicationSets generate apps for 100 services × N clusters from one definition.
- **Progressive delivery**: Argo Rollouts canary with automated analysis on SLO metrics, ring deploys (1 region → all). Feature flags for risky features.
- **Runners**: ephemeral, autoscaled (Actions Runner Controller on K8s or ADO scale-set agents on VMSS), separate pools for prod deployments, no persistent state. Remote build cache (BuildKit registry cache), dependency proxy (Artifactory/Nexus/CodeArtifact) for speed and supply-chain control.
- **Security**: OIDC federation to the cloud (no static keys), least-privilege roles per environment, signed images verified at admission, SBOMs stored, policy-as-code in CI and the cluster, secrets via ESO from Vault/Secrets Manager/Key Vault.
- **Tests**: unit + contract tests (Pact) per service so teams do not need a full shared integration environment. Ephemeral preview environments per PR (namespace per PR via ApplicationSet PR generator) for selected services.
- **Infra**: Terraform modules for cloud infra (separate pipeline with plan in PR, apply after approval), clear ownership boundary: Terraform owns clusters, IAM, databases; Argo CD owns in-cluster manifests.
- **Developer portal**: Backstage templates to create a new service with repo, pipeline, Helm chart, dashboards, SLOs in minutes. Scorecards show which services lag on template versions.

**4. Scale and failure modes**
- Template change breaks 100 pipelines → version templates, canary template changes on a few repos, automated Renovate PRs to bump.
- Argo CD at scale → controller sharding, ApplicationSet, separate Argo instances per environment or a hub-spoke model. Monitor sync and reconcile latency.
- Shared dependency outage (registry, GitHub) → pull-through caches and mirrors, documented break-glass deploy path (still signed and audited).
- Noisy cascading deploys → a deployment freeze driven by the error budget policy, and per-service rollbacks.
- Secrets/credentials sprawl → OIDC everywhere, no long-lived keys.

**5. Metrics of success**: DORA metrics per team (trends, not targets), pipeline duration p50/p95 (< 10 min CI), queue time for runners, template adoption %, change failure rate, % of images signed, developer satisfaction surveys.

> **Follow-up trap:** "How do you stop 100 teams from each building their own pipeline?" Make the paved road better than the alternative (fast, secure by default, less to maintain), version and support it like a product, and use light enforcement (required template checks for prod deploy, admission policies requiring signatures) instead of mandates alone.

### Q65. Design a zero-downtime deployment for a customer-facing web service with a database.
**Level:** Advanced

**Zero downtime needs every layer to tolerate two versions running at once: stateless app instances behind health-checked load balancing, graceful connection draining, backward-compatible API and schema changes (expand/contract), progressive traffic shifting with automated health analysis, and a tested rollback path.**

**1. Requirements**: Kubernetes-hosted API + frontend, PostgreSQL, 99.95% SLO, deploys several times a day, no maintenance windows.

**2. Layers and mechanisms**

| Layer | Mechanism |
|---|---|
| Edge | CDN/WAF; static frontend assets versioned (content-hashed filenames) so old and new HTML both find their assets |
| Load balancing | Ingress/Gateway with readiness-based endpoints; ALB target group deregistration delay ≈ preStop delay |
| Pods | Readiness probe (only ready when warmed up), startup probe for slow boot, `preStop` sleep 5–15s, SIGTERM handling, `terminationGracePeriodSeconds` > drain time |
| Rollout | `maxUnavailable: 0`, `maxSurge: 25%`, or Argo Rollouts canary 5% → 25% → 50% → 100% with Prometheus analysis (5xx ratio, p99) and automatic abort |
| Capacity | PodDisruptionBudget (`minAvailable` or `maxUnavailable: 1`), HPA min replicas ≥ 3 across zones (topologySpreadConstraints), cluster headroom for surge |
| API compatibility | Additive changes only, versioned APIs, tolerant readers; consumers deployed before producers remove fields |
| Database | Expand/contract migrations run as a separate pre-deploy Job (Flyway with lock), online DDL (`CREATE INDEX CONCURRENTLY`), backfills in throttled batches; never a destructive change in the same release as the code that stops using it |
| Sessions | Externalised (Redis/JWT) so pod replacement does not log users out |
| Long connections | WebSockets: connection draining, clients auto-reconnect with backoff |
| Background workers | Idempotent jobs, graceful stop finishing the current job, queue visibility timeout > job time |
| Release | Feature flags for user-visible behaviour, so deploy ≠ release, plus kill switches |

**3. Rollout sequence**
1. CI: build, test, scan, sign → digest.
2. Pre-deploy: run the *expand* migration (backward compatible). Verify the old version still works (it does by design).
3. Canary: 5% traffic → analysis for 10 minutes on SLIs vs the stable baseline. Abort → automatic shift back to stable (seconds).
4. Progressive increase → 100%. Old ReplicaSet scaled down after the bake time (kept for fast rollback).
5. Enable the feature flag gradually.
6. Later release: *contract* migration after confirming no running version uses the old schema.

**4. Failure modes**: migration locks a hot table (test against a prod-size snapshot, `lock_timeout`), new pods pass readiness but fail on real traffic (canary catches it), insufficient capacity for surge (cluster autoscaler too slow → keep a buffer or overprovisioning pause pods), DNS-based switch slowness (avoid DNS for cutover), cache schema change (version the cache keys).

> **Follow-up trap:** "Can you guarantee zero dropped requests?" Not strictly. Client-side retries on idempotent requests cover the residual races (connection resets during draining). The goal is no user-visible errors within the SLO, and you should measure that during deploys (5xx rate annotated by deploy).

### Q66. Design a multi-region active-active architecture.
**Level:** Advanced

**Serve users from the nearest healthy region via global traffic management, keep each region independently capable of handling full load (or failover load), choose a data strategy per data type (globally replicated multi-writer for some, a single-writer home region for strongly consistent data), avoid cross-region synchronous calls on the request path, and continuously test regional evacuation.**

**1. Clarify**: Why active-active? (A ≥ 99.99% SLO, global latency, regional fault isolation.) What consistency does each data type need? What are RTO/RPO? What is the budget (2×+ cost)? Any data residency requirements?

**2. Architecture**

```
           Users
             │
   Global DNS / Anycast LB (Route 53 latency+health / AWS Global Accelerator /
              Azure Front Door / Traffic Manager)
        ┌────┴─────┐
   Region A        Region B         (each: multi-AZ, own K8s clusters, own cache,
   ├ API GW/WAF    ├ API GW/WAF      own queues, own observability stack, own secrets)
   ├ Services      ├ Services
   ├ Cache (local) ├ Cache (local)
   └ DB  ⇄  replication  ⇄  DB      (DynamoDB global tables / Cosmos DB multi-region writes /
                                      Aurora Global (single writer) / Spanner / CockroachDB)
```

**3. Data strategy (the hardest part)**
- **Multi-writer, eventually consistent** (DynamoDB global tables, Cosmos DB multi-region writes, Cassandra): low latency locally. Conflicts resolved by last-writer-wins or custom merge, so it fits carts, preferences, sessions, catalogue.
- **Single-writer with read replicas everywhere** (Aurora Global Database, Azure SQL failover groups): strong consistency for writes. Remote-region writes pay cross-region latency or are routed to the home region. Failover promotes the secondary (managed RPO typically ~seconds).
- **Home-region / partitioned by user**: each user or tenant is homed in one region (writes there), and other regions route their writes there. This avoids conflicts and helps with data residency.
- **Strongly consistent global** (Spanner, CockroachDB, YugabyteDB): consensus across regions, with write latency of tens to over 100 ms.
- Money/ledger: avoid multi-writer conflicts. Use single-writer per account, plus idempotency keys globally unique (UUIDs, not per-region sequences).

**4. Stateless and request-path rules**
- No synchronous cross-region calls on the hot path, so each region is self-sufficient.
- Async replication of events via a cross-region event bus (Kafka MirrorMaker 2 / Confluent Cluster Linking, EventBridge global endpoints, Event Hubs geo-replication), with idempotent consumers.
- Caches are regional and rebuildable. Invalidation via replicated events.
- Global uniqueness: UUIDv7/ULIDs, not auto-increment.

**5. Capacity and failover**
- Each region runs at ≤ 50% of the capacity it would need to absorb the other's traffic (for 2 regions), or N+1 for 3 regions (3 regions at ≤ 66%, which is cheaper than 2 at 50%).
- Health-based traffic steering with sensible DNS TTLs (30–60s) or anycast (Global Accelerator/Front Door) for faster shifts.
- **Static stability**: failover must not depend on control-plane actions in the failed region (pre-provisioned capacity, pre-scaled quotas), because control planes are often impaired during regional events.
- Avoid global single points: a global IdP, DNS provider, CI/CD and secrets must survive a region loss.

**6. Operations**
- Deploy region by region (ring), never both at once.
- Observability per region plus global SLO views, and alerts on replication lag.
- Regular regional evacuation drills (shift 100% of traffic away from one region during business hours).
- Runbooks for split-brain and conflict reconciliation.

**7. Trade-offs to state explicitly**: 2–3× cost, much more complexity, eventual consistency visible to users (design the UX for it), harder debugging, and data residency constraints. Often **active-passive (warm standby)** with tested failover meets the business need at much lower cost.

> **Follow-up trap:** "With active-active, what happens to a write made in region A just before A fails?" With async replication it may be lost (RPO > 0) or replayed later and conflict. If that is unacceptable for that data, you need synchronous/consensus replication (higher latency) or a single-writer design with a known RPO. There is no free lunch (CAP/PACELC).

---

## 8. Behavioural Questions (STAR)

> **STAR guidance**
> - **S**ituation (10–15%): context in 2–3 sentences: team, system, scale, stakes.
> - **T**ask (10%): *your* responsibility or goal.
> - **A**ction (50–60%): what *you* did, step by step, with technical specifics. Say "I", not "we", for your own part.
> - **R**esult (15–20%): measurable outcome (minutes saved, % improvement, incidents avoided), plus what you learned and what you would do differently.
>
> Rules: keep each answer to 2–3 minutes. Prepare 6–8 real stories that can each answer several questions. Use numbers. Show ownership, collaboration, and learning. Never blame individuals. **Use only real experiences.** The skeletons below are structure templates, so fill the brackets with your own facts. Labs and personal projects are fine if you say so honestly.

### Q67. Tell me about an outage or production incident you handled.
**Level:** Behavioural

**Show calm, structured response: mitigate first, communicate, then find the root cause and fix it systemically.**

Skeleton:
- **S**: "[Service] serving [scale/users] started returning [errors/latency] at [time], affecting [impact]."
- **T**: "I was [on-call / incident lead / the engineer who owned X], responsible for restoring service."
- **A**: "I confirmed impact using [dashboard/SLO alert], declared [SEV], checked recent changes and found [deploy/config change], **rolled back first** to stop the impact, then posted updates every [N] minutes. After mitigation I used [traces/logs/metrics] to find the cause: [technical cause]."
- **R**: "Service recovered in [X] minutes. In the blameless postmortem we added [canary analysis / alert / guardrail], and we have not had a recurrence. Lesson: [e.g. rollback before root cause]."

> **Follow-up trap:** "What would you do differently?" Always have a real answer (faster detection, earlier escalation, a better runbook). "Nothing" signals a lack of reflection.

### Q68. Tell me about a disagreement with a teammate or manager.
**Level:** Behavioural

**Show that you disagree with data and respect, seek to understand, and commit once a decision is made.**

Skeleton:
- **S**: "We disagreed on [e.g. Helm vs Kustomize / migrating to a new CI tool / release timing]."
- **T**: "I needed to reach a decision that worked for the team without damaging the relationship."
- **A**: "I first asked about their concerns ([their reasons]). I proposed evaluating both against agreed criteria ([cost, learning curve, security]) and built a small proof of concept / gathered data ([numbers]). We reviewed it together [with the lead]."
- **R**: "We chose [option]. [Even though it was not my preference, I committed to it fully / my proposal was adopted with their improvement X]. The relationship stayed strong. I learned to [bring data early / separate the decision from ego]."

> **Follow-up trap:** "And if you were overruled and you were right?" Disagree and commit. Raise risks in writing, agree on signals that would trigger revisiting the decision, then execute well.

### Q69. Tell me about an automation you built.
**Level:** Behavioural

**Quantify the toil before and after, explain the technical choices, and show adoption.**

Skeleton:
- **S**: "[Task] took [time] per [week/release] and caused [errors], e.g. manual environment provisioning, certificate renewal, release notes."
- **T**: "I took ownership of automating it."
- **A**: "I [measured the current effort], designed [pipeline/Terraform module/script/operator] using [tools], added [tests, idempotency, guardrails], documented it, and onboarded [teams]."
- **R**: "Reduced [X hours → Y minutes], eliminated [class of errors], used by [N teams]. Freed time for [project]."

> **Follow-up trap:** "How did you make sure people actually used it?" Talk about docs, demos, making it the default path, and gathering feedback.

### Q70. Tell me about a mistake you made in production.
**Level:** Behavioural

**Own it fully, show the fast response, and focus on the systemic fix.**

Skeleton:
- **S**: "I [ran a command / merged a config / applied Terraform] that [caused impact]."
- **T**: "I had to restore service and make sure it could not happen again."
- **A**: "I noticed through [alert/monitoring], immediately told the team, [rolled back/restored], and wrote the postmortem myself. I identified why the system allowed it: [no plan review / no environment protection / ambiguous naming]."
- **R**: "Impact limited to [X]. We added [required plan review, `prevent_destroy`, protected environments, a dry-run]. I learned [specific lesson]."

> **Follow-up trap:** Do not pick a trivial mistake or one that blames someone else. Interviewers look for honesty and learning.

### Q71. Tell me about a time you balanced speed of delivery against reliability or security.
**Level:** Behavioural

**Show that you used data (error budgets, risk assessment) and found a middle path instead of saying a flat yes or no.**

Skeleton:
- **S**: "Product wanted to ship [feature] by [date], but [risk: no load test / failing security scan / SLO burning]."
- **T**: "Find a way to meet the business need without unacceptable risk."
- **A**: "I quantified the risk ([error budget state / CVE exploitability]), proposed options: [ship behind a feature flag to 5% / time-boxed exception with mitigation / phased release], and agreed on rollback criteria."
- **R**: "We shipped [on time / X days later] with [outcome]. The approach became [our standard exception process]."

### Q72. Tell me about a time you improved a CI/CD pipeline or process.
**Level:** Behavioural

**Show a measured before/after, root-cause thinking about the bottleneck, and the technical depth.**

Skeleton:
- **S**: "Builds took [X min] / deployments were [manual, weekly], with a change failure rate of [Y]."
- **T**: "I was asked to / chose to improve [lead time, reliability]."
- **A**: "I profiled the pipeline and found [bottleneck: no caching, serial tests, large images]. I implemented [parallel jobs, layer caching, multi-stage builds, test splitting, GitOps, canary]."
- **R**: "[X → Y min], deployment frequency from [weekly → daily], [failure rate change]."

### Q73. Tell me about a time you had to learn a new technology quickly.
**Level:** Behavioural

**Show a structured learning approach and delivery under time pressure.**

Skeleton: "**S**: We needed [Kubernetes/Terraform/Istio] for [project] in [timeframe]. **T**: I had [little] experience. **A**: I [read the official docs, built a lab, paired with someone experienced, started with the smallest production-relevant slice, asked for reviews]. **R**: Delivered [outcome] by [date], and wrote [internal guide] for others."

### Q74. Tell me about handling several urgent priorities at once.
**Level:** Behavioural

**Show prioritisation by impact, transparency with stakeholders, and delegation.**

Skeleton: "**S**: [An incident + a release deadline + an audit request] at the same time. **T**: Decide what to do first. **A**: I ranked by user/business impact and time sensitivity, communicated the trade-offs to [stakeholders], delegated [X], and time-boxed [Y]. **R**: [Outcome]. Each stakeholder knew the status, nothing important was dropped."

### Q75. Tell me about convincing a team to adopt a practice or tool without formal authority.
**Level:** Behavioural

**Show influence through evidence, pilots and empathy for the adopters' pain points.**

Skeleton: "**S**: Teams were [deploying manually / using static cloud keys / without monitoring]. **T**: I wanted them to adopt [GitOps / OIDC / SLOs] but did not manage them. **A**: I found a team with the strongest pain, ran a pilot, measured results, made adoption easy (templates, docs, pairing sessions), and shared the results in [demo/guild]. **R**: [N] teams adopted within [time], with [metric improvement]."

### Q76. Tell me about a project that failed or did not go as planned.
**Level:** Behavioural

**Show honest analysis, what you learned, and how you applied it later.**

Skeleton: "**S**: [Migration/tool rollout] aimed to [goal]. **T**: My role was [X]. **A**: We [what happened, e.g. underestimated dependencies, did not involve users early]. When I realised, I [escalated, re-scoped, proposed a phased approach]. **R**: [Partial outcome]. Lesson: [validate assumptions with a pilot / define success criteria up front], which I applied in [later project] with [better result]."

### Q77. Tell me about working with a difficult stakeholder or a team that resisted change.
**Level:** Behavioural

**Show that you understood their incentives and found common ground.**

Skeleton: "**S**: [Team] resisted [new process] because [their concern: extra work, risk to deadlines]. **T**: Get alignment. **A**: I met them 1:1, listened, adjusted the plan to [reduce their effort / phase it in / automate their part], and agreed on success criteria. **R**: [They adopted it / became advocates], [metric]."

### Q78. Tell me about mentoring or helping a colleague grow.
**Level:** Behavioural

**Show deliberate teaching (not just doing the work for them) and a measurable outcome for the person.**

Skeleton: "**S**: A [junior engineer / new joiner] needed to get productive in [Kubernetes/on-call]. **T**: I volunteered to support them. **A**: I set up [pairing sessions, shadow on-call, gradually harder tasks, code review with explanations], and let them lead [X] with me as backup. **R**: Within [time] they [joined the on-call rotation / delivered Y independently]."

### Q79. Tell me about a time you reduced cost.
**Level:** Behavioural

**Show data-driven analysis and savings without hurting reliability.**

Skeleton: "**S**: Cloud spend for [area] was [amount / growing X%]. **T**: Reduce it without impacting SLOs. **A**: I analysed [Cost Explorer / Azure Cost Management / Kubecost], found [over-provisioned requests, idle environments, unattached volumes, NAT data transfer, log ingestion], and implemented [rightsizing with VPA recommendations, Spot/Karpenter consolidation, dev environment schedules, savings plans/reservations, log filtering]. **R**: Saved [amount/%] per month, with no SLO impact, and added [budgets/alerts/showback] to sustain it."

### Q80. Tell me about a security issue you identified or handled.
**Level:** Behavioural

**Show a sense of urgency, correct prioritisation (contain first), and a lasting control.**

Skeleton: "**S**: I found [a secret in a repo / a public bucket / a critical CVE / over-privileged role]. **T**: Remediate and prevent recurrence. **A**: I [rotated/contained immediately], checked for misuse via [audit logs], informed [security team], fixed it, and added [gitleaks pre-commit + push protection / SCP / policy-as-code / scanning gate]. **R**: No evidence of exploitation, [N] similar issues found and fixed by the new control."

### Q81. Tell me about a time you received critical feedback.
**Level:** Behavioural

**Show that you listen without defensiveness, act on the feedback, and follow up.**

Skeleton: "**S**: [Manager/peer] told me that [my PRs were too large / my incident updates were unclear / I took on too much alone]. **T**: Improve. **A**: I asked for specific examples, agreed on what good looks like, changed [behaviour: smaller PRs, update template, delegating], and checked back after [weeks]. **R**: [Concrete improvement, e.g. review time dropped, positive feedback in the next review]."

> **Final tip for behavioural rounds:** End each story with a lesson that links to the role you are interviewing for. Also prepare 2–3 thoughtful questions for the interviewer (on-call load, how incidents and postmortems run, how platform and product teams interact, how DORA/SLOs are used).
