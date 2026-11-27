# DevSecOps & Security — Interview Concepts

**How to use:** Lead with the bold one-liner, then expand with the explanation and an example. Practise the follow-up trap, because security interviews punish hand-wavy answers ("we use a scanner") and reward specifics: which stage, what gate, what happens on failure, and who owns the fix.

## Table of Contents

1. [Basics: DevSecOps Fundamentals](#1-basics-devsecops-fundamentals) (Q1–Q8)
2. [Intermediate: Pipeline Security Scanning](#2-intermediate-pipeline-security-scanning) (Q9–Q20)
3. [Advanced: Software Supply Chain Security](#3-advanced-software-supply-chain-security) (Q21–Q30)
4. [Secrets Management and Identity](#4-secrets-management-and-identity) (Q31–Q43)
5. [Kubernetes Security](#5-kubernetes-security) (Q44–Q56)
6. [Encryption, TLS and Network Security](#6-encryption-tls-and-network-security) (Q57–Q63)
7. [Compliance, Policy-as-Code and Incident Response](#7-compliance-policy-as-code-and-incident-response) (Q64–Q70)

---

## 1. Basics: DevSecOps Fundamentals

### Q1. What is DevSecOps and what does "shift left" mean?
**Level:** Basic

**DevSecOps builds security into every stage of the delivery lifecycle as shared, automated responsibility, instead of treating it as a final gate run by a separate team. "Shift left" means finding problems as early as possible (IDE, pre-commit, PR), because fixing them there is fast and cheap.**

- Traditional model: develop → test → security review before release, which produces late findings, big rework and a "security says no" culture.
- DevSecOps: threat modelling at design, SAST/secret scan at commit, SCA/IaC/image scans in CI, signing in build, admission policy at deploy, runtime detection in prod.
- **Shift left *and* shield right**: you still need runtime protection (Falco, WAF, CSPM, audit logs), because not everything can be caught pre-deploy (zero-days, misconfig drift, stolen credentials).

> **Follow-up trap:** "So we just add 10 scanners to the pipeline?" No. Scanners that block on noise get bypassed. Success means tuned rules, a fast feedback loop (minutes), clear ownership, a risk-based gate (block on critical *and* exploitable), and developer-friendly fix guidance. Tooling without triage creates alert fatigue.

### Q2. Explain SAST, DAST, SCA, IAST and RASP.
**Level:** Basic

**SAST analyses source code without running it. SCA finds known-vulnerable and badly licensed open-source dependencies. DAST attacks the running application from the outside. IAST instruments the running app to watch for vulnerabilities during tests. RASP instruments the app in production to block attacks.**

| Type | When | Finds | Misses | Tools |
|---|---|---|---|---|
| SAST | PR/commit | Injection patterns, hardcoded secrets, unsafe APIs | Runtime/config issues; many false positives | Semgrep, CodeQL, SonarQube, Checkmarx, Snyk Code |
| SCA | PR/build | CVEs in dependencies, licence issues | Vulns in your own code | Dependabot, Renovate + Trivy/Grype, Snyk Open Source, OWASP Dependency-Check, Mend |
| DAST | Staging (deployed) | XSS, auth/session bugs, misconfig headers, real exploitable behaviour | Code location of the bug; unreachable paths | OWASP ZAP, Burp Suite, StackHawk |
| IAST | During functional tests | Confirmed data-flow vulns with line numbers | Code not exercised by tests | Contrast, Seeker |
| RASP | Production | Blocks exploits in real time | Adds overhead | Contrast Protect, some APM agents |

> **Follow-up trap:** "Which one would you implement first?" Usually secret scanning + SCA, because they are cheap, low-noise, and cover the most common real-world breaches (leaked keys, known CVEs). Then SAST with a curated ruleset. DAST needs a deployed environment and auth setup, so it comes later.

### Q3. Where exactly does each security control go in a CI/CD pipeline?
**Level:** Intermediate

**Map each control to the earliest stage that has the input it needs, and decide per control whether it blocks or just warns.**

| Stage | Control | Gate? |
|---|---|---|
| IDE / pre-commit | gitleaks/ggshield hook, Semgrep, linters | Local, advisory |
| PR | Secret scan (full diff), SAST, SCA, IaC scan (Checkov/Trivy config), licence check, CODEOWNERS review | Block on new critical/high |
| Build | Dependency pinning/lockfile, hermetic build, SBOM generation, image scan (Trivy/Grype) | Block on critical fixable CVEs |
| Publish | Sign image (cosign), attach SBOM + SLSA provenance attestations, push by digest | Must succeed |
| Deploy (admission) | Kyverno/Gatekeeper verify signatures, disallow privileged/root, require limits | Hard block |
| Post-deploy | DAST (ZAP baseline), smoke tests | Block promotion to prod |
| Runtime | Falco/Tetragon, CSPM, continuous registry re-scan, audit logs | Alert/respond |

> **Follow-up trap:** "A scan finds a critical CVE in a hotfix at 2am — do you block?" Use a documented exception process: a time-bound waiver (e.g. `.trivyignore` with expiry/VEX statement) approved by security, with a ticket to fix. A gate without an exception path gets disabled.

### Q4. How do you handle false positives and avoid blocking developers?
**Level:** Intermediate

**Baseline existing findings, block only on *new* high-confidence/high-severity issues, tune rulesets, allow documented in-code suppressions with review, and measure the false-positive rate.**

- **Diff-aware scanning**: report only findings introduced by this PR (Semgrep `--baseline-commit`, CodeQL PR alerts, SonarQube "new code" quality gate).
- Suppressions with justification: `# nosemgrep: rule-id -- reason`, `#checkov:skip=CKV_AWS_20:public website bucket`.
- Put findings where developers already work (PR comments, SARIF upload to GitHub code scanning / ADO), with fix guidance and auto-fix PRs (Dependabot/Renovate).
- Track MTTR per severity and remediation SLAs (e.g. Critical 7d, High 30d).

> **Follow-up trap:** "Who triages?" A security champion in each team does first-line triage, and AppSec owns the rules and exceptions. "The security team triages everything" does not scale.

### Q5. What is the OWASP Top 10 (2021, with the 2025 update)?
**Level:** Basic

**It is OWASP's consensus list of the most critical web application security risks. The 2021 list is still the most widely cited one, and the 2025 edition reshuffled it, adding software supply chain failures and mishandling of exceptional conditions.**

2021 list:
1. **A01 Broken Access Control** (IDOR, missing authz checks, CORS misconfig)
2. **A02 Cryptographic Failures** (plaintext data, weak algorithms, bad key management)
3. **A03 Injection** (SQL, NoSQL, OS command, LDAP, XSS now included here)
4. **A04 Insecure Design** (missing threat modelling, business-logic flaws)
5. **A05 Security Misconfiguration** (default creds, verbose errors, open S3 buckets, XXE)
6. **A06 Vulnerable and Outdated Components**
7. **A07 Identification and Authentication Failures** (credential stuffing, weak session handling)
8. **A08 Software and Data Integrity Failures** (unsigned updates, insecure CI/CD, insecure deserialization)
9. **A09 Security Logging and Monitoring Failures**
10. **A10 Server-Side Request Forgery (SSRF)**

OWASP Top 10:2025 (released late 2025): Broken Access Control stays #1, Security Misconfiguration moves up to #2, **Software Supply Chain Failures** is a new entry (broadening Vulnerable and Outdated Components), SSRF is folded into Broken Access Control, and **Mishandling of Exceptional Conditions** is new at #10.

There is also an **OWASP API Security Top 10 (2023)**: BOLA, broken authentication, BOPLA, unrestricted resource consumption, and others.

> **Follow-up trap:** "Why does SSRF matter so much to DevOps?" In the cloud, SSRF lets an attacker hit the instance metadata endpoint (169.254.169.254) and steal role credentials (the Capital One breach). The mitigation is **IMDSv2** (session token, hop limit 1 for containers), plus egress controls.

### Q6. What is threat modelling and how do you do it quickly?
**Level:** Intermediate

**Threat modelling asks, at design time: what are we building, what can go wrong, what are we doing about it, and did we do a good job? It uses a data-flow diagram plus a framework such as STRIDE to find threats at each trust boundary.**

STRIDE: **S**poofing (authn), **T**ampering (integrity), **R**epudiation (audit logs), **I**nformation disclosure (encryption, access control), **D**enial of service (rate limits, quotas), **E**levation of privilege (authz, least privilege).

Lightweight practice: a 30–60 minute session per significant design change, a diagram in the repo (Threat Dragon, draw.io), threats tracked as tickets.

> **Follow-up trap:** "Threat modelling is a one-time document?" No. It must be revisited when trust boundaries change (a new external integration, a new data store, moving to multi-tenant).

### Q7. Explain defence in depth with a cloud/Kubernetes example.
**Level:** Basic

**Defence in depth layers several independent controls, so that the failure of any one does not lead to compromise.**

Example: a request to a pod passes through WAF + DDoS protection → TLS at the load balancer → ingress with authn → mesh mTLS + AuthorizationPolicy → NetworkPolicy → pod running as non-root with read-only rootfs and dropped capabilities → minimal IAM role via IRSA/Workload Identity → KMS-encrypted DB with private endpoint → audit logs + Falco detection.

> **Follow-up trap:** "If we have mTLS, do we still need NetworkPolicy?" Yes. mTLS proves identity at L7 for meshed workloads, but non-meshed pods, sidecar bypasses, and non-HTTP traffic still need L3/L4 segmentation. They are different layers.

### Q8. What security metrics would you report?
**Level:** Intermediate

**Report outcome and flow metrics: mean time to remediate by severity, SLA compliance, open critical vulnerabilities in prod (exploitable/reachable), percentage of images signed and scanned, secrets leaked and time to rotate, policy exception count and age, and coverage of scanning across repos.**

> **Follow-up trap:** "Total number of vulnerabilities is a good metric?" Not on its own. It rises when you add scanners and does not reflect risk. Use risk-weighted, exploitability-aware and trend metrics.

---

## 2. Intermediate: Pipeline Security Scanning

### Q9. How do you implement secret scanning? Explain gitleaks.
**Level:** Intermediate

**Scan at three points: a pre-commit hook (stop it leaving the laptop), CI on every PR plus full history (catch what slipped), and platform push protection (GitHub/GitLab/ADO block known token formats on push). gitleaks uses regex + entropy rules and supports allowlists and baselines.**

```bash
# Scan the working tree / whole history
gitleaks git --redact --report-format sarif --report-path gitleaks.sarif .
gitleaks dir ./src            # scan files without git (v8.19+ commands)
```

```yaml
# .pre-commit-config.yaml
repos:
  - repo: https://github.com/gitleaks/gitleaks
    rev: v8.21.2
    hooks:
      - id: gitleaks
```

```yaml
# GitHub Actions
- uses: actions/checkout@<sha>
  with: { fetch-depth: 0 }      # full history for complete scanning
- uses: gitleaks/gitleaks-action@<sha>
```

Alternatives: TruffleHog (verifies whether a found credential is live), GitHub Secret Protection with push protection, ggshield.

> **Follow-up trap:** "Pre-commit hooks are enough?" No. They are client-side and optional (`--no-verify`, not installed on a new laptop). Server-side push protection and CI scanning are the enforceable layers.

### Q10. A developer committed an AWS key to a public GitHub repo. What do you do?
**Level:** Intermediate

**Revoke/rotate the credential *first*: it is compromised the moment it is pushed, because bots scrape GitHub within minutes. Then investigate usage, contain any damage, clean up the history, and fix the process that allowed it.**

1. **Contain (minutes)**: deactivate and delete the access key (`aws iam update-access-key --status Inactive`, then delete). Create a replacement and move the workload to a role/OIDC so no static key is needed. If it was a root key or an admin user, treat it as a SEV-1.
2. **Investigate**: CloudTrail by `accessKeyId` for every API call since the commit time; look for new IAM users/keys/roles, EC2 instances in unusual regions (crypto mining), S3 data access, Lambda creation, and changes to CloudTrail/GuardDuty. Check AWS Health / support cases (AWS may have auto-attached the `AWSCompromisedKeyQuarantine` policy).
3. **Eradicate**: remove persistence (rogue users, roles, keys, trust policies), terminate rogue resources, and review billing.
4. **Clean the repo**: rewrite history (`git filter-repo` or BFG), force-push, ask GitHub support to purge cached views and forks if needed. Accept that clean-up does *not* undo exposure, which is why rotation comes first.
5. **Prevent**: push protection, pre-commit gitleaks, OIDC instead of static keys, SCPs, and alerts on `CreateAccessKey`.
6. **Postmortem**, blameless.

> **Follow-up trap:** "We deleted the file in a new commit and made the repo private — are we good?" No. It is still in git history, in forks, clones and caches, and was probably already harvested. Only rotation neutralises it.

### Q11. How do you scan container images and what do you do with the results?
**Level:** Intermediate

**Scan images in CI after build (fail on critical/high *fixable* CVEs), scan again continuously in the registry (new CVEs appear after build), and enforce at admission that only scanned and signed images run.**

```bash
trivy image --severity CRITICAL,HIGH --ignore-unfixed --exit-code 1 \
  --format sarif -o trivy.sarif myregistry.azurecr.io/checkout:1.4.2
grype myimage:tag --fail-on high
```

- Registry scanning: Amazon ECR enhanced scanning (Inspector), Microsoft Defender for Containers (ACR), Harbor + Trivy.
- Reduce findings at the root: minimal base images (distroless, Chainguard/Wolfi, Alpine, `-slim`), multi-stage builds, regular rebuilds to pick up patched base images, and fewer packages.

> **Follow-up trap:** "`--ignore-unfixed` hides risk!" It hides vulns with no patch available yet, which you cannot fix by upgrading. They must still be tracked and mitigated (config, network, VEX "not affected"), not ignored forever. The gate blocks on what you *can* act on.

### Q12. Why distroless or minimal base images, and what are the trade-offs?
**Level:** Intermediate

**Minimal images contain only the application runtime: no shell, no package manager, far fewer packages. That cuts the CVE count and the attacker toolkit, and the images are smaller.**

Trade-offs: no shell for `kubectl exec` debugging (use `kubectl debug` ephemeral containers), glibc vs musl compatibility problems with Alpine, and you need multi-stage builds.

```dockerfile
FROM golang:1.23 AS build
WORKDIR /src
COPY . .
RUN CGO_ENABLED=0 go build -o /app ./cmd/api

FROM gcr.io/distroless/static-debian12:nonroot
COPY --from=build /app /app
USER nonroot:nonroot
ENTRYPOINT ["/app"]
```

> **Follow-up trap:** "Alpine has zero CVEs so it is secure?" Fewer reported CVEs does not equal secure. A smaller attack surface helps, but your app dependencies, runtime config and privileges matter more.

### Q13. How do you scan Infrastructure as Code? Checkov vs Trivy vs tfsec.
**Level:** Intermediate

**IaC scanners statically check Terraform/Bicep/ARM/CloudFormation/K8s/Helm/Dockerfiles for misconfigurations (public buckets, open security groups, unencrypted storage, missing logging) before anything is deployed. tfsec has been merged into Trivy (`trivy config`). Checkov has the broadest policy library plus custom Python/YAML policies.**

```bash
checkov -d ./terraform --framework terraform --compact --soft-fail-on LOW
trivy config --severity HIGH,CRITICAL ./terraform
# Scan the plan, which resolves variables and modules
terraform plan -out tf.plan && terraform show -json tf.plan > plan.json
checkov -f plan.json
```

Others: KICS, Terrascan (less active), Snyk IaC, and for Kubernetes: kube-linter, Kubescape, Polaris.

> **Follow-up trap:** "Why scan the plan JSON instead of the .tf files?" Static .tf scanning cannot resolve variables, `for_each`, and module outputs, so it misses or misreports some settings. The plan has the concrete values. Do both: fast feedback on code, accurate check on the plan.

### Q14. How do you run DAST in a pipeline?
**Level:** Intermediate

**Deploy to an ephemeral or staging environment, run an OWASP ZAP baseline (passive) scan on every build and a full (active) scan nightly or before release, authenticate the scanner, and gate promotion on high-risk findings.**

```bash
docker run --rm -v $(pwd):/zap/wrk ghcr.io/zaproxy/zaproxy:stable \
  zap-baseline.py -t https://staging.example.com -r zap.html -c zap-rules.conf
# API scan from OpenAPI spec
zap-api-scan.py -t https://staging.example.com/openapi.json -f openapi
```

> **Follow-up trap:** "Run active DAST against production?" Generally no. Active scans submit forms, can create junk data and trigger WAF/IR. Use staging with prod-like config, and a passive or very controlled scan in prod.

### Q15. How do you triage a CVE? Explain CVSS, EPSS, KEV and VEX.
**Level:** Advanced

**Triage on real risk, not on CVSS alone. Combine severity (CVSS), probability of exploitation (EPSS), known active exploitation (CISA KEV), reachability (is the vulnerable function actually called, and is the component exposed?), and context (internet-facing, data sensitivity, compensating controls). Record "not affected" decisions as VEX.**

- **CVSS** (0–10, v3.1/v4.0): technical severity. It says nothing about likelihood.
- **EPSS** (0–1): probability of exploitation in the next 30 days.
- **CISA KEV**: catalogue of CVEs exploited in the wild, so fix these first.
- **VEX** (OpenVEX, CycloneDX VEX, CSAF): machine-readable statement "product X is *not_affected* by CVE-Y because the vulnerable code is not present or reachable". Scanners like Trivy/Grype can consume VEX to suppress findings.

Triage flow: Is the package actually in the runtime image? → Is a fixed version available? → Is it in KEV or does it have high EPSS? → Is the vulnerable path reachable or exposed? → Decide: patch now / patch within SLA / mitigate / accept with VEX + expiry.

> **Follow-up trap:** "CVSS 9.8 in a test-only dependency — page someone?" Probably not. Dev/test dependencies are not in the runtime image. Verify with the SBOM of the deployed artefact, not the repo manifest.

### Q16. How do you keep dependencies and base images patched continuously?
**Level:** Intermediate

**Automate update PRs (Dependabot/Renovate) with grouping and auto-merge for patch versions once tests pass, rebuild images on a schedule and whenever the base image changes, re-scan deployed images daily, and roll out through the normal pipeline.**

```json
// renovate.json
{
  "extends": ["config:recommended"],
  "packageRules": [
    { "matchUpdateTypes": ["patch", "digest"], "automerge": true },
    { "matchDatasources": ["docker"], "pinDigests": true }
  ],
  "vulnerabilityAlerts": { "labels": ["security"], "schedule": ["at any time"] }
}
```

> **Follow-up trap:** "We pinned everything to exact versions — so we're secure?" Pinning gives reproducibility, not security. Without automated bumps, pinned versions rot and accumulate CVEs. Pin *and* automate updates.

### Q17. What is the difference between SAST tools like Semgrep, CodeQL and SonarQube?
**Level:** Intermediate

**Semgrep is a fast pattern-based engine with easy custom rules (good for PR feedback). CodeQL builds a queryable database of the code and does deep inter-procedural data-flow/taint analysis (slower, more precise, free for public repos and part of GitHub Advanced Security). SonarQube is code quality + security hotspots with "new code" quality gates.**

> **Follow-up trap:** "SAST catches all injection bugs?" No. Taint analysis loses track through reflection, frameworks, config-driven routing and cross-service flows. That is why you also use DAST/IAST and code review.

### Q18. Show a secure CI pipeline example (GitHub Actions).
**Level:** Intermediate

**Use least-privilege tokens, OIDC to the cloud, pinned actions, layered scanners with SARIF upload, then sign the image and attest its SBOM and provenance.**

```yaml
name: ci
on: [pull_request, push]
permissions:
  contents: read            # default least privilege for all jobs
jobs:
  build:
    runs-on: ubuntu-latest
    permissions:
      contents: read
      id-token: write       # OIDC for cloud + keyless signing
      packages: write
      security-events: write
    steps:
      - uses: actions/checkout@11bd71901bbe5b1630ceea73d27597364c9af683  # v4.2.2 pinned SHA
        with: { fetch-depth: 0 }
      - uses: gitleaks/gitleaks-action@<sha>
      - run: semgrep scan --config p/ci --sarif -o semgrep.sarif --error
      - run: trivy fs --scanners vuln,misconfig,secret --severity HIGH,CRITICAL --exit-code 1 .
      - run: docker build -t ghcr.io/org/app:${{ github.sha }} .
      - run: trivy image --ignore-unfixed --severity CRITICAL --exit-code 1 ghcr.io/org/app:${{ github.sha }}
      - run: syft ghcr.io/org/app:${{ github.sha }} -o cyclonedx-json > sbom.json
      - run: docker push ghcr.io/org/app:${{ github.sha }}
      - uses: sigstore/cosign-installer@<sha>
      - run: |
          DIGEST=$(docker inspect --format='{{index .RepoDigests 0}}' ghcr.io/org/app:${{ github.sha }})
          cosign sign --yes "$DIGEST"
          cosign attest --yes --type cyclonedx --predicate sbom.json "$DIGEST"
      - uses: github/codeql-action/upload-sarif@<sha>
        if: always()
        with: { sarif_file: semgrep.sarif }
```

> **Follow-up trap:** "Why pin actions by SHA, not tag?" Tags are mutable. In the March 2025 tj-actions/changed-files compromise, the attacker repointed tags to malicious code that dumped CI secrets into logs. A full commit SHA is immutable.

### Q19. What are the main CI/CD pipeline attack vectors?
**Level:** Advanced

**Poisoned pipeline execution (attacker-controlled code running with secrets), compromised third-party actions/plugins, over-privileged tokens, self-hosted runners that persist state, secrets exposed in logs, and the build artefacts or registry being tampered with.**

Key mitigations:
- GitHub: avoid `pull_request_target` + checkout of PR head code. Fork PRs do not get secrets. Require approval for first-time contributors. Set `permissions:` minimal. Use environments with required reviewers for prod secrets.
- **Ephemeral runners** (ARC on Kubernetes, `--ephemeral`), with no shared self-hosted runners on public repos.
- Do not echo secrets. Mask them. Use OIDC instead of stored cloud keys.
- Protected branches, required reviews, CODEOWNERS for `.github/workflows/`.
- Jenkins: no builds on the controller, script approval, credentials scoped per folder, keep plugins patched.
- Azure DevOps: protect service connections with approvals/checks and restrict pipeline permissions per resource.

See OWASP Top 10 CI/CD Security Risks (CICD-SEC-1..10).

> **Follow-up trap:** "Branch protection stops malicious workflow changes?" Only on that branch. A workflow triggered on `pull_request` runs the *PR's* version of the workflow file. That is why secrets must be scoped to protected environments and branches.

### Q20. How do you scan Helm charts and Kubernetes manifests?
**Level:** Intermediate

**Render the templates (`helm template`) with real values, then run policy/misconfiguration scanners (Checkov, Trivy config, Kubescape, kube-linter, Conftest with Rego) in CI. Then enforce the same policies at admission with Kyverno/Gatekeeper, so CI and the cluster agree.**

```bash
helm template app ./chart -f values-prod.yaml > rendered.yaml
kube-linter lint rendered.yaml
conftest test rendered.yaml -p policy/
```

> **Follow-up trap:** "CI checks pass, so why did admission reject it?" The policy versions diverged, or CI scanned default values while prod uses different values. Keep a single source of policy (e.g. run Kyverno CLI `kyverno apply` in CI with the cluster's policies).

---

## 3. Advanced: Software Supply Chain Security

### Q21. What is an SBOM and how do you use it?
**Level:** Intermediate

**An SBOM (Software Bill of Materials) is a machine-readable inventory of every component and version in an artefact. With it you can answer "are we affected by CVE-X?" in minutes across the whole fleet, and meet regulatory requirements (US EO 14028, EU Cyber Resilience Act).**

- Formats: **SPDX** (Linux Foundation, ISO standard) and **CycloneDX** (OWASP, also supports VEX).
- Generate from the **built image** (Syft, Trivy, docker buildx `--sbom=true`), not only from the source manifest.
- Store and attach: as a cosign attestation on the image digest, or in an SBOM platform (Dependency-Track, GUAC) for continuous matching against new CVEs.

```bash
syft registry.example.com/app@sha256:abc... -o spdx-json > sbom.spdx.json
grype sbom:./sbom.spdx.json
```

> **Follow-up trap:** "An SBOM makes us secure?" No. It is an inventory. Value comes from continuously matching it against vulnerability feeds and acting on it. It also needs integrity (sign/attest it), or it can be forged.

### Q22. How does cosign/Sigstore keyless signing work?
**Level:** Advanced

**Keyless signing uses a short-lived certificate tied to an OIDC identity (e.g. the GitHub Actions workflow). Fulcio (the CA) issues a cert valid for about 10 minutes for an ephemeral key pair. Cosign signs the image digest, and the signature plus cert are recorded in Rekor (a public, append-only transparency log). Verifiers check the identity and issuer, not a long-lived public key.**

Sigstore components: **Cosign** (sign/verify), **Fulcio** (certificate authority), **Rekor** (transparency log), plus the OIDC provider.

```bash
cosign sign --yes ghcr.io/org/app@sha256:abc...

cosign verify ghcr.io/org/app@sha256:abc... \
  --certificate-identity-regexp '^https://github.com/org/app/.github/workflows/release.yml@refs/heads/main$' \
  --certificate-oidc-issuer https://token.actions.githubusercontent.com
```

Key-based alternative: `cosign generate-key-pair` or KMS keys (`--key awskms://...`, `azurekms://...`) for air-gapped/private setups. Notation (Notary v2) is the alternative used with ACR + Azure Key Vault.

> **Follow-up trap:** "Signed image = safe image?" No. A signature proves *who built it* and that it was not altered. It says nothing about vulnerabilities. If you verify without pinning the expected identity (`--certificate-identity`), any valid Sigstore signature from anyone passes.

### Q23. What is SLSA?
**Level:** Advanced

**SLSA (Supply-chain Levels for Software Artifacts) is a framework of incremental requirements for build integrity. In v1.0 the Build track has levels L1–L3, which require provenance that is generated, then signed by a hosted build platform, then produced by a hardened, isolated build that tenants cannot tamper with.**

| Level | Requirement |
|---|---|
| Build L0 | None |
| Build L1 | Provenance exists (how it was built, from which source) |
| Build L2 | Hosted build platform, signed provenance |
| Build L3 | Hardened build: isolated, ephemeral, signing keys not accessible to the build steps |

Provenance is an **in-toto attestation** (`predicateType: https://slsa.dev/provenance/v1`) stating builder, source repo + commit, build parameters and output digests. Tools: `slsa-github-generator`, GitHub artifact attestations (`actions/attest-build-provenance`), `docker buildx --provenance=mode=max`. Verify with `slsa-verifier` or `gh attestation verify`.

> **Follow-up trap:** "SLSA L3 would have stopped SolarWinds?" It addresses build-platform tampering (the SolarWinds pattern) by isolation and unforgeable provenance. It would not stop a malicious maintainer committing bad source (the xz-utils pattern). That needs source controls: two-person review and maintainer trust.

### Q24. How do you enforce that only signed, attested images run in Kubernetes?
**Level:** Advanced

**Use an admission controller policy (Kyverno `verifyImages`, Sigstore policy-controller, Gatekeeper with Ratify) that verifies the signature identity and required attestations (SBOM, provenance, vuln scan) and rewrites tags to digests.**

```yaml
apiVersion: kyverno.io/v1
kind: ClusterPolicy
metadata: { name: verify-images }
spec:
  validationFailureAction: Enforce
  webhookTimeoutSeconds: 30
  rules:
    - name: verify-signature
      match: { any: [{ resources: { kinds: [Pod] } }] }
      verifyImages:
        - imageReferences: ["ghcr.io/org/*"]
          mutateDigest: true
          attestors:
            - entries:
                - keyless:
                    subject: "https://github.com/org/*/.github/workflows/release.yml@refs/heads/main"
                    issuer: "https://token.actions.githubusercontent.com"
                    rekor: { url: https://rekor.sigstore.dev }
```

> **Follow-up trap:** "What happens if the policy webhook is down?" With `failurePolicy: Fail`, all pod creations fail, including in kube-system, so you need HA replicas and excluded system namespaces. With `Ignore`, it fails open and attackers can race it. Choose deliberately and monitor the webhook.

### Q25. Why deploy by digest instead of tag?
**Level:** Intermediate

**Tags are mutable pointers, so `app:1.4.2` can be re-pushed with different content. A digest (`@sha256:...`) is content-addressed and immutable, so what you scanned and signed is exactly what runs.**

Also enable **immutable tags** in the registry (ECR tag immutability, ACR repository locks / `--write-enabled false`, Harbor), and never use `:latest` in prod.

> **Follow-up trap:** "GitOps with digests is unreadable." Keep both: `image: app:1.4.2@sha256:...` (the tag is ignored for pulling but documents the version), updated by Renovate or Argo CD Image Updater.

### Q26. What is dependency confusion and typosquatting? How do you defend?
**Level:** Advanced

**Dependency confusion: an attacker publishes a package to a public registry with the same name as your internal package and a higher version, and the package manager picks the public one. Typosquatting: malicious packages with names close to popular ones (`reqeusts`).**

Defences:
- Scoped/namespaced packages (`@company/pkg`), claiming your namespace on public registries.
- A **single internal proxy registry** (Artifactory, Nexus, Azure Artifacts upstreams, AWS CodeArtifact) configured to prefer internal sources for internal names.
- Lockfiles with integrity hashes (`npm ci`, `pip install --require-hashes`), and no floating versions.
- Block install scripts where possible (`npm ci --ignore-scripts`), malware scanning of packages (Socket, OSV malicious package feed).

> **Follow-up trap:** "A lockfile prevents it?" Only for existing resolutions. Adding or upgrading a dependency still resolves from registries, so registry configuration is the real control.

### Q27. What lessons do xz-utils (2024) and similar incidents teach?
**Level:** Advanced

**xz-utils (CVE-2024-3094) was a multi-year social-engineering takeover of an under-maintained project. A backdoor was hidden in release tarballs and test files (not visible in the git source) and targeted sshd via liblzma. Lessons: source integrity and maintainer health matter, release artefacts must match the source (reproducible builds), and SBOM + fast inventory let you answer "are we affected" quickly.**

Related: SolarWinds (build system compromise → SLSA), Codecov (modified bash uploader → verify checksums/signatures of the tools you curl), tj-actions (mutable tags → pin SHAs), and malicious npm packages such as the 2025 "Shai-Hulud" worm (stolen maintainer tokens → publishing controls, trusted publishing via OIDC).

> **Follow-up trap:** "Would a CVE scanner have caught xz before disclosure?" No. Scanners match *known* CVEs. Detection came from an engineer noticing sshd latency. Behaviour-based runtime monitoring and minimising what you ship (fewer packages) reduce exposure to unknowns.

### Q28. What is in-toto and how do attestations differ from signatures?
**Level:** Advanced

**A signature says "this identity vouches for this artefact digest". An attestation is a signed *statement about* the artefact (predicate: provenance, SBOM, scan result, test results), following the in-toto format (subject digest + predicateType + predicate). With attestations, policies can say "only run images built by CI from main *and* with a vuln scan younger than 7 days".**

> **Follow-up trap:** "Store attestations where?" In the OCI registry alongside the image (as referrers/cosign `.att` tags), and/or in Rekor. Keep them tied to the digest.

### Q29. How do you secure the artefact registry?
**Level:** Intermediate

**Private registries with private endpoints, per-repository RBAC (CI pushes, clusters only pull), tag immutability, image scanning on push and continuously, retention/cleanup policies, pull-through caches for public images (instead of pulling from Docker Hub directly), and audit logging.**

Cluster pull auth: EKS node role / IRSA with `ecr:Get*` read-only; AKS `AcrPull` role assignment on the kubelet identity (`az aks update --attach-acr`). No imagePullSecrets containing long-lived passwords.

> **Follow-up trap:** "Docker Hub rate limits broke our prod rollout." Use pull-through caches / mirrored base images, which also gives you supply-chain control over what enters.

### Q30. How do you build hermetic, reproducible builds and why?
**Level:** Advanced

**A hermetic build fetches all inputs up front with pinned digests and hashes and runs with no network access during the build, so the output depends only on declared inputs. A reproducible build produces bit-identical output from the same inputs, so anyone can independently verify an artefact matches its source.**

Practices: pinned base image digests, lockfiles with hashes, `SOURCE_DATE_EPOCH`, BuildKit with `--network=none` for build stages where possible, Bazel/Nix for strict hermeticity, ephemeral builders.

> **Follow-up trap:** "Why does `apt-get update && apt-get install` break reproducibility?" It resolves to whatever is newest at build time. Pin package versions or use a snapshot mirror (snapshot.debian.org) or a distro like Wolfi with pinned APKs.

---

## 4. Secrets Management and Identity

### Q31. What are the principles of good secrets management?
**Level:** Basic

**Keep secrets out of code, images and git. Store them centrally, encrypted, with fine-grained access control and audit. Inject them at runtime with workload identity. Prefer short-lived or dynamic credentials, and automate rotation.**

The ideal order of preference:
1. **No secret at all**: workload identity / OIDC federation (IRSA, EKS Pod Identity, Azure Workload Identity, managed identity) to call cloud APIs.
2. **Dynamic, short-lived secrets** (Vault database secrets engine, IAM auth tokens for RDS, Entra ID tokens for Azure SQL).
3. **Static secrets in a manager** (Vault KV, AWS Secrets Manager, Azure Key Vault) with rotation and synced to workloads.
4. Never: env files in git, secrets baked into images, secrets in Terraform variables committed in tfvars, secrets in CI logs.

> **Follow-up trap:** "Environment variables are a safe way to pass secrets?" They are common, but they leak via `/proc/<pid>/environ`, crash dumps, debug endpoints, child processes, and `kubectl describe` if set from literal values. Mounted files (tmpfs) with tight permissions are generally safer, and they can also be refreshed without a restart.

### Q32. Explain HashiCorp Vault: core concepts.
**Level:** Intermediate

**Vault is a secrets broker. Clients authenticate via an auth method (Kubernetes, AWS IAM, Azure, OIDC, AppRole), receive a token bound to policies, and read static secrets (KV v2) or request **dynamic secrets** that Vault creates on demand with a lease/TTL and revokes automatically.**

- **Seal/unseal**: data is encrypted with a root key that is protected by unseal keys (Shamir) or **auto-unseal** with a cloud KMS / HSM. A sealed Vault serves nothing.
- **Secrets engines**: KV, database (dynamic DB users), AWS/Azure (dynamic cloud creds), PKI (short-lived certs), Transit (encryption as a service; the app never holds the key).
- **Policies** (HCL) are path-based deny-by-default ACLs.
- **Leases**: every dynamic secret has a TTL, and you can renew or revoke it (`vault lease revoke -prefix database/creds/app`).
- HA: integrated Raft storage, 3–5 nodes, performance/DR replication (Enterprise). OpenBao is the open-source fork after the 2023 BSL licence change.

```hcl
path "database/creds/checkout-ro" { capabilities = ["read"] }
path "kv/data/checkout/*"         { capabilities = ["read"] }
```

> **Follow-up trap:** "What is the advantage of dynamic DB credentials over a rotated static password?" Each pod or instance gets unique credentials, so audit is attributable, the blast radius is one lease, revocation is instant and per client, and there is nothing long-lived to leak.

### Q33. How does the Vault Kubernetes auth method work?
**Level:** Advanced

**The pod presents its ServiceAccount JWT to Vault. Vault validates it with the Kubernetes TokenReview API (or JWKS via the JWT/OIDC method), checks the SA name and namespace against a Vault role, and returns a Vault token with the role's policies.**

```bash
vault write auth/kubernetes/role/checkout \
  bound_service_account_names=checkout \
  bound_service_account_namespaces=payments \
  policies=checkout-read ttl=1h
```

Delivery options: Vault Agent Injector (sidecar writes files), Vault Secrets Operator (syncs to K8s Secrets), the CSI provider, or External Secrets Operator.

> **Follow-up trap:** "Anyone who can create a pod with that SA in that namespace gets the secrets." Correct. Vault's trust is delegated to K8s RBAC, so restrict who can create pods and use service accounts per namespace. Use short-lived projected tokens with a Vault-specific `audience`.

### Q34. AWS Secrets Manager vs SSM Parameter Store vs Azure Key Vault?
**Level:** Intermediate

**Secrets Manager is purpose-built for secrets: native rotation via Lambda (managed rotation for RDS), cross-region replication, resource policies, priced per secret. SSM Parameter Store SecureString is cheaper/free (standard tier) KMS-encrypted config without built-in rotation. Azure Key Vault stores secrets, keys (HSM-backed in Premium/Managed HSM) and certificates, with RBAC, soft-delete/purge protection and private endpoints.**

| | AWS Secrets Manager | SSM Parameter Store | Azure Key Vault |
|---|---|---|---|
| Rotation | Built in (Lambda / managed) | DIY | Event Grid near-expiry events, auto-rotation for keys; secrets rotation DIY via Function |
| Encryption | KMS | KMS (SecureString) | Microsoft-managed or HSM |
| Access control | IAM + resource policy | IAM | Azure RBAC (recommended) or legacy access policies |
| Certificates | No (use ACM) | No | Yes |
| Cost | Per secret/month + API calls | Standard free | Per operation; HSM higher |

> **Follow-up trap:** "Key Vault deleted by mistake?" Soft-delete (mandatory now) keeps it recoverable for 7–90 days. Enable **purge protection** so even an admin cannot permanently delete it inside the retention window, which matters for CMK-encrypted resources that would otherwise become unreadable.

### Q35. External Secrets Operator vs Secrets Store CSI Driver vs Sealed Secrets vs SOPS?
**Level:** Intermediate

**ESO syncs secrets from an external manager into native Kubernetes Secrets (GitOps-friendly, the app reads ordinary Secrets). The CSI driver mounts secrets directly from the provider as files at pod start (optionally also syncing to a Secret). Sealed Secrets and SOPS store *encrypted* secrets in git and decrypt them in-cluster or at deploy time.**

```yaml
apiVersion: external-secrets.io/v1
kind: ExternalSecret
metadata: { name: checkout-db, namespace: payments }
spec:
  refreshInterval: 1h
  secretStoreRef: { name: aws-sm, kind: ClusterSecretStore }
  target: { name: checkout-db, creationPolicy: Owner }
  data:
    - secretKey: password
      remoteRef: { key: prod/checkout/db, property: password }
```

| | ESO | Secrets Store CSI | Sealed Secrets | SOPS (+ KMS/age) |
|---|---|---|---|---|
| Source of truth | Cloud secret manager | Cloud secret manager | Git (encrypted) | Git (encrypted) |
| K8s Secret created | Yes | Optional | Yes | Yes (via Flux/helm-secrets/KSOPS) |
| Rotation | Polls `refreshInterval` | Rotation poll (opt-in) | Re-seal + commit | Re-encrypt + commit |
| Works with GitOps | Very well | Well | Well | Well |

> **Follow-up trap:** "Secret rotated in AWS SM, ESO synced it, but the app still uses the old password." Env vars are read only at process start. Use file mounts that the app re-reads, or trigger a rollout on change (Reloader, a checksum annotation).

### Q36. Are Kubernetes Secrets secure?
**Level:** Intermediate

**Not by default. They are only base64-encoded, stored in etcd (unencrypted unless you configure encryption at rest), and readable by anyone with `get secrets` in the namespace or the ability to create a pod that mounts them.**

Harden them:
- **Encryption at rest with a KMS provider** (KMS v2): EKS envelope encryption with AWS KMS (on by default on newer EKS versions), AKS KMS etcd encryption with Key Vault.
- RBAC: no `list`/`watch` on secrets for humans or broad SAs. `list` returns the contents too.
- Avoid `automountServiceAccountToken` where not needed.
- Use external managers (ESO/CSI) as the source of truth, and audit access via API audit logs.

> **Follow-up trap:** "We granted only `list secrets`, not `get` — fine?" No. `list` returns full secret objects including data. Also, `create pods` in a namespace is effectively read access to every secret there, since you can mount them.

### Q37. How does GitHub Actions OIDC to AWS work (no long-lived keys)?
**Level:** Intermediate

**GitHub issues a signed JWT per job (with claims like repo, ref, environment, workflow). AWS STS validates it against the registered OIDC provider and the role's trust policy conditions, then returns temporary credentials via `AssumeRoleWithWebIdentity`. No secret is stored in GitHub.**

```json
{
  "Effect": "Allow",
  "Principal": { "Federated": "arn:aws:iam::111122223333:oidc-provider/token.actions.githubusercontent.com" },
  "Action": "sts:AssumeRoleWithWebIdentity",
  "Condition": {
    "StringEquals": {
      "token.actions.githubusercontent.com:aud": "sts.amazonaws.com",
      "token.actions.githubusercontent.com:sub": "repo:org/app:environment:prod"
    }
  }
}
```

```yaml
permissions: { id-token: write, contents: read }
steps:
  - uses: aws-actions/configure-aws-credentials@<sha>
    with:
      role-to-assume: arn:aws:iam::111122223333:role/gha-deploy-prod
      aws-region: eu-west-1
```

Azure equivalent: an app registration or **user-assigned managed identity** with a **federated identity credential** (`issuer`, `subject: repo:org/app:environment:prod`, `audience: api://AzureADTokenExchange`) and `azure/login` with client-id/tenant-id/subscription-id. Azure DevOps uses **workload identity federation** service connections.

> **Follow-up trap:** "Trust policy uses `StringLike` with `repo:org/*`?" Then any repo in the org (or any branch, including a malicious PR branch) can assume the prod role. Pin `sub` to the exact repo **and** a protected environment or branch.

### Q38. Explain IRSA vs EKS Pod Identity vs Azure Workload Identity.
**Level:** Intermediate

**All three let a pod get cloud credentials based on its Kubernetes ServiceAccount, with no static keys. IRSA uses the cluster's OIDC issuer + an IAM role trust policy per cluster. EKS Pod Identity uses an agent and `PodIdentityAssociation` (no OIDC provider per cluster, trust policy reusable across clusters). Azure Workload Identity federates a SA token with an Entra ID app or managed identity.**

```yaml
# IRSA
apiVersion: v1
kind: ServiceAccount
metadata:
  name: checkout
  namespace: payments
  annotations:
    eks.amazonaws.com/role-arn: arn:aws:iam::111122223333:role/checkout-s3-read
---
# Azure Workload Identity
apiVersion: v1
kind: ServiceAccount
metadata:
  name: checkout
  namespace: payments
  annotations:
    azure.workload.identity/client-id: 00000000-0000-0000-0000-000000000000
# and pod label: azure.workload.identity/use: "true"
```

> **Follow-up trap:** "Pods can still get node credentials via IMDS." Yes, unless blocked. On EKS set the IMDSv2 hop limit to 1 (or block 169.254.169.254 with NetworkPolicy) so pods cannot use the node role. AAD Pod Identity (v1) is deprecated and replaced by Workload Identity.

### Q39. What does least privilege mean in practice for cloud IAM?
**Level:** Intermediate

**Grant only the actions, resources and conditions a principal actually needs, for only as long as it needs them, and continuously remove unused permissions.**

Practices:
- Start from generated policies (IAM Access Analyzer policy generation from CloudTrail, unused access findings; Entra Permissions Management / Azure role recommendations).
- Scope by resource ARN, plus conditions (`aws:SourceVpce`, `aws:PrincipalTag`, `aws:RequestedRegion`).
- Guardrails: **SCPs / RCPs** (AWS Organizations), **permission boundaries**, Azure Policy + management group RBAC.
- **Just-in-time** elevated access: AWS IAM Identity Center with temporary elevation, Azure **PIM**.
- Separate break-glass accounts, MFA-protected and monitored.
- No `*:*`, no `AdministratorAccess` for CI. Use separate deploy roles per environment.

> **Follow-up trap:** "Our Terraform pipeline needs admin." Often it really does need broad rights, so constrain it in other ways: separate pipeline roles per account/environment, permission boundaries that stop it creating roles stronger than itself, SCPs that deny disabling CloudTrail/GuardDuty, and only protected branches can assume it.

### Q40. What is Zero Trust?
**Level:** Basic

**Zero Trust means "never trust, always verify": no implicit trust based on network location. Every request is authenticated, authorised and encrypted based on identity (user + device + workload) and context, with least privilege and continuous monitoring (NIST SP 800-207).**

DevOps implementations: SSO + MFA + device posture for humans (identity-aware proxies, ZTNA such as Entra Private Access, AWS Verified Access, Cloudflare Access instead of VPN); workload identity + mTLS + L7 authorization policies between services (Istio/SPIFFE); private endpoints; short-lived credentials; micro-segmentation.

> **Follow-up trap:** "We have a VPN, so internal services don't need auth." That is exactly the perimeter model Zero Trust rejects. A single phished laptop or compromised pod gets lateral access to everything.

### Q41. What is SPIFFE/SPIRE?
**Level:** Advanced

**SPIFFE is a standard for workload identity: a SPIFFE ID (`spiffe://trust-domain/ns/payments/sa/checkout`) delivered as an X.509-SVID or JWT-SVID. SPIRE is the reference implementation, which attests workloads (node + K8s/selectors) and issues and rotates short-lived SVIDs. Istio's identities follow the SPIFFE format.**

> **Follow-up trap:** "Why not just use K8s SA tokens everywhere?" SA tokens are scoped to one cluster's issuer. SPIFFE gives a uniform, attested identity across clusters, VMs and clouds, with federation between trust domains.

### Q42. How do you rotate secrets without downtime?
**Level:** Advanced

**Use a dual-credential overlap: create the new credential, distribute it, make consumers use it, verify, then revoke the old one. Never revoke first (except for a compromised secret, where you accept the impact).**

For DB passwords: Secrets Manager's alternating-users rotation strategy (two DB users, flip between them) or Vault dynamic credentials. For signing keys/JWKS: publish the new key in the JWKS, start signing with it, keep the old one for verification until old tokens expire. For TLS: cert-manager renews at ~2/3 of lifetime, and apps hot-reload.

> **Follow-up trap:** "Rotation broke prod because pods cached the old password." Apps need to re-read on change or reconnect on auth failure. Test rotation regularly, like you test backups.

### Q43. How do you handle secrets in Terraform?
**Level:** Advanced

**Do not put secrets in `.tf`/`.tfvars` in git. Read them at apply time from a secret manager, or let the provider generate them. Treat state as sensitive because it stores secret values in plaintext. Use ephemeral resources and write-only arguments (Terraform 1.10/1.11+) to keep secrets out of state entirely.**

- Encrypted, access-controlled remote state (S3 + SSE-KMS + bucket policy, Azure Storage with RBAC + private endpoint), no local state.
- `sensitive = true` only hides values in CLI output. **They are still in state.**
- Terraform 1.10+ **ephemeral** values/resources and 1.11+ **write-only arguments** (e.g. `password_wo` with `password_wo_version`) keep secrets out of plan and state.
- Prefer `manage_master_user_password = true` (RDS stores the password in Secrets Manager) and similar managed options.

> **Follow-up trap:** "We marked the variable sensitive, so it's safe." No. `terraform state pull` shows it. Anyone with state read access has your DB password.

---

## 5. Kubernetes Security

### Q44. What are the layers of Kubernetes security (the 4Cs)?
**Level:** Basic

**Cloud (account, network, IAM, managed control plane), Cluster (API server access, RBAC, admission, etcd encryption, audit), Container (image, runtime privileges, securityContext), and Code (application vulnerabilities, dependencies, secrets handling). Each inner layer depends on the outer ones.**

Quick checklist: private API endpoint or authorised IP ranges; Entra ID/IAM integrated authn and no static admin kubeconfigs; RBAC least privilege; Pod Security Admission `restricted`; default-deny NetworkPolicies; signed images + admission policies; secrets encrypted with KMS; audit logs on; runtime detection; nodes patched (managed node images, auto-upgrade channels); CIS benchmark (kube-bench).

> **Follow-up trap:** "Managed K8s (EKS/AKS) handles security?" Only the control plane, under the shared responsibility model. Nodes (unless Fargate/AKS Automatic), workloads, RBAC, network policies, and IAM are yours.

### Q45. Explain Kubernetes RBAC and common pitfalls.
**Level:** Intermediate

**RBAC grants verbs on resources through Roles (namespaced) or ClusterRoles (cluster-wide), bound to users, groups or ServiceAccounts with RoleBindings or ClusterRoleBindings. It is additive only, with no deny rules.**

```yaml
apiVersion: rbac.authorization.k8s.io/v1
kind: Role
metadata: { namespace: payments, name: deployer }
rules:
  - apiGroups: ["apps"]
    resources: ["deployments"]
    verbs: ["get", "list", "watch", "update", "patch"]
---
apiVersion: rbac.authorization.k8s.io/v1
kind: RoleBinding
metadata: { namespace: payments, name: ci-deployer }
subjects:
  - kind: ServiceAccount
    name: argocd-application-controller
    namespace: argocd
roleRef: { kind: Role, name: deployer, apiGroup: rbac.authorization.k8s.io }
```

Dangerous permissions (privilege escalation paths): `create pods` (mount any SA/secret, run privileged unless PSA blocks it), `get/list secrets`, `escalate`/`bind` on roles, `impersonate`, `create pods/exec`, `update nodes/proxy`, `*` on `*`, and `create` on `serviceaccounts/token`.

Check: `kubectl auth can-i --list --as=system:serviceaccount:payments:checkout`, plus rbac-tool / KubiScan / rakkess.

> **Follow-up trap:** "A ClusterRole bound with a RoleBinding — what scope?" Namespace scope. This is a standard pattern for reusing a ClusterRole's rules within a single namespace.

### Q46. What replaced PodSecurityPolicy? Explain Pod Security Admission.
**Level:** Intermediate

**PSP was removed in Kubernetes 1.25. Pod Security Admission (PSA) is the built-in replacement. It enforces the Pod Security Standards (privileged, baseline, restricted) per namespace through labels, in `enforce`, `audit` or `warn` mode.**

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

`restricted` requires: runAsNonRoot, no privilege escalation, drop ALL capabilities (only NET_BIND_SERVICE may be added), seccomp RuntimeDefault/Localhost, no hostPath/hostNetwork/hostPID, restricted volume types.

For finer-grained or custom rules (registries, labels, limits), use Kyverno, Gatekeeper, or the built-in **ValidatingAdmissionPolicy** (CEL, GA in 1.30).

> **Follow-up trap:** "PSA blocks a Deployment that violates the policy?" No. It evaluates **pods**. The Deployment is accepted, but its ReplicaSet cannot create pods (you see the error in ReplicaSet events). `warn` mode warns on the Deployment create, which is why you enable warn and audit too.

### Q47. Write a hardened pod securityContext and explain each field.
**Level:** Intermediate

**Run as non-root with a fixed UID, a read-only root filesystem, no privilege escalation, all capabilities dropped, the default seccomp profile, and no service account token unless needed.**

```yaml
apiVersion: v1
kind: Pod
spec:
  automountServiceAccountToken: false        # no K8s API token unless the app calls the API
  securityContext:
    runAsNonRoot: true
    runAsUser: 10001
    runAsGroup: 10001
    fsGroup: 10001
    seccompProfile: { type: RuntimeDefault }   # blocks dangerous syscalls
  containers:
    - name: app
      image: ghcr.io/org/app@sha256:...
      securityContext:
        allowPrivilegeEscalation: false        # no setuid gaining privileges (no_new_privs)
        readOnlyRootFilesystem: true           # attacker cannot drop binaries
        privileged: false
        capabilities: { drop: ["ALL"] }
      volumeMounts:
        - { name: tmp, mountPath: /tmp }       # writable scratch space
      resources:
        requests: { cpu: 100m, memory: 128Mi }
        limits: { memory: 256Mi }
  volumes:
    - name: tmp
      emptyDir: { medium: Memory, sizeLimit: 64Mi }
```

> **Follow-up trap:** "`runAsNonRoot: true` but the image has `USER root` — what happens?" The kubelet refuses to start the container (`CreateContainerConfigError: container has runAsNonRoot and image will run as root`). If the image's USER is a *name* not a numeric UID, the kubelet cannot verify it, so set `runAsUser` numerically. User namespaces (`hostUsers: false`, beta/on-by-default in recent versions) further map container root to an unprivileged host UID.

### Q48. Explain NetworkPolicy and write a default-deny + allow example.
**Level:** Intermediate

**NetworkPolicies are namespace-scoped L3/L4 allow-lists, selected by pod labels. Once any policy selects a pod for a direction (ingress/egress), all traffic in that direction not explicitly allowed is denied. They need a CNI that enforces them (Calico, Cilium, Azure NPM/Cilium, the VPC CNI network policy agent on EKS).**

```yaml
apiVersion: networking.k8s.io/v1
kind: NetworkPolicy
metadata: { name: default-deny-all, namespace: payments }
spec:
  podSelector: {}
  policyTypes: [Ingress, Egress]
---
apiVersion: networking.k8s.io/v1
kind: NetworkPolicy
metadata: { name: checkout-allow, namespace: payments }
spec:
  podSelector: { matchLabels: { app: checkout } }
  policyTypes: [Ingress, Egress]
  ingress:
    - from:
        - namespaceSelector: { matchLabels: { kubernetes.io/metadata.name: ingress-nginx } }
      ports: [{ port: 8080, protocol: TCP }]
  egress:
    - to:
        - podSelector: { matchLabels: { app: postgres } }
      ports: [{ port: 5432 }]
    - to:                                   # allow DNS, or everything breaks
        - namespaceSelector: { matchLabels: { kubernetes.io/metadata.name: kube-system } }
          podSelector: { matchLabels: { k8s-app: kube-dns } }
      ports: [{ port: 53, protocol: UDP }, { port: 53, protocol: TCP }]
```

> **Follow-up trap:** "`from: [ {namespaceSelector: X}, {podSelector: Y} ]` vs `from: [ {namespaceSelector: X, podSelector: Y} ]`?" The first is **OR** (any pod in namespace X, *or* pod Y in the same namespace). The second is **AND** (pod Y in namespace X). This one-dash difference is a classic security bug. Also, NetworkPolicy has no FQDN rules. You need Cilium/Calico extensions for `*.amazonaws.com`-style egress.

### Q49. What are admission controllers? Kyverno vs Gatekeeper vs ValidatingAdmissionPolicy.
**Level:** Intermediate

**Admission controllers intercept API requests after authn/authz and before persistence. Mutating ones change objects, validating ones accept or reject them. Policy engines plug in as webhooks to enforce organisational rules as code.**

| | Kyverno | OPA Gatekeeper | ValidatingAdmissionPolicy (built-in) |
|---|---|---|---|
| Language | YAML (+ CEL/JMESPath) | Rego | CEL |
| Mutate | Yes | Yes (assign/mutation CRDs) | MutatingAdmissionPolicy (newer, beta) |
| Generate resources | Yes (e.g. default NetworkPolicy per namespace) | No | No |
| Image verification | Built in (`verifyImages`) | Via Ratify | No |
| Webhook dependency | Yes | Yes | No (in-process, no availability risk) |

```yaml
apiVersion: kyverno.io/v1
kind: ClusterPolicy
metadata: { name: disallow-latest-and-require-limits }
spec:
  validationFailureAction: Enforce
  rules:
    - name: no-latest
      match: { any: [{ resources: { kinds: [Pod] } }] }
      validate:
        message: "Use a pinned tag or digest, not :latest."
        pattern:
          spec:
            containers:
              - image: "!*:latest"
```

> **Follow-up trap:** "Roll out policy straight in Enforce mode?" No. Start in Audit, review policy reports for existing violations, fix them, then Enforce, with scoped exceptions (Kyverno `PolicyException`).

### Q50. What is Falco and how does runtime security work?
**Level:** Intermediate

**Falco (CNCF graduated) watches syscalls via eBPF on each node, enriches them with container/K8s metadata, and alerts on rule matches: a shell spawned in a container, writes under /etc, reading /etc/shadow, unexpected outbound connections, crypto-miner behaviour, kubectl exec into prod pods.**

```yaml
- rule: Terminal shell in container
  desc: A shell was spawned in a container with an attached terminal
  condition: >
    spawned_process and container and shell_procs and proc.tty != 0
  output: "Shell in container (user=%user.name pod=%k8s.pod.name ns=%k8s.ns.name cmd=%proc.cmdline image=%container.image.repository)"
  priority: WARNING
```

Pipeline: Falco → Falcosidekick → Slack/SIEM/PagerDuty, or Falco Talon for automated response (e.g. label/isolate the pod). Alternatives: Cilium **Tetragon** (eBPF with in-kernel *enforcement*, it can kill the process), KubeArmor, and cloud-native ones such as GuardDuty EKS Runtime Monitoring and Defender for Containers.

> **Follow-up trap:** "Falco blocks the attack?" Falco detects. It does not prevent. Prevention comes from securityContext/seccomp/AppArmor, admission policies, and enforcement tools like Tetragon.

### Q51. How do you secure the Kubernetes API server access on EKS/AKS?
**Level:** Intermediate

**Use a private endpoint (or authorised IP ranges), central identity (EKS access entries / IAM Identity Center; AKS Entra ID integration with Azure RBAC, local accounts disabled), short-lived credentials, least-privilege RBAC mapping groups to roles, and audit logs shipped to a SIEM.**

- EKS: **access entries** replace the `aws-auth` ConfigMap (which was error-prone: one bad edit locks everyone out). Cluster creator admin can be disabled.
- AKS: `--disable-local-accounts`, Entra ID groups → Azure RBAC for Kubernetes roles, `az aks get-credentials` produces kubelogin-based tokens.

> **Follow-up trap:** "We share one admin kubeconfig in the team vault." No attribution, no revocation per person, long-lived cert credentials (the client cert cannot be revoked without rotating the CA). Use per-user federated identities.

### Q52. How do you harden worker nodes?
**Level:** Intermediate

**Use minimal, immutable, auto-patched node OS images (Bottlerocket, Azure Linux, Flatcar/Talos), no SSH (use SSM / `kubectl debug node`), IMDSv2 with hop limit 1, CIS benchmarks (kube-bench), regular node image upgrades, and no privileged workloads except vetted system DaemonSets.**

> **Follow-up trap:** "Why is a privileged pod basically node root?" It has all capabilities and host devices, so it can mount the host filesystem, load kernel modules, and read every other pod's secrets on that node, including the kubelet's credentials.

### Q53. How do service meshes provide security (Istio example)?
**Level:** Intermediate

**The mesh gives every workload a SPIFFE identity, automatically encrypts and authenticates traffic with mTLS (PeerAuthentication STRICT), and enforces L7 authorization (AuthorizationPolicy) based on caller identity, path and method, with automatic cert rotation.**

```yaml
apiVersion: security.istio.io/v1
kind: PeerAuthentication
metadata: { name: default, namespace: istio-system }
spec:
  mtls: { mode: STRICT }
---
apiVersion: security.istio.io/v1
kind: AuthorizationPolicy
metadata: { name: checkout-allow-frontend, namespace: payments }
spec:
  selector: { matchLabels: { app: checkout } }
  action: ALLOW
  rules:
    - from: [{ source: { principals: ["cluster.local/ns/web/sa/frontend"] } }]
      to:   [{ operation: { methods: ["POST"], paths: ["/api/checkout*"] } }]
```

> **Follow-up trap:** "PERMISSIVE mode is mTLS?" PERMISSIVE accepts both plaintext and mTLS. It is for migration only. Production should be STRICT, and you verify it with `istioctl x describe` or mesh telemetry (the `connection_security_policy` label).

### Q54. What is the CIS Kubernetes Benchmark and how do you check it?
**Level:** Basic

**The CIS Benchmark is a consensus hardening checklist for the control plane, etcd, kubelet and policies. You audit it with kube-bench (it runs as a Job on the nodes), Kubescape (CIS + NSA/CISA frameworks), or cloud posture tools (Defender for Cloud, AWS Security Hub / Inspector).**

> **Follow-up trap:** "kube-bench shows control-plane failures on EKS." Managed control-plane checks do not apply. Use the EKS/AKS-specific CIS benchmark profiles.

### Q55. What are image pull policies and private registry auth risks?
**Level:** Intermediate

**`imagePullPolicy: Always` makes the kubelet check the registry (and enforces auth) every time, `IfNotPresent` uses the node cache. With cached images, a pod in another namespace can run a private image without credentials, unless you enable the `AlwaysPullImages` admission plugin or the newer kubelet credential verification for cached images.**

> **Follow-up trap:** "Is `:latest` with IfNotPresent a security issue?" Both a reliability and a security one: different nodes may run different code under the same tag, and you cannot trace what actually ran. Use digests.

### Q56. How do you detect and respond to a compromised pod?
**Level:** Advanced

**Detect via runtime alerts (Falco/GuardDuty/Defender), anomalous egress, or audit logs. Isolate first while preserving evidence, then investigate and eradicate.**

1. Isolate: apply a deny-all NetworkPolicy matching a quarantine label, then label the pod. Remove it from the Service (change the selector label) so the Deployment does not just replace it while you investigate. Cordon the node.
2. Preserve: capture a memory/filesystem snapshot (`kubectl debug`, node disk snapshot, CRI checkpoint), logs, and events.
3. Revoke: rotate any secrets/SA tokens/IAM roles the pod could access.
4. Investigate: entry point (CVE in the image? exposed endpoint? stolen token?), lateral movement via audit logs and cloud trail.
5. Eradicate: patch the image, redeploy from a trusted digest, replace the node.
6. Postmortem + detection improvement.

> **Follow-up trap:** "Just delete the pod." You destroy the evidence, and the Deployment recreates it with the same vulnerability. Isolate, then investigate.

---

## 6. Encryption, TLS and Network Security

### Q57. Encryption at rest vs in transit — what do you implement?
**Level:** Basic

**At rest protects stored data (disks, DBs, object storage, backups, etcd) if the media or storage layer is accessed. In transit (TLS 1.2+/1.3, mTLS) protects data moving over networks from sniffing and tampering. You need both, plus encryption in use (confidential computing) for the highest sensitivity.**

- At rest: KMS-managed keys (AWS KMS, Azure Key Vault), and customer-managed keys (CMK) when you need key control, rotation, revocation and audit. S3 SSE-KMS with bucket keys, EBS default encryption, RDS/Azure SQL TDE, Azure Storage encryption with CMK.
- In transit: TLS at the edge (ALB/App Gateway/Front Door), TLS or mTLS between services, TLS to databases (`sslmode=verify-full`), and enforce it (S3 bucket policy `aws:SecureTransport`, Azure "secure transfer required", minimum TLS version).

> **Follow-up trap:** "Encryption at rest protects against an attacker with app access?" No. The app decrypts transparently. Encryption at rest mostly protects against physical, storage-layer or snapshot-sharing exposure. Access control is still the primary defence.

### Q58. What is envelope encryption?
**Level:** Intermediate

**Data is encrypted with a data encryption key (DEK). The DEK is encrypted by a key encryption key (KEK) held in a KMS/HSM, and only the wrapped DEK is stored with the data. The KMS never sees bulk data, keys never leave the HSM, and rotating the KEK only requires re-wrapping DEKs.**

Used by: S3 SSE-KMS, EBS, Kubernetes KMS v2 etcd encryption, Vault Transit, SOPS.

> **Follow-up trap:** "Rotating the KMS key re-encrypts all my S3 data?" No. AWS KMS automatic rotation keeps old key material to decrypt old data and uses new material for new encryptions. Nothing is re-encrypted. If you need re-encryption, you must do it explicitly.

### Q59. Explain the TLS 1.3 handshake briefly and how mTLS differs.
**Level:** Intermediate

**In TLS 1.3 the client sends ClientHello with key shares. The server replies with ServerHello + its key share + encrypted certificate + CertificateVerify + Finished, all in 1 RTT (0-RTT resumption is optional). Both sides derive session keys via ephemeral (EC)DHE, so you get forward secrecy. In mTLS the server also sends a CertificateRequest, and the client proves its identity with its own certificate.**

Certificate validation: chain to a trusted root, hostname matches SAN, not expired, not revoked (OCSP/CRL, though browsers increasingly rely on short-lived certs).

> **Follow-up trap:** "`curl -k` / `InsecureSkipVerify` is fine internally?" No. It disables server authentication, so encryption without identity is vulnerable to MITM. Fix the trust store instead (mount the internal CA bundle).

### Q60. How does cert-manager work?
**Level:** Intermediate

**cert-manager is a Kubernetes controller that obtains and renews X.509 certificates from Issuers/ClusterIssuers (ACME/Let's Encrypt via HTTP-01 or DNS-01, Vault, Venafi, private CA, AWS PCA, self-signed) and stores them in Secrets used by ingresses, gateways and apps.**

```yaml
apiVersion: cert-manager.io/v1
kind: ClusterIssuer
metadata: { name: letsencrypt-prod }
spec:
  acme:
    server: https://acme-v02.api.letsencrypt.org/directory
    email: platform-team@example.com
    privateKeySecretRef: { name: le-account-key }
    solvers:
      - dns01:
          route53: { region: eu-west-1 }   # uses IRSA/Pod Identity
---
apiVersion: cert-manager.io/v1
kind: Certificate
metadata: { name: api-tls, namespace: payments }
spec:
  secretName: api-tls
  dnsNames: ["api.example.com"]
  issuerRef: { name: letsencrypt-prod, kind: ClusterIssuer }
  privateKey: { rotationPolicy: Always }
```

- HTTP-01: needs a public ingress on port 80, no wildcards. DNS-01: supports wildcards and private clusters, needs DNS API credentials.
- Renewal by default at 2/3 of the lifetime. Monitor `certmanager_certificate_expiration_timestamp_seconds`.
- Trend: public TLS certificate lifetimes are shrinking (CA/Browser Forum schedule down to 47 days by 2029), so automation is mandatory.

> **Follow-up trap:** "Certificate stuck not Ready." Check the chain of resources: `kubectl describe certificate` → `certificaterequest` → `order` → `challenge`. Usual causes: DNS-01 IAM permissions, HTTP-01 blocked by ingress class, redirects or a WAF, or Let's Encrypt rate limits (use staging for tests).

### Q61. How do you protect internet-facing applications at the edge?
**Level:** Intermediate

**Put a CDN/WAF in front (AWS WAF on CloudFront/ALB, Azure Front Door/Application Gateway WAF) with managed rule sets (OWASP CRS), rate limiting and bot control, plus DDoS protection (AWS Shield, Azure DDoS Protection). Lock the origin so it accepts traffic only from the edge.**

Origin lock-down: security groups with the CloudFront managed prefix list; Azure Front Door `X-Azure-FDID` header check + service tag; private links to origin.

> **Follow-up trap:** "WAF in front, so app input validation is optional?" No. WAFs are bypassable signature filters. They buy time (virtual patching for a new CVE), but they are not a fix.

### Q62. What network controls do you use in cloud VPC/VNet designs for security?
**Level:** Intermediate

**Private subnets for workloads, no public IPs, egress through NAT/firewall with an FQDN allow-list, private endpoints / VPC endpoints for PaaS (S3, Key Vault, ECR, ACR), security groups/NSGs as least-privilege allow-lists, flow logs for detection, and hub-and-spoke inspection for east-west traffic where required.**

> **Follow-up trap:** "VPC endpoint for S3 — any bucket reachable?" Yes, unless you add an **endpoint policy** restricting it to your buckets/org (`aws:ResourceOrgID`). Otherwise it is a data-exfiltration path to attacker-owned buckets.

### Q63. How do you manage internal PKI and service certificates?
**Level:** Advanced

**Use a private CA hierarchy (offline root, online intermediate in Vault PKI / AWS Private CA / cert-manager CA / mesh CA), issue short-lived leaf certs automatically, distribute the CA trust bundle (trust-manager), and plan intermediate rotation with overlapping trust.**

> **Follow-up trap:** "Our internal root CA expires next month." Rotation needs the new root distributed to *all* trust stores before any leaf is issued under it, with both roots trusted during the overlap. This is a planned migration, not a one-day change, and the reason root lifetimes are long and intermediates are short.

---

## 7. Compliance, Policy-as-Code and Incident Response

### Q64. What is policy-as-code and where do you apply it?
**Level:** Intermediate

**Policy-as-code expresses security, compliance and operational rules as versioned, tested code that is evaluated automatically at multiple points: IaC plan checks in CI (OPA/Conftest, Checkov custom policies, Sentinel, Azure Policy), Kubernetes admission (Kyverno/Gatekeeper/VAP), and cloud guardrails at runtime (AWS SCP/RCP/Config rules, Azure Policy deny/audit/deployIfNotExists).**

```rego
# conftest policy for terraform plan JSON
package main
import rego.v1

deny contains msg if {
  rc := input.resource_changes[_]
  rc.type == "aws_s3_bucket_public_access_block"
  rc.change.after.block_public_acls == false
  msg := sprintf("%s must block public ACLs", [rc.address])
}
```

```bash
terraform show -json tf.plan > plan.json && conftest test plan.json -p policy/
```

> **Follow-up trap:** "Why both CI checks and cloud-side guardrails?" CI can be bypassed (console clicks, other pipelines, break-glass). Preventive cloud controls (SCPs, Azure Policy deny) apply regardless of how the change was made. CI gives early feedback, the cloud enforces.

### Q65. How do DevOps practices support compliance (SOC 2, ISO 27001, PCI DSS, HIPAA)?
**Level:** Intermediate

**Through automated, evidenced controls: everything as code with peer review (change management), pipeline logs and approvals as audit evidence, least-privilege and JIT access, encryption, centralised immutable audit logs, vulnerability management SLAs, backups/DR tests, and continuous compliance scanning (AWS Config conformance packs, Security Hub standards, Defender for Cloud regulatory compliance, Azure Policy initiatives).**

Separation of duties in CI/CD: the author cannot approve their own PR; prod deploy needs an approval in a protected environment; the pipeline (not humans) has deploy rights.

> **Follow-up trap:** "PCI requires separation of duties, so developers can't deploy?" Modern interpretations accept automated pipelines with enforced peer review and audit trails as the control. The developer does not have direct prod access, and the pipeline does.

### Q66. What audit logs must be enabled in AWS/Azure/K8s?
**Level:** Basic

**AWS: an organisation-wide CloudTrail (management + key data events) into a locked-down log-archive account with S3 Object Lock, plus GuardDuty, Config and VPC flow logs. Azure: the Activity Log + resource diagnostic settings to a central Log Analytics workspace / storage with immutability, Entra ID sign-in/audit logs, Defender for Cloud. Kubernetes: API server audit logs.**

> **Follow-up trap:** "Logs are in the same account the attacker compromised." The attacker deletes them. Centralise to a separate security/log-archive account with write-once storage and SCPs preventing `StopLogging`/`DeleteTrail`.

### Q67. What is the security incident response lifecycle?
**Level:** Intermediate

**NIST SP 800-61: Preparation → Detection & Analysis → Containment, Eradication & Recovery → Post-incident activity (lessons learned). Rev. 3 (2025) aligns these with CSF 2.0 functions (Govern, Identify, Protect, Detect, Respond, Recover).**

DevOps-specific preparation: runbooks for leaked credentials and compromised pods/instances, break-glass access, forensic tooling (snapshot automation), pre-approved isolation actions (quarantine security group / NetworkPolicy), contact trees, and tabletop exercises.

> **Follow-up trap:** "Terminate the compromised EC2 instance immediately?" Isolate first (quarantine SG, detach from ASG/LB, snapshot EBS, capture memory if possible), then terminate. Termination destroys the evidence needed to know what else was touched.

### Q68. A container image in prod has a critical, actively exploited CVE (e.g. a Log4Shell-class issue). Walk through your response.
**Level:** Advanced

**Find every affected workload fast via SBOM/inventory, mitigate immediately (WAF virtual patch, config flag, block egress), patch and rebuild through the normal pipeline at emergency priority, verify, and then hunt for exploitation that happened before the fix.**

1. **Scope**: query the SBOM store / registry scans (`grype`/Dependency-Track) for the package and version across all deployed digests, including transitive and shaded JARs.
2. **Mitigate** within hours: WAF rule, disable the vulnerable feature (e.g. `log4j2.formatMsgNoLookups` was a partial mitigation), restrict egress (Log4Shell needed outbound LDAP), raise detection.
3. **Patch**: bump the dependency, rebuild the base image, emergency change through CI (scans + signing still apply), progressive rollout.
4. **Verify**: re-scan running images, confirm the admission policy blocks old digests.
5. **Hunt**: logs for exploit strings and callbacks, unusual outbound connections, new processes (Falco).
6. **Communicate and postmortem**.

> **Follow-up trap:** "Skip the pipeline to hotfix faster?" Bypassing the pipeline creates unsigned, untracked artefacts and is exactly what attackers exploit during chaos. Your emergency path should be the *same* pipeline with expedited approval.

### Q69. What is CSPM / CNAPP?
**Level:** Basic

**CSPM (Cloud Security Posture Management) continuously checks cloud configuration against benchmarks (public buckets, open ports, unencrypted resources, risky IAM). CNAPP bundles CSPM + workload protection (CWPP) + CIEM (entitlements) + IaC/image scanning into one platform: Defender for Cloud, AWS Security Hub + Inspector + GuardDuty, Wiz, Prisma Cloud, Orca.**

> **Follow-up trap:** "CSPM found 4,000 issues." Prioritise with attack-path context: internet-exposed + vulnerable + has access to sensitive data. Fix the root cause in IaC modules and guardrails, not resource by resource in the console.

### Q70. How do you build a security culture in DevOps teams?
**Level:** Basic

**Make the secure way the easy way: golden-path templates with security built in, a security champions programme, fast and quiet tooling in PRs, blameless incident reviews, clear SLAs and exception processes, and shared metrics instead of gatekeeping.**

> **Follow-up trap:** "Who is responsible for security?" Everyone, but with explicit ownership: product teams own fixing their services, the platform team owns secure defaults and guardrails, and the security team owns standards, tooling, detection and incident leadership. "Everyone" without named owners means no one.
