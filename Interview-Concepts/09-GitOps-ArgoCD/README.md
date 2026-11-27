# GitOps & Argo CD — Interview Concepts

**How to use:** Open with the bold one-liner, support it with the manifest or command, then get ahead of the follow-up trap. Reflects Argo CD 3.x (3.0 shipped in 2025 with changed defaults), Flux 2.x, Argo Rollouts, and current secret-management practice as of late 2026.

## Table of Contents

1. [GitOps Fundamentals](#1-gitops-fundamentals) — Q1–Q6
2. [Argo CD Architecture](#2-argo-cd-architecture) — Q7–Q10
3. [Applications, Projects & ApplicationSets](#3-applications-projects--applicationsets) — Q11–Q16
4. [Sync, Health & Diffing](#4-sync-health--diffing) — Q17–Q26
5. [Secrets in GitOps](#5-secrets-in-gitops) — Q27–Q30
6. [Promotion, Image Updates, Rollbacks & Progressive Delivery](#6-promotion-image-updates-rollbacks--progressive-delivery) — Q31–Q36
7. [Security, RBAC & Multi-tenancy](#7-security-rbac--multi-tenancy) — Q37–Q40
8. [Ecosystem & Architecture Decisions](#8-ecosystem--architecture-decisions) — Q41–Q45

---

## 1. GitOps Fundamentals

### Q1. What is GitOps? State the principles.
**Level:** Basic

**GitOps is an operating model where the desired state of a system is declared in Git, and software agents continuously pull that state and reconcile the live system toward it. The OpenGitOps principles are: declarative, versioned and immutable, pulled automatically, and continuously reconciled.**

1. **Declarative:** the whole system is described as desired state (YAML, Helm, Kustomize), not as scripts.
2. **Versioned and immutable:** stored in Git (or OCI), giving history, review, and audit.
3. **Pulled automatically:** agents fetch the desired state; nobody pushes into the cluster.
4. **Continuously reconciled:** agents detect and correct drift, not just apply once.

> **Follow-up trap:** "We run `kubectl apply` from a Jenkins job after each merge — is that GitOps?" No. That's CI-driven push deployment. It's declarative and versioned, but nothing pulls or continuously reconciles, so manual changes persist as drift until the next pipeline run.

### Q2. Push-based vs pull-based deployment — compare them.
**Level:** Basic

**In push-based deployment, the CI system holds cluster credentials and pushes changes (`kubectl`/`helm` from the pipeline). In pull-based deployment, an agent inside (or next to) the cluster pulls desired state from Git and applies it, so CI never needs cluster credentials.**

| | Push (CI deploys) | Pull (GitOps agent) |
|---|---|---|
| Cluster credentials | In CI (a high-value secret) | Stay in the cluster |
| Drift detection | None between runs | Continuous, with optional self-heal |
| Firewall | CI needs inbound access to the API server | Agent only needs outbound access to Git/registry |
| Multi-cluster scale | N pipelines × N clusters | Agents/ApplicationSets fan out |
| Audit | Pipeline logs | Git history = deployment history |
| Imperative steps (migrations, tests) | Easy | Need hooks/jobs or a separate pipeline |
| Feedback to CI | Immediate | Asynchronous (needs notifications/status checks) |

> **Follow-up trap:** "With pull-based, how does the pipeline know the deploy succeeded?" It doesn't, by default. Use Argo CD Notifications (commit status/Slack), `argocd app wait`, or a post-deploy test job that polls the Application health.

### Q3. What are the practical benefits and the real downsides of GitOps?
**Level:** Intermediate

**Benefits: auditability (every change is a reviewed commit), easy rollback (revert), drift correction, disaster recovery (re-point a new cluster at Git), and no cluster credentials in CI. Downsides: secrets need extra tooling, imperative operations (DB migrations, one-off jobs) fit awkwardly, many small YAML commits from automation, promotion across environments needs design, and the GitOps tooling itself becomes critical infrastructure.**

> **Follow-up trap:** "Is Git the single source of truth for *everything*?" Not in practice. Runtime state such as HPA replica counts, generated secrets, Karpenter nodes, and CRD status is owned by controllers, and you must explicitly tell Argo CD to ignore those fields.

### Q4. How would you structure GitOps repositories?
**Level:** Intermediate

**Separate application source code from deployment configuration (a config/"environment" repo or folder), use directories (not branches) per environment, and separate platform add-ons from application workloads. The org's scale decides between monorepo and multi-repo.**

```
gitops/
├── bootstrap/                  # root app(s) / ApplicationSets
├── platform/                   # cluster add-ons (cert-manager, ESO, ingress, Karpenter, monitoring)
│   ├── base/
│   └── overlays/{dev,staging,prod}/
└── apps/
    └── payments-api/
        ├── base/               # or a Helm chart reference
        └── envs/
            ├── dev/       values.yaml | kustomization.yaml
            ├── staging/
            └── prod/
```

Why separate the config repo from app code: CI commits to config (image tags) don't retrigger app builds, access control differs (who can change prod), and history stays readable.

> **Follow-up trap:** "Why not a branch per environment (dev/staging/prod branches)?" Branches drift: merges between them carry unrelated changes, cherry-picks get missed, and diffs between environments are invisible. Directories make environment differences explicit in one commit, and promotion becomes a reviewable file change.

### Q5. In GitOps, where does CI end and CD begin?
**Level:** Intermediate

**CI builds, tests, scans, signs, and pushes an immutable image (tagged with the commit SHA or SemVer), then updates the desired state in the config repo (commit or PR changing the image tag or digest). The GitOps controller takes it from there and deploys.**

```bash
# last step of CI
cd gitops && yq -i '.image.tag = env(GIT_SHA)' apps/payments-api/envs/dev/values.yaml
git commit -am "payments-api dev -> ${GIT_SHA}" && git push   # or open a PR for staging/prod
```

> **Follow-up trap:** "Multiple CI pipelines push to the config repo at once and fail with non-fast-forward." Add retry with `git pull --rebase`, use one file per app/env to avoid conflicts, or use a tool that writes back for you (Argo CD Image Updater, Kargo, Flux image automation).

### Q6. Why should deployments reference image digests or immutable tags, never `latest`?
**Level:** Basic

**GitOps compares desired and live *manifests*. If the tag doesn't change, nothing is out of sync, so a new `latest` image is never rolled out (or is rolled out unpredictably on node restarts). Different nodes can also run different images under the same tag.**

Use immutable tags (git SHA, SemVer) and enable tag immutability in ECR/ACR, or pin `image@sha256:...`.

> **Follow-up trap:** "Can't we set `imagePullPolicy: Always` and restart pods?" That deploys code nobody can see in Git, which defeats auditability and rollback. Rolling back to the "same" manifest would not restore the old image.

---

## 2. Argo CD Architecture

### Q7. Explain the Argo CD components.
**Level:** Intermediate

**The API server (UI/CLI/API, auth, RBAC), the repo-server (clones Git/Helm/OCI sources and renders manifests with Helm, Kustomize, or plugins; stateless and cacheable), the application-controller (a StatefulSet that compares desired vs live state, computes sync/health status, and performs syncs), the ApplicationSet controller (generates Applications), Redis (cache), and optionally Dex (SSO), the notifications controller, and the commit-server (used by the source hydrator).**

```
Git/Helm/OCI  <--  repo-server (render)  <--  application-controller  -->  K8s API (target clusters)
                                               ^         |
                              argocd-server (UI/API/RBAC/SSO)   Redis cache
ApplicationSet controller --> creates Application CRs
```

> **Follow-up trap:** "Which component needs the most resources in a large install?" The application-controller (it holds a watch cache of every managed resource in every cluster) and the repo-server (rendering large Helm charts or Kustomize trees, CPU-intensive). Shard the controller and scale repo-server replicas.

### Q8. How does Argo CD detect changes and how often?
**Level:** Intermediate

**The controller re-checks each Application against its source every reconciliation interval (default 180s, with jitter) and immediately on Git webhook events. It watches cluster resources continuously, so live drift is detected in near real time. A "hard refresh" bypasses the manifest cache and re-renders.**

```yaml
# argocd-cm
data:
  timeout.reconciliation: 180s
  timeout.reconciliation.jitter: 60s
```
```bash
argocd app get payments-api --refresh        # normal refresh
argocd app get payments-api --hard-refresh   # invalidate the repo-server cache
```

Configure Git provider webhooks to `https://argocd.example.com/api/webhook` (with a shared secret) for fast, cheaper sync.

> **Follow-up trap:** "We have 2,000 apps and GitHub rate limits us." Polling every 3 minutes × 2,000 apps hammers Git. Use webhooks, raise the reconciliation timeout, use the `argocd.argoproj.io/manifest-generate-paths` annotation so commits only refresh apps whose paths changed, and consider monorepo-friendly settings.

### Q9. How do you scale Argo CD for many clusters and apps?
**Level:** Advanced

**Shard the application-controller across clusters (replicas plus a sharding algorithm such as round-robin or consistent-hashing), scale repo-server replicas and tune its parallelism, use Redis HA, use `manifest-generate-paths` with webhooks, exclude noisy resources, and consider multiple Argo CD instances (per environment or per region) instead of one giant hub.**

```yaml
# argocd-cmd-params-cm
data:
  controller.sharding.algorithm: consistent-hashing
  controller.status.processors: "50"
  controller.operation.processors: "25"
  reposerver.parallelism.limit: "10"
```

Topologies:
- **Hub-and-spoke:** one Argo CD manages many clusters. Single pane of glass, but a blast radius and credential concentration risk, with network reachability needed to every API server.
- **Instance per cluster:** isolated and resilient, but N UIs and N upgrades.
- **Agent-based** (Akuity platform, or the open-source argocd-agent project): central control plane with lightweight in-cluster agents pulling state.

> **Follow-up trap:** "The controller is OOMKilled." It caches every watched resource. Exclude high-churn resources it doesn't manage (Events, Endpoints/EndpointSlices, Leases; Argo CD 3.0 excludes many by default via `resource.exclusions`) and shard.

### Q10. How does Argo CD connect to and authenticate with target clusters?
**Level:** Advanced

**Each external cluster is a Secret in the `argocd` namespace labeled `argocd.argoproj.io/secret-type: cluster`, containing the API server URL and credentials: a bearer token, client certs, or, better, an exec/cloud-native config (AWS IAM role via IRSA/Pod Identity for EKS, Azure Workload Identity for AKS) so no static long-lived token is stored.**

```yaml
apiVersion: v1
kind: Secret
metadata:
  name: prod-eu
  namespace: argocd
  labels:
    argocd.argoproj.io/secret-type: cluster
    env: prod
    region: eu-west-1
stringData:
  name: prod-eu
  server: https://ABC123.gr7.eu-west-1.eks.amazonaws.com
  config: |
    {
      "awsAuthConfig": { "clusterName": "prod-eu", "roleARN": "arn:aws:iam::111122223333:role/argocd-deployer" },
      "tlsClientConfig": { "caData": "LS0t..." }
    }
```

The labels on cluster secrets are what ApplicationSet cluster generators select on.

> **Follow-up trap:** "`argocd cluster add` — what does it create in the target cluster?" A `argocd-manager` ServiceAccount bound to **cluster-admin** plus a long-lived token. That's convenient but over-privileged. In production, register clusters declaratively with scoped RBAC and cloud IAM auth.

---

## 3. Applications, Projects & ApplicationSets

### Q11. Explain the Application CRD and its key fields.
**Level:** Basic

**An Application maps a source (Git repo/Helm chart/OCI + path + revision + rendering options) to a destination (cluster + namespace) inside a Project, plus a sync policy.**

```yaml
apiVersion: argoproj.io/v1alpha1
kind: Application
metadata:
  name: payments-api-prod
  namespace: argocd
  finalizers: [resources-finalizer.argocd.argoproj.io]   # cascade-delete resources with the app
spec:
  project: payments
  source:
    repoURL: https://github.com/org/gitops.git
    targetRevision: main
    path: apps/payments-api/envs/prod
  destination:
    name: prod-eu
    namespace: payments
  syncPolicy:
    automated: { prune: true, selfHeal: true }
    syncOptions: [CreateNamespace=true, ServerSideApply=true]
    retry:
      limit: 5
      backoff: { duration: 10s, factor: 2, maxDuration: 3m }
```

> **Follow-up trap:** "What happens to the workloads if I delete the Application?" With the `resources-finalizer`, all managed resources are deleted too (cascade). Without it, the resources are orphaned and keep running. Deleting the Application for a production namespace with the finalizer is a classic outage.

### Q12. What is an AppProject and what should it restrict?
**Level:** Intermediate

**An AppProject is a tenancy and guardrail boundary: it whitelists which source repos, destination clusters/namespaces, and resource kinds its Applications may use, defines project-scoped roles (RBAC, JWT tokens for CI), and can set sync windows.**

```yaml
apiVersion: argoproj.io/v1alpha1
kind: AppProject
metadata: { name: payments, namespace: argocd }
spec:
  sourceRepos: ["https://github.com/org/gitops.git"]
  destinations:
  - { server: "*", namespace: "payments-*" }
  clusterResourceWhitelist: []                       # no cluster-scoped resources
  namespaceResourceBlacklist:
  - { group: "", kind: ResourceQuota }
  - { group: networking.k8s.io, kind: NetworkPolicy }
  sourceNamespaces: ["payments-argocd"]              # apps-in-any-namespace
  syncWindows:
  - { kind: deny, schedule: "0 22 * * 5", duration: 56h, applications: ["*"], manualSync: true }
  roles:
  - name: deployer
    policies: ["p, proj:payments:deployer, applications, sync, payments/*, allow"]
    groups: ["payments-devs"]
```

> **Follow-up trap:** "Why never put tenant apps in the `default` project?" `default` allows any repo, any destination, and any resource kind, including ClusterRoles. A tenant could deploy a ClusterRoleBinding to cluster-admin through Argo CD, which runs with high privilege.

### Q13. What is the app-of-apps pattern, and what's the catch with health and waves?
**Level:** Intermediate

**A root Application points at a directory of Application manifests, so syncing the root creates and updates all child Applications. It's the standard way to bootstrap a cluster declaratively.**

```yaml
apiVersion: argoproj.io/v1alpha1
kind: Application
metadata: { name: root, namespace: argocd }
spec:
  project: platform
  source: { repoURL: https://github.com/org/gitops.git, path: bootstrap/prod, targetRevision: main }
  destination: { server: https://kubernetes.default.svc, namespace: argocd }
  syncPolicy: { automated: { prune: true, selfHeal: true } }
```

> **Follow-up trap:** "I put sync waves on child Applications (CRDs first, then apps) but they all deploy at once." Since Argo CD 1.8, the health of an `Application` resource isn't assessed by default, so the parent doesn't wait for a child to become Healthy before the next wave. Add a custom Lua health check for `argoproj.io/Application` in `argocd-cm` to restore wave ordering between child apps.

### Q14. What is an ApplicationSet and which generators exist?
**Level:** Advanced

**An ApplicationSet templates many Applications from generators. Generators: List, Cluster (from cluster secrets and their labels), Git (directories or files), Matrix and Merge (combine generators), SCM Provider (repos in an org), Pull Request (preview environments per PR), Cluster Decision Resource, and Plugin.**

```yaml
apiVersion: argoproj.io/v1alpha1
kind: ApplicationSet
metadata: { name: payments-api, namespace: argocd }
spec:
  goTemplate: true
  goTemplateOptions: ["missingkey=error"]
  generators:
  - matrix:
      generators:
      - clusters:
          selector: { matchLabels: { env: prod } }
      - git:
          repoURL: https://github.com/org/gitops.git
          revision: main
          directories: [{ path: "apps/*/envs/prod" }]
  template:
    metadata:
      name: '{{ index .path.segments 1 }}-{{ .name }}'
    spec:
      project: payments
      source:
        repoURL: https://github.com/org/gitops.git
        targetRevision: main
        path: '{{ .path.path }}'
      destination:
        server: '{{ .server }}'
        namespace: '{{ index .path.segments 1 }}'
      syncPolicy: { automated: { prune: true, selfHeal: true } }
  syncPolicy:
    preserveResourcesOnDeletion: true     # don't cascade-delete workloads if an app is removed from the set
```

Progressive Syncs (`strategy: RollingSync`) can roll changes across generated apps step by step (e.g. dev clusters before prod).

> **Follow-up trap:** "Someone deleted a folder / relabeled a cluster and production apps were deleted." The ApplicationSet deleted the generated Application, which cascade-deleted its resources. Protect with `preserveResourcesOnDeletion: true`, the `applicationsSync: create-update` policy (no deletes), and review gates on the generator inputs.

### Q15. ApplicationSet vs app-of-apps — when do you use which?
**Level:** Intermediate

**App-of-apps is explicit: each child Application is a hand-written file, which is good for a small number of heterogeneous apps and for bootstrap. ApplicationSet is generative: one template stamps out N Applications from clusters, folders, or PRs, which is good for fleets and repeating patterns. They're often combined: a root app that deploys ApplicationSets.**

> **Follow-up trap:** "Can tenants create their own ApplicationSets?" Risky. An ApplicationSet can template an arbitrary `project`, so a tenant could escape their AppProject. Only admins should create ApplicationSets unless you use the "ApplicationSets in any namespace" feature with strict SCM/project restrictions.

### Q16. What are multi-source Applications?
**Level:** Intermediate

**An Application can have multiple `sources`. The common use is a Helm chart from a chart repo with values files from a separate Git repo, referenced via `ref`.**

```yaml
spec:
  sources:
  - repoURL: https://charts.example.com
    chart: payments-api
    targetRevision: 1.4.2
    helm:
      valueFiles: ["$values/apps/payments-api/envs/prod/values.yaml"]
  - repoURL: https://github.com/org/gitops.git
    targetRevision: main
    ref: values
```

> **Follow-up trap:** "Rollback in the UI doesn't work for this app." Argo CD history-based rollback isn't supported for multi-source applications. Roll back through Git (revert the chart version or values commit). In GitOps, that's the right way anyway.

---

## 4. Sync, Health & Diffing

### Q17. Explain automated sync, `prune`, and `selfHeal`.
**Level:** Basic

**`automated` syncs whenever Git changes. `prune: true` deletes live resources that were removed from Git (off by default for safety). `selfHeal: true` re-syncs when the live state drifts from Git (e.g. someone ran `kubectl edit`), not just when Git changes.**

```yaml
syncPolicy:
  automated:
    prune: true
    selfHeal: true
    allowEmpty: false        # refuse to sync if the source renders zero resources
```

> **Follow-up trap:** "Why is `allowEmpty: false` important?" If a bad commit or a broken path renders nothing, prune plus automated sync would delete everything in the app. With `allowEmpty: false` (the default), Argo CD refuses to sync an empty render.

### Q18. What is the difference between sync status and health status?
**Level:** Basic

**Sync status compares desired vs live manifests (Synced / OutOfSync). Health status says whether the live resources actually work (Healthy / Progressing / Degraded / Suspended / Missing / Unknown). An app can be Synced but Degraded (applied correctly, pods crashlooping), or OutOfSync but Healthy (drifted, still working).**

> **Follow-up trap:** "Sync succeeded, so the deploy is done?" No. "Sync succeeded" means the API server accepted the manifests. Wait for **Healthy** (`argocd app wait --health`) before declaring success or promoting.

### Q19. How do sync phases, sync waves, and hooks work?
**Level:** Advanced

**A sync runs in phases (PreSync → Sync → PostSync, with SyncFail on failure and PostDelete when an app is deleted). Within each phase, resources are applied in waves (`argocd.argoproj.io/sync-wave`, default 0, lower first, negative allowed), and within a wave by kind (Namespaces and CRDs first) and name. Argo CD waits for each wave to be healthy before moving on.**

```yaml
# DB migration before the new app version rolls out
apiVersion: batch/v1
kind: Job
metadata:
  name: migrate
  annotations:
    argocd.argoproj.io/hook: PreSync
    argocd.argoproj.io/hook-delete-policy: BeforeHookCreation,HookSucceeded
spec:
  template:
    spec:
      restartPolicy: Never
      containers: [{ name: migrate, image: org/payments-api:3f2a1c9, args: ["migrate", "up"] }]
---
apiVersion: v1
kind: ConfigMap
metadata:
  name: app-config
  annotations:
    argocd.argoproj.io/sync-wave: "-1"     # before the Deployment (wave 0)
```

Typical waves: -2 CRDs/namespaces, -1 config/secrets (ExternalSecret), 0 workloads, 1 ingress/routes, then PostSync smoke tests and notifications.

> **Follow-up trap:** "Hook Job failed and the sync is stuck in Running." A failed PreSync hook fails the sync. Fix and re-sync. Without `BeforeHookCreation`, the old failed Job blocks re-creation with "already exists". Also, waves only wait on health if Argo CD has a health check for that kind; for kinds without one, it doesn't wait.

### Q20. How do health checks work, and how do you add one for a custom resource?
**Level:** Advanced

**Argo CD has built-in health assessment for core kinds (Deployment rollout complete, StatefulSet, PVC Bound, Ingress/Service with LB address, Job) and some popular CRDs. For any other CRD, write a Lua health script in `argocd-cm` that reads the status/conditions and returns a status and message.**

```yaml
# argocd-cm
data:
  resource.customizations.health.platform.example.com_Database: |
    hs = {}
    if obj.status ~= nil and obj.status.conditions ~= nil then
      for _, c in ipairs(obj.status.conditions) do
        if c.type == "Ready" and c.status == "True" then
          hs.status = "Healthy"; hs.message = "Database ready"; return hs
        elseif c.type == "Ready" and c.status == "False" then
          hs.status = "Degraded"; hs.message = c.message; return hs
        end
      end
    end
    hs.status = "Progressing"; hs.message = "Waiting for Database"
    return hs
```

> **Follow-up trap:** "Our app shows Progressing forever." Common causes: a `LoadBalancer` Service whose LB never gets an address (e.g. private cluster without the LB controller), an Ingress with no status address, or a CRD whose controller never sets status. Fix the controller, or customize health for that kind.

### Q21. What is `ignoreDifferences` and when do you need it?
**Level:** Intermediate

**It tells Argo CD to ignore specific fields when computing OutOfSync, for fields legitimately mutated by other actors: HPA-managed `replicas`, webhook-injected CA bundles, defaults added by mutating webhooks, or fields controllers write.**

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
    managedFieldsManagers: ["kube-controller-manager"]
  syncPolicy:
    syncOptions: [RespectIgnoreDifferences=true]
```

> **Follow-up trap:** "We ignored `/spec/replicas` but every sync still resets replicas to 3." `ignoreDifferences` only affects the *diff*. During a sync, Argo CD still applies the full manifest unless you add `RespectIgnoreDifferences=true`. Even better, remove `replicas` from the manifest when an HPA is in use.

### Q22. An app keeps flipping to OutOfSync right after syncing. How do you debug it?
**Level:** Advanced

**Look at the diff in the UI/CLI and identify which field changes. It's almost always a controller or mutating webhook rewriting a field, defaulting normalization differences, non-deterministic rendering (random values, timestamps), or two tools owning the same resource.**

```bash
argocd app diff payments-api-prod
argocd app diff payments-api-prod --server-side-generate    # server-side diff
kubectl get deploy api -n payments --show-managed-fields -o yaml | yq '.metadata.managedFields[].manager'
```

Fixes by cause:
- Mutating webhook / controller fields → `ignoreDifferences` (+ `RespectIgnoreDifferences`).
- Defaulting noise (e.g. `resources: {}` vs omitted, `0` vs `"0"`) → server-side diff (`argocd.argoproj.io/compare-options: ServerSideDiff=true`) and `ServerSideApply=true`.
- Helm `randAlphaNum` / `lookup` → remove non-determinism.
- Two owners (Helm CLI and Argo CD, or Terraform `kubernetes_*` and Argo CD) → single owner.

> **Follow-up trap:** "Two Argo CD apps both contain the same ConfigMap." They fight over ownership: each sync flips the tracking annotation and the other app goes OutOfSync. Argo CD shows a `SharedResourceWarning`. Every resource must belong to exactly one Application.

### Q23. Which sync options do you commonly use, and why?
**Level:** Intermediate

**`CreateNamespace=true`, `ServerSideApply=true` (large CRDs, field ownership, works with other managers), `PruneLast=true` (delete removed resources after everything else is healthy), `ApplyOutOfSyncOnly=true` (faster syncs for huge apps), `Replace=true` (for resources that can't be patched, use with care), `PrunePropagationPolicy=foreground`, `FailOnSharedResource=true`, and `RespectIgnoreDifferences=true`.**

They can be set per Application (`syncOptions`) or per resource via the `argocd.argoproj.io/sync-options` annotation (e.g. `Prune=false` on a PVC you must never delete).

```yaml
metadata:
  annotations:
    argocd.argoproj.io/sync-options: Prune=false,Delete=false
```

> **Follow-up trap:** "`kubectl apply` fails with `metadata.annotations: Too long: must have at most 262144 bytes` on a CRD." Client-side apply stores the entire object in the `last-applied-configuration` annotation. Use `ServerSideApply=true`.

### Q24. What changed with resource tracking in Argo CD 3.x?
**Level:** Advanced

**Argo CD identifies which resources belong to which Application through a tracking method. Older versions defaulted to the `app.kubernetes.io/instance` label, which collided with Helm charts that set the same label, causing false OutOfSync and accidental pruning. Argo CD 3.0 made annotation-based tracking (`argocd.argoproj.io/tracking-id`) the default.**

Other notable 3.0 default changes: fine-grained RBAC (permission to `update`/`delete` an Application no longer implies permission to update/delete its managed resources unless granted explicitly), logs access enforced by RBAC, and expanded default resource exclusions.

> **Follow-up trap:** "We upgraded to 3.x and some resources show as not belonging to any app." Switching the tracking method means existing resources need the new annotation, which a sync adds. Plan a controlled sync after upgrading, and read the upgrade notes on RBAC semantics so CI tokens don't suddenly lose permissions.

### Q25. How do you handle sync retries, sync windows, and manual-only production?
**Level:** Intermediate

**`retry` with backoff handles transient failures (webhook timeouts, CRDs not yet established). Sync windows (allow/deny schedules in the AppProject) block automatic syncs during freezes. Production is sometimes left on manual sync, but auto-sync with PR gates on the prod folder is usually the better control.**

```yaml
syncPolicy:
  retry:
    limit: 5
    backoff: { duration: 5s, factor: 2, maxDuration: 3m }
```

> **Follow-up trap:** "Manual sync in prod is safer, right?" It trades one risk for another: drift accumulates, and someone eventually syncs a pile of unreviewed changes. The control should be at the Git merge (protected branch, CODEOWNERS, required checks), with auto-sync executing what was approved.

### Q26. Someone ran `kubectl scale` / `kubectl edit` on a production Deployment. What happens?
**Level:** Basic

**With `selfHeal: true`, Argo CD detects the drift within seconds and reverts it to the Git state. Without self-heal, the app shows OutOfSync and the manual change stays until the next sync.**

For emergency changes, the GitOps way is a fast-tracked commit. If you really must hotfix live, temporarily disable auto-sync on that Application, then commit the fix to Git and re-enable.

> **Follow-up trap:** "During an incident we scaled up manually and Argo CD scaled it back down mid-incident." That's exactly self-heal doing its job. Your runbook should either use an HPA (which Argo CD ignores via `ignoreDifferences`), or include "disable auto-sync for app X" as an explicit incident step.

---

## 5. Secrets in GitOps

### Q27. Why are secrets hard in GitOps, and what are the main approaches?
**Level:** Intermediate

**Git must hold the desired state, but plaintext secrets must never be in Git. The approaches are: (1) encrypt secrets in Git (Sealed Secrets, SOPS); (2) store references in Git and fetch values at runtime from a secret manager (External Secrets Operator, Secrets Store CSI Driver); (3) inject at render time (argocd-vault-plugin), which is now discouraged.**

| Approach | In Git | Decryption/fetch | Rotation | Notes |
|---|---|---|---|---|
| Sealed Secrets | Encrypted SealedSecret | In-cluster controller with its private key | Re-seal and commit | Simple; key backup is critical; per-cluster keys |
| SOPS (+KSOPS/Flux) | Encrypted values (KMS/age/PGP) | At render (Flux natively; Argo CD via plugin) | Re-encrypt and commit | Encrypts only values; diffs are readable |
| External Secrets Operator | `ExternalSecret` reference | Controller pulls from AWS SM / Key Vault / Vault | Automatic (`refreshInterval`) | Most common enterprise choice |
| Secrets Store CSI Driver | `SecretProviderClass` | Mounted at pod start | On remount/rotation poll | No K8s Secret needed unless synced |

> **Follow-up trap:** "Why does Argo CD's documentation discourage argocd-vault-plugin-style injection?" Secrets end up in rendered manifests, which are cached in the repo-server and Redis and visible in diffs. It also couples Argo CD to the secret store. Runtime operators (ESO/CSI) keep Argo CD out of the secret path.

### Q28. How do Sealed Secrets work, and what's the DR gotcha?
**Level:** Intermediate

**The Sealed Secrets controller holds a key pair. Developers encrypt with the public key using `kubeseal`, commit the SealedSecret, and only the controller in that cluster can decrypt it into a normal Secret. Sealing is scoped (strict: name + namespace; namespace-wide; or cluster-wide) so a sealed value can't be replayed elsewhere.**

```bash
kubectl create secret generic db --from-literal=password=s3cr3t --dry-run=client -o yaml \
  | kubeseal --controller-namespace kube-system --format yaml > db-sealed.yaml
git add db-sealed.yaml
```

> **Follow-up trap:** "We rebuilt the cluster from Git and none of the secrets decrypt." The controller's private keys were lost with the old cluster. Back up the sealing keys (`kubectl get secret -n kube-system -l sealedsecrets.bitnami.com/sealed-secrets-key -o yaml`) to a secure store, or bring your own key. Also, key renewal (every 30 days by default) creates new keys but does not re-encrypt existing secrets; old keys are kept for decryption.

### Q29. Explain External Secrets Operator with workload identity.
**Level:** Advanced

**ESO watches `ExternalSecret` resources, authenticates to a provider described by a (Cluster)SecretStore (AWS Secrets Manager/Parameter Store, Azure Key Vault, Vault, GCP SM) using workload identity (IRSA/Pod Identity, Azure Workload Identity), and writes and refreshes a regular Kubernetes Secret.**

```yaml
apiVersion: external-secrets.io/v1
kind: ClusterSecretStore
metadata: { name: azure-kv }
spec:
  provider:
    azurekv:
      authType: WorkloadIdentity
      vaultUrl: https://kv-payments-prod.vault.azure.net
      serviceAccountRef: { name: eso-sa, namespace: external-secrets }
---
apiVersion: external-secrets.io/v1
kind: ExternalSecret
metadata: { name: api-db, namespace: payments }
spec:
  refreshInterval: 1h
  secretStoreRef: { kind: ClusterSecretStore, name: azure-kv }
  target: { name: api-db, creationPolicy: Owner }
  data:
  - secretKey: password
    remoteRef: { key: payments-db-password }
```

> **Follow-up trap:** "The secret rotated in Key Vault but the app still uses the old password." ESO updated the Kubernetes Secret, but env vars are read only at container start, and mounted files update only eventually (and not with `subPath`). Use Reloader or have the app re-read files. Also, a `ClusterSecretStore` lets any namespace read anything the identity can access, so scope it (`conditions` on namespaces) or use namespaced SecretStores per tenant.

### Q30. How does SOPS fit into Argo CD vs Flux?
**Level:** Intermediate

**Flux decrypts SOPS natively in its kustomize-controller (configured with a decryption secret or KMS workload identity). Argo CD has no native SOPS support; you need a Config Management Plugin (KSOPS or helm-secrets) in the repo-server, which re-introduces the "secrets in the render path" concern.**

```yaml
# Flux Kustomization with SOPS decryption
apiVersion: kustomize.toolkit.fluxcd.io/v1
kind: Kustomization
metadata: { name: payments, namespace: flux-system }
spec:
  interval: 10m
  path: ./apps/payments/prod
  sourceRef: { kind: GitRepository, name: gitops }
  prune: true
  decryption:
    provider: sops
    secretRef: { name: sops-age }
```

> **Follow-up trap:** "Is SOPS-encrypted YAML in a public repo safe?" The values are encrypted, but keys/structure, metadata, and the commit history are visible. And if the age or PGP private key ever leaks, every historical commit is decryptable. Treat key rotation as re-encrypting *and* rotating the underlying secrets.

---

## 6. Promotion, Image Updates, Rollbacks & Progressive Delivery

### Q31. How do you promote a release from dev → staging → prod in GitOps?
**Level:** Advanced

**Promotion is a Git change that copies the verified artifact version (image digest/chart version) from one environment's config to the next, ideally as an automated PR with tests and approvals as gates. Don't rebuild between environments; promote the same artifact.**

Patterns:
1. **Directory per env + PR promotion:** CI or a bot opens a PR changing `envs/staging/values.yaml` to the digest proven in dev; merge = deploy.
2. **Kargo** (Akuity, built for Argo CD): Warehouses detect new Freight (image/chart/commit), and Stages promote it with verification steps.
3. **Argo CD source hydrator / rendered-manifests pattern:** render per-environment manifests into environment branches, making promotion a merge of fully rendered, reviewable YAML.
4. **Image Updater or Flux image automation** for low-risk environments (dev), with PR-based promotion to prod.

```yaml
# envs/prod/values.yaml — promotion = this line changes in a reviewed PR
image:
  repository: 123456789012.dkr.ecr.eu-west-1.amazonaws.com/payments-api
  digest: sha256:5b1f...e9
```

> **Follow-up trap:** "We promote by changing `targetRevision` of the prod Application to a Git tag." That works, but environment config and code are then promoted together, so you can't change prod-only config without a new tag. Many teams separate "what version" (artifact digest) from "how it's configured" (env values).

### Q32. How does Argo CD Image Updater work?
**Level:** Intermediate

**It polls container registries for new tags matching a strategy (`semver`, `newest-build`, `digest`, `alphabetical`) for the images configured for an Application, and updates them either by writing a parameter override into the Application (`argocd` write-back, not persisted in Git) or by committing to Git (`git` write-back, which is the GitOps-correct mode).**

```yaml
# classic annotation-based config (newer releases also offer an ImageUpdater CRD)
metadata:
  annotations:
    argocd-image-updater.argoproj.io/image-list: api=123456789012.dkr.ecr.eu-west-1.amazonaws.com/payments-api
    argocd-image-updater.argoproj.io/api.update-strategy: semver
    argocd-image-updater.argoproj.io/api.allow-tags: regexp:^1\.\d+\.\d+$
    argocd-image-updater.argoproj.io/write-back-method: git
    argocd-image-updater.argoproj.io/git-branch: main
```

> **Follow-up trap:** "With `argocd` write-back, what happens if someone recreates the Application from Git?" The image override lived only in the Application CR, not in Git, so it's lost and the app reverts to the old tag. That's why `git` write-back is preferred.

### Q33. How do you roll back in GitOps?
**Level:** Intermediate

**Revert the commit (or re-point the image digest) in Git and let the controller sync. Git stays the source of truth. Argo CD's UI "Rollback" to a previous history entry works only with auto-sync disabled, and it creates drift from Git that must be reconciled afterwards.**

```bash
git revert <bad-commit-sha> && git push           # GitOps rollback
argocd app rollback payments-api-prod 42          # emergency only; disables nothing by itself
```

> **Follow-up trap:** "After the UI rollback, the app immediately re-deployed the bad version." With automated sync enabled, Argo CD re-applies the Git state, which still contains the bad version. Argo CD actually refuses UI rollback when auto-sync is on. Revert in Git. Also remember that database migrations are not rolled back by any of this.

### Q34. What is Argo Rollouts and how does canary analysis work?
**Level:** Advanced

**Argo Rollouts is a controller with a `Rollout` CRD (a drop-in replacement for Deployment) that adds blue-green and canary strategies with traffic shaping (Istio, ALB, NGINX, SMI, Gateway API via plugin) and automated analysis (AnalysisTemplates querying Prometheus, Datadog, CloudWatch, etc.) that promotes or aborts automatically.**

```yaml
apiVersion: argoproj.io/v1alpha1
kind: Rollout
metadata: { name: payments-api }
spec:
  replicas: 10
  selector: { matchLabels: { app: payments-api } }
  template: { ... }            # same as a Deployment pod template
  strategy:
    canary:
      canaryService: payments-api-canary
      stableService: payments-api-stable
      trafficRouting:
        istio:
          virtualService: { name: payments-api, routes: [primary] }
      analysis:
        templates: [{ templateName: success-rate }]
        startingStep: 1
      steps:
      - setWeight: 5
      - pause: { duration: 5m }
      - setWeight: 25
      - pause: { duration: 10m }
      - setWeight: 50
      - pause: {}                # manual gate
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
          sum(rate(istio_requests_total{destination_service_name="payments-api-canary",response_code!~"5.."}[2m]))
          / sum(rate(istio_requests_total{destination_service_name="payments-api-canary"}[2m]))
```

```bash
kubectl argo rollouts get rollout payments-api --watch
kubectl argo rollouts promote payments-api
kubectl argo rollouts abort payments-api
```

> **Follow-up trap:** "Argo Rollouts aborted the canary, but Argo CD shows the app as Degraded and OutOfSync is fine — what do we do?" The rollback was to the stable ReplicaSet at runtime, but Git still declares the bad version. Revert the image in Git to make the declared state match, otherwise the next sync retries the bad version.

### Q35. Blue-green vs canary with Argo Rollouts — when do you use each?
**Level:** Intermediate

**Blue-green runs a full new ReplicaSet behind a preview Service, validates it, then switches all traffic at once (instant rollback by switching back, 2× capacity during the switch). Canary shifts a percentage of real traffic gradually with metric analysis (smaller blast radius, needs traffic routing for precise percentages, and the app must tolerate two versions running together).**

```yaml
strategy:
  blueGreen:
    activeService: payments-api-active
    previewService: payments-api-preview
    autoPromotionEnabled: false
    prePromotionAnalysis: { templates: [{ templateName: smoke-tests }] }
    scaleDownDelaySeconds: 600     # keep blue around for fast rollback
```

> **Follow-up trap:** "Canary without a mesh or smart ingress — how precise is 5%?" Without traffic routing, Rollouts approximates weight with replica counts (1 canary pod out of 20 is about 5%). With 3 replicas, you can't do 5%. Use mesh/ingress traffic routing for precise weights.

### Q36. How do you handle database migrations in a GitOps flow?
**Level:** Advanced

**Run migrations as a PreSync hook Job (or an init step) using the new image, and design them to be backward-compatible (expand/contract) so the old version still runs during and after the migration. Then a rollback only needs the app to roll back, not the schema.**

Expand/contract: (1) add the new column or table (expand) and deploy code that writes both; (2) backfill; (3) switch reads; (4) in a later release, remove the old column (contract).

> **Follow-up trap:** "PreSync migration ran, then the Deployment failed and auto-rolled back." If the migration was destructive (drop/rename), the old version now crashes too. That's why destructive changes must be a separate, later release.

---

## 7. Security, RBAC & Multi-tenancy

### Q37. How is Argo CD RBAC configured, and how does SSO plug in?
**Level:** Intermediate

**Authentication is through SSO (OIDC directly, or via the bundled Dex for SAML/LDAP/GitHub), mapping IdP groups to Argo CD roles. Authorization uses Casbin policies in `argocd-rbac-cm`: `p, <subject>, <resource>, <action>, <project>/<object>, allow|deny`.**

```yaml
# argocd-rbac-cm
data:
  policy.default: role:readonly
  scopes: "[groups]"
  policy.csv: |
    p, role:payments-dev, applications, get,  payments/*, allow
    p, role:payments-dev, applications, sync, payments/*, allow
    p, role:payments-dev, logs, get, payments/*, allow
    p, role:payments-dev, applications, update/*, payments/*, deny
    g, payments-engineers, role:payments-dev
    g, platform-admins, role:admin
```
```yaml
# argocd-cm
data:
  url: https://argocd.example.com
  admin.enabled: "false"           # disable the local admin after SSO works
  oidc.config: |
    name: Entra ID
    issuer: https://login.microsoftonline.com/<tenant-id>/v2.0
    clientID: <app-id>
    clientSecret: $oidc.entra.clientSecret
    requestedScopes: ["openid", "profile", "email"]
```

> **Follow-up trap:** "Why disable the admin user?" Its password (initially stored in `argocd-initial-admin-secret`) is a shared, unaudited break-glass credential with full access. Disable it after SSO works, and keep an audited break-glass path instead.

### Q38. Argo CD has cluster-admin. How do you limit the blast radius?
**Level:** Advanced

**Argo CD's application-controller typically has broad (often cluster-admin) rights in target clusters, so anyone who can get a manifest into a watched repo path effectively has that power. Contain it with AppProjects (restrict repos, destinations, and kinds), branch protection and CODEOWNERS on the config repo, scoped cluster credentials per cluster, admission policies in the target clusters, and separate Argo CD instances for different trust levels.**

Additional hardening:
- Don't expose the Argo CD UI publicly; use SSO with MFA.
- Disable `exec` into pods from the UI unless needed (`exec.enabled`).
- Lock down the `argocd` namespace: whoever can create Applications in it can bypass projects.
- Restrict Config Management Plugins (they run arbitrary code in the repo-server).
- Keep Argo CD patched (it has had real CVEs).

> **Follow-up trap:** "A developer with only Git access deployed a ClusterRoleBinding to prod." The AppProject allowed cluster-scoped resources (`clusterResourceWhitelist: [{group: '*', kind: '*'}]`, the `default` project) and the repo had no CODEOWNERS on that path. GitOps moves the security boundary to Git, so protect Git like production.

### Q39. How do you design Argo CD for multiple teams (multi-tenancy)?
**Level:** Advanced

**One AppProject per team, restricted to that team's repos, namespaces, and allowed kinds. SSO groups map to project roles. Use Applications in any namespace (`sourceNamespaces`) so teams manage their own Application CRs in their namespace. Platform add-ons live in a separate admin-only project. Enforce cluster guardrails with admission policies independently of Argo CD.**

> **Follow-up trap:** "Teams want to create their own Applications. Can they just get write access to the `argocd` namespace?" No. Any Application in the `argocd` namespace can reference any project. Use the apps-in-any-namespace feature, where the project's `sourceNamespaces` binds a tenant namespace to exactly one project.

### Q40. How does CI trigger or check Argo CD safely?
**Level:** Intermediate

**Preferably CI doesn't call Argo CD at all; it commits to Git. If it must (wait for health, trigger sync), use a project-scoped role token with minimal rights (get/sync on specific apps), not the admin account, stored in the CI secret store, or exchanged via OIDC where possible.**

```bash
argocd proj role create-token payments ci-sync --expires-in 720h
argocd app sync payments-api-dev --auth-token "$ARGOCD_TOKEN" --server argocd.example.com --grpc-web
argocd app wait payments-api-dev --health --timeout 600 --auth-token "$ARGOCD_TOKEN"
```

> **Follow-up trap:** "CI calls `argocd app set --parameter image.tag=...`." That's an imperative override that lives only in the Application object, not in Git. It's not GitOps, and it disappears when the app is recreated.

---

## 8. Ecosystem & Architecture Decisions

### Q41. Argo CD vs Flux — compare them.
**Level:** Intermediate

**Both are CNCF-graduated GitOps controllers. Argo CD is application-centric with a strong UI, SSO/RBAC, multi-cluster from a central hub, ApplicationSets, and a large ecosystem (Rollouts, Image Updater, Kargo). Flux is a composable toolkit of controllers (source, kustomize, helm, notification, image automation), API- and CLI-first, typically one per cluster, with native SOPS, real Helm releases, and OCI artifacts as first-class sources.**

| | Argo CD | Flux |
|---|---|---|
| UI | Rich built-in UI | No built-in UI (third-party UIs exist) |
| Model | Application CR (source + destination) | GitRepository/OCIRepository + Kustomization/HelmRelease |
| Multi-cluster | Hub-and-spoke (one instance, many clusters) | Typically per cluster (can target remote via kubeconfig) |
| Helm | Rendered via `helm template` (no release) | Real Helm releases (hooks, `lookup`, rollback) |
| Secrets | Plugins / external operators | Native SOPS decryption |
| Multi-tenancy | AppProjects + RBAC/SSO | K8s RBAC + service account impersonation per Kustomization |
| Image automation | Image Updater (separate) | image-reflector + image-automation controllers |
| Progressive delivery | Argo Rollouts | Flagger |

> **Follow-up trap:** "Weaveworks shut down — is Flux dead?" No. Weaveworks closed in 2024, but Flux is a CNCF graduated project with continued maintainers and commercial backing from other vendors. It's still actively developed (Flux 2.x).

### Q42. Terraform vs Argo CD — how do you draw ownership boundaries so they don't fight?
**Level:** Advanced

**Terraform owns cloud infrastructure and the cluster itself (VPC, EKS/AKS, node groups or Karpenter prerequisites, IAM roles/managed identities for workload identity, KMS, DNS zones, databases). It bootstraps only Argo CD and one root Application. Argo CD owns everything inside the cluster (add-ons and apps). Each object has exactly one owner, and Terraform outputs reach Argo CD as data, not as managed Kubernetes objects.**

```hcl
# Terraform: create the cluster + IAM, install Argo CD, hand over to GitOps
resource "helm_release" "argocd" {
  name             = "argocd"
  repository       = "https://argoproj.github.io/argo-helm"
  chart            = "argo-cd"
  version          = "8.x.x"
  namespace        = "argocd"
  create_namespace = true
  values           = [file("${path.module}/argocd-values.yaml")]
}

# Pass infra facts as cluster-secret annotations for ApplicationSets to consume
resource "kubernetes_secret" "in_cluster" {
  metadata {
    name      = "in-cluster"
    namespace = "argocd"
    labels    = { "argocd.argoproj.io/secret-type" = "cluster", env = "prod" }
    annotations = {
      aws_account_id          = data.aws_caller_identity.current.account_id
      karpenter_role_arn      = module.karpenter.node_iam_role_arn
      external_dns_role_arn   = module.external_dns_irsa.iam_role_arn
    }
  }
  data = { name = "in-cluster", server = "https://kubernetes.default.svc" }
}
```

ApplicationSets then template add-on values from `{{ .metadata.annotations.karpenter_role_arn }}` (the "GitOps Bridge" pattern).

Rules:
- Terraform must not manage Kubernetes objects that Argo CD also renders (no `kubernetes_deployment` for apps).
- Argo CD must not create cloud resources that Terraform manages. App-scoped cloud resources (an S3 bucket per app) can go via Crossplane / ACK / Azure Service Operator under Argo CD, but then Terraform doesn't touch them.
- Avoid the chicken-and-egg problem of Terraform's Kubernetes provider depending on a cluster created in the same apply. Split into separate stacks (cluster stack, then bootstrap stack).
- Destroy order: delete Argo CD apps (so LBs and volumes created by controllers are cleaned up) before `terraform destroy`, or the VPC deletion fails on orphaned ENIs/LBs.

> **Follow-up trap:** "Terraform `helm_release` for Argo CD *and* Argo CD managing itself — conflict?" Yes if both keep reconciling it. Either Terraform installs Argo CD once and Argo CD then manages its own Application (and Terraform ignores changes), or Terraform owns Argo CD's lifecycle and Argo CD doesn't include itself. Pick one owner.

### Q43. How do you bootstrap a brand-new cluster with GitOps, and how do you recover from disaster?
**Level:** Advanced

**Provision the cluster with IaC, install the GitOps controller and a root Application (or `flux bootstrap`), and let it pull all platform add-ons and applications from Git in wave order. Disaster recovery is the same procedure plus restoring stateful data (volume snapshots, databases) and secret-encryption keys.**

```bash
# Flux
flux bootstrap github --owner=org --repository=gitops --branch=main --path=clusters/prod-eu
# Argo CD
helm install argocd argo/argo-cd -n argocd --create-namespace -f argocd-values.yaml
kubectl apply -f bootstrap/prod-eu/root-app.yaml
```

DR checklist beyond Git: Sealed Secrets private keys or KMS/Key Vault access, PV data (Velero / provider backup), external DNS/LB cut-over, cluster-specific values (new OIDC issuer means updating IRSA trust or Workload Identity federated credentials).

> **Follow-up trap:** "Git has everything, so DR is just re-apply?" Not quite. Pods will start, but anything stateful (databases, PVs), anything bound to old cluster identity (OIDC issuer URL changes with a new EKS/AKS cluster, breaking IRSA trust policies and federated credentials, unless you use EKS Pod Identity, which isn't tied to the issuer), and anything encrypted with in-cluster keys needs explicit handling. Test DR regularly.

### Q44. How do Argo CD Notifications work, and what's a good alerting setup?
**Level:** Basic

**The notifications controller watches Applications and fires templates on triggers (`on-sync-succeeded`, `on-sync-failed`, `on-health-degraded`, `on-deployed`) to services like Slack, Teams, GitHub commit status, PagerDuty, or webhooks. Subscriptions are annotations on Applications or Projects.**

```yaml
metadata:
  annotations:
    notifications.argoproj.io/subscribe.on-sync-failed.slack: payments-alerts
    notifications.argoproj.io/subscribe.on-health-degraded.slack: payments-alerts
    notifications.argoproj.io/subscribe.on-deployed.github: ""
```

Also scrape Argo CD's Prometheus metrics (`argocd_app_info` with `sync_status`/`health_status` labels, `argocd_app_sync_total`) and alert on apps OutOfSync or Degraded for longer than N minutes.

> **Follow-up trap:** "We get a Slack message on every reconciliation." Use triggers with `oncePer` (e.g. `oncePer: app.status.sync.revision`) so a notification fires once per revision instead of on every status refresh.

### Q45. What is the "rendered manifests" pattern / Argo CD source hydrator, and why use it?
**Level:** Advanced

**Instead of Argo CD rendering Helm/Kustomize at sync time from "dry" sources, a step renders the final plain YAML per environment and commits it to an environment branch or path ("hydrated" manifests). Argo CD then syncs plain YAML. The source hydrator (introduced in Argo CD 3.x) builds this into Argo CD itself, using a commit-server.**

Benefits: PR diffs show the exact final YAML that will be applied (a Helm chart bump's real impact is visible), rendering bugs are caught before merge, Argo CD sync is faster and deterministic, and promotion becomes a merge between hydrated branches.

Costs: more commits and repo noise, and the hydration step must be trusted and secured.

> **Follow-up trap:** "Why not just review the `values.yaml` diff?" A one-line chart version bump can change hundreds of lines of rendered YAML (new RBAC, changed probes, removed resources). Reviewing only values hides the real change. The rendered manifest is what actually hits the cluster.
