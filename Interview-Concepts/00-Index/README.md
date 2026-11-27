# DevOps Interview Concepts — Theory Question Bank

This is the "what is X / explain Y / difference between A and B" half of interview prep.
For "something is broken, how do you debug it" questions, see [../../Troubleshooting/00-Index](../../Troubleshooting/00-Index/).

## How Each File Is Structured

```
### Q<n>. Question
**Level:** Basic | Intermediate | Advanced
**Bold one-liner**  ← say this FIRST in the interview (10 seconds)
Explanation + example/command/YAML  ← expand only if they want depth
> Follow-up trap  ← what the interviewer asks next; be ready for it
```

## Topics

| # | Topic | Covers | File |
|---|-------|--------|------|
| 01 | Linux | boot, systemd, processes, signals, permissions, inodes, memory, cgroups/namespaces | [01-Linux](../01-Linux/) |
| 02 | Networking | OSI, TCP/UDP, DNS, TLS, CIDR, load balancers, "what happens when you type a URL" | [02-Networking](../02-Networking/) |
| 03 | Git | internals, merge vs rebase, reset vs revert, reflog, branching strategies, leaked secrets | [03-Git](../03-Git/) |
| 04 | Scripting (Bash / Python) | bash essentials, set -euo pipefail, boto3, "write a script that..." | [04-Scripting](../04-Scripting-Bash-Python/) |
| 05 | Docker | images, layers, Dockerfile, CMD vs ENTRYPOINT, multi-stage, networking, CLI cheat sheet | [05-Docker](../05-Docker/) |
| 06 | Kubernetes Core | architecture, Pod/Deployment/StatefulSet/Service, probes, requests/limits, storage | [06-Kubernetes-Core](../06-Kubernetes-Core/) |
| 07 | Kubernetes Advanced | scheduling, HPA/Karpenter, RBAC, NetworkPolicy, CNI, operators, etcd, upgrades | [07-Kubernetes-Advanced](../07-Kubernetes-Advanced/) |
| 08 | Helm | charts, values precedence, hooks, rollback, Helm vs Kustomize | [08-Helm](../08-Helm/) |
| 09 | GitOps / ArgoCD | pull vs push, sync policies, waves, app-of-apps, secrets in GitOps | [09-GitOps-ArgoCD](../09-GitOps-ArgoCD/) |
| 10 | Service Mesh / Istio | Envoy, istiod, ambient, mTLS, VirtualService/DestinationRule | [10-Service-Mesh-Istio](../10-Service-Mesh-Istio/) |
| 11 | **Terraform** (most asked) | state, locking, backends, import/moved/removed, drift, modules, for_each | [11-Terraform](../11-Terraform/) |
| 12 | Ansible | inventory, idempotency, roles, vault, rolling updates | [12-Ansible](../12-Ansible/) |
| 13 | CI/CD | GitHub Actions, Azure DevOps, Jenkins, OIDC, DevSecOps stages, pipeline design | [13-CICD](../13-CICD/) |
| 14 | AWS | IAM, VPC, EC2, ELB, S3, RDS, EKS, DR strategies, 3-tier design | [14-AWS](../14-AWS/) |
| 15 | Azure | Entra ID, managed identity, VNet, AKS, Key Vault, Front Door, AWS↔Azure mapping | [15-Azure](../15-Azure/) |
| 16 | Monitoring & Observability | Prometheus, PromQL, Alertmanager, Grafana, Loki, OpenTelemetry | [16-Monitoring](../16-Monitoring-Observability/) |
| 17 | DevSecOps & Security | SAST/DAST/SCA, supply chain, secrets mgmt, K8s security, zero trust | [17-DevSecOps](../17-DevSecOps-Security/) |
| 18 | SRE, Deployments & Architecture | SLO/error budgets, deployment strategies, HA/DR, system design, behavioural | [18-SRE](../18-SRE-Deployments-Architecture/) |

## Most-Asked in 2026 (Prioritise These First)

Collected from 2026 interview write-ups (LinkedIn posts, prep reels, GitHub question banks, prep blogs):

1. What is the Terraform state file, why remote state + locking, what if two people apply at once? → [11](../11-Terraform/)
2. Terraform drift, `import` block, `moved` block, `removed` block, apply failed halfway → [11](../11-Terraform/)
3. count vs for_each and the index-shift problem → [11](../11-Terraform/)
4. CMD vs ENTRYPOINT vs RUN; multi-stage builds; why non-root containers → [05](../05-Docker/)
5. Kubernetes architecture + what happens on `kubectl apply` → [06](../06-Kubernetes-Core/)
6. Probes: startup vs liveness vs readiness, which runs first → [06](../06-Kubernetes-Core/)
7. Requests vs limits, QoS classes, OOMKilled → [06](../06-Kubernetes-Core/)
8. Deployment vs StatefulSet vs DaemonSet; Service types → [06](../06-Kubernetes-Core/)
9. Pod stuck Pending — scheduling (taints, affinity, quotas, PVC zone) → [07](../07-Kubernetes-Advanced/)
10. HPA not scaling while CPU is high → [07](../07-Kubernetes-Advanced/)
11. OIDC / workload identity in pipelines instead of static keys → [13](../13-CICD/)
12. Security scanning stages in CI/CD; SBOM, image signing → [13](../13-CICD/), [17](../17-DevSecOps-Security/)
13. Secret committed to GitHub — what do you do? → [03](../03-Git/), [17](../17-DevSecOps-Security/)
14. Terraform-managed infra vs ArgoCD-managed manifests — who owns what? → [09](../09-GitOps-ArgoCD/)
15. SLI/SLO/SLA, error budgets, DevOps vs SRE → [18](../18-SRE-Deployments-Architecture/)
16. Blue-green vs canary vs rolling; safe rollback → [18](../18-SRE-Deployments-Architecture/)
17. SG vs NACL; IAM policy evaluation; IRSA / Pod Identity → [14](../14-AWS/)
18. Managed identity vs service principal; Private Endpoint vs Service Endpoint → [15](../15-Azure/)
19. rate vs irate vs increase; histogram_quantile → [16](../16-Monitoring-Observability/)
20. Design CI/CD for microservices end-to-end → [13](../13-CICD/), [18](../18-SRE-Deployments-Architecture/)

## Prep Plan (2 weeks)

| Days | Focus |
|------|-------|
| 1-2 | Linux, Networking, Git (fundamentals interviewers use to judge you fast) |
| 3-4 | Docker + Kubernetes Core |
| 5-6 | Terraform (go deep, it's the most asked) |
| 7 | Kubernetes Advanced + Helm |
| 8 | CI/CD + DevSecOps |
| 9-10 | AWS + Azure |
| 11 | Monitoring + SRE + ArgoCD + Istio |
| 12-13 | Troubleshooting scenarios 01-41 out loud |
| 14 | Rapid-fire file + behavioural stories |

**Rule:** For each question, say the bold one-liner out loud without looking. If you can't, mark it and come back.
