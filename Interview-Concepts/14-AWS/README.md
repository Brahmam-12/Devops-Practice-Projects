# AWS — Interview Concepts

**How to use:** Read the bold one-liner first and say it out loud as your opening sentence in the interview. Then use the explanation to go deeper, and rehearse the follow-up trap, because that is where interviewers separate "used the console" from "has run production on AWS".

## Table of Contents

1. [Global Infrastructure](#1-global-infrastructure) — Q1–Q4
2. [IAM, STS, Organizations Guardrails & Workload Identity](#2-iam-sts-organizations-guardrails--workload-identity) — Q5–Q21
3. [VPC Networking](#3-vpc-networking) — Q22–Q38
4. [EC2, AMIs, EBS & Auto Scaling](#4-ec2-amis-ebs--auto-scaling) — Q39–Q50
5. [Elastic Load Balancing](#5-elastic-load-balancing) — Q51–Q55
6. [Route 53](#6-route-53) — Q56–Q58
7. [S3](#7-s3) — Q59–Q68
8. [Databases & Caching](#8-databases--caching) — Q69–Q76
9. [Serverless & Containers (Lambda, ECS, EKS, Fargate, ECR)](#9-serverless--containers) — Q77–Q83
10. [Observability, Audit & Governance](#10-observability-audit--governance) — Q84–Q87
11. [Security Services (KMS, Secrets, WAF, Shield)](#11-security-services) — Q88–Q92
12. [Messaging & Streaming](#12-messaging--streaming) — Q93–Q95
13. [Edge: CloudFront](#13-edge-cloudfront) — Q96
14. [Architecture, DR, Cost & Multi-Account](#14-architecture-dr-cost--multi-account) — Q97–Q104

---

## 1. Global Infrastructure

### Q1. What is the difference between a Region, an Availability Zone, and an Edge Location?
**Level:** Basic

**A Region is an isolated geographic area containing multiple AZs; an AZ is one or more physically separate data centers with independent power/cooling/networking, connected to the other AZs in the Region by low-latency links; an Edge Location is a CloudFront/Route 53/Global Accelerator point of presence close to users.**

| Concept | Scope | Failure isolation | Used by |
|---|---|---|---|
| Region | e.g. `eu-west-1` | Full (separate control plane) | Almost every service |
| AZ | e.g. `eu-west-1a` | Power, cooling, network | Subnets, EC2, EBS, RDS Multi-AZ |
| Local Zone | Metro extension of a Region | Single location | Low-latency EC2/EBS near users |
| Wavelength Zone | Inside telco 5G network | — | Ultra-low-latency mobile |
| Edge location / PoP | Hundreds worldwide | — | CloudFront, Route 53, Shield, Global Accelerator |

```bash
aws ec2 describe-availability-zones --region eu-west-1 \
  --query 'AvailabilityZones[].[ZoneName,ZoneId]' --output table
```

> **Follow-up trap:** "Is `us-east-1a` in my account the same physical AZ as `us-east-1a` in yours?" — Not necessarily. Names are mapped per account; use the **AZ ID** (`use1-az1`) when coordinating cross-account (e.g. shared subnets via RAM, PrivateLink endpoint placement).

### Q2. How do you choose a Region?
**Level:** Basic

**Pick by compliance/data residency first, then latency to users, then service/feature availability, then cost.**

- **Compliance:** data sovereignty laws may force a country/Region (and sovereign offerings like the AWS European Sovereign Cloud).
- **Latency:** closest to users; measure, don't guess.
- **Service availability:** new services/instance types land in some Regions first.
- **Cost:** prices differ per Region; data transfer between Regions is charged.

> **Follow-up trap:** "Is IAM regional?" — No, IAM is a **global** service (control plane in `us-east-1`), and so are CloudFront and Route 53 control planes. That's why CloudFront ACM certificates must be in `us-east-1`.

### Q3. Which AWS services are global, regional, or zonal?
**Level:** Intermediate

**Global: IAM, Route 53, CloudFront, Organizations, WAF for CloudFront; Regional: S3 buckets, VPC, Lambda, DynamoDB, SQS, ALB; Zonal: subnets, EC2 instances, EBS volumes, NAT Gateway (classic zonal mode).**

| Scope | Examples | Design consequence |
|---|---|---|
| Global | IAM, Route 53, CloudFront, Organizations | Control-plane dependency on one Region — data plane is designed to keep working during control-plane impairment |
| Regional | S3, DynamoDB, SQS, SNS, Lambda, ALB/NLB, VPC, KMS | Regional service already spans AZs |
| Zonal | Subnet, EC2, EBS, instance store, zonal NAT GW | You must replicate across AZs yourself |

> **Follow-up trap:** "S3 bucket names are global, so S3 is global?" — The **namespace** is global, but every bucket lives in exactly one Region and data stays there unless you replicate it.

### Q4. What is the AWS Shared Responsibility Model?
**Level:** Basic

**AWS is responsible for security *of* the cloud (hardware, facilities, hypervisor, managed-service infrastructure); the customer is responsible for security *in* the cloud (data, IAM, OS patching on EC2, network config, encryption choices).**

The line moves with the abstraction level:

| Service | You manage |
|---|---|
| EC2 | Guest OS, patches, runtime, app, SG, data |
| RDS | DB users, parameter groups, network access, encryption choice — not OS patches |
| Lambda/Fargate | Code, IAM role, dependencies, config |
| S3 | Bucket policy, encryption, Block Public Access, data classification |

> **Follow-up trap:** "Who patches the EKS worker nodes?" — You do (or you opt into managed node group AMI updates / EKS Auto Mode / Fargate). AWS manages only the control plane in standard EKS.

---

## 2. IAM, STS, Organizations Guardrails & Workload Identity

### Q5. Explain IAM users, groups, roles, and policies.
**Level:** Basic

**A user is a long-lived identity with permanent credentials; a group is a collection of users to attach policies to; a role is an identity with no permanent credentials that is *assumed* to get temporary STS credentials; a policy is a JSON document that grants or denies permissions.**

| Identity | Credentials | Typical use |
|---|---|---|
| IAM user | Password and/or access keys (long-lived) | Break-glass only in modern setups |
| Group | None (container) | Attach policies to many users |
| Role | Temporary (STS) via AssumeRole | EC2, Lambda, pods, CI, cross-account, SSO |
| IAM Identity Center user | Temporary via SSO | Human access across accounts |

> **Follow-up trap:** "Can a group be a principal in a policy or be nested?" — No. Groups cannot be nested and cannot be the `Principal` in a resource-based policy. Best practice today: humans via **IAM Identity Center**, workloads via **roles**, near-zero IAM users.

### Q6. What types of IAM policies exist?
**Level:** Intermediate

**Identity-based (managed or inline), resource-based, permission boundaries, Organizations SCPs and RCPs, session policies, and ACLs (legacy).**

| Policy type | Attached to | Grants? | Purpose |
|---|---|---|---|
| Identity-based (AWS managed / customer managed / inline) | User, group, role | Yes | What the identity can do |
| Resource-based | S3 bucket, KMS key, SQS, Lambda, role trust policy | Yes | Who can access this resource (supports cross-account) |
| Permission boundary | User or role | **No** — caps max | Delegation safety |
| SCP | OU/account | **No** — caps max for principals | Org guardrails |
| RCP (Resource Control Policy) | OU/account | **No** — caps max for resources | Org-wide data perimeter on resources |
| Session policy | Passed at AssumeRole | **No** — caps max | Down-scope a session |

> **Follow-up trap:** "Does attaching an SCP that 'Allows' S3 give anyone S3 access?" — No. SCPs, RCPs, boundaries and session policies **never grant**; they only filter. You still need an identity- or resource-based Allow.

### Q7. Walk me through IAM policy evaluation logic.
**Level:** Advanced

**Default is implicit deny; any explicit Deny in any applicable policy wins; otherwise the request must be allowed by every applicable "ceiling" (SCP, RCP, permission boundary, session policy) AND by an identity-based or resource-based policy.**

```
Request
  │
  ├─ Any explicit Deny anywhere (identity, resource, SCP, RCP, boundary, session)? ──► DENY
  │
  ├─ SCPs on the principal's account path allow it? ── no ──► DENY
  ├─ RCPs on the resource's account path allow it?  ── no ──► DENY
  ├─ Resource-based policy allows it?  ── yes (same account, principal named) ──► ALLOW*
  ├─ Identity-based policy allows it?  ── no ──► DENY
  ├─ Permission boundary allows it?    ── no ──► DENY
  ├─ Session policy allows it?         ── no ──► DENY
  └─ ALLOW
```

\* Same-account nuance: a resource-based policy that names an IAM **user or role ARN** can grant access even without an identity-based allow; it is still subject to SCPs and explicit denies. Permission boundaries/session policies can still limit it in some cases (role sessions).

**Cross-account:** BOTH sides must allow — identity policy in account A AND resource policy (or role trust) in account B.

> **Follow-up trap:** "User has `AdministratorAccess` but gets AccessDenied on one bucket — why?" — Check in this order: explicit Deny in bucket policy (e.g. `aws:SecureTransport` / VPC endpoint condition), SCP/RCP, permission boundary, KMS key policy (SSE-KMS objects need `kms:Decrypt`), S3 Object Ownership/ACLs. Use **IAM Policy Simulator** and the CloudTrail `errorMessage`; many services now include the denying policy type in the AccessDenied message.

### Q8. What is a permission boundary and when would you use one?
**Level:** Intermediate

**A permission boundary is a managed policy attached to a user or role that sets the maximum permissions that identity can ever have — effective permissions are the intersection of its identity policies and the boundary.**

Classic use: let developers create IAM roles for their Lambdas without being able to escalate to admin.

```json
{
  "Effect": "Allow",
  "Action": ["iam:CreateRole", "iam:AttachRolePolicy", "iam:PutRolePolicy"],
  "Resource": "arn:aws:iam::111122223333:role/app-*",
  "Condition": {
    "StringEquals": {
      "iam:PermissionsBoundary": "arn:aws:iam::111122223333:policy/DevBoundary"
    }
  }
}
```

> **Follow-up trap:** "What stops the developer from just removing the boundary?" — You must also deny `iam:DeleteRolePermissionsBoundary`, `iam:PutRolePermissionsBoundary` (to other policies), and modifying the boundary policy itself (`iam:CreatePolicyVersion` on `DevBoundary`). Without these, boundaries are bypassable.

### Q9. SCPs vs permission boundaries vs RCPs — what's the difference?
**Level:** Advanced

**SCPs cap what principals in an account/OU can do; RCPs cap what can be done to resources in an account/OU (including by external principals); permission boundaries cap a single IAM user/role. None of them grants permissions.**

| | SCP | RCP | Permission boundary |
|---|---|---|---|
| Scope | Principals in member accounts | Resources in member accounts (supported services, e.g. S3, STS, KMS, SQS, Secrets Manager) | One user/role |
| Managed by | Org management/delegated admin | Org management/delegated admin | Account IAM admins |
| Affects management account? | **No** | **No** | Yes |
| Affects service-linked roles? | No | — | — |
| Typical use | "No one may leave the org / disable CloudTrail / use non-approved Regions" | "No principal outside my org may access my S3/KMS" (data perimeter) | Safe delegation of role creation |

Region-restriction SCP example:

```json
{
  "Effect": "Deny",
  "NotAction": ["iam:*", "organizations:*", "sts:*", "cloudfront:*", "route53:*", "support:*"],
  "Resource": "*",
  "Condition": {"StringNotEquals": {"aws:RequestedRegion": ["eu-west-1", "eu-central-1"]}}
}
```

> **Follow-up trap:** "Why `NotAction` with global services excluded?" — Global services' calls are authorized in `us-east-1`; a naive Region-deny breaks IAM, Route 53, CloudFront, support. Also note: SCPs don't restrict the management account — which is why you keep workloads out of it.

### Q10. How does AssumeRole / STS work?
**Level:** Intermediate

**A principal calls `sts:AssumeRole` on a role whose trust policy allows it; STS returns temporary credentials (access key, secret, session token) valid for 15 minutes up to the role's max session duration (1–12 h).**

Two policies are involved:
1. **Trust policy** (resource-based, on the role): *who* may assume it.
2. **Permission policy** (identity-based, on the role): *what* the session can do.

```bash
aws sts assume-role \
  --role-arn arn:aws:iam::222233334444:role/DeployRole \
  --role-session-name ci-run-123 \
  --external-id 7f3c...   # for third-party access
aws sts get-caller-identity
```

STS APIs: `AssumeRole`, `AssumeRoleWithWebIdentity` (OIDC), `AssumeRoleWithSAML`, `GetSessionToken` (MFA for users), `GetFederationToken`.

> **Follow-up trap:** "Role chaining?" — Assuming a role using credentials from another assumed role limits the session to **1 hour max**, regardless of the role's max session duration. Also: what is `ExternalId` for? It mitigates the **confused deputy** problem when a third-party SaaS assumes roles in many customers' accounts.

### Q11. What is the confused deputy problem and how do you prevent it in AWS?
**Level:** Advanced

**A confused deputy is a more-privileged service tricked into acting on behalf of a caller who shouldn't have access; you prevent it with `sts:ExternalId` for third parties and `aws:SourceArn` / `aws:SourceAccount` / `aws:SourceOrgID` conditions for AWS service principals.**

```json
{
  "Effect": "Allow",
  "Principal": {"Service": "sns.amazonaws.com"},
  "Action": "sqs:SendMessage",
  "Resource": "arn:aws:sqs:eu-west-1:111122223333:orders",
  "Condition": {"ArnEquals": {"aws:SourceArn": "arn:aws:sns:eu-west-1:111122223333:order-events"}}
}
```

> **Follow-up trap:** "Is a secret ExternalId?" — It's not a secret in the cryptographic sense; it's a unique per-customer identifier that the third party generates and the customer can't choose arbitrarily, so attacker-customer can't reuse yours.

### Q12. Instance profile vs IAM role — what's the difference?
**Level:** Basic

**An instance profile is the container that attaches an IAM role to an EC2 instance; the instance retrieves the role's temporary credentials from the Instance Metadata Service (IMDS).**

```bash
# IMDSv2 (session-token based) — enforce it
TOKEN=$(curl -sX PUT http://169.254.169.254/latest/api/token \
  -H "X-aws-ec2-metadata-token-ttl-seconds: 21600")
curl -s -H "X-aws-ec2-metadata-token: $TOKEN" \
  http://169.254.169.254/latest/meta-data/iam/security-credentials/
```

> **Follow-up trap:** "Why enforce IMDSv2 and hop limit 1?" — IMDSv1 is vulnerable to SSRF credential theft (Capital One-style). IMDSv2 requires a PUT with a token; a **hop limit of 1** prevents containers on the node from reaching IMDS (set 2 only if pods genuinely need it — better to use IRSA/Pod Identity). You can set IMDSv2-required as an account default and enforce via SCP (`ec2:MetadataHttpTokens`).

### Q13. How do pods on EKS get AWS permissions? Explain IRSA.
**Level:** Advanced

**IRSA (IAM Roles for Service Accounts) maps a Kubernetes ServiceAccount to an IAM role: the cluster's OIDC issuer signs a projected SA token, and the AWS SDK exchanges it via `sts:AssumeRoleWithWebIdentity` for role credentials.**

Flow:
1. Create IAM OIDC provider for the cluster issuer URL.
2. Role trust policy allows `sts:AssumeRoleWithWebIdentity` from that provider, conditioned on `sub = system:serviceaccount:<ns>:<sa>` and `aud = sts.amazonaws.com`.
3. Annotate the SA: `eks.amazonaws.com/role-arn: arn:aws:iam::...:role/app`.
4. EKS mutating webhook injects `AWS_ROLE_ARN` and `AWS_WEB_IDENTITY_TOKEN_FILE` env vars + projected token volume.

```json
"Condition": {
  "StringEquals": {
    "oidc.eks.eu-west-1.amazonaws.com/id/EXAMPLE:sub": "system:serviceaccount:payments:payments-api",
    "oidc.eks.eu-west-1.amazonaws.com/id/EXAMPLE:aud": "sts.amazonaws.com"
  }
}
```

> **Follow-up trap:** "Pod still uses the node role — why?" — Old SDK that doesn't support web identity, SA annotation added after the pod started (pods must be restarted), wrong `sub` (namespace typo), or credential chain order picking up env/IMDS first. And block IMDS (hop limit 1) so pods can't fall back to the node role silently.

### Q14. IRSA vs EKS Pod Identity — which would you use?
**Level:** Advanced

**EKS Pod Identity (2023+) is the newer, simpler mechanism: an EKS Pod Identity Agent DaemonSet vends credentials, the role trusts the `pods.eks.amazonaws.com` service principal, and you create an association (cluster + namespace + SA → role) through the EKS API — no per-cluster OIDC provider and no trust-policy edits per cluster.**

| | IRSA | EKS Pod Identity |
|---|---|---|
| Setup | IAM OIDC provider per cluster; trust policy per cluster/SA | Agent add-on; `create-pod-identity-association` |
| Trust policy | Federated principal, cluster-specific | `pods.eks.amazonaws.com` — reusable across clusters |
| Role reuse across clusters | Must update trust policy each time | Same role, new association |
| Session tags (ABAC) | No | Yes — cluster name, namespace, SA tags |
| Works off EKS (self-managed K8s, EKS Anywhere, ROSA) | Yes | EKS only |
| Cross-account | Role in other account trusts OIDC | Supports target role (role chaining) |

```bash
aws eks create-pod-identity-association --cluster-name prod \
  --namespace payments --service-account payments-api \
  --role-arn arn:aws:iam::111122223333:role/payments-api
```

> **Follow-up trap:** "Does Pod Identity work on Fargate pods?" — Historically **no** (Fargate needed IRSA). Check current docs before stating it; the safe interview answer is "IRSA where Pod Identity isn't supported (Fargate, non-EKS clusters), Pod Identity everywhere else."

### Q15. How do you let GitHub Actions deploy to AWS without storing access keys?
**Level:** Advanced

**Configure GitHub as an IAM OIDC identity provider (`token.actions.githubusercontent.com`), create a role whose trust policy allows `sts:AssumeRoleWithWebIdentity` restricted on `aud` and `sub` claims, and use `aws-actions/configure-aws-credentials` with `permissions: id-token: write`.**

```json
{
  "Effect": "Allow",
  "Principal": {"Federated": "arn:aws:iam::111122223333:oidc-provider/token.actions.githubusercontent.com"},
  "Action": "sts:AssumeRoleWithWebIdentity",
  "Condition": {
    "StringEquals": {
      "token.actions.githubusercontent.com:aud": "sts.amazonaws.com",
      "token.actions.githubusercontent.com:sub": "repo:my-org/my-repo:environment:prod"
    }
  }
}
```

```yaml
permissions:
  id-token: write
  contents: read
steps:
  - uses: aws-actions/configure-aws-credentials@v4
    with:
      role-to-assume: arn:aws:iam::111122223333:role/gha-deploy-prod
      aws-region: eu-west-1
```

> **Follow-up trap:** "What if `sub` uses `StringLike: repo:my-org/*`?" — Any repo in the org (including a fork-based PR workflow or a new repo by any member) can assume prod. Pin `sub` to repo + `environment:prod` (with GitHub environment protection rules) or `ref:refs/heads/main`. Never omit the `sub` condition — AWS now rejects/blocks trust policies for the GitHub provider without one, but older roles may still exist.

### Q16. What is ABAC in AWS?
**Level:** Intermediate

**Attribute-Based Access Control grants permissions based on tags on principals and resources (e.g. allow if `aws:PrincipalTag/team == aws:ResourceTag/team`), so one policy scales across teams without per-resource edits.**

```json
{
  "Effect": "Allow",
  "Action": ["ec2:StartInstances", "ec2:StopInstances"],
  "Resource": "*",
  "Condition": {"StringEquals": {"aws:ResourceTag/team": "${aws:PrincipalTag/team}"}}
}
```

> **Follow-up trap:** "What breaks ABAC?" — Users who can change tags. You must control `ec2:CreateTags`/`DeleteTags` and `aws:RequestTag`/`aws:TagKeys`, or anyone can retag a resource into their team.

### Q17. What is IAM Identity Center and why prefer it over IAM users?
**Level:** Intermediate

**IAM Identity Center (successor to AWS SSO) provides centralized human access across all Org accounts with short-lived credentials, permission sets, and an external IdP (Entra ID, Okta, Google) via SAML/SCIM.**

- Permission set → becomes an IAM role (`AWSReservedSSO_*`) in each assigned account.
- CLI: `aws configure sso` / `aws sso login` — no long-lived keys on laptops.

> **Follow-up trap:** "Can I edit the `AWSReservedSSO_` role directly?" — No; changes are overwritten. Edit the permission set. Also keep 1–2 break-glass IAM users (MFA, hardware keys, alarmed) in case the IdP is down.

### Q18. How do you audit and right-size IAM permissions?
**Level:** Intermediate

**Use IAM Access Analyzer (external access findings, unused access findings, policy validation, policy generation from CloudTrail), last-accessed data, and credential reports.**

```bash
aws iam generate-credential-report && aws iam get-credential-report
aws accessanalyzer validate-policy --policy-document file://p.json --policy-type IDENTITY_POLICY
aws iam generate-service-last-accessed-details --arn arn:aws:iam::1111:role/app
```

> **Follow-up trap:** "Access Analyzer says no external access — am I safe?" — It analyzes resource policies for access from outside your zone of trust; it doesn't catch over-broad permissions *inside* the account. Combine with unused-access findings and least-privilege reviews.

### Q19. A developer committed AWS access keys to GitHub. What do you do?
**Level:** Intermediate

**Immediately deactivate and delete the key, check CloudTrail for what it was used for, contain any resources created, rotate anything it could read, then remove long-lived keys from the workflow entirely (OIDC/roles).**

1. `aws iam update-access-key --status Inactive` then delete.
2. Attach a deny-all inline policy or `AWSCompromisedKeyQuarantineV3` if AWS already applied it (AWS scans public GitHub and may quarantine + open a support case).
3. CloudTrail Lake / Athena: `userIdentity.accessKeyId = 'AKIA...'` — look for `RunInstances` (crypto mining), `CreateUser`, `CreateAccessKey`, `PutBucketPolicy`.
4. Revoke active sessions for roles assumed with it (`Revoke older sessions` → `aws:TokenIssueTime` deny).
5. Rewriting git history is cosmetic — the key is already compromised.

> **Follow-up trap:** "We deleted the key, done?" — No. The attacker may have created **new** IAM users/keys or roles with backdoor trust policies. Hunt for persistence.

### Q20. What is the difference between `Principal`, `NotPrincipal`, `Action`, `NotAction`, and condition keys like `aws:PrincipalOrgID`?
**Level:** Advanced

**`Principal` (only in resource-based/trust policies) says who; `Action`/`NotAction` what; `Condition` narrows when; `aws:PrincipalOrgID` restricts access to principals in your AWS Organization — the cleanest way to share a resource org-wide.**

```json
{
  "Effect": "Allow",
  "Principal": "*",
  "Action": "s3:GetObject",
  "Resource": "arn:aws:s3:::shared-artifacts/*",
  "Condition": {"StringEquals": {"aws:PrincipalOrgID": "o-abc123xyz"}}
}
```

> **Follow-up trap:** "`Effect: Allow` + `NotAction: iam:*` — what does it grant?" — Everything except IAM, including all future services. `NotAction` with Allow is dangerous; it's mainly safe with **Deny**. Similarly `NotPrincipal` with Deny is easy to get wrong — AWS recommends `aws:PrincipalArn` conditions instead.

### Q21. What is a data perimeter on AWS?
**Level:** Advanced

**A data perimeter is a set of preventive guardrails ensuring only trusted identities access trusted resources from expected networks — implemented with SCPs (identity side), RCPs and resource policies (resource side), and VPC endpoint policies (network side).**

| Perimeter | Control | Condition keys |
|---|---|---|
| Trusted identities | RCP / resource policy | `aws:PrincipalOrgID`, `aws:PrincipalIsAWSService` |
| Trusted resources | SCP / VPC endpoint policy | `aws:ResourceOrgID` |
| Expected networks | Resource policy / SCP | `aws:SourceVpc`, `aws:SourceVpce`, `aws:SourceIp`, `aws:ViaAWSService` |

> **Follow-up trap:** "Deny unless `aws:SourceVpce` — what breaks?" — AWS services acting on your behalf (CloudFormation, Athena, Glue) don't come from your VPCE. Exempt them with `aws:ViaAWSService` / `aws:PrincipalIsAWSService` or you'll break your own pipelines.

---

## 3. VPC Networking

### Q22. What is a VPC and what are its core building blocks?
**Level:** Basic

**A VPC is a logically isolated virtual network in one Region with your own IP range; core components are subnets (per AZ), route tables, an Internet Gateway, NAT Gateways, security groups, NACLs, and endpoints.**

```
VPC 10.0.0.0/16 (Region)
├── AZ-a: public 10.0.0.0/24   (rt: 0.0.0.0/0 → igw)      ALB, NAT GW
│         private 10.0.10.0/24 (rt: 0.0.0.0/0 → nat-a)    App
│         data   10.0.20.0/24  (rt: local only)            RDS
├── AZ-b: same pattern ...
└── IGW, VPC endpoints (S3/DynamoDB gateway, interface endpoints)
```

- Primary CIDR between /16 and /28; you can add secondary CIDRs; IPv6 /56 from Amazon or BYOIP.
- **5 IPs reserved per subnet**: network, VPC router (.1), DNS (.2), future (.3), broadcast (last).

> **Follow-up trap:** "Why plan CIDRs carefully?" — Overlapping CIDRs can't be peered or routed through TGW without NAT, and EKS with the VPC CNI consumes one VPC IP per pod. Use VPC IPAM, non-overlapping ranges across accounts, and consider secondary CIDRs (100.64.0.0/10 custom networking) or prefix delegation for pods.

### Q23. What makes a subnet "public" vs "private"?
**Level:** Basic

**A subnet is public only because its route table has a route `0.0.0.0/0 → Internet Gateway`; there is no "public" checkbox. Private subnets route outbound via a NAT Gateway (or nothing).**

An instance in a public subnet also needs a public IPv4 / Elastic IP to be reachable from the internet.

> **Follow-up trap:** "Instance in a public subnet with a public IP still can't be reached — why?" — SG inbound missing, NACL blocks inbound or the **ephemeral return ports** (1024–65535) outbound, OS firewall, app listening on 127.0.0.1, or the subnet is actually associated with the main (private) route table, not the one you edited.

### Q24. Internet Gateway vs NAT Gateway vs Egress-only Internet Gateway?
**Level:** Basic

**IGW gives bidirectional internet access for resources with public IPs; NAT Gateway gives outbound-only IPv4 internet for private resources; Egress-only IGW is the IPv6 equivalent (outbound-only, no translation).**

| | IGW | NAT Gateway | Egress-only IGW |
|---|---|---|---|
| Direction | In + out | Out only (IPv4) | Out only (IPv6) |
| Placement | Attached to VPC | In a **public** subnet (zonal mode) | Attached to VPC |
| Cost | No hourly charge | Hourly + per-GB processed | No hourly charge |
| HA | Regional, managed | Zonal — one per AZ for HA | Regional |

> **Follow-up trap:** "One NAT Gateway for 3 AZs to save money — problem?" — If that AZ fails, all private subnets lose egress, and cross-AZ traffic adds data-transfer charges. Production: one NAT GW per AZ, each private route table pointing to its own AZ's NAT (AWS has also introduced a regional NAT Gateway availability mode — know it exists and verify its behavior in current docs). Cut NAT processing charges with **S3/DynamoDB gateway endpoints** and interface endpoints for ECR/STS/CloudWatch.

### Q25. Security Group vs NACL?
**Level:** Basic

**Security groups are stateful, ENI-level, allow-only firewalls; NACLs are stateless, subnet-level, ordered allow+deny rule lists.**

| | Security Group | NACL |
|---|---|---|
| Level | ENI | Subnet |
| State | **Stateful** (return traffic auto-allowed) | **Stateless** (must allow return/ephemeral ports) |
| Rules | Allow only | Allow and Deny |
| Evaluation | All rules evaluated | Lowest rule number first, first match wins |
| References | Can reference other SGs / prefix lists | CIDRs only |
| Default | Deny all in, allow all out | Default NACL allows all |

> **Follow-up trap:** "How do you block a single malicious IP?" — SGs can't deny; use a **NACL deny** rule with a low number, or better, WAF at the ALB/CloudFront. Also know that removing an SG rule doesn't always kill already-tracked connections immediately (connection tracking).

### Q26. How do route tables work in a VPC?
**Level:** Intermediate

**Each subnet is associated with exactly one route table (explicitly or the main table); routing uses longest-prefix match, and the `local` route for the VPC CIDR always exists (it can be pointed at a middlebox ENI/GWLB endpoint for inspection, but not deleted).**

```bash
aws ec2 describe-route-tables --filters Name=association.subnet-id,Values=subnet-0abc \
  --query 'RouteTables[].Routes'
```

Targets: `local`, `igw-`, `nat-`, `tgw-`, `pcx-`, `vpce-` (gateway endpoint prefix lists / GWLB endpoint), `eni-`, `vgw-`.

> **Follow-up trap:** "What is an edge association / ingress routing?" — A route table associated with the IGW or VGW to force inbound traffic through a firewall appliance (GWLB endpoint) before it reaches subnets.

### Q27. VPC Peering vs Transit Gateway vs PrivateLink?
**Level:** Advanced

**Peering is a 1:1, non-transitive, full-network link; Transit Gateway is a regional hub-and-spoke router for many VPCs/VPNs/Direct Connect with its own route tables; PrivateLink exposes a single service (endpoint service behind an NLB/GWLB) to consumers without network-level connectivity.**

| | VPC Peering | Transit Gateway | PrivateLink |
|---|---|---|---|
| Topology | Mesh, 1:1 | Hub-and-spoke | Provider → many consumers |
| Transitive | **No** | Yes (via TGW route tables) | N/A (service-level) |
| Overlapping CIDRs | Not allowed | Not allowed (without NAT) | **Allowed** |
| Scale | N(N-1)/2 links | Thousands of attachments | Many consumers |
| Cost | Data transfer only | Per attachment-hour + per GB | Endpoint-hour + per GB |
| Exposes | Whole CIDR | Whole CIDRs (segmented by TGW route tables) | One service/port |
| Cross-Region | Yes | TGW peering | Cross-Region PrivateLink supported |

> **Follow-up trap:** "A peers B, B peers C — can A reach C?" — No, peering is non-transitive, and A can't use B's IGW/NAT/VPN either (no edge-to-edge routing). For many VPCs use TGW (or Cloud WAN for global). For SaaS/multi-tenant or overlapping CIDRs, PrivateLink. Also mention **VPC Lattice** for service-to-service networking across VPCs/accounts with IAM auth policies.

### Q28. Gateway endpoint vs Interface endpoint?
**Level:** Intermediate

**Gateway endpoints (S3 and DynamoDB only) are route-table targets with no hourly charge; interface endpoints (PrivateLink) are ENIs with private IPs in your subnets for most AWS services, charged per hour per AZ plus per GB.**

| | Gateway endpoint | Interface endpoint |
|---|---|---|
| Services | S3, DynamoDB | Most services (STS, ECR, SSM, Secrets Manager, CloudWatch, KMS, also S3) |
| Mechanism | Prefix list in route table | ENI + private DNS |
| Reachable from on-prem / peered VPC / TGW | **No** | Yes |
| Security | Endpoint policy | Endpoint policy + security group |
| Cost | Free | Hourly per AZ + data |

> **Follow-up trap:** "Private EKS nodes with no NAT can't pull images — which endpoints?" — `ecr.api`, `ecr.dkr`, **S3 gateway** (ECR layers are served from S3), `sts` (IRSA), `ec2`, `logs`, `elasticloadbalancing`, plus `ssm`/`ssmmessages`/`ec2messages` if using Session Manager. Forgetting the S3 gateway endpoint is the classic miss.

### Q29. What are VPC Flow Logs and what don't they capture?
**Level:** Intermediate

**Flow Logs capture IP traffic metadata (5-tuple, bytes, packets, ACCEPT/REJECT, plus optional fields like pkt-srcaddr, tcp-flags, flow-direction) at VPC/subnet/ENI level to CloudWatch Logs, S3, or Firehose — never packet payloads.**

```
version account-id interface-id srcaddr dstaddr srcport dstport protocol packets bytes start end action log-status
2 111122223333 eni-0a1 10.0.1.5 10.0.2.8 44321 5432 6 10 840 1700000000 1700000060 REJECT OK
```

Not captured: traffic to the Amazon DNS resolver, IMDS (169.254.169.254), Amazon Time Sync, DHCP, Windows license activation. For payloads use **Traffic Mirroring**; for DNS use **Route 53 Resolver query logs**.

> **Follow-up trap:** "REJECT in flow logs — SG or NACL?" — Flow logs don't say. Hint: if the inbound request is ACCEPT and the outbound response is REJECT, it's a **NACL** (SGs are stateful, so return traffic would be allowed).

### Q30. How do you connect on-premises to AWS?
**Level:** Intermediate

**Site-to-Site VPN (IPsec over the internet, fast to set up, bandwidth limited per tunnel) or Direct Connect (dedicated private circuit, consistent latency, 1–100 Gbps), usually DX primary with VPN as backup.**

| | Site-to-Site VPN | Direct Connect |
|---|---|---|
| Path | Internet, encrypted | Private circuit |
| Setup time | Minutes | Weeks |
| Bandwidth | Per-tunnel limit; ECMP over TGW to scale | 1/10/100 Gbps dedicated or hosted |
| Encryption | IPsec built-in | Not by default — MACsec or VPN over DX |
| Terminates on | VGW or TGW | DX Gateway → VGW/TGW |

> **Follow-up trap:** "Is Direct Connect encrypted?" — No by default. Use MACsec (supported dedicated connections) or an IPsec VPN over DX for compliance.

### Q31. How does DNS resolution work in a VPC, and hybrid DNS?
**Level:** Advanced

**The Route 53 Resolver at VPC base+2 answers for private hosted zones and public DNS; for hybrid, use Resolver inbound endpoints (on-prem → AWS) and outbound endpoints with forwarding rules (AWS → on-prem).**

Required VPC attributes: `enableDnsSupport` and `enableDnsHostnames` = true (needed for private hosted zones and interface endpoint private DNS).

> **Follow-up trap:** "Interface endpoint private DNS works inside the VPC but on-prem resolves the public IP — why?" — On-prem DNS doesn't know the private hosted zone; conditionally forward the service domain to a Resolver **inbound endpoint**. Share Resolver rules across accounts with RAM.

### Q32. What is the default VPC and should production use it?
**Level:** Basic

**Every Region has a default VPC (172.31.0.0/16) with a public subnet per AZ and an IGW; production should not use it — create purpose-built VPCs, and many orgs delete default VPCs via account baselines.**

> **Follow-up trap:** "Can you recreate a deleted default VPC?" — Yes, `aws ec2 create-default-vpc`.

### Q33. How do security groups reference each other and why is that better than CIDRs?
**Level:** Intermediate

**An SG rule can allow traffic from another SG ID, meaning "any ENI that has that SG attached", so scaling instances or changing IPs requires no rule changes.**

```bash
aws ec2 authorize-security-group-ingress --group-id sg-db \
  --protocol tcp --port 5432 --source-group sg-app
```

> **Follow-up trap:** "Does SG referencing work across peering or TGW?" — Across **same-Region peering**, yes (including cross-account). Across a TGW, only for VPCs attached to the same TGW in the same Region with the SG-referencing feature enabled. Cross-Region, no — use CIDRs or prefix lists.

### Q34. AWS Network Firewall vs WAF vs security groups?
**Level:** Intermediate

**Security groups filter at the ENI (L3/L4); Network Firewall is a managed stateful firewall/IPS at the VPC level (L3–L7, domain/SNI filtering, Suricata rules); WAF filters HTTP(S) requests at CloudFront/ALB/API Gateway/AppSync/Cognito.**

Typical egress design: centralized inspection VPC with Network Firewall behind TGW for domain allow-listing.

> **Follow-up trap:** "Why enable TGW appliance mode on the inspection VPC attachment?" — Without it, return traffic may hit a firewall endpoint in a different AZ with no state for the flow, so it's dropped (asymmetric routing).

### Q35. What is a Gateway Load Balancer and where does it fit?
**Level:** Advanced

**GWLB is a layer-3 load balancer that transparently inserts fleets of third-party virtual appliances (firewalls, IDS/IPS) into traffic paths using GENEVE encapsulation (UDP 6081), with GWLB endpoints as route-table targets.**

> **Follow-up trap:** "Does GWLB terminate TLS?" — No; it's bump-in-the-wire, preserving the original packet and 5-tuple for the appliance.

### Q36. Troubleshoot: EC2 in a private subnet can't reach the internet.
**Level:** Intermediate

**Walk the path: private route table → NAT GW (in a public subnet, with EIP, state available) → public subnet route to IGW → SG outbound → NACLs both directions (ephemeral ports) → DNS → confirm with VPC Reachability Analyzer.**

```bash
aws ec2 create-network-insights-path --source i-0abc --destination igw-0123 \
  --protocol tcp --destination-port 443
aws ec2 start-network-insights-analysis --network-insights-path-id nip-0123
```

> **Follow-up trap:** "NAT GW was created in the private subnet?" — It then has no route to the IGW; egress silently fails. Also check the NAT GW `ErrorPortAllocation` metric — too many concurrent connections to a single destination exhausts ports; fix with additional secondary IPs on the NAT GW or more NAT GWs.

### Q37. What is VPC sharing (AWS RAM) and when use it?
**Level:** Advanced

**AWS RAM lets a central networking account own a VPC and share subnets with other accounts in the Org; participant accounts launch resources in shared subnets but can't modify the VPC, route tables, or NACLs.**

Benefits: fewer VPCs/TGW attachments, centralized network control, while keeping account-level billing and IAM isolation.

> **Follow-up trap:** "Are participants isolated from each other?" — They can't see or modify each other's resources, but they share a network — SGs must still restrict traffic between them.

### Q38. How does the public IPv4 charge affect VPC design?
**Level:** Intermediate

**Since February 2024 AWS charges hourly for every public IPv4 address (attached or idle, EIPs and auto-assigned), pushing designs toward private subnets + NAT/endpoints, IPv6/dual-stack, and fewer public IPs.**

Find them with **Public IP Insights** in VPC IPAM.

> **Follow-up trap:** "EKS nodes in public subnets each get a public IP — fine?" — Cost and attack surface. Put nodes in private subnets; only load balancers are internet-facing.

---

## 4. EC2, AMIs, EBS & Auto Scaling

### Q39. How do you read an EC2 instance type like `m7g.2xlarge`?
**Level:** Basic

**Family letter (m=general, c=compute, r/x=memory, i/d=storage, p/g/inf/trn=accelerated, t=burstable), generation number, attributes (g=Graviton ARM, i=Intel, a=AMD, n=enhanced networking, d=local NVMe, e=extra), then size.**

| Family | Use |
|---|---|
| t (t3/t4g) | Burstable, CPU credits |
| m | Balanced web/app |
| c | CPU-bound (batch, encoding, CI runners) |
| r / x | Caches, in-memory DBs |
| i / d | High local IOPS/throughput |
| p / g / inf / trn | ML training/inference, GPU |

> **Follow-up trap:** "Why Graviton?" — Generally better price-performance, but you need **multi-arch images** (`docker buildx build --platform linux/amd64,linux/arm64`), and some agents/binaries may lack ARM builds.

### Q40. What happens with T-family burstable instances when credits run out?
**Level:** Intermediate

**In `standard` mode the CPU is throttled to baseline once credits are exhausted; in `unlimited` mode (default for T3/T4g) it keeps bursting and you pay for surplus credits.**

> **Follow-up trap:** "Production app on t3.medium is slow every afternoon?" — Check `CPUCreditBalance`. Sustained high CPU on T-family is a sizing mistake; move to m/c.

### Q41. Explain EC2 purchasing options.
**Level:** Basic

**On-Demand (per-second, no commitment), Savings Plans (1/3-yr $/hour commitment), Reserved Instances (1/3-yr instance-attribute commitment), Spot (spare capacity, deep discount, 2-minute interruption notice), Dedicated Hosts/Instances (isolation/licensing), and Capacity Reservations (guaranteed capacity, no discount by themselves).**

| Option | Commitment | Flexibility | Best for |
|---|---|---|---|
| On-Demand | None | Full | Spiky, short-lived, unknown |
| Compute Savings Plans | $/hr, 1 or 3 yr | Any family/Region/OS, plus Fargate and Lambda | Steady baseline |
| EC2 Instance Savings Plans | $/hr, family+Region | Size/OS/AZ flexible | Higher discount, less flexible |
| Reserved Instances | Instance attrs | Limited (Convertible can exchange) | Mostly RDS/ElastiCache/OpenSearch etc. today |
| Spot | None | Can be reclaimed | Stateless, fault-tolerant, CI, batch, K8s workers |
| On-Demand Capacity Reservation | None or term | AZ-specific | Guaranteed capacity for events/DR |

> **Follow-up trap:** "Do Savings Plans guarantee capacity?" — No. Only Capacity Reservations (or zonal RIs) reserve capacity. Combine a Savings Plan (discount) with an ODCR (capacity) for critical DR scale-up.

### Q42. How do you run production workloads safely on Spot?
**Level:** Advanced

**Diversify across many instance types and AZs, use the `price-capacity-optimized` allocation strategy, handle the 2-minute interruption notice and rebalance recommendations, and keep a baseline of On-Demand.**

- ASG mixed instances policy with attribute-based instance selection (vCPU/memory ranges).
- EKS: Karpenter (built-in interruption handling via an SQS queue fed by EventBridge) or managed node groups with capacity type SPOT + AWS Node Termination Handler.
- Apps: stateless, handle SIGTERM gracefully, checkpoint batch jobs, PDBs.

> **Follow-up trap:** "Do you bid for Spot?" — No bidding anymore; you pay the current Spot price (max price optional, defaults to On-Demand). Interruptions are driven by capacity demand, not by being outbid.

### Q43. What is an AMI and how do you build golden AMIs?
**Level:** Intermediate

**An AMI is a template (EBS snapshots + launch metadata) for launching instances; golden AMIs are hardened, pre-patched images built by a pipeline (EC2 Image Builder or Packer), versioned, scanned, and promoted.**

```hcl
source "amazon-ebs" "base" {
  region        = "eu-west-1"
  instance_type = "t3.small"
  source_ami_filter {
    filters     = { name = "al2023-ami-*-x86_64" }
    owners      = ["amazon"]
    most_recent = true
  }
  ssh_username = "ec2-user"
  ami_name     = "golden-al2023-{{timestamp}}"
}
```

> **Follow-up trap:** "AMIs are regional — how do you use one in another Region/account?" — `copy-image` across Regions; share with accounts, and share the **CMK** if snapshots are encrypted (the AWS-managed `aws/ebs` key cannot be shared, so re-encrypt with a CMK). Resolve latest AMIs via SSM public parameters (`/aws/service/ami-amazon-linux-latest/...`).

### Q44. What is user data and what are its gotchas?
**Level:** Basic

**User data is a script or cloud-init config passed at launch that runs once by default, as root, on first boot; max 16 KB.**

```bash
#!/bin/bash
set -euxo pipefail
dnf install -y nginx
systemctl enable --now nginx
```

Logs: `/var/log/cloud-init-output.log`.

> **Follow-up trap:** "Can you put secrets in user data?" — No. It's readable via `ec2:DescribeInstanceAttribute` and from IMDS by any process on the box. Fetch secrets at boot from Secrets Manager/SSM using the instance role. Also: changing user data in a launch template doesn't touch running instances — roll with an instance refresh.

### Q45. Launch template vs launch configuration?
**Level:** Basic

**Launch templates are versioned and support all modern features (mixed instances, Spot, IMDSv2 options, multiple ENIs); launch configurations are legacy, immutable, and not available for new accounts or new instance types.**

> **Follow-up trap:** "ASG references `$Latest` — risk?" — Any new template version immediately affects scale-out launches. Pin a version (or `$Default` with controlled promotion) and roll via **instance refresh** with checkpoints.

### Q46. Explain Auto Scaling Group scaling policies.
**Level:** Intermediate

**Target tracking (hold a metric at a target, e.g. CPU 50% or ALB requests per target), step scaling (react by breach size), scheduled scaling, and predictive scaling (ML forecast from history).**

| Policy | When |
|---|---|
| Target tracking | Default choice |
| Step | Different capacity adds for different breach sizes |
| Scheduled | Known patterns |
| Predictive | Recurring cycles + slow boot times |

Supporting features: warm pools, default instance warmup, lifecycle hooks (`Pending:Wait`, `Terminating:Wait`), instance refresh, capacity rebalancing for Spot.

> **Follow-up trap:** "ASG keeps launching and terminating instances in a loop?" — Health check type ELB with a grace period shorter than boot time, so instances fail health checks before they're ready; or user data failing. Increase `HealthCheckGracePeriod`, fix readiness, inspect cloud-init logs.

### Q47. EBS volume types and when to use each?
**Level:** Intermediate

**gp3 (general SSD, IOPS/throughput provisioned independently of size) is the default; io2 Block Express for high, consistent IOPS and higher durability; st1 throughput HDD for large sequential; sc1 cold HDD for cheapest infrequent access.**

| Type | Media | Notes |
|---|---|---|
| gp3 | SSD | 3,000 IOPS / 125 MiB/s baseline at any size, provision more independently (AWS raised gp3 maximums in 2025 — quote current docs) |
| gp2 | SSD | Legacy; 3 IOPS/GiB with burst credits — migrate to gp3 |
| io2 Block Express | SSD | Highest IOPS, sub-ms latency, 99.999% durability, Multi-Attach |
| st1 | HDD | Throughput-optimized, **not bootable** |
| sc1 | HDD | Coldest, **not bootable** |

```bash
aws ec2 modify-volume --volume-id vol-0abc --volume-type gp3 --iops 6000 --throughput 250
```

> **Follow-up trap:** "EBS volume in AZ-a, pod rescheduled to a node in AZ-b?" — EBS is **zonal**, so the pod stays Pending with a volume node affinity conflict. Use `volumeBindingMode: WaitForFirstConsumer`, zone-aware node groups, or EFS for multi-AZ RWX.

### Q48. EBS vs instance store vs EFS vs FSx?
**Level:** Intermediate

**EBS is network block storage that persists independently of the instance (single AZ); instance store is physically attached NVMe that is lost on stop/terminate; EFS is a regional, multi-AZ NFS file system; FSx is managed Windows File Server, Lustre, NetApp ONTAP, or OpenZFS.**

| | EBS | Instance store | EFS | FSx |
|---|---|---|---|---|
| Persistence | Yes | **Lost on stop/terminate/host failure** (survives reboot) | Yes | Yes |
| Shared | Multi-Attach io1/io2 only | No | Many clients, multi-AZ | Yes |
| Typical use | Boot, databases | Caches, scratch, app-replicated data | Shared content, K8s RWX | SMB, HPC, NetApp features |

> **Follow-up trap:** "Can you snapshot instance store?" — No. Durability must come from application-level replication.

### Q49. How do EBS snapshots work and how do you automate backups?
**Level:** Intermediate

**Snapshots are incremental, point-in-time copies stored durably at the regional level; automate with Data Lifecycle Manager or AWS Backup (preferred for org-wide policies, cross-account/cross-Region copies, and Vault Lock immutability).**

> **Follow-up trap:** "Is a snapshot of a running database volume consistent?" — Only crash-consistent. For application consistency freeze I/O (fsfreeze, VSS) or use multi-volume crash-consistent snapshot sets; for databases prefer native/RDS backups.

### Q50. What are EC2 placement groups?
**Level:** Advanced

**Cluster (packed in one AZ for lowest-latency networking), spread (each instance on distinct hardware, max 7 running instances per AZ per group), and partition (isolated groups of racks for HDFS/Kafka/Cassandra).**

> **Follow-up trap:** "Cluster placement group launch fails with InsufficientInstanceCapacity?" — Launch all instances in one request with one instance type, then retry; capacity in one network segment is finite.

---

## 5. Elastic Load Balancing

### Q51. ALB vs NLB vs GWLB?
**Level:** Basic

**ALB is layer-7 HTTP/HTTPS/gRPC with content-based routing; NLB is layer-4 TCP/UDP/TLS with very high throughput, static IPs per AZ and source-IP preservation; GWLB is layer-3 for inserting virtual appliances.**

| | ALB | NLB | GWLB |
|---|---|---|---|
| Layer | 7 | 4 | 3 |
| Protocols | HTTP/1.1, HTTP/2, gRPC, WebSocket | TCP, UDP, TLS | IP (GENEVE) |
| Routing | Host, path, header, query, method, source IP | Port | Flow hash |
| Static IP / EIP | No (front with Global Accelerator) | Yes, one per AZ | — |
| TLS termination | Yes (SNI, multiple certs) | Yes (TLS listener) or passthrough | No |
| Built-in auth | OIDC / Cognito | No | No |
| WAF | Yes | No | No |
| Security groups | Yes | Yes (must be attached at creation) | No |
| Targets | Instance, IP, Lambda | Instance, IP, ALB | Instance, IP |

> **Follow-up trap:** "Client must allow-list a fixed IP but you need path-based routing?" — NLB with an **ALB as target**, or Global Accelerator in front of the ALB.

### Q52. What are target groups and target types?
**Level:** Intermediate

**A target group is a set of targets (instances, IPs, Lambda functions, or an ALB) plus protocol/port and health check settings that listener rules forward to.**

- `instance` type: traffic to the instance on a port (EKS NodePort mode).
- `ip` type: pod IPs directly (AWS Load Balancer Controller `target-type: ip`) — required for Fargate, skips the kube-proxy hop.

> **Follow-up trap:** "With `instance` targets and `externalTrafficPolicy: Cluster`, client IPs are lost and every node looks healthy — why?" — kube-proxy SNATs to any node. Use `ip` targets (with `X-Forwarded-For` / proxy protocol) or `externalTrafficPolicy: Local`.

### Q53. How do ELB health checks work and what commonly goes wrong?
**Level:** Intermediate

**The LB probes each target on a path/port at an interval; after `HealthyThresholdCount` successes a target is healthy and after `UnhealthyThresholdCount` failures it stops receiving new requests.**

Common issues:
- Target SG doesn't allow the LB's SG.
- Health path returns 301/302/401 (matcher defaults to 200 — set `200-399` or fix path).
- Health check hits a deep dependency (DB) so the whole fleet goes unhealthy during a DB blip.
- If **all** targets are unhealthy, the ALB fails open and routes to all.

> **Follow-up trap:** "What is deregistration delay?" — Connection draining (default 300 s) so in-flight requests finish. Too long slows deploys; too short drops requests. In K8s pair it with a `preStop` sleep and graceful shutdown, because endpoint removal and SIGTERM race.

### Q54. What is cross-zone load balancing?
**Level:** Intermediate

**Cross-zone LB spreads traffic evenly across all targets in all enabled AZs instead of evenly per AZ; on by default for ALB (no inter-AZ charge), off by default for NLB/GWLB (inter-AZ data charges when enabled).**

> **Follow-up trap:** "NLB with 2 targets in AZ-a, 8 in AZ-b, cross-zone off?" — Each AZ gets ~50% of traffic, so the 2 targets in AZ-a get 4x the per-target load.

### Q55. ALB algorithms, stickiness and slow start?
**Level:** Advanced

**ALB supports round robin, least outstanding requests, and weighted random (with automatic target weights for anomaly mitigation); stickiness via duration-based or application cookies; slow start ramps traffic to new targets.**

> **Follow-up trap:** "Why avoid sticky sessions?" — Uneven load, poor scale-in, and painful deploys. Externalize session state (ElastiCache/DynamoDB) and keep apps stateless.

---

## 6. Route 53

### Q56. Explain Route 53 routing policies.
**Level:** Intermediate

**Simple, Weighted, Latency-based, Failover, Geolocation, Geoproximity, Multivalue answer, and IP-based routing.**

| Policy | Use |
|---|---|
| Simple | One record set, no health checks |
| Weighted | Canary / blue-green (90/10) |
| Latency | Lowest-latency Region for the user |
| Failover | Active-passive DR with health checks |
| Geolocation | By continent/country/state (compliance, localization) — add a default record |
| Geoproximity | By distance with bias to shift traffic |
| Multivalue | Up to 8 healthy random records — simple client-side spreading, not an LB |
| IP-based | By client CIDR |

> **Follow-up trap:** "Geolocation with no default record — what do unmapped users get?" — A no-answer response. Always add a default location record.

### Q57. Alias record vs CNAME?
**Level:** Basic

**Alias is a Route 53 extension that points to AWS resources (ALB/NLB, CloudFront, S3 website, API Gateway, another record in the zone), works at the zone apex, is free for queries to AWS targets, and follows target IP changes; a CNAME can't exist at the apex.**

> **Follow-up trap:** "Can an alias point to an EC2 public DNS name?" — No. Alias targets are specific AWS resource types.

### Q58. How do Route 53 health checks and DNS failover behave in a real outage?
**Level:** Advanced

**Health checkers in multiple locations probe endpoints (or evaluate CloudWatch alarms / calculated checks); on failure Route 53 stops returning that record, but clients only move after cached TTLs expire.**

> **Follow-up trap:** "Failover still slow with TTL 60?" — Resolvers, clients and JVMs cache longer than TTL; add health check interval × failure threshold. Also the Route 53 control plane lives in `us-east-1` — design failover to rely only on the **data plane** (health checks, pre-created records, Application Recovery Controller routing controls), not on API changes during an incident.

---

## 7. S3

### Q59. Explain S3 storage classes.
**Level:** Basic

**S3 Standard for hot data, Intelligent-Tiering for unknown/changing access, Standard-IA and One Zone-IA for infrequent access, Glacier Instant Retrieval / Flexible Retrieval / Deep Archive for archives, and S3 Express One Zone for single-digit-millisecond, high-request workloads.**

| Class | AZs | Retrieval | Min storage duration | Use |
|---|---|---|---|---|
| Standard | ≥3 | ms | — | Hot data |
| Intelligent-Tiering | ≥3 | ms (archive tiers optional) | — (monitoring fee per object) | Unknown patterns |
| Standard-IA | ≥3 | ms, per-GB retrieval fee | 30 days | Backups accessed monthly |
| One Zone-IA | 1 | ms | 30 days | Re-creatable data |
| Glacier Instant Retrieval | ≥3 | ms | 90 days | Quarterly access archives |
| Glacier Flexible Retrieval | ≥3 | minutes–hours | 90 days | Archives |
| Glacier Deep Archive | ≥3 | hours (up to ~12/48) | 180 days | Compliance retention |
| Express One Zone | 1 | single-digit ms | — | ML/analytics hot scratch (directory buckets) |

All regional classes are designed for 11 nines durability; availability differs.

> **Follow-up trap:** "Move millions of 10 KB objects to Standard-IA to save money?" — IA/Glacier IR bill a **minimum 128 KB** object size, and lifecycle transitions are charged per request — it can cost more. Intelligent-Tiering doesn't auto-tier objects under 128 KB either.

### Q60. How do S3 lifecycle policies work?
**Level:** Intermediate

**Lifecycle rules (filtered by prefix/tags/size) transition objects between classes and expire current versions, noncurrent versions, delete markers, and incomplete multipart uploads after N days.**

```json
{
  "Rules": [{
    "ID": "logs",
    "Filter": {"Prefix": "logs/"},
    "Status": "Enabled",
    "Transitions": [
      {"Days": 30, "StorageClass": "STANDARD_IA"},
      {"Days": 90, "StorageClass": "GLACIER"}
    ],
    "NoncurrentVersionExpiration": {"NoncurrentDays": 30},
    "AbortIncompleteMultipartUpload": {"DaysAfterInitiation": 7},
    "Expiration": {"Days": 365}
  }]
}
```

> **Follow-up trap:** "Versioned bucket keeps growing even though you 'delete' objects?" — Deletes only add delete markers; old versions remain billable. Add `NoncurrentVersionExpiration` and `ExpiredObjectDeleteMarker`. Also abort incomplete multipart uploads — invisible but billed.

### Q61. What does S3 versioning give you, and what about MFA Delete and Object Lock?
**Level:** Intermediate

**Versioning keeps every version of every object so overwrites/deletes are recoverable; MFA Delete requires MFA to permanently delete versions or change versioning state; Object Lock (WORM) enforces retention in Governance or Compliance mode plus legal holds.**

| | Governance | Compliance |
|---|---|---|
| Who can bypass | Principals with `s3:BypassGovernanceRetention` | **Nobody, including root**, until retention expires |
| Use | Protect from most users | Regulatory (SEC 17a-4 style), ransomware protection |

> **Follow-up trap:** "Can you disable versioning?" — Only **suspend** it; existing versions stay. Object Lock can be enabled on existing buckets now, but it requires versioning, and Compliance mode retention can't be shortened — test with Governance first.

### Q62. Explain S3 encryption options.
**Level:** Intermediate

**Server-side encryption with S3-managed keys (SSE-S3, default for all new objects since 2023), with KMS keys (SSE-KMS), dual-layer KMS (DSSE-KMS), or customer-provided keys (SSE-C); plus client-side encryption.**

| Option | Key control | Audit in CloudTrail | Notes |
|---|---|---|---|
| SSE-S3 | AWS | No per-key usage | Default |
| SSE-KMS | You (CMK) | Yes, every use | KMS request quotas/cost — enable **S3 Bucket Keys** |
| DSSE-KMS | You | Yes | Two layers, compliance |
| SSE-C | You supply per request | — | Must send key every request; AWS is restricting its use on new buckets — check current defaults |
| Client-side | Entirely you | — | S3 never sees plaintext |

```bash
aws s3api put-bucket-encryption --bucket my-bkt --server-side-encryption-configuration \
 '{"Rules":[{"ApplyServerSideEncryptionByDefault":{"SSEAlgorithm":"aws:kms","KMSMasterKeyID":"alias/s3"},"BucketKeyEnabled":true}]}'
```

> **Follow-up trap:** "Cross-account user has `s3:GetObject` on the bucket but gets AccessDenied for SSE-KMS objects?" — They also need `kms:Decrypt` in **both** the KMS key policy and their identity policy. Objects encrypted with the AWS-managed `aws/s3` key can't be read cross-account at all.

### Q63. Bucket policy vs IAM policy vs ACL — and what is Block Public Access?
**Level:** Intermediate

**IAM policies say what an identity can do; bucket policies (resource-based) say who can access the bucket, including other accounts; ACLs are a legacy per-object/bucket grant mechanism disabled by default (Object Ownership = Bucket owner enforced); Block Public Access is an override that blocks public ACLs/policies at account or bucket level regardless of policies.**

Since April 2023 new buckets have **Block Public Access ON** and **ACLs disabled** by default.

```json
{
  "Sid": "DenyInsecureTransport",
  "Effect": "Deny",
  "Principal": "*",
  "Action": "s3:*",
  "Resource": ["arn:aws:s3:::my-bkt", "arn:aws:s3:::my-bkt/*"],
  "Condition": {"Bool": {"aws:SecureTransport": "false"}}
}
```

> **Follow-up trap:** "How do you host a public static website then?" — Don't make the bucket public. Use **CloudFront with Origin Access Control (OAC)** and a bucket policy allowing only the CloudFront service principal with `AWS:SourceArn` = your distribution.

### Q64. What are presigned URLs and their limits?
**Level:** Intermediate

**A presigned URL embeds a SigV4 signature from the signer's credentials, granting time-limited access to a specific object operation (GET/PUT) to anyone holding the URL.**

```bash
aws s3 presign s3://my-bkt/report.pdf --expires-in 900
```

- Max expiry 7 days with IAM user credentials (SigV4).
- If signed with temporary credentials (role), the URL dies when the session expires — even if `expires-in` is longer.
- The signer must have the permission; the URL can't grant more.

> **Follow-up trap:** "Presigned URL from a Lambda stops working after ~1 hour?" — Signed with the Lambda role's session credentials. Also restrict usage with bucket-policy conditions (`aws:SourceIp`, VPC endpoint), and for uploads consider presigned **POST** with size/content-type conditions.

### Q65. S3 replication: CRR vs SRR, and what isn't replicated?
**Level:** Advanced

**Cross-Region Replication and Same-Region Replication asynchronously copy new objects to another bucket (requires versioning on both); S3 Replication Time Control adds a 15-minute SLA and metrics; Batch Replication handles existing objects.**

Not replicated by default: objects that existed before the rule (use Batch Replication), objects encrypted with SSE-C, delete markers (optional), version deletes (never — protects against malicious deletes), objects that are themselves replicas (no chaining unless configured).

> **Follow-up trap:** "Replicating SSE-KMS objects?" — Must explicitly enable it and give the replication role `kms:Decrypt` on source key and `kms:Encrypt` on the destination key. For multi-Region active-active, use **Multi-Region Access Points** with two-way replication.

### Q66. What is S3's consistency model?
**Level:** Intermediate

**S3 provides strong read-after-write consistency for all PUTs, overwrites and DELETEs, and for LIST operations (since December 2020); it also supports conditional writes (`If-None-Match`, `If-Match`) for safe concurrent writes.**

> **Follow-up trap:** "So S3 can replace a lock table?" — Conditional writes enable compare-and-swap patterns — this is what Terraform's S3 native lockfile (`use_lockfile = true`) relies on instead of DynamoDB.

### Q67. How do you optimize S3 performance?
**Level:** Advanced

**S3 scales to at least 3,500 PUT/COPY/POST/DELETE and 5,500 GET/HEAD requests per second per prefix, so spread hot keys across prefixes, use multipart upload (recommended >100 MB) and byte-range GETs for parallelism, Transfer Acceleration for long-distance uploads, and CloudFront for read caching.**

> **Follow-up trap:** "Getting 503 SlowDown?" — Request rate on a prefix is ramping faster than S3 auto-partitions. Retry with exponential backoff, distribute across prefixes.

### Q68. How would you find and prevent public or unencrypted S3 buckets across 200 accounts?
**Level:** Advanced

**Enforce account-level Block Public Access via Organizations/declarative policies or SCP (deny `s3:PutAccountPublicAccessBlock` changes), detect with AWS Config conformance packs + Security Hub, IAM Access Analyzer for external access, and Macie for sensitive data.**

> **Follow-up trap:** "SCP denying `s3:PutBucketPolicy` with public principal?" — SCPs can't inspect policy content well; the reliable control is enforcing BPA and denying changes to it, plus RCPs requiring `aws:PrincipalOrgID`.

---
## 8. Databases & Caching

### Q69. RDS vs Aurora vs DynamoDB — how do you choose?
**Level:** Intermediate

**RDS is managed open-source/commercial relational engines on instance+EBS storage; Aurora is AWS's cloud-native MySQL/PostgreSQL-compatible engine with a distributed, self-healing storage layer; DynamoDB is a serverless key-value/document NoSQL store with single-digit-ms latency at any scale.**

| | RDS | Aurora | DynamoDB |
|---|---|---|---|
| Model | Relational (MySQL, PostgreSQL, MariaDB, Oracle, SQL Server, Db2) | Relational (MySQL/PostgreSQL compatible) | Key-value / document |
| Storage | EBS per instance | Shared cluster volume, 6 copies across 3 AZs, auto-grows | Fully managed partitions |
| Replicas | Up to 15 (engine-dependent) async | Up to 15 low-lag replicas sharing storage | Global tables (multi-Region active-active) |
| Failover | Multi-AZ: typically 1–2 min | Typically < ~30–60 s to a replica | No failover concept — regional service |
| Scaling | Vertical + read replicas | Serverless v2 (can scale to 0 ACU), replicas, Limitless | Horizontal, on-demand or provisioned |
| Queries | Full SQL, joins | Full SQL | Access by key/index; no joins |

Also know **Aurora DSQL**: serverless, distributed SQL with active-active multi-Region (PostgreSQL-compatible subset).

> **Follow-up trap:** "Pick DynamoDB because it scales — what's the catch?" — You must design for **access patterns first** (partition key cardinality, GSIs); ad-hoc queries, joins and aggregations are hard. Hot partitions throttle even with on-demand.

### Q70. Multi-AZ vs Read Replicas?
**Level:** Basic

**Multi-AZ is for high availability (synchronous standby, automatic failover, same endpoint); read replicas are for read scaling (asynchronous, separate endpoints, can be cross-Region, can be promoted manually).**

| | Multi-AZ (instance) | Multi-AZ DB cluster | Read replica |
|---|---|---|---|
| Replication | Synchronous | Semi-sync to 2 readable standbys | Asynchronous |
| Readable standby | **No** | Yes | Yes |
| Failover | Automatic, DNS flip | Automatic, faster | Manual promote |
| Cross-Region | No | No | Yes |
| Purpose | HA | HA + read scaling | Scaling, DR, reporting |

> **Follow-up trap:** "App reconnects slowly after Multi-AZ failover?" — DNS caching (JVM TTL) and stale connection pools. Use **RDS Proxy** (pins less, holds connections, faster failover) and low DNS TTL in clients.

### Q71. What is RDS Proxy and when do you need it?
**Level:** Intermediate

**RDS Proxy is a managed connection pooler in front of RDS/Aurora that multiplexes many client connections onto fewer DB connections, preserves connections during failover, and supports IAM auth + Secrets Manager.**

Use with Lambda (connection storms), many microservice pods, or frequent failovers.

> **Follow-up trap:** "Proxy isn't reducing connections?" — **Session pinning** (session-level SET statements, temp tables, prepared statements in some engines) pins a client to a DB connection. Check `DatabaseConnectionsCurrentlySessionPinned`.

### Q72. How do RDS backups and point-in-time restore work?
**Level:** Intermediate

**Automated backups take daily snapshots plus transaction logs every ~5 minutes, enabling PITR to any second within the retention window (up to 35 days); manual snapshots persist until deleted; restores always create a new instance/cluster.**

> **Follow-up trap:** "Restore overwrote prod?" — It can't; restore creates a **new** endpoint. You then cut over (rename or update DNS/config). Also: deleting an instance deletes automated backups unless retained — take a final snapshot. For ransomware/org-level protection use AWS Backup with cross-account vaults and Vault Lock.

### Q73. DynamoDB: partition keys, GSIs vs LSIs, capacity modes.
**Level:** Advanced

**The partition key determines data distribution (high cardinality needed); LSIs share the partition key with a different sort key and must be created with the table (10 GB per partition-key item-collection limit); GSIs have any keys, are created anytime, have their own capacity and are eventually consistent.**

| | LSI | GSI |
|---|---|---|
| Keys | Same PK, different SK | Any PK/SK |
| When | Table creation only | Anytime |
| Consistency | Strong or eventual | Eventual only |
| Capacity | Shares table's | Own (throttled GSI can throttle writes to the base table) |

Capacity: **on-demand** (pay per request, instant scaling within limits) vs **provisioned** (+ auto scaling, cheaper at steady load). Extras: DAX (in-memory cache), Streams, TTL, PITR, global tables, transactions.

> **Follow-up trap:** "Throttling at low overall usage?" — Hot partition (e.g., PK = date or status). Fix key design (write sharding/suffixes); adaptive capacity helps but doesn't remove the per-partition limit.

### Q74. When would you use ElastiCache, and Redis/Valkey vs Memcached?
**Level:** Intermediate

**ElastiCache is managed in-memory caching (Valkey, Redis OSS, Memcached, also serverless) used to cut DB load and latency; Valkey/Redis supports data structures, replication, Multi-AZ failover, persistence and pub/sub, while Memcached is simple multi-threaded volatile caching.**

| | Valkey / Redis OSS | Memcached |
|---|---|---|
| Data types | Rich (hashes, sorted sets, streams) | Strings |
| HA / replication | Yes, Multi-AZ auto failover | No |
| Persistence / backup | Snapshots | No |
| Scaling | Cluster mode sharding | Add nodes, client-side hashing |

Patterns: cache-aside (lazy loading), write-through, TTLs; also session stores, rate limiting, leaderboards.

> **Follow-up trap:** "Cache stampede after a deploy flushes the cache?" — Many requests miss simultaneously and hammer the DB. Use TTL jitter, request coalescing/locking, and warm caches gradually.

### Q75. How do you secure database credentials and access on AWS?
**Level:** Intermediate

**Store credentials in Secrets Manager with automatic rotation (or RDS-managed master user secrets), or use IAM database authentication; keep the DB in private subnets with SGs allowing only the app SG, enforce TLS, and encrypt at rest with KMS.**

> **Follow-up trap:** "Can you encrypt an existing unencrypted RDS instance in place?" — No. Snapshot → copy snapshot with encryption → restore → cut over.

### Q76. Aurora Global Database vs DynamoDB Global Tables for multi-Region?
**Level:** Advanced

**Aurora Global Database has one primary Region for writes and up to several secondary read-only Regions with typically sub-second storage-level replication and managed switchover/failover; DynamoDB Global Tables are multi-active — any Region accepts writes, with last-writer-wins conflict resolution (and a multi-Region strong consistency option).**

> **Follow-up trap:** "Aurora global failover RPO?" — Managed **switchover** (planned) is RPO 0; **failover** (unplanned) can lose the replication lag (usually ~1 s). Write forwarding can let secondaries accept writes forwarded to the primary.

---

## 9. Serverless & Containers

### Q77. How does Lambda execute and what is a cold start?
**Level:** Intermediate

**Lambda runs each invocation in a Firecracker microVM execution environment; a cold start is the extra latency to create a new environment (download code, start runtime, run init code) before the handler runs — warm environments are reused.**

Reduce cold starts:
- Smaller packages, fewer heavy SDK imports, init outside handler.
- More memory (more CPU proportionally).
- **Provisioned Concurrency** (pre-initialized environments).
- **SnapStart** (snapshot after init — Java, Python, .NET).
- Avoid VPC myths: VPC cold-start penalty was largely eliminated by Hyperplane ENIs (2019).

Limits: 15 min max timeout, up to 10,240 MB memory, /tmp up to 10 GB, 6 MB sync payload.

> **Follow-up trap:** "Global DB connection outside handler — good?" — Yes for reuse across warm invocations, but at scale each environment holds a connection → exhausts the DB. Use RDS Proxy or DynamoDB.

### Q78. Explain Lambda concurrency: unreserved, reserved, provisioned.
**Level:** Advanced

**Concurrency = number of in-flight executions; accounts have a regional quota (default 1,000, raisable); reserved concurrency guarantees AND caps a function's share; provisioned concurrency keeps N environments pre-initialized to remove cold starts.**

| | Reserved | Provisioned |
|---|---|---|
| Guarantees capacity | Yes | Yes |
| Caps max | Yes | No (can burst above with on-demand) |
| Removes cold starts | No | Yes |
| Cost | Free | Paid while configured |

Concurrency ≈ requests/sec × average duration (s). Throttles return 429 for sync; async invocations retry and go to DLQ/on-failure destination.

> **Follow-up trap:** "Set reserved concurrency to 0?" — Effectively disables the function (an emergency kill switch). And one noisy function without reserved concurrency can starve all others in the account.

### Q79. Lambda event sources: sync vs async vs poll-based — error handling?
**Level:** Advanced

**Synchronous (API Gateway, ALB) — caller handles errors; asynchronous (S3, SNS, EventBridge) — Lambda retries twice then sends to on-failure destination/DLQ; event source mappings (SQS, Kinesis, DynamoDB Streams, Kafka) — Lambda polls and retries per batch.**

> **Follow-up trap:** "SQS + Lambda: one bad message keeps the whole batch retrying?" — Enable `ReportBatchItemFailures` to return only failed message IDs, set a redrive policy to a DLQ, and make the SQS visibility timeout ≥ 6× the function timeout. For Kinesis, a poison record blocks the shard — use bisect on error, max retry attempts, and on-failure destination.

### Q80. ECS vs EKS vs Fargate?
**Level:** Intermediate

**ECS is AWS's own simpler container orchestrator; EKS is managed upstream Kubernetes; Fargate is a serverless compute engine that can run tasks/pods for either — so the real choice is orchestrator (ECS vs EKS) and compute (EC2 vs Fargate).**

| | ECS | EKS |
|---|---|---|
| API | AWS-specific | Kubernetes API, portable |
| Control plane cost | None | Per cluster-hour (higher on extended support) |
| Ecosystem | AWS-native integrations | Helm, ArgoCD, operators, service mesh |
| Learning curve | Low | High |
| Compute | EC2, Fargate, ECS Managed Instances | Managed node groups, self-managed, Karpenter, Fargate, **EKS Auto Mode** |

Fargate trade-offs: no node management, per-task isolation; but no DaemonSets, no privileged containers, no GPUs, slower start, typically higher unit cost.

> **Follow-up trap:** "What does EKS Auto Mode change?" — AWS manages compute (Karpenter-based), core add-ons (VPC CNI, CoreDNS, kube-proxy, EBS CSI, LB controller), and node OS patching/lifecycle — closer to "shared responsibility like Fargate" while still running real EC2 nodes.

### Q81. Explain EKS networking with the VPC CNI and its IP exhaustion problem.
**Level:** Advanced

**The Amazon VPC CNI gives every pod a real VPC IP from secondary IPs on the node's ENIs, so max pods per node is limited by ENIs × IPs per ENI, and large clusters can exhaust subnet IPs.**

Mitigations:
- **Prefix delegation** (`ENABLE_PREFIX_DELEGATION=true`) — assigns /28 prefixes, much higher pod density.
- **Custom networking** with secondary CIDR (100.64.0.0/10) for pods.
- IPv6 clusters.
- Tune `WARM_IP_TARGET`/`MINIMUM_IP_TARGET`.

> **Follow-up trap:** "Pods stuck ContainerCreating with `failed to assign an IP address`?" — Subnet out of IPs or node at max-pods; check `aws-node` logs and subnet `AvailableIpAddressCount`. Also security groups for pods require trunk ENIs (supported instance types).

### Q82. How do EKS upgrades work and what are the gotchas?
**Level:** Advanced

**Upgrade one minor version at a time: check deprecated APIs and add-on compatibility, upgrade the control plane, then add-ons (VPC CNI, CoreDNS, kube-proxy), then data plane (managed node groups / Karpenter drift / Auto Mode), respecting PDBs.**

- Standard support ~14 months per version, then **extended support** (extra per-cluster charge) for ~12 more months.
- Use **EKS upgrade insights** to find deprecated API usage; `kubent`/`pluto` too.
- Node skew: kubelet may be up to 3 minor versions older than API server (since 1.28), but don't rely on it.
- Control plane upgrades are not rollbackable — blue/green clusters for risk-averse teams.

> **Follow-up trap:** "Node drain hangs during upgrade?" — A PDB with `maxUnavailable: 0` or `minAvailable` = replicas, or a single-replica deployment with a PDB. Managed node groups give up after a timeout and fail the update (unless forced).

### Q83. What should you know about ECR?
**Level:** Intermediate

**ECR is a managed OCI registry with IAM-based auth, image scanning (basic or enhanced via Amazon Inspector), lifecycle policies, tag immutability, replication (cross-Region/cross-account), and pull-through cache for upstream registries.**

```bash
aws ecr get-login-password --region eu-west-1 | \
  docker login --username AWS --password-stdin 111122223333.dkr.ecr.eu-west-1.amazonaws.com
aws ecr put-image-tag-mutability --repository-name api --image-tag-mutability IMMUTABLE
```

> **Follow-up trap:** "Why immutable tags?" — With mutable `:latest` or `:v1.2`, a push silently changes what nodes pull, breaking reproducibility and rollback. Deploy by **digest** (`@sha256:`) and sign images (cosign / AWS Signer + Notation). Also set lifecycle policies or storage costs grow forever; Docker Hub pull-rate limits are avoided with pull-through cache.

---

## 10. Observability, Audit & Governance

### Q84. Explain CloudWatch metrics, logs, and alarms.
**Level:** Basic

**CloudWatch Metrics stores time-series (standard 1-min, high-resolution 1-s custom); CloudWatch Logs stores log groups/streams queried with Logs Insights; Alarms evaluate a metric/expression over periods and trigger SNS, Auto Scaling, EC2 or Systems Manager actions.**

- EC2 default metrics exclude **memory and disk usage** — install the CloudWatch agent.
- Alarm states: `OK`, `ALARM`, `INSUFFICIENT_DATA`; "M out of N" datapoints; treat missing data option.
- Composite alarms reduce noise; anomaly detection bands; metric math.
- Embedded Metric Format (EMF) to emit metrics from logs; Container Insights / Application Signals for EKS/ECS; managed Prometheus + Grafana alternatives.

```
fields @timestamp, @message
| filter @message like /ERROR/
| stats count() by bin(5m)
```

> **Follow-up trap:** "Why is the CloudWatch bill huge?" — Usually log ingestion (debug logs), custom metrics with high-cardinality dimensions (each unique dimension combo is a metric), and never-expiring log groups. Set retention, use Infrequent Access log class, filter at source.

### Q85. CloudTrail vs AWS Config?
**Level:** Basic

**CloudTrail records *who did what, when* (API calls); AWS Config records *what the configuration of a resource looks like over time* and evaluates it against rules for compliance.**

| | CloudTrail | AWS Config |
|---|---|---|
| Question answered | "Who deleted the SG rule?" | "What did the SG look like yesterday, and is it compliant?" |
| Data | Management events (default 90-day Event history), data events (S3/Lambda, extra), Insights | Configuration items, relationships, timelines |
| Enforcement | No (detective) | Rules + auto-remediation via SSM Automation |
| Org-wide | Organization trail → central S3 | Aggregator, conformance packs |

> **Follow-up trap:** "Are S3 object reads in CloudTrail by default?" — No, those are **data events**, which must be enabled (and cost extra). Also protect the trail: org trail, log file validation, S3 Object Lock, SCP denying `cloudtrail:StopLogging`/`DeleteTrail`.

### Q86. What are GuardDuty, Security Hub, Inspector, Detective, and Macie?
**Level:** Intermediate

**GuardDuty is threat detection from CloudTrail/VPC Flow/DNS/EKS audit/runtime signals; Inspector scans EC2, ECR images and Lambda for vulnerabilities; Macie finds sensitive data in S3; Security Hub aggregates findings and runs CSPM standards; Detective helps investigate.**

> **Follow-up trap:** "Do you need to enable VPC Flow Logs for GuardDuty?" — No, GuardDuty consumes its own independent copy of flow/DNS data.

### Q87. How do you enforce tagging and compliance at scale?
**Level:** Intermediate

**Tag policies in Organizations for standardization, SCPs with `aws:RequestTag` to deny untagged creates, Config rules (`required-tags`) for detection, and IaC module defaults (`default_tags` in the Terraform AWS provider).**

> **Follow-up trap:** "Do tag policies block untagged resources?" — Tag policies enforce **values/casing** on tagged resources for supported types; they don't require the tag to exist. Use SCPs/IaC for "must have tag".

---

## 11. Security Services

### Q88. How does KMS work? Explain envelope encryption.
**Level:** Intermediate

**KMS keys never leave the HSMs; for data larger than 4 KB you call `GenerateDataKey`, encrypt data locally with the plaintext data key, store the encrypted data key alongside the data, and discard the plaintext key — decryption calls KMS to decrypt only the data key.**

```
GenerateDataKey(KeyId) → {Plaintext DK, CiphertextBlob DK}
Encrypt(data, Plaintext DK) → ciphertext ; store ciphertext + CiphertextBlob DK
Decrypt: KMS.Decrypt(CiphertextBlob DK) → Plaintext DK → decrypt data
```

| Key type | Managed by | Policy editable | Rotation |
|---|---|---|---|
| AWS owned | AWS | No | AWS |
| AWS managed (`aws/s3`) | AWS | No; can't be shared cross-account | Yearly automatic |
| Customer managed (CMK) | You | Yes | Optional automatic (configurable period) + on-demand |

Access control: **key policy is primary** — without the key policy allowing the account/IAM, IAM policies alone don't work. Grants for temporary delegation. Multi-Region keys for cross-Region decryption.

> **Follow-up trap:** "Does rotation re-encrypt existing data?" — No. KMS keeps old key material to decrypt old data; new encryptions use new material. Deleting a key has a 7–30 day waiting period and makes data unrecoverable — disable first.

### Q89. Secrets Manager vs SSM Parameter Store?
**Level:** Intermediate

**Secrets Manager is purpose-built for secrets with native rotation (Lambda-based, managed rotation for RDS/Redshift/DocumentDB), cross-Region replication and resource policies, at a per-secret cost; Parameter Store is general config with SecureString (KMS) support, hierarchical paths, free standard tier, no built-in rotation.**

| | Secrets Manager | Parameter Store |
|---|---|---|
| Rotation | Built-in | No (DIY) |
| Cost | Per secret/month + API calls | Standard free; Advanced paid |
| Size | 64 KB | 4 KB standard / 8 KB advanced |
| Cross-account | Resource policy | Advanced tier sharing via RAM |
| Replication | Multi-Region | No |
| Versioning | Staging labels (AWSCURRENT/AWSPENDING) | Versions/labels |

K8s integration: External Secrets Operator or Secrets Store CSI Driver with the AWS provider.

> **Follow-up trap:** "Rotation broke the app?" — The app cached the old secret. Use the multi-user (alternating) rotation strategy and have clients re-fetch on auth failure / use caching libraries with refresh.

### Q90. WAF vs Shield Standard vs Shield Advanced?
**Level:** Intermediate

**WAF is a layer-7 web ACL (managed rule groups, rate-based rules, bot control, geo/IP rules) on CloudFront/ALB/API Gateway/AppSync/Cognito; Shield Standard is free automatic L3/L4 DDoS protection; Shield Advanced adds enhanced detection, the Shield Response Team, cost protection for scaling during attacks, and automatic L7 mitigation.**

> **Follow-up trap:** "Where should WAF sit — CloudFront or ALB?" — CloudFront where possible: blocks at the edge, absorbs volumetric attacks before your Region. Then lock the ALB to CloudFront only (managed prefix list in SG + secret origin header, or VPC origins).

### Q91. How do you get shell access to EC2 without SSH keys or bastions?
**Level:** Intermediate

**AWS Systems Manager Session Manager: the SSM agent connects outbound to SSM endpoints, access is IAM-controlled, sessions are logged to S3/CloudWatch, and no inbound port 22 is needed.**

```bash
aws ssm start-session --target i-0abc
aws ssm start-session --target i-0abc --document-name AWS-StartPortForwardingSessionToRemoteHost \
  --parameters '{"host":["mydb.cluster-xyz.eu-west-1.rds.amazonaws.com"],"portNumber":["5432"],"localPortNumber":["5432"]}'
```

> **Follow-up trap:** "Instance doesn't show up in Session Manager?" — Missing instance profile with `AmazonSSMManagedInstanceCore`, no route to SSM endpoints (NAT or `ssm`/`ssmmessages`/`ec2messages` interface endpoints), or the agent isn't running.

### Q92. How do you use ACM certificates and what are the constraints?
**Level:** Basic

**ACM issues and auto-renews public TLS certificates (DNS validation recommended) for integrated services (ELB, CloudFront, API Gateway); certificates are regional, and CloudFront requires them in `us-east-1`.**

> **Follow-up trap:** "Auto-renewal failed?" — The DNS validation CNAME was removed. Keep it. Note public cert maximum validity is shrinking industry-wide (CA/B Forum schedule), so automation matters more every year; ACM also supports exportable public certs now for use outside integrated services.

---

## 12. Messaging & Streaming

### Q93. SQS vs SNS vs EventBridge vs Kinesis?
**Level:** Intermediate

**SQS is a pull-based queue for decoupling and buffering (one consumer group per message); SNS is push-based pub/sub fan-out; EventBridge is an event bus with content-based routing rules, SaaS/AWS service events, schedules and pipes; Kinesis Data Streams is an ordered, replayable, sharded stream for real-time high-throughput data.**

| | SQS | SNS | EventBridge | Kinesis Data Streams |
|---|---|---|---|---|
| Model | Queue (pull) | Pub/sub (push) | Event bus (push, rules) | Stream (pull, replay) |
| Consumers per message | One (processed then deleted) | All subscribers | All matching targets | Many independent consumers |
| Ordering | FIFO queues (per group) | FIFO topics | No guarantee | Per shard (partition key) |
| Retention | Up to 14 days | None (deliver or DLQ) | Archive + replay | Up to 365 days |
| Filtering | No | Subscription filter policies | Rich pattern matching | Consumer side |
| Typical use | Work queues, buffering | Fan-out, notifications | Event-driven microservices, cross-account events | Clickstreams, logs, analytics |

Common pattern: **SNS → multiple SQS queues** (fan-out with durable buffering) or EventBridge → SQS.

> **Follow-up trap:** "Kafka or Kinesis?" — MSK for Kafka API compatibility/ecosystem; Kinesis for serverless AWS-native simplicity. And: SQS standard is **at-least-once** — consumers must be idempotent.

### Q94. Explain SQS visibility timeout, DLQs, and FIFO.
**Level:** Advanced

**When a consumer receives a message it becomes invisible for the visibility timeout; if not deleted in time it reappears for another consumer; after `maxReceiveCount` failed receives the redrive policy moves it to a DLQ; FIFO queues give exactly-once processing within a 5-minute deduplication window and ordering per message group ID.**

- Long polling (`WaitTimeSeconds=20`) cuts empty receives and cost.
- FIFO throughput: limited per API action without batching; high-throughput mode raises it greatly — parallelism comes from **many message group IDs**.
- DLQ redrive back to source queue is supported.

> **Follow-up trap:** "Messages processed twice?" — Visibility timeout shorter than processing time, or consumer crashed after processing but before delete. Extend with `ChangeMessageVisibility` heartbeat and make processing idempotent.

### Q95. When would you choose EventBridge over SNS?
**Level:** Intermediate

**Choose EventBridge for content-based routing on event body, many AWS/SaaS event sources, cross-account event buses, archive/replay, schema registry, scheduling (EventBridge Scheduler), and Pipes; choose SNS for very high fan-out throughput, low latency, and mobile/SMS/email push.**

> **Follow-up trap:** "EventBridge delivery guarantees?" — At-least-once with retries up to 24 h; configure a DLQ on the target, otherwise failed events are dropped.

---

## 13. Edge: CloudFront

### Q96. How does CloudFront work and what are the key design decisions?
**Level:** Intermediate

**CloudFront is AWS's CDN: edge locations cache responses based on a cache key (cache policy), forward to origins (S3, ALB, API GW, custom, VPC origins) with origin request policies, and run edge logic with CloudFront Functions or Lambda@Edge.**

Key decisions:
- **Cache policy** (what's in the cache key: headers, cookies, query strings) vs **origin request policy** (what's forwarded but not keyed). Every extra key element lowers hit ratio.
- **OAC** for private S3 origins; **VPC origins** for private ALB/NLB/EC2 origins.
- TLS cert in `us-east-1`; field-level encryption; signed URLs/cookies for private content.
- Invalidations vs versioned filenames (prefer versioned assets).
- Origin Shield to reduce origin load; origin failover groups.

| | CloudFront Functions | Lambda@Edge |
|---|---|---|
| Runtime | JS, sub-ms | Node/Python |
| Triggers | Viewer req/resp | Viewer + origin req/resp |
| Network/body access | No | Yes |
| Use | Header rewrites, redirects, simple auth | Complex auth, origin selection |

> **Follow-up trap:** "Users see stale content after deploy?" — Cached `index.html` with long TTL. Use `Cache-Control: no-cache` (or short TTL) for HTML, long immutable TTLs for hashed assets; invalidate only HTML.

---

## 14. Architecture, DR, Cost & Multi-Account

### Q97. What are the six pillars of the AWS Well-Architected Framework?
**Level:** Basic

**Operational Excellence, Security, Reliability, Performance Efficiency, Cost Optimization, and Sustainability.**

| Pillar | Key ideas |
|---|---|
| Operational Excellence | IaC, small reversible changes, observability, runbooks, learn from failures |
| Security | Least privilege, traceability, defense in depth, encrypt everything, automate security |
| Reliability | Auto-recover, test recovery, scale horizontally, manage change via automation |
| Performance Efficiency | Right resource types, serverless, experiment, global reach |
| Cost Optimization | Consumption model, measure, stop spending on undifferentiated work |
| Sustainability | Maximize utilization, efficient hardware (Graviton), reduce data movement |

Tooling: Well-Architected Tool, Lenses (Serverless, Container Build, SaaS, GenAI...).

> **Follow-up trap:** "Give a trade-off between pillars." — Multi-Region active-active improves Reliability but hurts Cost and Operational complexity; the framework is about making those trade-offs explicitly.

### Q98. Explain DR strategies and their RTO/RPO.
**Level:** Advanced

**Backup & Restore (hours RTO/RPO, cheapest), Pilot Light (core data replicated, minimal infra off/scaled down — tens of minutes), Warm Standby (scaled-down full copy running — minutes), and Multi-site Active/Active (near-zero RTO/RPO, most expensive).**

RTO = how long until service is restored. RPO = how much data loss (time) is acceptable.

| Strategy | RPO | RTO | What runs in DR Region | Cost |
|---|---|---|---|---|
| Backup & Restore | Hours (backup frequency) | Hours | Nothing — backups copied cross-Region (AWS Backup), IaC to rebuild | $ |
| Pilot Light | Minutes (continuous replication) | Tens of minutes | DB replicas/Global DB, AMIs; app tier off or zero-capacity | $$ |
| Warm Standby | Seconds–minutes | Minutes | Full stack at reduced capacity; scale up on failover | $$$ |
| Multi-site Active/Active | Near zero | Near zero | Full capacity serving traffic in both Regions | $$$$ |

```
Backup&Restore ── Pilot Light ── Warm Standby ── Active/Active
   cheaper, slower  ───────────────────────►  costlier, faster
```

Key enablers: Aurora Global Database / DynamoDB Global Tables, S3 CRR, AWS Backup cross-Region copies, Elastic Disaster Recovery (block-level replication for servers), Route 53 ARC, IaC to recreate everything.

> **Follow-up trap:** "Is Multi-AZ a DR strategy?" — It's HA within a Region; DR addresses Region-level failure **and** logical corruption/ransomware — which replicates instantly to Multi-AZ and cross-Region replicas. You still need point-in-time backups in an isolated account (immutable vault). And: untested DR is no DR — run game days, and pre-provision capacity (ODCRs) because scaling up in a recovery Region during a regional event may hit capacity limits.

### Q99. How do you optimize AWS costs?
**Level:** Intermediate

**Visibility first (Cost Explorer, CUR 2.0/Data Exports, cost allocation tags, budgets and anomaly detection), then rightsize (Compute Optimizer), shut down idle resources, commit to Savings Plans for the baseline, Spot for fault-tolerant work, storage tiering, and cut data transfer/NAT charges.**

Checklist:
- Rightsize + Graviton; turn off non-prod nights/weekends (Instance Scheduler).
- Savings Plans covering steady baseline; RIs for RDS/ElastiCache/OpenSearch.
- Spot for CI runners, batch, stateless K8s nodes (Karpenter consolidation).
- gp2→gp3, delete unattached EBS volumes and old snapshots, release idle EIPs (public IPv4 is billed).
- S3 lifecycle + Intelligent-Tiering; CloudWatch log retention.
- VPC gateway endpoints for S3/DynamoDB to avoid NAT processing; keep chatty traffic in one AZ; CloudFront to cut egress.
- Kubernetes: right requests (requests drive node count), cost tools (Kubecost/OpenCost, split cost allocation for EKS).

> **Follow-up trap:** "Biggest hidden cost you've seen in AWS bills?" — NAT Gateway data processing and cross-AZ data transfer (e.g., EKS pods talking across AZs, or one NAT GW for all AZs), plus CloudWatch Logs ingestion. Explain how you'd find it: CUR grouped by usage type.

### Q100. What are AWS Organizations and Control Tower, and how do you design a multi-account strategy?
**Level:** Advanced

**Organizations groups accounts into OUs with consolidated billing and policies (SCPs, RCPs, tag, backup, declarative policies); Control Tower automates a landing zone on top — Log Archive and Audit accounts, IAM Identity Center, preventive/detective/proactive controls, and Account Factory (also via AFT for Terraform).**

Typical OU layout:

```
Root
├── Security OU      → Log Archive, Audit/Security Tooling
├── Infrastructure OU→ Network (TGW, IPAM, DNS), Shared Services (CI/CD, ECR)
├── Workloads OU
│   ├── Prod OU      → app-a-prod, app-b-prod
│   └── NonProd OU   → app-a-dev, app-a-stage
├── Sandbox OU       → individual dev sandboxes (budget limits)
└── Suspended OU     → closed/quarantined accounts (deny-all SCP)
```

Why multi-account: hard blast-radius and IAM boundary, per-account quotas, clean billing, per-env guardrails.

> **Follow-up trap:** "Run workloads in the management account?" — No: SCPs don't apply to it and compromise = org compromise. Delegate admin for Security Hub, GuardDuty, Config, IAM Identity Center to member accounts.

### Q101. How do you design CI/CD deployments across multiple AWS accounts securely?
**Level:** Advanced

**A tooling/CI identity (GitHub OIDC role or CodePipeline in a shared services account) assumes narrowly scoped deploy roles in each target account; artifacts (images, AMIs) are promoted by digest from a central ECR/S3 with org-scoped resource policies; prod requires approvals.**

```
GitHub Actions ──OIDC──► role/gha-ci (tooling acct)
                           ├─ sts:AssumeRole ► role/deploy (dev acct)
                           ├─ sts:AssumeRole ► role/deploy (stage acct)
                           └─ sts:AssumeRole ► role/deploy (prod acct, env-protected)
```

> **Follow-up trap:** "Why not one OIDC role per account directly?" — Also valid and simpler (each account trusts GitHub with `sub` pinned to `environment:<env>`), avoids role chaining's 1-hour limit; the trade-off is more trust-policy surface.

### Q102. How do you make an application on AWS highly available vs fault tolerant vs scalable?
**Level:** Intermediate

**HA minimizes downtime via redundancy across AZs with fast automatic recovery; fault tolerance means no user-visible interruption when a component fails (more redundancy, higher cost); scalability means capacity follows load (ASG, serverless, read replicas, caching).**

Static stability: design so the data plane keeps working without control-plane actions during an AZ failure — e.g., pre-provision capacity in each AZ so losing one AZ doesn't require launching instances.

> **Follow-up trap:** "ASG across 3 AZs with min=2 — survives an AZ loss?" — Not at full capacity. For N+1 at the AZ level, size so that 2 AZs can carry 100% load (≈150% total).

### Q103. How would you migrate a monolith to AWS (the 7 Rs)?
**Level:** Intermediate

**Retire, Retain, Rehost (lift-and-shift via Application Migration Service), Relocate (e.g., VMware Cloud on AWS), Replatform (lift-tinker-shift, e.g., to RDS/containers), Repurchase (SaaS), Refactor (re-architect to cloud-native).**

> **Follow-up trap:** "Database migration with minimal downtime?" — AWS DMS full load + CDC replication, then cut over during a short window; validate data; for heterogeneous engines use Schema Conversion first.

### Q104. Design a highly available, secure 3-tier web application on AWS. (Full answer)
**Level:** Advanced

**Run the app in a dedicated VPC across three AZs with CloudFront + WAF at the edge, a public ALB, a stateless app tier in private subnets (ECS/EKS or ASG), Aurora Multi-AZ in isolated data subnets, ElastiCache for sessions/cache, everything defined in IaC, observable, and backed up to an isolated account — with a DR strategy matched to the business RTO/RPO.**

```
Users
  │  DNS: Route 53 (alias → CloudFront; health checks / ARC for DR)
  ▼
CloudFront (ACM cert in us-east-1, OAC for S3 static assets)
  + AWS WAF (managed rules, rate limiting, bot control) + Shield
  │  only CloudFront can reach ALB (VPC origin or SG with CloudFront prefix list + secret header)
  ▼
┌──────────────────────────── VPC 10.0.0.0/16 (3 AZs) ────────────────────────────┐
│ Public subnets  (a/b/c): ALB nodes, NAT GW per AZ                                │
│ Private app     (a/b/c): ECS Fargate / EKS pods / EC2 ASG (min ≥ 1 per AZ)       │
│                          SG-app: allow 443/8080 from SG-alb only                 │
│ Private data    (a/b/c): Aurora PostgreSQL (writer + 2 readers across AZs)       │
│                          ElastiCache Valkey (Multi-AZ, cluster mode)             │
│                          SG-db: 5432 from SG-app only; no route to internet      │
│ VPC endpoints: S3/DynamoDB gateway; ECR, STS, Secrets Manager, Logs, KMS iface   │
└──────────────────────────────────────────────────────────────────────────────────┘
Static assets: S3 (private, versioned, SSE-KMS) behind CloudFront
```

**1. Web tier (edge):** CloudFront caches static content and terminates TLS close to users; WAF blocks OWASP top-10 patterns and abusive rates; Shield Standard by default (Advanced if business-critical/DDoS-exposed).

**2. Load balancing:** Internet-facing ALB in three public subnets, HTTPS listener with ACM cert, HTTP→HTTPS redirect, target group `ip` type, health check on a lightweight `/healthz` (not deep DB checks), deregistration delay tuned, access logs to S3.

**3. App tier:** Stateless containers on ECS Fargate (simplest) or EKS (if platform/K8s standard) in private subnets across 3 AZs; target-tracking autoscaling on CPU / requests per target; spread constraints across AZs; sessions in ElastiCache, never local; secrets from Secrets Manager via task role / IRSA / Pod Identity; images from ECR by digest, scanned and signed.

**4. Data tier:** Aurora PostgreSQL with one writer and readers in other AZs (automatic failover), RDS Proxy for connection management, encryption with a CMK, TLS enforced, automated backups (PITR 7–35 days) plus AWS Backup copies to a separate, locked-down backup account/Region with Vault Lock. ElastiCache Multi-AZ with auto failover. S3 for uploads with versioning and lifecycle.

**5. Security:** Least-privilege IAM roles per service; no SSH — Session Manager; SG chaining ALB→app→DB; private subnets with NAT per AZ only for necessary egress (or egress via Network Firewall for allow-listing); VPC endpoints for AWS APIs; GuardDuty, Security Hub, Config, CloudTrail org trail; KMS everywhere; IMDSv2.

**6. Operations & observability:** CloudWatch metrics/alarms on ALB 5xx, target latency p99, DB CPU/connections/replica lag, queue depth; centralized logs with retention; distributed tracing (X-Ray / OpenTelemetry); SLOs with error-budget alerts; dashboards; runbooks.

**7. Delivery:** Everything in Terraform/CDK; CI via GitHub Actions with OIDC; blue/green or canary deploys (ECS blue/green with ALB weighted target groups / Argo Rollouts on EKS) with automatic rollback on alarms; database migrations backward-compatible (expand/contract).

**8. Resilience & DR:** Survives an AZ loss by design (N+1 capacity across AZs, Aurora failover, NAT per AZ). For Region failure pick by RTO/RPO: e.g., **warm standby** — Aurora Global Database secondary, ECR/S3 replication, scaled-down app stack in the second Region, Route 53 failover / ARC routing controls; run regular game days (AWS FIS for AZ/instance failure injection).

**9. Cost:** Savings Plans for baseline, Graviton/Fargate Spot for non-critical workers, Aurora Serverless v2 or right-sized instances, CloudFront to cut origin egress, gateway endpoints to cut NAT spend, budgets and anomaly alerts.

| Requirement | How it's met |
|---|---|
| AZ failure | Multi-AZ ALB, app tasks in 3 AZs, Aurora failover, NAT per AZ |
| Region failure | Warm standby + Aurora Global DB + Route 53 failover |
| DDoS / web attacks | CloudFront + WAF + Shield |
| Data loss / ransomware | PITR + immutable cross-account backups |
| Secret leakage | No static keys: roles, OIDC, Secrets Manager rotation |
| Deploy risk | Canary/blue-green with alarm-based rollback |

> **Follow-up trap:** "Where's your single point of failure?" — Common answers interviewers look for: a single NAT GW, a single-AZ cache, the DB writer during failover (~30 s blip — app needs retries with backoff), DNS TTL caching, a shared dependency like a third-party API, and the CI/CD system itself during an incident. Also ask back: "What are the RTO/RPO and budget?" — the right DR tier depends entirely on that.
