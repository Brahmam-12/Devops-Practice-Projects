# Helm — Interview Concepts

**How to use:** Lead with the bold one-liner, back it with the YAML/commands, and pre-empt the follow-up trap. Covers Helm 3 (still the most deployed) and Helm 4 (released November 2025), with the differences called out where they matter.

## Table of Contents

1. [Basics & Chart Structure](#1-basics--chart-structure) — Q1–Q5
2. [Values](#2-values) — Q6–Q10
3. [Templating](#3-templating) — Q11–Q18
4. [Release Lifecycle](#4-release-lifecycle) — Q19–Q24
5. [Hooks & Tests](#5-hooks--tests) — Q25–Q28
6. [Dependencies, Library & Umbrella Charts](#6-dependencies-library--umbrella-charts) — Q29–Q32
7. [Validation, Debugging & CI](#7-validation-debugging--ci) — Q33–Q34
8. [Packaging, OCI & Supply Chain](#8-packaging-oci--supply-chain) — Q35–Q36
9. [Secrets & CRDs](#9-secrets--crds) — Q37–Q38
10. [Helm in the Real World (Kustomize, GitOps, Troubleshooting)](#10-helm-in-the-real-world-kustomize-gitops-troubleshooting) — Q39–Q43

---

## 1. Basics & Chart Structure

### Q1. What is Helm? Define chart, release, revision, and repository.
**Level:** Basic

**Helm is the Kubernetes package manager: a *chart* is a versioned package of templated manifests plus default values; a *release* is one installed instance of a chart in a namespace; each install/upgrade/rollback creates a new *revision*; a *repository* (HTTP index or OCI registry) distributes charts.**

The same chart can be installed many times as differently named releases (e.g. `redis-cache` and `redis-sessions`).

```bash
helm install payments ./charts/api -n payments -f values-prod.yaml
helm list -n payments
helm history payments -n payments
```

> **Follow-up trap:** "Is Helm just templating?" No. Templating is half of it. Helm also tracks release state (revisions stored in the cluster), performs upgrades with diffing, rollbacks, hooks, dependency management, and packaging/distribution. `helm template` alone (as Argo CD uses it) loses the release-tracking part.

### Q2. Describe the structure of a Helm chart.
**Level:** Basic

**A chart is a directory with `Chart.yaml` (metadata), `values.yaml` (defaults), `templates/` (Go-templated manifests and `_*.tpl` helpers), and optionally `charts/` (vendored dependencies), `crds/` (raw CRDs), `values.schema.json`, `templates/NOTES.txt`, `templates/tests/`, `.helmignore`, and `README.md`.**

```
mychart/
├── Chart.yaml
├── Chart.lock               # pinned dependency versions
├── values.yaml
├── values.schema.json       # JSON Schema validation of values
├── .helmignore
├── charts/                  # dependency .tgz files (helm dependency build)
├── crds/                    # plain YAML, installed before templates, never templated
└── templates/
    ├── _helpers.tpl         # named templates, not rendered as manifests
    ├── deployment.yaml
    ├── service.yaml
    ├── hpa.yaml
    ├── NOTES.txt            # printed after install
    └── tests/
        └── test-connection.yaml
```

> **Follow-up trap:** "Why does a file starting with `_` matter?" Files in `templates/` beginning with `_` are not rendered as manifests; they only hold `define` blocks. A `helpers.tpl` without the underscore would be treated as a manifest file (and since it outputs nothing, it's harmless, but it's a sign the author doesn't know the convention).

### Q3. What's in `Chart.yaml`, and what's the difference between `version` and `appVersion`?
**Level:** Basic

**`version` is the chart's own SemVer (it must be bumped whenever the chart changes); `appVersion` is informational, describing the version of the application it packages, and is commonly used as the default image tag.**

```yaml
apiVersion: v2            # v2 = Helm 3+ charts (v1 = Helm 2, requirements.yaml)
name: api
description: Payments API
type: application         # or "library"
version: 1.4.2            # chart version: SemVer required
appVersion: "2.31.0"      # app version: free-form string
kubeVersion: ">=1.30.0-0"
dependencies:
- name: postgresql
  version: 16.x.x
  repository: oci://registry-1.docker.io/bitnamicharts
  condition: postgresql.enabled
maintainers: [{ name: platform-team }]
```

> **Follow-up trap:** "We changed only the image tag in values — bump chart version?" If you publish the chart, any content change (including default values) should bump `version`, because published chart versions must be immutable. If the tag is set at deploy time via `--set image.tag`, the chart itself didn't change.

### Q4. What changed from Helm 2 to Helm 3? Why was Tiller removed?
**Level:** Basic

**Helm 2 used Tiller, an in-cluster server component that typically ran with cluster-admin and applied manifests on behalf of anyone who could reach it, a major security hole. Helm 3 removed Tiller: the client talks directly to the API server using the user's own kubeconfig and RBAC.**

Other Helm 3 changes:
- Release info stored as **Secrets** in the release's namespace (Helm 2 used ConfigMaps in Tiller's namespace), so release names are namespace-scoped.
- **Three-way strategic merge** on upgrade (old manifest, live state, new manifest).
- `Chart.yaml` `apiVersion: v2`, with dependencies moved from `requirements.yaml` into `Chart.yaml`.
- Library charts, JSON schema validation of values, OCI support (GA in 3.8).
- `--namespace` is no longer auto-created (use `--create-namespace`).

> **Follow-up trap:** "Does Helm 3 still need RBAC thought?" Yes, more so. Helm now does exactly what the *user's* credentials allow. A CI service account deploying charts needs permissions on every kind the chart contains, plus Secrets in the namespace (to store release state).

### Q5. What's new in Helm 4?
**Level:** Intermediate

**Helm 4 (released November 2025, the first major release in six years) modernizes the internals while keeping Chart API v2 charts compatible: a redesigned plugin system (with optional WebAssembly plugins, and post-renderers implemented as plugins), server-side apply support, kstatus-based `--wait` readiness checking, structured logging, and some renamed flags.**

Points worth knowing:
- **Server-side apply (SSA):** Helm 4 can use Kubernetes SSA with field managers instead of client-side three-way merge. This works better alongside other controllers (HPA, mesh injectors, GitOps) that own fields.
- **`--wait`** uses kstatus semantics (status conditions/observedGeneration), so custom resources with proper status can be waited on.
- Flag renames such as `--atomic` → `--rollback-on-failure` and `--force` → `--force-replace` (old names deprecated).
- Existing v2 charts work. A future chart API v3 is under development separately.
- Helm 3 receives bug fixes and security fixes for a limited window after Helm 4's release, so plan the migration (check CI images, plugins, post-renderers).

> **Follow-up trap:** "Will my Helm 3 plugins and post-renderers just work?" Not necessarily. The plugin system changed, and post-renderers are now plugins rather than arbitrary executables. Test `helm-secrets`, `helm-diff`, and any post-renderer integration before switching CI to Helm 4.

---

## 2. Values

### Q6. What is the order of precedence for values?
**Level:** Basic

**Lowest to highest: the chart's `values.yaml` → the parent chart's values for a subchart → `-f/--values` files in the order given (last wins) → `--set`, `--set-string`, `--set-json`, `--set-file` (last wins). Maps are deep-merged; lists are replaced wholesale.**

```bash
helm upgrade --install api ./api \
  -f values.yaml -f values-prod.yaml -f values-prod-eu.yaml \
  --set image.tag=2.31.0
# precedence: chart defaults < values.yaml < values-prod.yaml < values-prod-eu.yaml < --set
```

> **Follow-up trap:** "I overrode one entry of `env:` (a list) in values-prod.yaml and lost all the other env vars." Lists are not merged, only replaced. Model mergeable config as **maps** (`env: { LOG_LEVEL: info }`) and convert to a list in the template with `range $k, $v := .Values.env`.

### Q7. `--set` vs `--set-string` vs `--set-json` vs `--set-file` — when do you use each?
**Level:** Intermediate

**`--set` parses types (numbers, booleans, null). `--set-string` forces a string. `--set-json` passes structured JSON (lists/objects). `--set-file` loads a file's contents into a value (certs, scripts).**

```bash
helm upgrade api ./api \
  --set replicaCount=3 \
  --set-string image.tag=1.10 \                   # otherwise 1.10 becomes the float 1.1
  --set-string podAnnotations."prometheus\.io/scrape"=true \
  --set 'ingress.hosts[0].host=api.example.com' \
  --set-json 'tolerations=[{"key":"spot","operator":"Exists"}]' \
  --set-file config.caBundle=./ca.pem
```

To set a value to null and delete a default key: `--set podSecurityContext=null`.

> **Follow-up trap:** "Why did `--set image.tag=1.10` deploy `1.1`?" Type coercion: `1.10` was parsed as a float. Always use `--set-string` for tags, or quote in the template (`{{ .Values.image.tag | quote }}`). Long `--set` chains in CI are also unreviewable; prefer committed values files.

### Q8. What is `values.schema.json` for?
**Level:** Intermediate

**It's a JSON Schema that Helm validates the final merged values against on install, upgrade, lint, and template. Typos and wrong types fail fast instead of silently rendering broken manifests.**

```json
{
  "$schema": "https://json-schema.org/draft-07/schema#",
  "type": "object",
  "required": ["image"],
  "properties": {
    "replicaCount": { "type": "integer", "minimum": 1 },
    "image": {
      "type": "object",
      "required": ["repository", "tag"],
      "properties": {
        "repository": { "type": "string" },
        "tag": { "type": "string", "pattern": "^[0-9]+\\.[0-9]+\\.[0-9]+$" }
      },
      "additionalProperties": false
    }
  }
}
```

> **Follow-up trap:** "Why `additionalProperties: false`?" Without it, a typo like `imagee.tag` is silently accepted and ignored. Helm's default behavior is to ignore unknown values, which is the single most common source of "my override did nothing".

### Q9. How do values flow to subcharts, and what are `global` values?
**Level:** Intermediate

**A parent passes values to a subchart under a key matching the subchart's name (or alias). The subchart sees them as its own top-level `.Values`. `global:` values are visible to the parent and all subcharts as `.Values.global`.**

```yaml
# parent values.yaml
global:
  imageRegistry: 123456789012.dkr.ecr.eu-west-1.amazonaws.com
  environment: prod
postgresql:                 # goes to the 'postgresql' subchart
  enabled: true
  auth:
    database: payments
```

A subchart cannot read its parent's values (except `global`). The parent can pull values *from* a child with `import-values`.

> **Follow-up trap:** "I set `postgres.auth.database` and it was ignored." The key must match the dependency `name` or its `alias` exactly (`postgresql`, not `postgres`). Again, unknown keys are silently ignored unless the subchart has a strict schema.

### Q10. Explain `--reuse-values` vs `--reset-values` and the trap with `--reuse-values`.
**Level:** Advanced

**By default `helm upgrade` resets to the new chart's defaults plus whatever you pass now. `--reuse-values` takes the previous release's *user-supplied* values and merges in new overrides, but it ignores new defaults added in the new chart version. `--reset-then-reuse-values` (3.14+) uses the new chart defaults, then layers the old user values, then the new overrides.**

```bash
helm upgrade api ./api --reuse-values --set image.tag=2.32.0      # risky with a new chart version
helm upgrade api ./api --reset-then-reuse-values --set image.tag=2.32.0
helm get values api -n payments            # user-supplied values of the current revision
helm get values api -n payments --all      # computed values
```

> **Follow-up trap:** "Upgrade with --reuse-values to a new chart version crashed with `nil pointer evaluating interface {}.enabled`." The new template references a new default key (e.g. `.Values.metrics.enabled`) that `--reuse-values` dropped. Best practice: always pass the full values files from Git on every upgrade, and never rely on cluster-stored values.

---

## 3. Templating

### Q11. What built-in objects are available in templates?
**Level:** Basic

**`.Values` (merged values), `.Release` (Name, Namespace, Revision, IsInstall, IsUpgrade, Service), `.Chart` (Chart.yaml contents), `.Capabilities` (KubeVersion, APIVersions.Has), `.Files` (non-template files in the chart), and `.Template` (Name, BasePath).**

```yaml
metadata:
  name: {{ include "api.fullname" . }}
  namespace: {{ .Release.Namespace }}
  labels:
    helm.sh/chart: {{ printf "%s-%s" .Chart.Name .Chart.Version | replace "+" "_" | trunc 63 }}
{{- if .Capabilities.APIVersions.Has "autoscaling/v2/HorizontalPodAutoscaler" }}
---
apiVersion: autoscaling/v2
kind: HorizontalPodAutoscaler
{{- end }}
data:
  app.yaml: |-
{{ .Files.Get "files/app.yaml" | indent 4 }}
```

> **Follow-up trap:** "`.Capabilities.APIVersions.Has` returns false in `helm template`." `helm template` doesn't contact a cluster, so it only knows the default API list (plus `--api-versions`/`--kube-version` you pass). Argo CD renders with `helm template` too, which is why it passes `--api-versions` from the target cluster.

### Q12. What's `_helpers.tpl`, and why use `include` instead of `template`?
**Level:** Intermediate

**`_helpers.tpl` holds named templates (`define`) for reusable snippets such as names and labels. `include` returns the rendered output as a string you can pipe (`| nindent 4`), whereas `template` writes directly to output and can't be piped, so indentation can't be controlled.**

```yaml
{{/* _helpers.tpl */}}
{{- define "api.fullname" -}}
{{- if .Values.fullnameOverride -}}
{{- .Values.fullnameOverride | trunc 63 | trimSuffix "-" -}}
{{- else -}}
{{- printf "%s-%s" .Release.Name .Chart.Name | trunc 63 | trimSuffix "-" -}}
{{- end -}}
{{- end -}}

{{- define "api.selectorLabels" -}}
app.kubernetes.io/name: {{ .Chart.Name }}
app.kubernetes.io/instance: {{ .Release.Name }}
{{- end -}}

{{- define "api.labels" -}}
{{ include "api.selectorLabels" . }}
app.kubernetes.io/version: {{ .Chart.AppVersion | quote }}
app.kubernetes.io/managed-by: {{ .Release.Service }}
{{- end -}}
```
```yaml
# deployment.yaml
metadata:
  labels:
    {{- include "api.labels" . | nindent 4 }}
spec:
  selector:
    matchLabels:
      {{- include "api.selectorLabels" . | nindent 6 }}
```

> **Follow-up trap:** "Why `trunc 63`?" Kubernetes names and label values are limited to 63 characters (DNS label). Long release + chart names would otherwise fail at apply time, not at template time.

### Q13. Explain whitespace control, `toYaml`, `indent` vs `nindent`.
**Level:** Intermediate

**`{{-` trims whitespace (including newlines) to the left, `-}}` to the right. `toYaml` serializes a values subtree. `indent N` pads every line, while `nindent N` adds a leading newline and then indents, which is the idiom for embedding blocks.**

```yaml
    spec:
      containers:
      - name: app
        resources:
          {{- toYaml .Values.resources | nindent 10 }}
        {{- with .Values.env }}
        env:
          {{- range $k, $v := . }}
          - name: {{ $k }}
            value: {{ $v | quote }}
          {{- end }}
        {{- end }}
```

> **Follow-up trap:** "Template renders, kubectl says `error converting YAML to JSON: mapping values are not allowed`." Almost always wrong indentation from `indent` vs `nindent`, or an over-eager `{{-` that glued two lines together. Debug with `helm template . --debug` and read the rendered output (`--show-only templates/deployment.yaml`).

### Q14. What do `.` and `$` mean, and how does scope change inside `range` and `with`?
**Level:** Intermediate

**`.` is the current scope. Inside `with` or `range` it's rebound to the item, so `.Values` and `.Release` are no longer reachable through it. `$` always refers to the root context passed to the template.**

```yaml
{{- range .Values.ingress.hosts }}
- host: {{ .host }}
  http:
    paths:
    - backend:
        service:
          name: {{ include "api.fullname" $ }}    # $ not . : . is the host item here
          port:
            number: {{ $.Values.service.port }}
{{- end }}
```

> **Follow-up trap:** "`include "api.fullname" .` inside range fails with `can't evaluate field Values in type interface {}`." Because `.` is the list item. Pass `$`. If a helper needs both the root and an item, pass a dict: `include "x" (dict "root" $ "item" .)`.

### Q15. Explain `default`, `required`, `fail`, and `tpl`.
**Level:** Intermediate

**`default` supplies a fallback for empty values; `required` aborts rendering with a message if a value is missing; `fail` aborts unconditionally (for validation logic); `tpl` renders a string *as a template*, allowing values that themselves contain template expressions.**

```yaml
image: "{{ .Values.image.repository }}:{{ .Values.image.tag | default .Chart.AppVersion }}"
host: {{ required "ingress.host is required" .Values.ingress.host }}
{{- if and .Values.autoscaling.enabled (lt (int .Values.autoscaling.minReplicas) 2) }}
{{- fail "autoscaling.minReplicas must be >= 2 in this chart" }}
{{- end }}
# values: configTemplate: "db={{ .Release.Name }}-postgresql"
config: {{ tpl .Values.configTemplate . | quote }}
```

> **Follow-up trap:** "`default` with a boolean: `{{ .Values.enabled | default true }}` — what happens if the user sets `false`?" `false` is "empty", so `default` returns `true`. You can't turn it off. Use `hasKey` or `ternary`, or set the default in `values.yaml` instead of in the template.

### Q16. What does the `lookup` function do, and why does it often return nothing?
**Level:** Advanced

**`lookup` queries the live cluster at render time (e.g. reuse an existing Secret's generated password). It returns an empty map when there is no cluster connection: during `helm template`, `helm lint`, `--dry-run` / `--dry-run=client`, and inside GitOps tools like Argo CD that render via `helm template`.**

```yaml
{{- $existing := lookup "v1" "Secret" .Release.Namespace "api-db" }}
{{- $pw := "" }}
{{- if $existing }}
{{- $pw = index $existing.data "password" | b64dec }}
{{- else }}
{{- $pw = randAlphaNum 24 }}
{{- end }}
apiVersion: v1
kind: Secret
metadata: { name: api-db }
stringData:
  password: {{ $pw | quote }}
```

`helm install --dry-run=server` (Helm 3.13+) lets `lookup` actually reach the cluster.

> **Follow-up trap:** "Every Argo CD sync shows the password secret as OutOfSync." Without `lookup`, `randAlphaNum` generates a new value at every render, so the diff never settles. Don't generate secrets in charts used with GitOps. Use External Secrets, or a pre-created Secret referenced by name (`existingSecret` pattern).

### Q17. How do you force pods to restart when a ConfigMap changes?
**Level:** Intermediate

**Add a checksum of the rendered ConfigMap as a pod template annotation. When the config changes, the hash changes, the pod template changes, and the Deployment rolls.**

```yaml
spec:
  template:
    metadata:
      annotations:
        checksum/config: {{ include (print $.Template.BasePath "/configmap.yaml") . | sha256sum }}
```

Alternatives: Reloader (watches ConfigMaps/Secrets and triggers rollouts, useful for secrets synced by External Secrets), or immutable, hash-suffixed ConfigMaps (Kustomize's `configMapGenerator` does this natively).

> **Follow-up trap:** "Does this work for a Secret created by External Secrets Operator?" No. The Secret isn't rendered by Helm, so there's nothing to hash. Use Reloader or ESO's own rollout features.

### Q18. Upgrade fails with "spec.selector: field is immutable". Why, and how do you avoid it?
**Level:** Advanced

**A Deployment's `spec.selector` can't change after creation. If your chart puts changing labels (like `version` or `helm.sh/chart`) into `selectorLabels`, or you rename the label scheme, every upgrade that changes them fails.**

Rules:
- Selector labels must be **minimal and stable**: `app.kubernetes.io/name` + `app.kubernetes.io/instance`.
- Version and chart labels go only in `metadata.labels` and pod template labels, never in the selector.
- If you must change a selector: delete the Deployment with `--cascade=orphan` (pods keep running), then upgrade so the new Deployment adopts or replaces them. Or use a new resource name.

```bash
kubectl delete deployment api -n payments --cascade=orphan
helm upgrade api ./api -n payments -f values-prod.yaml
```

> **Follow-up trap:** "Would `--force` fix it?" In Helm 3, `--force` deletes and recreates resources that fail to update, which causes downtime and can destroy PVC-backed or LoadBalancer-backed objects (new LB IP or hostname). It's a dangerous last resort, which is partly why Helm 4 renamed it `--force-replace`.

---

## 4. Release Lifecycle

### Q19. Where does Helm store release state, and what does a release record contain?
**Level:** Intermediate

**Each revision is stored as a Secret (type `helm.sh/release.v1`, named `sh.helm.release.v1.<release>.v<revision>`) in the release namespace. It contains the gzipped, base64-encoded release: the chart, the user-supplied values, the rendered manifest, hooks, status, and notes.**

```bash
kubectl get secrets -n payments -l owner=helm
kubectl get secret sh.helm.release.v1.api.v7 -n payments -o jsonpath='{.data.release}' \
  | base64 -d | base64 -d | gunzip | jq '.info.status, .chart.metadata.version'
helm get manifest api -n payments
helm get values api -n payments
```

Storage driver alternatives: `HELM_DRIVER=configmap|memory|sql`.

> **Follow-up trap:** "Is it safe to put secrets in values?" They end up in this release Secret (readable by anyone with `get secrets` in that namespace) and in every historical revision. Also, large charts plus many revisions bloat etcd. Set `--history-max` (default 10).

### Q20. Explain `helm upgrade --install` and the key flags for production.
**Level:** Intermediate

**`upgrade --install` is idempotent: install if the release doesn't exist, otherwise upgrade. It's the standard CI command. Add `--wait` (wait for resources to be ready), `--timeout`, and `--atomic` (Helm 4: `--rollback-on-failure`) to auto-rollback on failure, plus `--create-namespace` and pinned `--version`.**

```bash
helm upgrade --install api oci://123456789012.dkr.ecr.eu-west-1.amazonaws.com/charts/api \
  --version 1.4.2 \
  -n payments --create-namespace \
  -f values/prod.yaml \
  --set-string image.tag="$GIT_SHA" \
  --wait --timeout 10m \
  --atomic \
  --history-max 15
```

> **Follow-up trap:** "`--atomic` rolled back, but the database migration already ran." Rollback reverts Kubernetes manifests only. Schema migrations, external resources, and data changes are not reversed. Migrations must be backward-compatible (expand/contract), regardless of Helm.

### Q21. How do rollback and history work?
**Level:** Basic

**`helm rollback <release> <revision>` re-applies the manifest from an older revision *as a new revision*. History is never rewritten. Without a revision number it rolls back to the previous one.**

```bash
helm history api -n payments
# REVISION  STATUS      CHART      APP VERSION  DESCRIPTION
# 5         superseded  api-1.4.1  2.30.0       Upgrade complete
# 6         failed      api-1.4.2  2.31.0       Upgrade "api" failed: context deadline exceeded
helm rollback api 5 -n payments --wait
# creates revision 7 = copy of 5
```

> **Follow-up trap:** "In a GitOps setup, should you `helm rollback`?" No. Argo CD/Flux will re-apply whatever is in Git (or Argo CD doesn't use Helm releases at all). Roll back by reverting the Git commit.

### Q22. How does Helm handle resources someone changed manually with `kubectl edit`?
**Level:** Advanced

**Helm 3 uses a three-way merge between the old release manifest, the live object, and the new manifest. Fields changed in the chart are patched; manual changes to fields the chart doesn't change in this upgrade are kept. Helm 4 with server-side apply uses field ownership: fields managed by Helm are reset to the chart's values, while fields owned by other managers stay.**

Example: someone scales replicas from 3 to 10 manually. With Helm 3, if the chart's `replicas` hasn't changed between revisions, an upgrade with an unrelated change keeps 10. If the chart's `replicas` changed, the new chart value wins.

> **Follow-up trap:** "HPA manages replicas but every `helm upgrade` resets the Deployment to 3 replicas first." Don't render `spec.replicas` when autoscaling is enabled: `{{- if not .Values.autoscaling.enabled }}replicas: {{ .Values.replicaCount }}{{- end }}`. Same fix applies in GitOps.

### Q23. `helm upgrade` fails with "another operation (install/upgrade/rollback) is in progress". What happened?
**Level:** Advanced

**A previous operation was interrupted (CI job cancelled, timeout, runner killed) and left the latest revision in a `pending-install`, `pending-upgrade`, or `pending-rollback` status. Helm refuses concurrent operations on the same release.**

```bash
helm history api -n payments        # last revision: pending-upgrade
# Option 1: if a previous good revision exists
helm rollback api <last-deployed-revision> -n payments
# Option 2: remove the stuck revision record (only the record, not the resources)
kubectl delete secret sh.helm.release.v1.api.v8 -n payments
# For a stuck first install (pending-install with no previous revision): helm uninstall then install
```

Prevention: never cancel CI mid-deploy, serialize deploys per release (CI concurrency groups), and use `--atomic`/`--rollback-on-failure` with sensible timeouts.

> **Follow-up trap:** "Can I just add `--force`?" No. `--force` doesn't clear a pending lock. You must resolve the stuck revision.

### Q24. How do you preview what an upgrade will change?
**Level:** Intermediate

**Use the `helm diff` plugin (`helm diff upgrade`), which renders the new chart and diffs it against the live release. It's the standard PR or pre-deploy gate. `--dry-run` only shows rendered manifests, not a diff.**

```bash
helm plugin install https://github.com/databus23/helm-diff
helm diff upgrade api ./api -n payments -f values/prod.yaml --set-string image.tag=$GIT_SHA \
  --context 3 --suppress-secrets
```

Helmfile wraps this (`helmfile diff` / `helmfile apply`), and Argo CD gives the same via its live diff.

> **Follow-up trap:** "Diff shows no change but the upgrade still restarted pods." Something non-deterministic is rendered (`randAlphaNum`, `now`, `uuidv4`, a checksum of generated content), or a mutating webhook changes the object after apply. Find and remove non-determinism from templates.

---

## 5. Hooks & Tests

### Q25. What are Helm hooks and what are they used for?
**Level:** Intermediate

**Hooks are templates annotated with `helm.sh/hook` that Helm runs at specific lifecycle points instead of with the regular manifests: `pre-install`, `post-install`, `pre-upgrade`, `post-upgrade`, `pre-delete`, `post-delete`, `pre-rollback`, `post-rollback`, and `test`. Typical uses are DB migrations (pre-upgrade Job), backups (pre-delete), and cache warmup or notifications.**

```yaml
apiVersion: batch/v1
kind: Job
metadata:
  name: {{ include "api.fullname" . }}-migrate
  annotations:
    "helm.sh/hook": pre-install,pre-upgrade
    "helm.sh/hook-weight": "-5"
    "helm.sh/hook-delete-policy": before-hook-creation,hook-succeeded
spec:
  backoffLimit: 1
  activeDeadlineSeconds: 600
  template:
    spec:
      restartPolicy: Never
      containers:
      - name: migrate
        image: "{{ .Values.image.repository }}:{{ .Values.image.tag }}"
        args: ["migrate", "up"]
```

> **Follow-up trap:** "My pre-install migration Job can't read the DB Secret." The Secret is a regular chart resource, which is created *after* pre-install hooks run. Either make the Secret a hook too (with a lower weight) or create it outside the chart.

### Q26. Explain hook weights, deletion policies, and how hook resources are managed.
**Level:** Advanced

**Hooks of the same type run in ascending `hook-weight` order (strings parsed as integers). Helm waits for Jobs/Pods to complete before continuing. Deletion policies (`before-hook-creation`, `hook-succeeded`, `hook-failed`) decide when hook resources are cleaned up. Hook resources are not part of the release manifest, so `helm uninstall` does not delete them.**

- A failed hook fails the whole operation (and triggers rollback with `--atomic`).
- Without `before-hook-creation`, the next upgrade fails with "already exists", because the Job from the last run is still there.

> **Follow-up trap:** "Can I check the logs of a hook that succeeded?" Not if `hook-succeeded` deleted it immediately. Ship logs to a central system, or use `before-hook-creation` only, which keeps the last run until the next one starts.

### Q27. How are Helm hooks handled when Argo CD deploys a Helm chart?
**Level:** Advanced

**Argo CD renders the chart with `helm template` and doesn't run Helm's lifecycle. It maps known Helm hook annotations onto its own hooks: `pre-install`/`pre-upgrade` → `PreSync`, `post-install`/`post-upgrade` → `PostSync`, and hook weights → sync waves. `pre-delete`/`post-delete` and rollback hooks have no direct mapping (Argo CD has a separate PostDelete hook), and `helm test` hooks are ignored.**

> **Follow-up trap:** "Our pre-install-only hook runs on every Argo CD sync." Argo CD can't distinguish install from upgrade, so `pre-install` hooks map to `PreSync` and run on every sync. Make hook jobs idempotent.

### Q28. What is `helm test`?
**Level:** Basic

**`helm test <release>` runs Pods/Jobs annotated `helm.sh/hook: test` from `templates/tests/` against the deployed release and reports pass/fail by exit code. It's a smoke test (can I connect to the service), not a replacement for proper integration tests.**

```yaml
apiVersion: v1
kind: Pod
metadata:
  name: "{{ include "api.fullname" . }}-test"
  annotations:
    "helm.sh/hook": test
    "helm.sh/hook-delete-policy": before-hook-creation
spec:
  restartPolicy: Never
  containers:
  - name: curl
    image: curlimages/curl:8.10.1
    args: ["-fsS", "http://{{ include "api.fullname" . }}:{{ .Values.service.port }}/healthz"]
```
```bash
helm test api -n payments --logs
```

> **Follow-up trap:** "Use `helm test` as the deployment gate in CI?" It runs after the release is already live. For true gating, use progressive delivery (Argo Rollouts analysis) or a canary environment.

---

## 6. Dependencies, Library & Umbrella Charts

### Q29. How do chart dependencies work?
**Level:** Intermediate

**Declare them under `dependencies:` in `Chart.yaml` with a name, version range, and repository. `helm dependency update` resolves the ranges, writes `Chart.lock`, and downloads `.tgz` files into `charts/`. `helm dependency build` reinstalls the exact versions from `Chart.lock`. Use `condition`/`tags` to enable or disable them and `alias` to include the same chart twice.**

```yaml
dependencies:
- name: redis
  version: "~20.1.0"
  repository: oci://registry-1.docker.io/bitnamicharts
  condition: redis.enabled
- name: redis
  alias: redis-sessions
  version: "~20.1.0"
  repository: oci://registry-1.docker.io/bitnamicharts
  condition: redis-sessions.enabled
- name: common
  version: "1.x.x"
  repository: file://../common            # local library chart
```
```bash
helm dependency update ./api     # resolves ranges, rewrites Chart.lock
helm dependency build ./api      # CI: install exactly what Chart.lock says
```

> **Follow-up trap:** "CI builds are non-reproducible." Using `dependency update` in CI re-resolves ranges and may pull a newer subchart. Commit `Chart.lock` and use `helm dependency build`. Also note that public image/chart sources can change policy or disappear (for example the Bitnami catalog changes in 2025), so mirror critical charts and images into your own registry.

### Q30. How does a parent chart override subchart values or consume values from them?
**Level:** Advanced

**Override by nesting values under the subchart's name/alias in the parent's values. To pull values *up* from a child, use `import-values` (either from the child's `exports` block or via explicit child/parent paths).**

```yaml
# Chart.yaml of parent
dependencies:
- name: backend
  version: 1.0.0
  repository: file://charts/backend
  import-values:
  - child: service.port
    parent: backendPort
```

> **Follow-up trap:** "Can a subchart template reference `.Values.global.x` that only the parent sets?" Yes. That's the purpose of `global`. But the subchart should still define a default in its own `values.yaml`, or the chart breaks when installed standalone.

### Q31. What is a library chart?
**Level:** Intermediate

**A chart with `type: library` that contains only named templates (no rendered resources) and can't be installed. Application charts include it as a dependency to share standard Deployment, Service, label, and probe definitions across many microservices.**

```yaml
# common/Chart.yaml
apiVersion: v2
name: common
type: library
version: 2.0.0
```
```yaml
# common/templates/_deployment.tpl
{{- define "common.deployment" -}}
apiVersion: apps/v1
kind: Deployment
metadata:
  name: {{ include "common.fullname" . }}
spec:
  template:
    spec:
      containers:
      - name: {{ .Chart.Name }}
        image: "{{ .Values.image.repository }}:{{ .Values.image.tag }}"
{{- end -}}
```
```yaml
# api/templates/deployment.yaml
{{ include "common.deployment" . }}
```

> **Follow-up trap:** "Library chart vs one generic 'microservice' chart used by all services?" A single generic chart is simpler (one chart, many values files) and is popular. A library is better when services need different resource mixes but shared building blocks. Either way, version it and roll out changes service by service, because a breaking change hits every service.

### Q32. What is an umbrella chart, and what are its pros and cons?
**Level:** Intermediate

**An umbrella chart is a parent chart whose main content is dependencies (the whole application stack: services, Redis, Kafka) installed as one release with one values file.**

| Pros | Cons |
|---|---|
| One command deploys the whole stack (great for dev/preview envs) | One release = one blast radius; a failure rolls back everything |
| Shared `global` values | Can't upgrade/rollback services independently |
| Version-pins a known-good combination | Large release Secrets (size limit ~1 MiB per Secret), slow upgrades |
| | Teams coupled to one release cadence |

In production with GitOps, the more common pattern is one release (or Argo CD Application) per service, with ApplicationSets or app-of-apps for the "stack" view.

> **Follow-up trap:** "Upgrade fails with `Secret too long` / `data: Too long`." The release record exceeded the 1 MiB Secret limit (umbrella charts with big CRDs or dashboards). Split the release, move big static files out, or use the SQL storage driver.

---

## 7. Validation, Debugging & CI

### Q33. Compare `helm template`, `helm lint`, `helm install --dry-run`, and `--debug`.
**Level:** Basic

**`helm lint` checks chart structure, best practices, and that templates render with given values. `helm template` renders manifests locally with no cluster. `--dry-run` (client) renders and simulates an install without contacting the cluster for state, while `--dry-run=server` also validates against the API server (admission, schema) and allows `lookup`. `--debug` prints extra output and the rendered manifests even when they fail to parse.**

| Command | Needs cluster | Validates against API schema | Runs `lookup` | Use |
|---|---|---|---|---|
| `helm lint` | No | No | No | PR check of chart |
| `helm template` | No | No (unless `--validate`) | No | Inspect output, feed kubeconform, GitOps |
| `install --dry-run` / `=client` | No | No | No | Preview install |
| `install --dry-run=server` | Yes | Yes (server-side) | Yes | Pre-deploy check against the real cluster |

```bash
helm lint ./api -f values/prod.yaml --strict
helm template api ./api -f values/prod.yaml | kubeconform -strict -summary -kubernetes-version 1.35.0
helm upgrade --install api ./api -f values/prod.yaml --dry-run=server --debug
```

> **Follow-up trap:** "lint passed, deploy failed." Lint doesn't validate rendered objects against the Kubernetes schema or admission policies. Add kubeconform (schema), policy checks (Kyverno CLI / conftest), and a server-side dry-run.

### Q34. How would you test Helm charts in a CI pipeline?
**Level:** Intermediate

**Layer the checks: lint plus schema validation on every PR, unit tests on templates (helm-unittest), policy checks on rendered output, then install tests in an ephemeral cluster (chart-testing `ct install` in kind), and finally publish a versioned chart to an OCI registry.**

```bash
ct lint --config ct.yaml --target-branch main          # only charts changed in this PR; version bump check
helm unittest ./charts/api
helm template ./charts/api -f ci/values-prod.yaml | kyverno apply ./policies --resource -
kind create cluster && ct install --config ct.yaml       # install + helm test in a real cluster
helm package ./charts/api && helm push api-1.4.2.tgz oci://registry.example.com/charts
```
```yaml
# charts/api/tests/deployment_test.yaml (helm-unittest)
suite: deployment
templates: [deployment.yaml]
tests:
- it: does not set replicas when HPA enabled
  set: { autoscaling.enabled: true }
  asserts:
  - notExists: { path: spec.replicas }
```

> **Follow-up trap:** "Why does `ct lint` fail on our PR with 'chart version not ok'?" chart-testing enforces that any change to a chart includes a `version` bump in `Chart.yaml`, which guarantees published versions stay immutable.

---

## 8. Packaging, OCI & Supply Chain

### Q35. How do OCI-based chart registries work, and why are they now the default?
**Level:** Intermediate

**Since Helm 3.8, charts can be pushed to and pulled from any OCI registry (ECR, ACR, GHCR, Harbor, Docker Hub) as artifacts, using the same auth, IAM, replication, and scanning as container images. There is no `index.yaml` to maintain and no `helm repo add`; you reference `oci://` URLs directly.**

```bash
aws ecr get-login-password --region eu-west-1 | \
  helm registry login --username AWS --password-stdin 123456789012.dkr.ecr.eu-west-1.amazonaws.com
helm package ./api                                   # api-1.4.2.tgz
helm push api-1.4.2.tgz oci://123456789012.dkr.ecr.eu-west-1.amazonaws.com/charts
helm pull oci://123456789012.dkr.ecr.eu-west-1.amazonaws.com/charts/api --version 1.4.2
helm install api oci://myacr.azurecr.io/helm/api --version 1.4.2
helm show values oci://ghcr.io/org/charts/api --version 1.4.2
```

> **Follow-up trap:** "`helm search repo` doesn't find my OCI charts." OCI registries have no index to search, and `helm repo add` doesn't apply to them. You need exact references and versions. Discovery comes from the registry UI/API or Artifact Hub.

### Q36. How do you make charts trustworthy: versioning, immutability, and signing?
**Level:** Advanced

**Use SemVer chart versions that are never overwritten (enable tag immutability in ECR/ACR), pin dependencies with `Chart.lock`, sign packages (Helm provenance files with `helm package --sign` / `helm verify`, or more commonly today cosign signatures on the OCI artifact), and verify signatures before deploy.**

```bash
cosign sign --yes 123456789012.dkr.ecr.eu-west-1.amazonaws.com/charts/api@sha256:<digest>
cosign verify 123456789012.dkr.ecr.eu-west-1.amazonaws.com/charts/api:1.4.2 \
  --certificate-identity-regexp 'https://github.com/org/charts/.*' \
  --certificate-oidc-issuer https://token.actions.githubusercontent.com
```

Also scan the rendered output (Trivy/Checkov misconfiguration scanning) and the images it references.

> **Follow-up trap:** "We overwrite `1.4.2` in the registry when we fix a typo." That breaks reproducibility. Caches (Argo CD repo-server, Helm cache) keep the old content, and two clusters can run different "1.4.2". Always bump the version.

---

## 9. Secrets & CRDs

### Q37. How do you handle secrets with Helm?
**Level:** Advanced

**Don't store plaintext secrets in values files. Options: encrypt values files with SOPS (via the helm-secrets plugin, decrypted at deploy time with KMS/Key Vault keys); use `vals`-style references resolved at deploy time; or, preferably, keep secrets out of Helm entirely and reference them, with the External Secrets Operator or Secrets Store CSI Driver syncing from AWS Secrets Manager / Azure Key Vault.**

```bash
# helm-secrets + SOPS with AWS KMS
cat .sops.yaml
# creation_rules:
# - path_regex: secrets\.prod\.yaml$
#   kms: arn:aws:kms:eu-west-1:123456789012:key/abcd-...
sops --encrypt --in-place values/secrets.prod.yaml
helm secrets upgrade --install api ./api -f values/prod.yaml -f values/secrets.prod.yaml
```
```yaml
# preferred: chart renders an ExternalSecret, never the secret value
apiVersion: external-secrets.io/v1
kind: ExternalSecret
metadata: { name: api-db }
spec:
  refreshInterval: 1h
  secretStoreRef: { kind: ClusterSecretStore, name: aws-sm }
  target: { name: api-db }
  data:
  - secretKey: password
    remoteRef: { key: prod/payments/db, property: password }
```

> **Follow-up trap:** "With helm-secrets, is the secret safe after deploy?" It's decrypted into the rendered Secret, stored in the Helm release record (every revision), and visible to anyone who can read Secrets in the namespace. SOPS protects Git, not the cluster.

### Q38. How does Helm handle CRDs, and why is it a problem?
**Level:** Advanced

**Files in the `crds/` directory are installed once, before other templates, on first install only. They are never templated, never upgraded, and never deleted by Helm, because deleting a CRD deletes all its custom resources. So CRD schema changes in new chart versions are silently not applied.**

Strategies:
1. Apply CRDs separately (`kubectl apply --server-side -f crds/` in a CI step, or a separate CRD chart) before upgrading the operator.
2. Put CRDs in `templates/` behind a flag (`installCRDs: true`, e.g. cert-manager's `crds.enabled`) so Helm upgrades them, combined with `"helm.sh/resource-policy": keep` to prevent deletion on uninstall.
3. With Argo CD, manage CRDs as their own Application, synced in an earlier wave, with `ServerSideApply=true` (large CRDs exceed the client-side last-applied annotation's 256 KB limit).

```yaml
metadata:
  annotations:
    "helm.sh/resource-policy": keep
```

> **Follow-up trap:** "We upgraded the operator chart and now the operator crashes with 'unknown field'." The operator binary expects the new CRD schema, but Helm didn't upgrade CRDs from `crds/`. Upgrade CRDs first, then the operator.

---

## 10. Helm in the Real World (Kustomize, GitOps, Troubleshooting)

### Q39. Helm vs Kustomize — when would you use each, or both?
**Level:** Intermediate

**Helm is a templating engine plus package manager plus release manager, good for distributing reusable, parameterized software. Kustomize is template-free overlay patching built into kubectl, good for environment-specific variations of plain YAML you own. Many teams use Helm for third-party software and Kustomize for in-house apps, or combine them (Kustomize `helmCharts` inflation, or Kustomize as a Helm post-renderer).**

| | Helm | Kustomize |
|---|---|---|
| Approach | Go templates + values | Base + overlays + patches (strategic merge / JSON6902) |
| Packaging/versioning | Charts, OCI registries | Git directories (or OCI via Flux) |
| Release tracking/rollback | Yes | No (kubectl/GitOps handles it) |
| Hooks | Yes | No |
| Learning curve | Templating complexity grows fast | Simple, but patches get verbose |
| Third-party software | Standard distribution format | Rarely shipped this way |

```yaml
# kustomization.yaml inflating a Helm chart, then patching
helmCharts:
- name: ingress-controller
  repo: https://example.github.io/charts
  version: 1.2.3
  releaseName: edge
  valuesFile: values.yaml
patches:
- path: add-node-selector.yaml
```

> **Follow-up trap:** "A third-party chart doesn't expose the field we need (e.g. a toleration). Fork it?" No. Use a post-renderer (Kustomize patch on the rendered output) or Argo CD's Kustomize-over-Helm, so you stay on upstream versions.

### Q40. What changes when Helm charts are deployed via Argo CD or Flux?
**Level:** Advanced

**Argo CD renders charts with `helm template` and applies the output itself. There's no Helm release, `helm list` shows nothing, `lookup` returns empty, hooks are mapped to Argo CD hooks, and rollback means a Git revert. Flux's helm-controller does run real Helm install/upgrade actions, so releases exist, `lookup` works, and Helm hooks and remediation (retries, rollback) apply.**

```yaml
# Argo CD Application using a Helm chart from an OCI registry
apiVersion: argoproj.io/v1alpha1
kind: Application
metadata: { name: api-prod, namespace: argocd }
spec:
  project: payments
  source:
    repoURL: 123456789012.dkr.ecr.eu-west-1.amazonaws.com/charts   # OCI repo (no oci:// prefix in repoURL)
    chart: api
    targetRevision: 1.4.2
    helm:
      releaseName: api
      valueFiles: [values-prod.yaml]
  destination: { server: https://kubernetes.default.svc, namespace: payments }
```

> **Follow-up trap:** "We moved a release from `helm install` to Argo CD and Argo CD wants to recreate everything." Resource names must stay identical (same `releaseName`), and the old Helm release Secrets should be removed (with resources kept). Otherwise you get duplicates or a deletion of resources the old release owned.

### Q41. How do you adopt existing resources into a Helm release?
**Level:** Advanced

**Helm refuses to manage objects it didn't create ("invalid ownership metadata"). Add the ownership annotations and label to the existing objects, then run `helm upgrade --install`, and Helm will adopt them.**

```bash
kubectl annotate deployment api -n payments \
  meta.helm.sh/release-name=api meta.helm.sh/release-namespace=payments --overwrite
kubectl label deployment api -n payments app.kubernetes.io/managed-by=Helm --overwrite
helm upgrade --install api ./api -n payments -f values/prod.yaml
```

> **Follow-up trap:** "Two releases both render a ClusterRole named `metrics-reader`." The second install fails on the ownership check. Cluster-scoped resources must have release-unique names (`{{ include "fullname" . }}-metrics-reader`), or be managed by one release only.

### Q42. A `helm upgrade` fails after a Kubernetes upgrade with "unable to recognize ... no matches for kind PodDisruptionBudget in version policy/v1beta1". Why?
**Level:** Advanced

**The previous revision's stored manifest references an API version removed in the new Kubernetes version. Helm must parse the old manifest to compute the diff and fails before it ever looks at your fixed chart. Use the `helm-mapkubeapis` plugin to rewrite the stored release manifest to supported API versions, then upgrade with the updated chart.**

```bash
helm plugin install https://github.com/helm/helm-mapkubeapis
helm mapkubeapis api -n payments --dry-run
helm mapkubeapis api -n payments
helm upgrade api ./api -n payments -f values/prod.yaml
```

Prevention: update charts to new API versions **before** the cluster upgrade (use `.Capabilities.APIVersions.Has` for transitional charts), and scan with pluto (`pluto detect-helm`).

> **Follow-up trap:** "Cluster objects are already on the new version, so why does it break?" Because Helm reads its own stored copy of the manifest from the release Secret, not the live objects.

### Q43. What does a production-grade Helm chart look like? List your best practices.
**Level:** Intermediate

**Minimal stable selectors, every important field overridable with safe defaults, a schema-validated values file, security-hardened pods by default, no secrets in values, deterministic rendering, and CI tests with versioned, signed releases in an OCI registry.**

Checklist:
- `values.schema.json` with `additionalProperties: false` on key objects.
- Standard `app.kubernetes.io/*` labels; selector = name + instance only.
- `resources`, probes (startup/readiness/liveness), `securityContext` (non-root, read-only rootfs, drop ALL), PDB, topology spread, and optional HPA (and no `replicas` when HPA is on).
- `image.tag` defaults to `.Chart.AppVersion`, with support for `image.digest`.
- `existingSecret` pattern instead of generating secrets; checksum annotations for config.
- No `lookup`/random functions if used with GitOps.
- `NOTES.txt` with how to reach the service.
- `ct lint`, helm-unittest, kubeconform, policy checks, `ct install` in CI.
- Pinned `Chart.lock`, `--history-max`, `--atomic`/`--rollback-on-failure` with `--wait` in imperative deploys.

> **Follow-up trap:** "Why not make *everything* configurable?" Over-parameterized charts become a worse YAML-in-YAML. Expose what consumers actually change, provide `extraEnv`/`extraVolumes`/`podAnnotations` escape hatches, and use post-renderers for rare needs.
