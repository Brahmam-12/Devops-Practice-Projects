# Scenario 36: Cloud Storage Access Denied (S3 403 / Azure Blob 403)

## Symptom
- App logs: `An error occurred (AccessDenied) when calling the GetObject operation: Access Denied`
- `aws s3 cp` works from your laptop but fails from the EKS pod / Lambda / EC2
- Azure: `AuthorizationPermissionMismatch` / `AuthorizationFailure` / `This request is not authorized to perform this operation` (HTTP 403)
- Worked yesterday, broke after a "harmless" change (new KMS key, new SCP, storage firewall enabled, SAS rotated)

---

## 1. Understand the Architecture

```
AWS S3 request evaluation (all must allow, ANY explicit Deny wins):

  Request ──► Organizations SCP / RCP ──► Permission boundary ──► Session policy
          ──► Identity policy (IAM role/user)  ┐
          ──► Resource policy (bucket policy)  ┘  same account: either can allow
                                                  cross-account: BOTH must allow
          ──► Block Public Access (overrides public grants)
          ──► S3 Object Ownership / ACLs (legacy; disabled by default since 2023)
          ──► KMS key policy (SSE-KMS objects need kms:Decrypt / GenerateDataKey)
          ──► VPC endpoint policy (if traffic goes via a gateway/interface endpoint)

Key rule: Explicit DENY anywhere  >  Allow  >  implicit deny (default)
```

```
Azure Blob request evaluation:

  Control plane (ARM: management.azure.com)       Data plane (<acct>.blob.core.windows.net)
    "Owner", "Contributor"                          "Storage Blob Data Reader/Contributor/Owner"
    create account, list keys                       read/write blobs

  Contributor can list ACCOUNT KEYS (then use them) but with Entra ID auth
  it CANNOT read blobs → classic 403 AuthorizationPermissionMismatch

  Auth methods: Entra ID (RBAC + optional ABAC conditions) | Shared Key | SAS (account/service/user-delegation)
  Network layer: storage firewall, private endpoint, "public network access: Disabled"
```

---

## 2. Identify the Failure

```bash
# AWS: WHO am I really? (the #1 cause — the pod is not using the role you think)
aws sts get-caller-identity
kubectl exec -it <pod> -- aws sts get-caller-identity
# Expect: arn:aws:sts::<acct>:assumed-role/my-app-role/...
# If you see the NODE instance role → IRSA / Pod Identity not working

# Is the denial explicit or implicit? Newer S3 error messages tell you:
# "...is not authorized to perform: s3:GetObject ... because no identity-based policy allows"
# "...with an explicit deny in a service control policy"
# "...with an explicit deny in a resource-based policy"

# Azure: which identity and which error code?
az account show
# AuthorizationPermissionMismatch  → RBAC: identity authenticated but no data role
# AuthorizationFailure              → often network (firewall/private endpoint) or SAS
# AuthenticationFailed              → SAS signature/expiry/clock skew
```

---

## 3. Troubleshooting Strategy

### Step 1: Confirm the caller identity

**Why:** Most "policy is correct but still denied" cases are the wrong principal.

```bash
# EKS IRSA: SA annotation + projected token present?
kubectl get sa my-app -n prod -o yaml | grep eks.amazonaws.com/role-arn
kubectl exec <pod> -- env | grep -E 'AWS_ROLE_ARN|AWS_WEB_IDENTITY_TOKEN_FILE'

# EKS Pod Identity: association exists + agent running?
aws eks list-pod-identity-associations --cluster-name prod
kubectl get ds eks-pod-identity-agent -n kube-system
kubectl exec <pod> -- env | grep AWS_CONTAINER_CREDENTIALS_FULL_URI
```
**Output meaning:** No env vars → pod started before annotation/association (restart it), or wrong SA name. IRSA role trust policy must match `system:serviceaccount:<ns>:<sa>` and the cluster OIDC issuer exactly. Old SDKs that don't support web identity silently fall back to the node role.

---

### Step 2: Simulate the IAM decision

**Why:** Separates identity-policy problems from resource/KMS/SCP problems.

```bash
aws iam simulate-principal-policy \
  --policy-source-arn arn:aws:iam::111122223333:role/my-app-role \
  --action-names s3:GetObject \
  --resource-arns arn:aws:s3:::my-bucket/data/file.json
# EvalDecision: allowed | implicitDeny | explicitDeny
```
**Output meaning:** `implicitDeny` → identity policy lacks the action or the ARN is wrong (classic: `arn:aws:s3:::my-bucket` for ListBucket vs `arn:aws:s3:::my-bucket/*` for GetObject). The simulator does NOT fully evaluate SCPs from other accounts, bucket policies in other accounts, or KMS — "allowed" here doesn't end the investigation.

---

### Step 3: Read the bucket policy for explicit denies

```bash
aws s3api get-bucket-policy --bucket my-bucket --query Policy --output text | jq .
aws s3api get-public-access-block --bucket my-bucket
aws s3api get-bucket-ownership-controls --bucket my-bucket
```
Common deny traps:
```json
{"Effect":"Deny","Principal":"*","Action":"s3:*",
 "Condition":{"StringNotEquals":{"aws:SourceVpce":"vpce-0abc"}}}
```
→ Blocks everyone not coming through that VPC endpoint — including the console and CI runners. Also `aws:SecureTransport=false` denies, `s3:x-amz-server-side-encryption` required-header denies on PutObject.

---

### Step 4: Check KMS (SSE-KMS)

**Why:** S3 returns `AccessDenied` even when the real denial is on the KMS key.

```bash
aws s3api head-object --bucket my-bucket --key data/file.json \
  --query '{SSE:ServerSideEncryption,Key:SSEKMSKeyId}'
aws kms get-key-policy --key-id <key-id> --policy-name default
```
**Output meaning:** Caller needs `kms:Decrypt` (read) and `kms:GenerateDataKey` (write) in BOTH its IAM policy and the key policy (if the key policy doesn't delegate to IAM via the root principal statement). Cross-account with the AWS-managed `aws/s3` key is impossible — use a customer-managed key.

---

### Step 5: Check SCPs / RCPs, VPC endpoint policy, permission boundaries

```bash
aws organizations list-policies-for-target --target-id <account-id> --filter SERVICE_CONTROL_POLICY
aws ec2 describe-vpc-endpoints --filters Name=service-name,Values=com.amazonaws.us-east-1.s3 \
  --query 'VpcEndpoints[].PolicyDocument'
aws iam get-role --role-name my-app-role --query Role.PermissionsBoundary
```
**Output meaning:** Region-restriction SCPs (`aws:RequestedRegion`) and data-perimeter RCPs (`aws:ResourceOrgID`) produce explicit denies that look identical in app logs.

---

### Step 6: Use CloudTrail to see the actual decision

```bash
# Management events (bucket-level) are on by default; object-level GetObject needs data events enabled
aws cloudtrail lookup-events --lookup-attributes AttributeKey=EventName,AttributeValue=GetObject \
  --max-results 5
# Fields to read: userIdentity.arn, errorCode, errorMessage, sourceIPAddress, vpcEndpointId
```
Also: IAM Access Analyzer, and S3 server access logs show `AccessDenied` with the requester.

---

### Step 7 (Azure): RBAC data-plane, SAS, network

```bash
# Role assignments on the account/container for the identity
az role assignment list --assignee <principal-id> --all -o table \
  --query "[?contains(scope,'storageAccounts')].{role:roleDefinitionName,scope:scope}"

# Test with Entra auth explicitly (not keys)
az storage blob list --account-name mystg -c data --auth-mode login

# Network
az storage account show -n mystg --query "{public:publicNetworkAccess,rules:networkRules}"
nslookup mystg.blob.core.windows.net   # from inside the VNet/pod: should resolve to privatelink 10.x IP

# Managed identity on AKS: Workload Identity federated credential
az identity federated-credential list --identity-name app-mi -g rg
kubectl get sa my-app -o yaml | grep azure.workload.identity/client-id
```
**Output meaning:** Only `Contributor`/`Owner` → add `Storage Blob Data Reader/Contributor`. RBAC changes can take up to ~10 minutes to propagate. SAS: check `se=` (expiry), `sp=` (permissions), `sr=` (scope), `sip=` (IP range), and clock skew; a user-delegation SAS dies when its delegation key expires (max 7 days). Public IP DNS answer from inside the VNet → private DNS zone `privatelink.blob.core.windows.net` not linked.

---

## 4. Root Cause Analysis

| Root Cause | Evidence | Fix |
|-----------|----------|-----|
| Pod using node role, not IRSA/Pod Identity | `get-caller-identity` shows node role | Fix SA annotation/association, restart pod, upgrade SDK |
| IRSA trust policy mismatch | `AssumeRoleWithWebIdentity` denied in CloudTrail | Fix `sub`/`aud` condition and OIDC provider |
| Wrong resource ARN | simulator implicitDeny on `/*` | Bucket ARN for ListBucket, `bucket/*` for objects |
| Explicit deny in bucket policy | error says "explicit deny in resource-based policy" | Fix `aws:SourceVpce`/`SourceIp` conditions |
| KMS key policy missing caller | object has SSE-KMS key, CloudTrail kms Decrypt denied | Add principal to key policy + IAM `kms:Decrypt` |
| SCP / RCP deny | "explicit deny in a service control policy" | Adjust SCP or use allowed region/org |
| Cross-account, only one side allows | works in-account only | Both bucket policy and IAM policy must allow |
| Object owned by another account (ACLs) | uploader's objects unreadable | Object Ownership = BucketOwnerEnforced |
| Azure: control-plane role only | `AuthorizationPermissionMismatch` | Assign Storage Blob Data role |
| Azure: SAS expired / wrong perms | `AuthenticationFailed`, `se=` in past | Regenerate; prefer user-delegation SAS or MI |
| Azure: firewall / private endpoint | `AuthorizationFailure`, public IP resolved | Add VNet rule / fix private DNS zone link |

---

## 5. Fix Commands

```bash
# AWS: annotate SA for IRSA and restart
kubectl annotate sa my-app -n prod \
  eks.amazonaws.com/role-arn=arn:aws:iam::111122223333:role/my-app-role --overwrite
kubectl rollout restart deploy/my-app -n prod

# AWS: Pod Identity association
aws eks create-pod-identity-association --cluster-name prod \
  --namespace prod --service-account my-app \
  --role-arn arn:aws:iam::111122223333:role/my-app-role

# AWS: enforce bucket-owner ownership (disables ACLs)
aws s3api put-bucket-ownership-controls --bucket my-bucket \
  --ownership-controls 'Rules=[{ObjectOwnership=BucketOwnerEnforced}]'

# Azure: data-plane role at container scope (least privilege)
az role assignment create --assignee <mi-principal-id> \
  --role "Storage Blob Data Reader" \
  --scope "/subscriptions/<sub>/resourceGroups/rg/providers/Microsoft.Storage/storageAccounts/mystg/blobServices/default/containers/data"
```

---

## Prevention
- Use workload identity (IRSA/Pod Identity, AKS Workload Identity) — never static keys; disable Shared Key auth on Azure storage (`allowSharedKeyAccess=false`).
- Manage bucket policies, key policies and role assignments in Terraform together, so a KMS change ships with its key-policy grant.
- Policy-as-code checks (Checkov/tfsec, IAM Access Analyzer policy validation) in CI.
- Enable S3 data events / Azure storage diagnostic logs for critical buckets so a 403 is diagnosable after the fact.
- Test from inside the workload (`get-caller-identity`, `az login --identity`) as part of smoke tests.

---

## Interview Answer

**Q: "A pod on EKS gets AccessDenied reading from S3, but the IAM policy looks correct. Walk me through it."**

> "First I prove who the caller is: `aws sts get-caller-identity` from inside the pod. Half the time it's the node instance role because the service account annotation or Pod Identity association is missing, the pod wasn't restarted, or the SDK is too old for web identity. If the role is right I run the IAM policy simulator against the exact object ARN — that catches bucket vs `bucket/*` ARN mistakes. If IAM says allowed, I move outward: bucket policy for explicit denies (VPC endpoint or SourceIp conditions), SCPs and RCPs, the VPC endpoint policy, and then KMS — if the object is SSE-KMS, the role needs `kms:Decrypt` and the key policy must allow it, and S3 still reports it as AccessDenied. Finally CloudTrail tells me the real principal and whether it was an explicit or implicit deny."

**Q: "Cross-account: account B's role can read the bucket in account A, but gets AccessDenied on some objects only. Why?"** (hard follow-up)

> "Two likely causes. One, those objects are encrypted with a KMS key whose key policy doesn't trust account B — or they use the AWS-managed `aws/s3` key, which can't be shared cross-account at all. Two, legacy ACL ownership: objects uploaded by a third account before BucketOwnerEnforced remain owned by the uploader, so the bucket policy doesn't grant access to them. I'd check `head-object` for the KMS key ID and the object owner, switch to a customer-managed key with a cross-account grant, and set Object Ownership to BucketOwnerEnforced."

**Q: "Azure: the AKS app's managed identity has Contributor on the storage account and still gets 403. Why?"**

> "Contributor is a control-plane role — it can manage the account and list keys but grants no data-plane permissions under Entra ID auth. The identity needs `Storage Blob Data Reader` or `Contributor`, ideally scoped to the container. If the role is right, I check propagation time, then the network: storage firewall or `publicNetworkAccess=Disabled` with a private endpoint whose private DNS zone isn't linked to the AKS VNet, which gives `AuthorizationFailure` rather than a permission mismatch."
