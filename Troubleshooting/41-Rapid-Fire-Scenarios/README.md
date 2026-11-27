# Scenario 41: Rapid-Fire Scenario Questions

Short "what do you check?" questions interviewers fire in quick succession. For each: give the **checking order** and the **most likely causes** — say the command, not just the concept. Deep dives live in the numbered scenario folders.

---

## Kubernetes

### Q1. Pod is in CrashLoopBackOff. First three commands?
`kubectl describe pod` (Last State reason, exit code, events), `kubectl logs <pod> --previous` (logs of the crashed attempt, not the current one), `kubectl get pod -o yaml` (env, command, probes, resources). Likely: app error on startup (missing env/secret/config), wrong command/entrypoint, OOMKilled (137), liveness probe killing a slow-starting app (add a startupProbe), dependency (DB) unreachable.

### Q2. Pod stuck in Pending.
`kubectl describe pod` → Events from the scheduler say why: `Insufficient cpu/memory` (requests too big, cluster full, autoscaler not scaling), `node(s) had untolerated taint`, node affinity/selector mismatch, `volume node affinity conflict` (EBS/Azure Disk PVC in a different AZ), PVC unbound (no StorageClass), ResourceQuota exceeded (that one shows on the ReplicaSet, not the pod), too many pods per node (IP/maxPods limit).

### Q3. Pod A can't reach Pod B.
Order: (1) is B Ready and in the Service endpoints — `kubectl get endpointslices -l kubernetes.io/service-name=b`; (2) test by pod IP, then Service ClusterIP, then DNS name from a debug pod (`kubectl debug -it` / netshoot); (3) NetworkPolicies in both namespaces (a default-deny on egress also blocks DNS on 53); (4) Service `selector` and `targetPort` match the container; (5) app listening on 0.0.0.0 not 127.0.0.1; (6) mesh mTLS/AuthorizationPolicy; (7) CNI health / security groups for pods.

### Q4. DNS resolution fails inside pods intermittently.
Check CoreDNS pods/logs and `kubectl top` (CPU throttled?), `/etc/resolv.conf` in pod (`ndots:5` makes `api.example.com` try 4 search domains first — use FQDN with trailing dot or lower ndots), conntrack race on UDP (use NodeLocal DNSCache), AWS VPC DNS limit of 1024 packets/s per ENI, NetworkPolicy blocking port 53 to kube-system.

### Q5. HPA isn't scaling even though CPU is high.
`kubectl describe hpa` → `<unknown>` targets means metrics missing: metrics-server not running, or the containers have **no CPU requests** (utilization is % of request). Also: already at `maxReplicas`, scale-up stabilization/behavior policy, wrong `scaleTargetRef`, custom metrics adapter not serving, or the pods are created but Pending (cluster autoscaler problem, not HPA).

### Q6. `kubectl exec` / `kubectl logs` says connection refused or times out, but `kubectl get` works.
`get` talks only to the API server; `exec/logs/port-forward` go API server → **kubelet on port 10250**. Check: node security group / NSG allows control plane → node 10250, kubelet running on that node, node NotReady, private cluster proxy/konnectivity agent healthy, corporate proxy stripping upgrades (SPDY/WebSocket).

### Q7. Node went NotReady at 3am.
`kubectl describe node` (conditions: MemoryPressure, DiskPressure, PIDPressure, NetworkUnavailable, `Kubelet stopped posting node status`). On the node: `systemctl status kubelet containerd`, `journalctl -u kubelet`, disk full (images/logs), CNI pod on that node crashed, certificate expired, underlying VM failure (EC2 status checks). Pods are evicted after ~5 min (tolerations `not-ready:300s`). Cordon/replace rather than debug live if it's a managed node.

### Q8. Rolling update stuck — new pods never become Ready.
`kubectl rollout status`, describe new pods: readinessProbe failing (wrong path/port, app slow → startupProbe), image pull error, crashing. With `maxUnavailable: 0` the old pods stay, so no outage — `kubectl rollout undo deploy/x` to revert. `progressDeadlineSeconds` (600s) marks it `ProgressDeadlineExceeded` but does NOT roll back by itself.

### Q9. ImagePullBackOff.
`kubectl describe pod` message: `not found` (tag typo / not pushed / arch mismatch — arm64 node, amd64-only image), `unauthorized` (imagePullSecret missing/expired, ECR token >12h, node role lacks ECR pull, AKS not attached to ACR), `i/o timeout` (private nodes without NAT / missing ECR VPC endpoints), Docker Hub rate limit (429).

### Q10. Exit codes 0, 1, 137, 139, 143 — what do they mean?
0 = success (if a Deployment pod exits 0 it still restarts — container must stay up). 1 = generic app error, read logs. 137 = 128+9 SIGKILL: OOMKilled (check `reason`) or killed after grace period expired. 139 = 128+11 SIGSEGV: segfault, native lib/arch mismatch. 143 = 128+15 SIGTERM: graceful stop (normal on rollout/scale-down; bad if it's from a liveness failure). 126 = not executable, 127 = command not found.

### Q11. Pods get SIGTERM'd and requests fail with 502s during every deployment.
Endpoint removal and SIGTERM happen in parallel, so the load balancer still sends traffic to a terminating pod. Add a `preStop` sleep (5–15s) so endpoints propagate, handle SIGTERM gracefully (stop accepting, drain in-flight), set `terminationGracePeriodSeconds` > preStop + drain time, ensure the app is PID 1 or uses tini so it receives the signal. On AWS LB Controller also tune target group deregistration delay.

### Q12. A namespace is stuck in Terminating.
`kubectl get ns x -o json | jq .status.conditions` tells you why: resources with finalizers that their controller can no longer remove (controller deleted first), or an unavailable APIService (`kubectl get apiservices | grep False`, often metrics-server) preventing discovery. Fix the controller/APIService; removing finalizers by hand is a last resort and can orphan cloud resources (LBs, volumes).

### Q13. PVC stuck in Pending.
`kubectl describe pvc`: no default StorageClass, CSI driver not installed (EBS CSI is an add-on since 1.23) or its IRSA role missing permissions, `WaitForFirstConsumer` (normal — binds when a pod schedules), zone conflict, quota on disks. For a pod stuck `ContainerCreating` with `Multi-Attach error`, the RWO volume is still attached to the old node — wait for detach or check the stale VolumeAttachment.

### Q14. Service of type LoadBalancer stuck at `<pending>` EXTERNAL-IP.
`kubectl describe svc` events. AWS: LB controller not installed/crashing, IRSA permissions, subnets missing `kubernetes.io/role/elb` tags, no public subnets. Azure: managed identity lacks Network Contributor on the subnet/RG, public IP quota, static IP in wrong RG. Bare metal: no MetalLB.

### Q15. Ingress returns 404 / default backend.
Check `ingressClassName` matches the installed controller, `host` header matches (curl with `-H Host:`), path and `pathType` (Prefix vs Exact), backend Service name/port exist, and controller logs. 503 instead → backend has no ready endpoints.

### Q16. Pods evicted with `The node was low on resource: ephemeral-storage`.
Containers writing logs/temp files to the container filesystem or emptyDir. Set `resources.limits.ephemeral-storage`, log to stdout, use a volume for scratch data, increase node disk size, clean images (kubelet image GC thresholds).

### Q17. One replica behaves differently from the others.
Compare: node it's on (`-o wide`), image digest (`imageID` — same tag, different digest if `:latest`), ConfigMap mounted version (subPath mounts don't update), local cache/state, zone-specific dependency. Remove it from the Service by changing a label to debug it live without traffic.

### Q18. Config changed in a ConfigMap but the app still uses the old value.
Env vars from ConfigMaps are read only at container start; mounted files update after ~1 min except with `subPath`. Restart (`kubectl rollout restart`) or add a checksum annotation of the ConfigMap in the pod template (Helm pattern) so changes trigger a rollout.

### Q19. CPU throttling but CPU usage looks low.
CFS quota works in 100ms periods — a multithreaded app can burn its quota in 20ms and sleep 80ms. Check `container_cpu_cfs_throttled_periods_total`. Fix: raise or remove CPU limits (keep requests), right-size thread pools (`GOMAXPROCS`, JVM `ActiveProcessorCount`).

### Q20. ArgoCD app shows OutOfSync forever / sync loop.
Fields mutated by controllers (HPA changing replicas, webhooks injecting defaults, operator-set annotations) → use `ignoreDifferences` or remove `replicas` from Git when HPA owns it. Two tools owning the same resource (Helm by hand + ArgoCD, or Terraform creating a K8s object) → pick one owner. Check `argocd app diff`.

---

## Docker

### Q21. Docker build is suddenly slow and always rebuilds everything.
Cache invalidated early: `COPY . .` before `RUN npm ci` (any file change busts dependency layer) — copy lockfile first. CI runners are ephemeral → no local cache: use `--cache-from`/BuildKit registry cache (`--cache-to type=registry`) or GitHub Actions cache. Huge build context (missing `.dockerignore`, `node_modules`, `.git`). Base image tag moved.

### Q22. Container exits immediately after `docker run`.
`docker ps -a` exit code, `docker logs <id>`. The main process finished (CMD is a script that backgrounds a daemon, or a service started with `&`), wrong ENTRYPOINT/CMD combination, missing env, wrong arch (`exec format error`). Debug with `docker run -it --entrypoint sh image`.

### Q23. `docker stop` takes 10 seconds and the app never shuts down cleanly.
PID 1 isn't receiving SIGTERM: shell-form `CMD npm start` makes `/bin/sh -c` PID 1, which doesn't forward signals. Use exec form `CMD ["node","server.js"]`, `exec` in entrypoint scripts, or `--init`/tini. After the 10s timeout Docker sends SIGKILL (exit 137).

### Q24. Image is 2 GB. How do you cut it?
Multi-stage build (build tools in builder, copy only artifacts), slim/distroless/alpine base (watch musl issues), combine `RUN` and clean package caches in the same layer (`rm -rf /var/lib/apt/lists/*`), `.dockerignore`, don't `COPY` then `rm` (layer still holds it). Inspect with `docker history` / `dive`.

### Q25. Container can't resolve or reach another container by name.
Default `bridge` network has no DNS between containers — use a user-defined network or Compose (service names resolve). Check both are on the same network (`docker network inspect`), app listens on 0.0.0.0, you're using the container port (not the host-published port) internally.

### Q26. "Permission denied" writing to a mounted volume when running as non-root.
Host directory owned by root / different UID than the container user. Fix ownership (`chown` to container UID), use `--user`, set `fsGroup` in K8s securityContext, or named volumes initialized with correct ownership in the image. SELinux hosts need `:z`/`:Z`.

### Q27. Host disk filled by Docker.
`docker system df`, then `docker system prune` (add `-a --volumes` carefully). Usual culprits: dangling images from CI builds, stopped containers, unbounded json-file logs — set `log-opts max-size/max-file` in `daemon.json`, build cache (`docker builder prune`).

### Q28. CMD vs ENTRYPOINT vs RUN — and when does it matter in an incident?
RUN executes at build time (creates a layer). ENTRYPOINT is the fixed executable; CMD supplies default args (or the whole command if no ENTRYPOINT) and is overridden by `docker run` args / K8s `args`. K8s `command` overrides ENTRYPOINT. Incidents: someone sets K8s `command` and silently drops the entrypoint's init logic; shell form breaks signal handling.

---

## Terraform

### Q29. `terraform apply` failed halfway. What now?
Don't panic and don't delete state. Resources created before the error are already in state. Read the error, fix the cause (quota, permissions, name conflict, dependency timing), then re-run `plan` — it shows only what's left. If a resource was created in the cloud but not recorded (crash/timeout), `terraform import` it. Tainted resources (failed provisioner) will be replaced — `untaint` if that's wrong.

### Q30. "Error acquiring the state lock".
Someone else is running, or a previous run crashed (CI job cancelled). Check the lock info (who, when, operation ID). Only if you're sure nothing is running: `terraform force-unlock <ID>`. S3 backend: DynamoDB table, or S3-native lockfile (`use_lockfile = true`, TF 1.10+; DynamoDB locking deprecated); azurerm: blob lease — break it with `az storage blob lease break`.

### Q31. Two engineers ran apply at the same time.
With a locking backend the second one fails to get the lock — that's the protection. Without locking, state can be overwritten → lost resources in state. Recovery: restore a previous state version (S3 versioning / blob versioning), `terraform plan` to see drift, import missing resources. Prevention: remote backend with locking, apply only from CI.

### Q32. Plan shows changes nobody made (drift).
Someone changed it in the console, or an external system (autoscaler, AKS-managed tags, AWS default tags) modifies attributes. `terraform plan -refresh-only` to see real drift. Either codify the change, revert it with apply, or `lifecycle { ignore_changes = [...] }` for fields owned elsewhere. Detect continuously with a scheduled plan in CI.

### Q33. Plan wants to destroy and recreate a database after a "rename".
Renaming a resource or moving it into a module changes its address. Add a `moved { from = ... to = ... }` block (or `terraform state mv`). Also check for ForceNew attributes (`# forces replacement` in plan). Protect with `lifecycle { prevent_destroy = true }` and a policy check on deletes in CI.

### Q34. State file is corrupted or deleted.
Restore from backend versioning (S3 object versions / Azure blob soft delete/versioning) — this is why versioning is mandatory. If unrecoverable, rebuild state with `import` blocks (TF 1.5+) and `terraform plan -generate-config-out` to scaffold code. `terraform state pull` before risky surgery as a backup.

### Q35. A secret shows up in the state file.
State stores all attributes in plaintext, including `sensitive` values (sensitive only hides CLI output). Encrypt the backend (SSE-KMS / storage encryption), restrict access to state bucket, prefer not passing secrets through TF at all — generate them in Secrets Manager/Key Vault and reference by ARN, or use ephemeral resources / write-only arguments (TF 1.10/1.11+) so values never land in state.

### Q36. `count` index shift destroys the wrong resources.
Removing an item from the middle of a list with `count` shifts indices, so Terraform recreates everything after it. Use `for_each` with a map/set of stable keys. Migrating existing resources: `moved` blocks from `x[0]` to `x["name"]`.

### Q37. Terraform and ArgoCD both touch the cluster — how do you avoid fights?
Clear ownership boundary: Terraform owns cloud infra (VPC, EKS/AKS, node groups, IAM/IRSA roles, managed DBs) and bootstraps ArgoCD itself; ArgoCD owns everything inside the cluster from Git. Pass outputs (role ARNs, endpoints) to Git/Helm values or via External Secrets, not by Terraform creating K8s objects. Never manage the same object in both.

### Q38. `terraform init` fails in CI but works locally.
Provider/module download blocked (proxy, private registry auth), backend credentials missing in CI (OIDC role not assumed), lock file `.terraform.lock.hcl` has hashes only for your OS (`terraform providers lock -platform=linux_amd64 -platform=darwin_arm64`), different TF version (pin `required_version`).

---

## CI/CD

### Q39. Pipeline now takes 40 minutes instead of 8. What do you check?
Compare the step timings of a fast vs slow run to find which stage grew. Usual causes: dependency/Docker cache lost (cache key changed, cache expired, new runner type), runner queueing (look at queued vs running time — self-hosted pool shrank), tests grew or a slow/flaky test retries, a new security scan scanning everything, network pulls from a rate-limited registry, larger build context. Fix the biggest stage first; parallelize tests, restore caching.

### Q40. A secret was committed to GitHub.
Order matters: (1) **revoke/rotate the secret immediately** — assume it's compromised the moment it was pushed (bots scrape within minutes); (2) check access logs (CloudTrail etc.) for use; (3) then remove from history (`git filter-repo` / BFG, force-push, contact GitHub to purge cached views/forks) — deleting in a new commit is not enough; (4) prevention: push protection/secret scanning, pre-commit gitleaks, OIDC instead of long-lived keys.

### Q41. Build passes locally but fails in CI.
Environment differences: tool versions (pin node/java/terraform), OS/arch, case-sensitive filesystem, missing env vars/secrets (secrets not available to PRs from forks), uncommitted local files, cached local dependencies hiding a lockfile mismatch, timezone/locale, parallel test ordering. Reproduce with the same container image as CI.

### Q42. Deployment succeeded in the pipeline but the app is broken in prod.
"Succeeded" often just means `kubectl apply` returned 0. Add `kubectl rollout status --timeout`, post-deploy smoke tests, and health gates; use progressive delivery (Argo Rollouts canary with Prometheus analysis) with auto-rollback. Then: what changed — image tag, config/secret, migrations, feature flags.

### Q43. Flaky tests are blocking merges.
Measure flakiness (retry stats), quarantine known-flaky tests in a non-blocking job with an owner and deadline, fix root causes: shared state between tests, time/order dependency, real network calls, race conditions, insufficient waits. Blanket auto-retry hides real bugs.

### Q44. How do you stop storing cloud keys in CI?
OIDC / workload identity federation: GitHub Actions `id-token: write` + AWS IAM role trust on `token.actions.githubusercontent.com` with a `sub` condition restricted to repo + branch/environment; Azure federated credential on an app registration/managed identity; Azure DevOps workload identity service connections. Short-lived tokens, nothing to leak or rotate.

### Q45. Pipeline fails with "AssumeRoleWithWebIdentity: Not authorized".
Trust policy `sub` claim doesn't match (e.g. `repo:org/repo:ref:refs/heads/main` but job runs in an environment → sub is `repo:org/repo:environment:prod`, or on a PR), `aud` not `sts.amazonaws.com`, OIDC provider missing in that account, workflow missing `permissions: id-token: write`.

### Q46. Where do you put security scanning in a pipeline?
Pre-commit/PR: secrets scan (gitleaks), SAST (Semgrep/CodeQL), SCA/dependency scan, IaC scan (Checkov/tfsec/Trivy config). Build: image scan (Trivy/Grype), SBOM generation (Syft), sign image (cosign keyless). Deploy: admission policy verifying signatures and policies (Kyverno/Gatekeeper). Fail on critical/high with an exception process, not on everything.

### Q47. Same commit deployed twice produced different results.
Non-reproducible build: floating tags (`FROM node:20`, `:latest`), unpinned dependencies (no lockfile), build-time network fetches. Pin base images by digest, use lockfiles, build once and promote the same immutable image digest across environments instead of rebuilding per env.

### Q48. Rollback strategy for a bad release.
Kubernetes: `kubectl rollout undo` or (GitOps) revert the commit and let ArgoCD sync — Git stays the source of truth. Blue/green: switch the Service/LB back. Canary: abort. DB migrations are the hard part: use expand/contract (backward-compatible migrations), so the old version can run against the new schema. Feature flags to kill functionality without redeploying.

### Q49. Self-hosted runners/agents are all busy and jobs queue for 20 minutes.
Check runner pool size and utilization, stuck/hung jobs holding agents, jobs without timeouts, autoscaler (ARC on K8s, VMSS agents) failing to scale (quota, image pull, max limits). Add job `timeout-minutes`, concurrency groups to cancel superseded runs, autoscaling runners.

---

## Cloud (AWS / Azure)

### Q50. EC2 instance in a private subnet can't reach the internet.
Route table: `0.0.0.0/0` → NAT Gateway (not IGW); NAT Gateway itself in a **public** subnet with route to IGW and has an Elastic IP; security group outbound; NACL (stateless — needs ephemeral return ports 1024-65535 inbound); DNS resolution enabled on VPC. For AWS services only, prefer VPC endpoints.

### Q51. Can't SSH/RDP to an instance.
Instance status checks, public IP / route via IGW, SG inbound 22 from your IP, NACL both directions, OS firewall, correct key/user (`ec2-user` vs `ubuntu`), sshd running. Better: don't open 22 — use SSM Session Manager / Azure Bastion; check SSM agent + instance role + endpoint reachability.

### Q52. S3 AccessDenied from an EKS pod.
`aws sts get-caller-identity` inside the pod — usually it's the node role because IRSA/Pod Identity isn't wired. Then IAM simulator, bucket policy explicit denies, KMS key policy for SSE-KMS objects, SCPs, VPC endpoint policy, CloudTrail for the real decision. (See scenario 36.)

### Q53. Website is slow only for users in one region.
Check: CDN edge/POP in that region (CloudFront/Front Door cache hit ratio, origin shield), DNS routing (latency/geo policy sending them to a far region), regional ISP/peering issue (compare synthetic checks from multiple locations, traceroute/mtr), a degraded regional backend (only one region's target group slow), TLS handshake to a distant origin. Use RUM data split by geo to confirm.

### Q54. ALB returns 502 / 503 / 504.
502: target closed connection or bad response — app crash, keep-alive timeout shorter than ALB idle timeout (60s), TLS mismatch to target. 503: no healthy/registered targets — health check path failing, SG blocks ALB → target. 504: target didn't respond within idle timeout — slow app/DB. Read ALB access logs fields `target_status_code` and `elb_status_code`, and target group health reasons.

### Q55. Azure VM can't reach a private endpoint of a PaaS service.
DNS: does the FQDN resolve to the private IP from the VM? Private DNS zone (`privatelink.*`) must be linked to the VNet (or hub with conditional forwarding for on-prem/custom DNS). Then NSG/UDR (forced tunneling to a firewall that blocks it), and service-side `publicNetworkAccess` setting.

### Q56. Suddenly a huge AWS/Azure bill.
Cost Explorer/Cost Management grouped by service, then usage type and resource/tag. Usual suspects: NAT Gateway data processing (traffic to S3/ECR not using VPC endpoints), cross-AZ/inter-region data transfer, forgotten GPU instances/test clusters, unattached volumes/snapshots, log ingestion explosion (CloudWatch/Log Analytics debug logs), EKS extended support. Set budgets + anomaly detection alerts.

### Q57. Lambda / Function times out after deploy.
Placed in a VPC without NAT/endpoint to reach the service it calls, cold start with heavy init, downstream latency, concurrency throttling (`Throttles` metric, reserved concurrency), DB connection exhaustion (use RDS Proxy). Check CloudWatch logs `REQUEST` duration and X-Ray.

### Q58. RDS / Azure SQL connection count maxed out.
Each app pod opens its own pool → pods × pool size > `max_connections`. HPA scaling out makes it worse. Use a connection pooler (RDS Proxy, PgBouncer), cap pool size per pod, find leaking connections (`pg_stat_activity` idle in transaction).

### Q59. "Cannot assume role" between two AWS accounts.
Both sides must allow: the trust policy on the target role must list the source principal (and any `ExternalId`/MFA conditions), and the source principal needs `sts:AssumeRole` on that role ARN. SCPs on either account can deny. Check CloudTrail in the target account for the AssumeRole failure.

### Q60. EKS nodes can't join the cluster.
`aws-auth` ConfigMap / EKS access entries missing the node role, node role missing policies (`AmazonEKSWorkerNodePolicy`, CNI, ECR read), nodes can't reach the API endpoint (private endpoint + no route, SG), wrong bootstrap/user-data (AL2023 uses nodeadm), cluster version skew, subnet out of IPs.

### Q61. Pods on EKS stuck in ContainerCreating with "failed to assign an IP address".
VPC CNI uses real VPC IPs: subnet exhausted or ENI/IP-per-instance limit reached (`maxPods`). Fixes: prefix delegation, larger/secondary CIDR subnets (custom networking), fewer warm IPs (`WARM_IP_TARGET`), bigger instances. Check `aws-node` logs and subnet free IP count.

---

## Linux / Networking

### Q62. Server load is high. Where do you start?
`uptime` vs `nproc`, then `vmstat 1`: high `r` + CPU busy = CPU bound; high `b` + `wa` = IO bound (`iostat -x`); high `st` = VM steal/credits. `top`/`pidstat` for the process, `dmesg -T` for OOM/disk errors. (See scenario 39.)

### Q63. Disk full but `du` doesn't add up.
Deleted files still held open — `lsof +L1`; restart the process or truncate via `/proc/<pid>/fd`. Or data hidden under a mount point. If `df -h` shows free space but writes fail → inodes (`df -i`).

### Q64. "Address already in use" when starting a service.
`ss -tulpn | grep :<port>` to find the owner — old instance not stopped, another service, a container publishing the port. Stop it or change the port. If it's only TIME_WAIT sockets, the app should set `SO_REUSEADDR`.

### Q65. "Too many open files".
Compare `ls /proc/<pid>/fd | wc -l` with `/proc/<pid>/limits`. Growing count = leak (often sockets in CLOSE_WAIT — app not closing). Otherwise raise the limit — for systemd services via `LimitNOFILE=`, not limits.conf; for containers via runtime ulimits.

### Q66. `curl` to a host hangs vs connection refused vs no route — what does each mean?
Refused = packet reached host, nothing listening on that port (or RST from firewall rule). Hangs/timeout = packets dropped — security group, NACL, firewall, wrong route, or service overloaded. No route to host = routing/ARP issue or ICMP unreachable from a firewall. `Could not resolve host` = DNS. Then `nc -zv host port`, `traceroute -T -p 443`, `tcpdump`.

### Q67. Walk me through what happens when you type a URL in the browser.
DNS (browser/OS cache → resolver → root → TLD → authoritative), TCP handshake (or QUIC for HTTP/3), TLS handshake (SNI, cert chain validation), HTTP request through CDN/LB → reverse proxy/ingress → service → app → DB, response, rendering. In an incident, each hop is a place to measure: `curl -w` timings for dns, connect, tls, ttfb.

### Q68. TLS error "certificate has expired" or "unable to get local issuer certificate".
`openssl s_client -connect host:443 -servername host -showcerts`: expired leaf, server not sending the intermediate chain, client trust store outdated (old base image), wrong SNI/cert for that host, clock skew on the client. Automate renewal (cert-manager/ACM) and alert on expiry < 21 days.

### Q69. Intermittent packet loss / timeouts between two services.
`mtr` over time, check retransmits (`ss -ti`, `sar -n ETCP`), MTU mismatch (VPN/overlay/VXLAN — large packets drop, small ones work: `ping -M do -s 1472`), conntrack table full (`dmesg: nf_conntrack: table full`), NAT gateway port exhaustion (ErrorPortAllocation), DNS timeouts masquerading as connection timeouts.

### Q70. A systemd service fails to start after reboot.
`systemctl status`, `journalctl -u svc -b`. Exit 203/EXEC (wrong path/permissions), 217/USER, dependency ordering (needs `network-online.target`, mount not ready), not `enable`d, unit edited without `daemon-reload`, `start request repeated too quickly` → `reset-failed`.

### Q71. A process keeps getting killed with no error in app logs.
`dmesg -T | grep -i kill` — kernel OOM killer. Or cgroup memory limit (container). Or systemd `MemoryMax`/watchdog. Or another tool sending signals (`auditctl` on kill syscall to find the sender).

---

## Observability

### Q72. Alert fired, but the dashboard looks fine.
Check the alert expression vs dashboard query (different `rate` window, aggregation, label filters), evaluation time vs dashboard time range/resolution (dashboards down-sample spikes), `for:` duration, data source (different Prometheus/replica). Alerts should link to the exact query.

### Q73. Prometheus memory/disk is exploding.
High cardinality: a label with unbounded values (user ID, request path with IDs, pod name churn). Find top series with `topk(10, count by (__name__)({__name__=~".+"}))` and the TSDB status page. Fix with relabeling/`metric_relabel_configs` drop, fix instrumentation, shorter retention, remote write to Thanos/Mimir.

### Q74. Prometheus target shows DOWN.
Targets page error: `connection refused` (wrong port/path), `context deadline exceeded` (slow /metrics or NetworkPolicy), 401/403 (auth), TLS. ServiceMonitor label selector doesn't match the Prometheus `serviceMonitorSelector` or the Service's port **name** — the commonest operator mistake.

### Q75. Logs missing from the central logging system for some pods.
Is the agent (Fluent Bit/Vector/AMA) DaemonSet running on that node, its logs for parse/backpressure errors, the app logging to stdout (not a file in the container), multiline/JSON parse failures dropping records, ingestion limits/throttling at the backend, retention/index filters.

### Q76. SLI, SLO, SLA, error budget — explain with an example.
SLI: measured indicator — % of HTTP requests that succeed under 300ms. SLO: internal target — 99.9% over 30 days. SLA: contractual promise with penalties, looser than the SLO (e.g. 99.5%). Error budget: 0.1% of requests (~43 min/month) may fail; if burned, freeze risky releases and spend on reliability. Alert on burn rate (multi-window), not raw error spikes.

### Q77. Latency p50 is fine but p99 is terrible.
Tail latency: GC pauses, CPU throttling, cold caches, a slow dependency on some requests, a single bad pod/node (check per-pod breakdown), retries amplifying, lock contention, noisy neighbour. Use histograms (not averages) and traces to find the slow span.

### Q78. Too many alerts — team ignores pages.
Audit last month's pages: delete non-actionable ones, alert on symptoms (SLO burn rate, user-facing errors) not causes (CPU 80%), route non-urgent to tickets, group/inhibit in Alertmanager, every page has a runbook link and owner.

---

## Incident / Behavioural

### Q79. Production is down. What are your first 5 minutes?
Acknowledge and declare an incident; set roles (incident commander, comms). Assess impact/scope from dashboards. Ask "what changed?" — deploys, config, infra, certs, third-party status. Mitigate first (rollback, failover, scale, feature flag off) before root-causing. Communicate status on a fixed cadence. Keep a timeline.

### Q80. Rollback didn't fix the issue. Now what?
The release wasn't the cause (or something irreversible came with it: DB migration, cache poisoning, queue backlog). Widen the search: infra/config changes in the same window, dependency/provider outages, traffic changes (spike, bot attack), certificate/DNS expiry, data issues. Check whether the rollback actually took effect (image digest running).

### Q81. You made a mistake that caused an outage. How do you handle it?
Say so immediately in the incident channel — speed of mitigation matters more than blame. Help fix it, then write/participate in a blameless postmortem focusing on why the system allowed it (missing guardrail, review, test, policy) and add that guardrail. Interviewers want ownership plus a systemic fix.

### Q82. What goes into a good postmortem?
Summary and impact (duration, users, SLO burn), timeline, root cause and contributing factors (5 whys / no single root cause), what went well/badly in detection and response, action items with owners and dates — prioritized toward prevention and detection. Blameless language, published and tracked to completion.

### Q83. Developer says "it works on my machine" and wants a hotfix pushed straight to prod.
Acknowledge urgency, but the fast path is still the pipeline: a hotfix branch through the same build/tests/scans with an expedited review. If true emergency, use a pre-agreed break-glass process that is audited and followed by a postmortem. Bypassing CI is how a second incident happens.

### Q84. How would you reduce toil for your team?
Measure where time goes (tickets, manual deploys, repetitive alerts), automate the top items (self-service pipelines, IaC modules, auto-remediation for known alerts, runbook automation), eliminate noisy alerts, write docs/golden paths. SRE guideline: keep toil under ~50% of time.

### Q85. Disagreement with a developer team about a release that you think is risky.
Bring data, not opinions: failed tests, missing rollback plan, error budget status. Offer a lower-risk path (canary, feature flag, off-peak window) instead of a flat no. Escalate per agreed policy (error budget policy) if needed. Shows collaboration and that reliability is shared ownership.

### Q86. DevOps vs SRE in one answer.
DevOps is a culture and set of practices breaking down dev/ops silos — automation, CI/CD, shared ownership. SRE is a concrete implementation of it with engineering mechanics: SLOs, error budgets, toil limits, blameless postmortems, on-call. "class SRE implements DevOps."
