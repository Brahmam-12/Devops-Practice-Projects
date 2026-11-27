# DevOps Troubleshooting — 40 Production Scenarios + Rapid-Fire

## How to Use This

Every scenario follows the same four-step framework:

```
1. Understand the Architecture   → How does the request flow? Which components?
2. Identify the Symptom          → What is broken? What does the user see?
3. Troubleshooting Strategy      → What do we check? Why? What command? What output?
4. Root Cause Analysis           → Confirm cause → Fix → Prevent
```

Every check answers three questions:
- **What** are you checking?
- **Why** are you checking it?
- **What conclusion** can you draw from the output?

---

## The Scenarios

| # | Scenario | Category | File |
|---|----------|----------|------|
| 01 | Website down after deployment | Deployment | [01-Website-Down](../01-Website-Down-After-Deployment/) |
| 02 | Pod CrashLoopBackOff | Kubernetes | [02-CrashLoopBackOff](../02-Pod-CrashLoopBackOff/) |
| 03 | Health check failures | Networking | [03-Health-Check-Failures](../03-Health-Check-Failures/) |
| 04 | 502/503/504 errors | Networking | [04-502-503-504-Errors](../04-502-503-504-Errors/) |
| 05 | SSL/TLS certificate issues | Security | [05-SSL-TLS-Issues](../05-SSL-TLS-Certificate-Issues/) |
| 06 | DNS resolution failures | Networking | [06-DNS-Failures](../06-DNS-Resolution-Failures/) |
| 07 | High CPU or memory usage | Performance | [07-High-CPU-Memory](../07-High-CPU-Memory-Usage/) |
| 08 | OOMKilled pods | Kubernetes | [08-OOMKilled](../08-OOMKilled-Pods/) |
| 09 | Persistent Volume issues | Kubernetes | [09-PV-Issues](../09-Persistent-Volume-Issues/) |
| 10 | CI/CD pipeline failures | CI/CD | [10-CICD-Failures](../10-CICD-Pipeline-Failures/) |
| 11 | Docker image build failures | Docker | [11-Docker-Build-Failures](../11-Docker-Image-Build-Failures/) |
| 12 | Terraform state conflicts | IaC | [12-Terraform-State](../12-Terraform-State-Conflicts/) |
| 13 | Node NotReady | Kubernetes | [13-Node-NotReady](../13-Node-NotReady/) |
| 14 | Autoscaling not working | Scaling | [14-Autoscaling-Issues](../14-Autoscaling-Not-Working/) |
| 15 | Database connectivity failures | Database | [15-DB-Connectivity](../15-Database-Connectivity-Failures/) |
| 16 | Secret and ConfigMap issues | Kubernetes | [16-Secrets-ConfigMap](../16-Secret-ConfigMap-Issues/) |
| 17 | Networking and CNI problems | Networking | [17-CNI-Problems](../17-Networking-CNI-Problems/) |
| 18 | Ingress troubleshooting | Kubernetes | [18-Ingress](../18-Ingress-Troubleshooting/) |
| 19 | IAM/RBAC permission issues | Security | [19-IAM-RBAC](../19-IAM-RBAC-Permission-Issues/) |
| 20 | Monitoring and alert investigations | Observability | [20-Monitoring-Alerts](../20-Monitoring-Alert-Investigations/) |
| 21 | Disaster recovery and backups | DR | [21-Disaster-Recovery](../21-Disaster-Recovery-Backups/) |
| 22 | Blue-Green deployments | Deployment | [22-Blue-Green](../22-Blue-Green-Deployments/) |
| 23 | Canary deployments | Deployment | [23-Canary](../23-Canary-Deployments/) |
| 24 | Multi-region failover | DR | [24-Multi-Region-Failover](../24-Multi-Region-Failover/) |
| 25 | Complete end-to-end production outage | Incident | [25-Production-Outage](../25-Production-Outage-Investigation/) |
| 26 | ImagePullBackOff / ErrImagePull | Kubernetes | [26-ImagePullBackOff](../26-ImagePullBackOff/) |
| 27 | Pod Pending / Unschedulable | Kubernetes | [27-Pod-Pending](../27-Pod-Pending-Unschedulable/) |
| 28 | Service has no endpoints | Kubernetes | [28-Service-No-Endpoints](../28-Service-No-Endpoints/) |
| 29 | Rollout stuck / ProgressDeadlineExceeded | Deployment | [29-Rollout-Stuck](../29-Rollout-Stuck/) |
| 30 | Node DiskPressure and evicted pods | Kubernetes | [30-DiskPressure](../30-Node-DiskPressure-Evictions/) |
| 31 | High latency / slow application | Performance | [31-High-Latency](../31-High-Latency-Slow-App/) |
| 32 | Helm release failures | Kubernetes | [32-Helm-Failures](../32-Helm-Release-Failures/) |
| 33 | ArgoCD / GitOps sync issues | GitOps | [33-ArgoCD-Sync](../33-ArgoCD-GitOps-Sync-Issues/) |
| 34 | Terraform drift and unexpected destroy | IaC | [34-Terraform-Drift](../34-Terraform-Drift-Unexpected-Destroy/) |
| 35 | VM unreachable (SSH / SG / NACL / routes) | Cloud Networking | [35-VM-Unreachable](../35-VM-Unreachable-SSH-Network/) |
| 36 | S3 / Blob storage Access Denied | Security | [36-Storage-Access-Denied](../36-Cloud-Storage-Access-Denied/) |
| 37 | Service mesh / Istio mTLS failures | Networking | [37-Istio-mTLS](../37-Service-Mesh-mTLS-Failures/) |
| 38 | CronJob / Job failures | Kubernetes | [38-CronJob-Job](../38-CronJob-Job-Failures/) |
| 39 | Linux server troubleshooting | Linux | [39-Linux-Server](../39-Linux-Server-Troubleshooting/) |
| 40 | Cluster upgrade failures (EKS/AKS) | Kubernetes | [40-Cluster-Upgrade](../40-Cluster-Upgrade-Failures/) |
| 41 | **Rapid-fire: 80+ short scenario questions** | All | [41-Rapid-Fire](../41-Rapid-Fire-Scenarios/) |

---

## Troubleshooting Mindset

```
NEVER do this:                      ALWAYS do this:
────────────────────────────────    ──────────────────────────────────────────
Randomly restart pods/services      Collect evidence first, then act
Assume the problem                  Confirm with data (logs, metrics, events)
Fix without understanding why       Understand root cause before applying fix
Skip documentation                  Note everything you checked and found
Guess the solution                  Follow the signal: logs → metrics → traces
```

## Interview Tip

When asked "how would you debug X", answer in this pattern:

```
"First I would understand the request flow to know which components are involved.
 Then I would look at [first signal] because [reason].
 If that's healthy, I would check [next signal] because [reason].
 If I see [specific output], that tells me [conclusion].
 The most common root causes I've seen are [A], [B], [C].
 To prevent this I would [prevention measure]."
```

---

## Theory / Concepts

For "what is X" questions (Terraform state, Docker commands, K8s objects, etc.) see [Interview-Concepts](../../Interview-Concepts/00-Index/).
