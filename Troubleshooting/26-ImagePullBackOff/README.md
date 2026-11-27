# Scenario 26: ErrImagePull / ImagePullBackOff

## Symptom
- `kubectl get pods` shows `ErrImagePull`, then `ImagePullBackOff` (sometimes `InvalidImageName`)
- READY `0/1`, RESTARTS `0`: the container never started, so it never crashed
- A new deployment hangs; old pods keep serving, or nothing serves at all on a fresh install
- Often appears right after: a new tag push, registry migration, node group change, secret rotation, or moving nodes to private subnets

---

## 1. Understand the Architecture

```
Who pulls the image?  NOT the pod. NOT the pod's ServiceAccount token.
  kubelet on the node → CRI (containerd) → registry

  kubelet resolves credentials from, in order:
    1. imagePullSecrets on the pod (or inherited from its ServiceAccount)
    2. kubelet credential provider plugin (ecr-credential-provider on EKS,
       acr-credential-provider on AKS) → uses the NODE identity
    3. anonymous pull

Pull flow:
  resolve tag → GET manifest (or image index for multi-arch)
             → pick platform (linux/amd64, linux/arm64)
             → download layers (ECR layers come from S3!)
             → unpack → create container

ErrImagePull      = the latest pull attempt failed
ImagePullBackOff  = kubelet is waiting before retrying (10s, 20s, 40s ... capped at 5 min)
InvalidImageName  = the reference itself cannot be parsed (e.g. uppercase repo, bad chars)
```

**Key point:** IRSA / EKS Pod Identity / AKS Workload Identity give credentials to the *application inside the pod*. They are **not used for image pulls**. Pulls use the node role (EKS) or kubelet managed identity (AKS), or imagePullSecrets.

---

## 2. Identify the Symptom

```bash
kubectl get pods -n production
# NAME                     READY   STATUS             RESTARTS   AGE
# api-7c9d6b5f4-q2lxk      0/1     ImagePullBackOff   0          4m

kubectl describe pod api-7c9d6b5f4-q2lxk -n production | sed -n '/Events/,$p'
# Warning  Failed   kubelet  Failed to pull image "123456789012.dkr.ecr.eu-west-1.amazonaws.com/api:v2.4.1":
#          rpc error: ... not found
# Warning  Failed   kubelet  Error: ErrImagePull
# Normal   BackOff  kubelet  Back-off pulling image "..."
```

The **exact error string in the event** is the whole diagnosis. Map it:

| Event message contains | Meaning |
|------------------------|---------|
| `not found` / `manifest unknown` | Tag or digest does not exist (typo, CI never pushed, tag deleted by lifecycle policy) |
| `pull access denied` / `repository does not exist or may require authorization` | Wrong repo name, or private repo with no creds (registries return this for both on purpose) |
| `401 Unauthorized` / `no basic auth credentials` | Credentials missing or expired |
| `403 Forbidden` | Credentials valid but no permission (IAM / RBAC / repo policy) |
| `429 Too Many Requests` / `toomanyrequests` | Registry rate limit (classic: Docker Hub) |
| `no matching manifest for linux/arm64` | Multi-arch index has no variant for this node's architecture |
| `dial tcp ... i/o timeout` / `context deadline exceeded` | No network path (egress, NAT, VPC endpoints, firewall, proxy) |
| `x509: certificate signed by unknown authority` | Private registry with an internal CA, or TLS-intercepting proxy |
| `no such host` | DNS cannot resolve the registry (node DNS, private DNS zone for private endpoint) |

---

## 3. Troubleshooting Strategy

### Step 1: Verify the image reference actually exists
**What:** Confirm registry, repo, tag/digest exist exactly as written in the pod spec.
**Why:** The most common cause by far is a wrong tag (CI pushed `v2.4.1-abc123`, manifest says `v2.4.1`).

```bash
kubectl get pod <pod> -n production -o jsonpath='{.spec.containers[*].image}{"\n"}'

# AWS ECR
aws ecr describe-images --repository-name api --image-ids imageTag=v2.4.1
# Azure ACR
az acr repository show-tags --name myacr --repository api --orderby time_desc --top 10
# Any registry, no docker daemon needed
crane manifest myacr.azurecr.io/api:v2.4.1 | jq '.mediaType, .manifests[]?.platform'
```

**What output means:** `ImageNotFoundException` / empty tag list → fix the tag in the manifest/Helm values. If it exists, check ECR lifecycle policies or ACR retention that may have deleted it.

---

### Step 2: Check credentials — which identity is the node using?
**What:** Determine whether the pull uses imagePullSecrets or the node identity.
**Why:** 401/403 means the identity is wrong, missing, or expired.

```bash
# imagePullSecrets on pod or ServiceAccount
kubectl get pod <pod> -n production -o jsonpath='{.spec.imagePullSecrets}'
kubectl get sa <sa-name> -n production -o jsonpath='{.imagePullSecrets}'

# Secret must be in the SAME namespace and of the right type
kubectl get secret regcred -n production -o jsonpath='{.type}'   # kubernetes.io/dockerconfigjson
kubectl get secret regcred -n production -o jsonpath='{.data.\.dockerconfigjson}' | base64 -d | jq '.auths | keys'
# registry hostname in the secret must match the image host exactly
```

**EKS:** node instance role needs `AmazonEC2ContainerRegistryReadOnly` (or the narrower `AmazonEC2ContainerRegistryPullOnly`). Cross-account ECR additionally needs a **repository policy** allowing the node role's account. KMS-encrypted repos need `kms:Decrypt` for the node role.

```bash
aws iam list-attached-role-policies --role-name <node-role>
aws ecr get-repository-policy --repository-name api --registry-id <owner-account>
```

**AKS:** kubelet identity needs `AcrPull` on the registry.

```bash
az aks check-acr -g rg -n aks-prod --acr myacr.azurecr.io     # end-to-end validation from a node
az aks update  -g rg -n aks-prod --attach-acr myacr            # grants AcrPull to kubelet identity
```

**Classic trap:** someone created an imagePullSecret from `aws ecr get-login-password`. That token **expires after 12 hours** — works on deploy day, breaks on the next reschedule.

---

### Step 3: Reproduce the pull on the node itself
**What:** Pull from the node with the same runtime.
**Why:** Separates "Kubernetes config problem" from "node cannot reach/authenticate to registry".

```bash
kubectl get pod <pod> -n production -o wide        # find the node
kubectl debug node/<node> -it --image=busybox:1.36
chroot /host
crictl pull 123456789012.dkr.ecr.eu-west-1.amazonaws.com/api:v2.4.1
nslookup 123456789012.dkr.ecr.eu-west-1.amazonaws.com
journalctl -u kubelet --since "15 min ago" | grep -i -E "pull|credential"
```

**What output means:** `crictl pull` works on the node but the pod fails → problem is in pod spec / pull secret. `crictl pull` also fails → node identity, network or DNS.

---

### Step 4: Check network egress
**What:** Can the node reach the registry endpoints?
**Why:** Private subnets with no NAT, missing VPC endpoints, or firewall rules give timeouts.

```
EKS fully private nodes need VPC endpoints for:
  com.amazonaws.<region>.ecr.api   (interface)
  com.amazonaws.<region>.ecr.dkr   (interface)
  com.amazonaws.<region>.s3        (GATEWAY — ECR layers are stored in S3)
  (+ sts if anything on the node uses it)
  Missing S3 endpoint → manifest fetch succeeds, layer download times out.

AKS with ACR private endpoint:
  privatelink.azurecr.io DNS zone linked to the AKS VNet
  Both <reg>.azurecr.io AND <reg>.<region>.data.azurecr.io must resolve privately
  Egress via Azure Firewall → allow the registry FQDNs / AzureContainerRegistry service tag
```

---

### Step 5: Rate limits and architecture
**What:** Check for 429 and platform mismatch.
**Why:** Both look random — some nodes fail, others don't.

```bash
# Rate limit: Docker Hub counts anonymous pulls per SOURCE IP.
# All nodes behind one NAT gateway share that IP → whole cluster throttled at once.

# Architecture
kubectl get nodes -L kubernetes.io/arch
crane manifest docker.io/library/nginx:1.27 | jq '.manifests[].platform'
```

**Nuance on `exec format error`:** if the image is a **single-arch** manifest (e.g. built only for amd64 on a Mac M-series pushed as arm64), the pull **succeeds** — the container then fails at start with `exec format error` → `CrashLoopBackOff`, not ImagePullBackOff. You only get a pull error (`no matching manifest`) when the image is a multi-arch index lacking your platform.

---

## 4. Root Cause Analysis + Fix

| Root Cause | Evidence | Fix |
|-----------|----------|-----|
| Wrong / missing tag | `not found`, `manifest unknown` | Fix tag; deploy by digest; pin tags as immutable |
| Tag deleted by lifecycle/retention | Tag existed before, now gone | Exclude deployed tags from lifecycle rules |
| imagePullSecret missing / wrong namespace | 401, secret not in pod's namespace | Create secret per namespace or attach to SA |
| Expired static ECR token in secret | Worked ~12h then 401 | Remove secret; use node role / credential provider |
| Node role / kubelet identity lacks pull rights | 403, `check-acr` fails | Attach ECR read policy / `--attach-acr` (AcrPull) |
| Cross-account ECR | 403 from another account | Repository policy + node role permissions |
| Docker Hub rate limit | `429 toomanyrequests` | Authenticated pulls, ECR pull-through cache / ACR cache rules, mirror images |
| Arch mismatch | `no matching manifest for linux/arm64` | `docker buildx --platform linux/amd64,linux/arm64`, or nodeSelector on arch |
| No egress / missing VPC endpoint | `i/o timeout` | NAT, ecr.api + ecr.dkr + S3 gateway endpoints, firewall rules |
| Private DNS not linked | `no such host` | Link privatelink zone to VNet; fix CoreDNS/node DNS forwarding |
| Internal CA | `x509 unknown authority` | Add CA to node trust store / containerd `hosts.toml` |

---

## 5. Fix Commands

```bash
# Correct the image
kubectl set image deployment/api api=123456789012.dkr.ecr.eu-west-1.amazonaws.com/api:v2.4.1-abc123 -n production

# Create a pull secret and attach to the ServiceAccount (all pods using the SA inherit it)
kubectl create secret docker-registry regcred -n production \
  --docker-server=registry.example.com --docker-username=bot --docker-password="$TOKEN"
kubectl patch serviceaccount default -n production \
  -p '{"imagePullSecrets":[{"name":"regcred"}]}'

# EKS: grant node role pull rights
aws iam attach-role-policy --role-name <node-role> \
  --policy-arn arn:aws:iam::aws:policy/AmazonEC2ContainerRegistryReadOnly

# ECR pull-through cache for Docker Hub
aws ecr create-pull-through-cache-rule --ecr-repository-prefix dockerhub \
  --upstream-registry-url registry-1.docker.io --credential-arn <secretsmanager-arn>

# AKS: attach ACR, validate
az aks update -g rg -n aks-prod --attach-acr myacr
az aks check-acr -g rg -n aks-prod --acr myacr.azurecr.io

# Force immediate retry after fixing creds (skip the 5-min backoff)
kubectl delete pod <pod> -n production
```

---

## 6. Prevention

| Measure | What it prevents |
|---------|-----------------|
| Deploy by digest (`@sha256:...`) or immutable tags (ECR `IMMUTABLE`) | Tag drift, "it changed under us" |
| CI verifies the image exists before updating GitOps repo | Typos / unpushed tags reaching the cluster |
| Mirror all public base images into ECR/ACR (pull-through cache) | Docker Hub 429, upstream outages |
| Node identity for pulls, never static registry tokens | 12h ECR token expiry, leaked creds |
| Multi-arch builds with `buildx` in CI | Graviton / arm64 node pool failures |
| Admission policy (Kyverno/Gatekeeper): only allowed registries | Pulls from random public registries |
| Pre-pull critical images (DaemonSet / AMI bake) for fast scale-out | Slow cold starts, registry dependency during incidents |

---

## Interview Answer

**Q: "Pods are stuck in ImagePullBackOff — walk me through it."**

> "ImagePullBackOff just means kubelet failed to pull and is backing off, so I go straight to `kubectl describe pod` and read the exact event message — it tells me which class of problem it is. 'not found' or 'manifest unknown' means the tag doesn't exist, so I check the registry and the CI output. 401 or 403 is credentials: I check whether the pod uses imagePullSecrets — in the right namespace, with the matching registry hostname — or relies on the node identity, which on EKS is the node IAM role and on AKS is the kubelet managed identity with AcrPull. 429 is rate limiting, usually Docker Hub behind a shared NAT IP. Timeouts mean networking — on private EKS nodes I check the ecr.api, ecr.dkr and the S3 gateway endpoint. To split Kubernetes config from node problems I run `crictl pull` on the node via `kubectl debug node`. Long-term: deploy by digest, mirror public images, and verify images exist in CI before promoting."

**Q: "We gave the pod an IRSA role with ECR read permissions and it still can't pull. Why?"**

> "Because the pod doesn't pull its own image — kubelet does, before any container exists, so the pod's IRSA or Pod Identity credentials are never involved. On EKS kubelet uses the ecr-credential-provider with the node instance role, so the permission has to be on the node role, plus a repository policy if the repo is in another account. Same on AKS: Workload Identity is for the app; pulls use the kubelet identity. The only per-pod pull mechanism is imagePullSecrets."

**Q (hard follow-up): "It pulls fine on some nodes and fails on others. What are the candidates?"**

> "Things that differ per node: architecture — a mixed amd64/arm64 node pool with an image missing one platform; node group IAM role — a newer node group created without the ECR policy; subnet — one node group in private subnets without endpoints or NAT; cached images — with `IfNotPresent`, older nodes already have the image cached and never contact the registry, so they hide a broken credential that new nodes expose. And rate limits that kick in mid-scale-out. I'd compare `kubectl get nodes -L kubernetes.io/arch,eks.amazonaws.com/nodegroup,topology.kubernetes.io/zone` between failing and working nodes."
