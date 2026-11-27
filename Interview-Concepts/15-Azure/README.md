# Azure — Interview Concepts

**How to use:** Lead with the bold one-liner, expand with the explanation, and rehearse the follow-up trap — Azure interviews love naming confusion (Entra vs RBAC roles, Private Endpoint vs Service Endpoint, Front Door vs App Gateway), so be precise with terms.

## Table of Contents

1. [Governance Hierarchy & Azure Policy](#1-governance-hierarchy--azure-policy) — Q1–Q6
2. [Identity: Entra ID, RBAC, Managed Identities, Federation](#2-identity-entra-id-rbac-managed-identities-federation) — Q7–Q18
3. [Networking](#3-networking) — Q19–Q35
4. [Virtual Machines & Scale Sets](#4-virtual-machines--scale-sets) — Q36–Q41
5. [AKS](#5-aks) — Q42–Q54
6. [App Service, Functions, Container Apps](#6-app-service-functions-container-apps) — Q55–Q59
7. [Storage](#7-storage) — Q60–Q65
8. [Databases](#8-databases) — Q66–Q70
9. [Key Vault](#9-key-vault) — Q71–Q73
10. [Monitoring & KQL](#10-monitoring--kql) — Q74–Q77
11. [IaC & DevOps on Azure](#11-iac--devops-on-azure) — Q78–Q82
12. [Security, Backup, DR & Cost](#12-security-backup-dr--cost) — Q83–Q87
13. [AWS ↔ Azure Mapping & HA Design](#13-aws--azure-mapping--ha-design) — Q88–Q89

---

## 1. Governance Hierarchy & Azure Policy

### Q1. Explain the Azure resource hierarchy.
**Level:** Basic

**Entra tenant → root management group → management groups (up to 6 levels below root) → subscriptions → resource groups → resources; RBAC and Policy assigned at a scope are inherited by everything beneath it.**

```
Tenant (Entra ID)
└── Tenant Root Group
    ├── Platform MG
    │   ├── Identity sub
    │   ├── Management sub (Log Analytics, Automation)
    │   └── Connectivity sub (hub VNet, Firewall, ER/VPN)
    ├── Landing Zones MG
    │   ├── Corp MG    → app subs (private, connected to hub)
    │   └── Online MG  → app subs (internet-facing)
    ├── Sandbox MG
    └── Decommissioned MG
```

| Scope | Purpose |
|---|---|
| Management group | Policy + RBAC at scale across subscriptions |
| Subscription | Billing, quota and trust boundary; unit of scale |
| Resource group | Lifecycle container — resources deployed/deleted together |

> **Follow-up trap:** "Can a resource belong to two resource groups, or can a resource in RG West live in East US?" — One RG only; but an RG's location is just where its **metadata** lives — resources inside can be in any region. Deleting the RG deletes everything in it.

### Q2. What is the Azure Landing Zone (CAF) concept?
**Level:** Intermediate

**An Azure landing zone is the Cloud Adoption Framework's reference architecture: a management-group hierarchy, platform subscriptions (identity, management, connectivity), policy-driven guardrails, and subscription vending so application teams get pre-governed subscriptions.**

Implemented via the Azure Landing Zones accelerator (Bicep or Terraform modules, Azure Verified Modules).

> **Follow-up trap:** "What replaced Azure Blueprints?" — Blueprints is deprecated (retirement announced for July 2026); use Template Specs / Deployment Stacks plus Azure Policy and landing-zone IaC.

### Q3. What is Azure Policy and what effects does it support?
**Level:** Intermediate

**Azure Policy evaluates resource properties against rules at create/update time and periodically for compliance, with effects such as Deny, Audit, Append, Modify, DeployIfNotExists, AuditIfNotExists, DenyAction, Manual, and Disabled.**

| Effect | Behavior |
|---|---|
| Deny | Block non-compliant create/update |
| Audit / AuditIfNotExists | Flag non-compliance only |
| Append / Modify | Add/alter properties (e.g., add tags) — Modify needs a managed identity |
| DeployIfNotExists | Deploy a related resource (e.g., diagnostic settings) — needs identity + remediation task for existing resources |
| DenyAction | Block specific actions (e.g., delete) |

```bash
az policy assignment create --name require-tag-env \
  --policy "/providers/Microsoft.Authorization/policyDefinitions/<id>" \
  --scope /providers/Microsoft.Management/managementGroups/landingzones \
  --params '{"tagName":{"value":"env"}}'
az policy state summarize --management-group landingzones
```

Initiatives (policy sets) group policies; exemptions handle exceptions; AKS uses Policy via Gatekeeper add-on.

> **Follow-up trap:** "Assigned DeployIfNotExists but existing resources are still non-compliant?" — DINE/Modify only act on new/updated resources automatically; existing ones need a **remediation task**. And new assignments take some time (up to ~30 minutes) to take effect.

### Q4. Azure Policy vs Azure RBAC?
**Level:** Basic

**RBAC controls *who* can perform actions; Policy controls *what* resources/configurations are allowed regardless of who does it.**

> **Follow-up trap:** "Owner can bypass a Deny policy?" — No. Even Owners are blocked by Deny policies (unless they can create an exemption or remove the assignment — which is why policy assignments live at management-group scope controlled by the platform team).

### Q5. What are resource locks?
**Level:** Basic

**Locks (`CanNotDelete` or `ReadOnly`) protect resources against accidental deletion or modification at subscription, RG or resource scope, overriding RBAC permissions until removed.**

> **Follow-up trap:** "ReadOnly lock on a storage account — side effects?" — It blocks `listKeys` (a POST), so apps/portal using keys break; ReadOnly on an AKS RG or VMSS can block scaling. Locks are blunt — prefer CanNotDelete on critical resources.

### Q6. How do tags and naming help governance, and are tags inherited?
**Level:** Basic

**Tags are key-value metadata for cost allocation, ownership and automation; they are NOT inherited from RG/subscription by default — use Azure Policy (Modify effect "Inherit a tag from the resource group") to enforce inheritance.**

> **Follow-up trap:** "Cost Management shows untagged costs even though RGs are tagged?" — Resources don't inherit tags; enable **tag inheritance in Cost Management** (applies to usage records) or enforce with Policy.

---

## 2. Identity: Entra ID, RBAC, Managed Identities, Federation

### Q7. What is Microsoft Entra ID and how is it different from on-prem AD?
**Level:** Basic

**Entra ID (formerly Azure Active Directory) is Microsoft's cloud identity provider using modern protocols (OAuth 2.0, OIDC, SAML) for users, groups, apps and workloads; on-prem AD DS uses Kerberos/LDAP, OUs and Group Policy.**

| | Entra ID | AD DS |
|---|---|---|
| Protocols | OIDC, OAuth2, SAML, SCIM | Kerberos, NTLM, LDAP |
| Structure | Flat tenant, admin units | Forest/domain/OU |
| Devices | Entra join, Intune | Domain join, GPO |
| Hybrid | Entra Connect / Cloud Sync | — |

Entra Domain Services provides managed legacy LDAP/Kerberos when needed.

> **Follow-up trap:** "Is a tenant the same as a subscription?" — No. A tenant is the identity directory; subscriptions **trust** one tenant for auth. Many subscriptions can trust one tenant; moving a subscription to another tenant removes its RBAC assignments and breaks managed identities.

### Q8. Azure RBAC roles vs Entra ID roles?
**Level:** Intermediate

**Azure RBAC roles control access to Azure resources (management plane / some data plane) at MG/subscription/RG/resource scope; Entra roles control directory objects and Microsoft 365/Entra administration (users, groups, app registrations) at tenant or administrative-unit scope.**

| | Azure RBAC | Entra roles |
|---|---|---|
| Controls | VMs, storage, AKS, Key Vault data… | Users, groups, apps, Conditional Access |
| Examples | Owner, Contributor, Reader, User Access Administrator, Storage Blob Data Reader | Global Administrator, Application Administrator, User Administrator |
| Scope | MG / subscription / RG / resource | Tenant / administrative unit |
| Custom roles | Yes | Yes (P1/P2) |

> **Follow-up trap:** "Is Global Administrator an Owner on all subscriptions?" — No, but a Global Admin can **elevate access** to get User Access Administrator at root scope (`/`) — so treat Global Admin as all-powerful and protect with PIM.

### Q9. Explain Owner vs Contributor vs User Access Administrator, and control plane vs data plane.
**Level:** Intermediate

**Owner = full management + can assign roles; Contributor = full management but can't assign roles (or manage Blueprints/locks assignments); User Access Administrator = only manages role assignments. Management-plane roles don't automatically grant data-plane access (e.g., reading blobs, Key Vault secrets) when RBAC data-plane is used.**

```bash
az role assignment create --assignee <objectId> \
  --role "Storage Blob Data Reader" \
  --scope /subscriptions/<sub>/resourceGroups/rg/providers/Microsoft.Storage/storageAccounts/stapp
```

> **Follow-up trap:** "Contributor can't read a blob in the portal but can see the account?" — Contributor has `listKeys` (management action) so portal may use **key** auth; if shared key is disabled, they need a **data role** like Storage Blob Data Reader. Constraining Owner: use **RBAC conditions** on role assignment delegation (allow assigning only specific roles).

### Q10. What are managed identities? System-assigned vs user-assigned?
**Level:** Basic

**Managed identities are Entra service principals whose credentials Azure manages and rotates automatically, so code gets tokens from the local endpoint (IMDS) without secrets; system-assigned are tied 1:1 to a resource's lifecycle, user-assigned are standalone and can be shared across resources.**

| | System-assigned | User-assigned |
|---|---|---|
| Lifecycle | Deleted with the resource | Independent |
| Sharing | One resource | Many resources |
| Pre-provision RBAC before resource exists | No | **Yes** |
| Federated credentials (workload identity) | No | **Yes** |
| Typical | Simple single resource | Scale sets, AKS workloads, IaC-friendly |

```bash
curl -H "Metadata:true" \
 "http://169.254.169.254/metadata/identity/oauth2/token?api-version=2018-02-01&resource=https://vault.azure.net"
```

> **Follow-up trap:** "Role assignment added but app still gets 403?" — Token caching (tokens valid ~up to 24h for MI and RBAC propagation can take minutes), wrong scope, or the code using a different identity (multiple user-assigned MIs → specify `client_id`). Also: Entra group membership for MIs has caching delays.

### Q11. App registration vs service principal vs managed identity?
**Level:** Intermediate

**An app registration is the global application definition (application object) in its home tenant; a service principal is its local instance in each tenant that's actually assigned permissions; a managed identity is a special service principal whose credentials Azure manages.**

```bash
az ad sp create-for-rbac --name sp-ci --role Contributor \
  --scopes /subscriptions/<sub>/resourceGroups/rg-app   # creates app + SP + secret (avoid secrets!)
```

> **Follow-up trap:** "Why avoid client secrets?" — They expire (outages), leak in pipelines, and need rotation. Prefer managed identity inside Azure, **workload identity federation** outside Azure, or certificates if neither is possible.

### Q12. What is workload identity federation and how does GitHub Actions use it?
**Level:** Advanced

**Workload identity federation lets an external OIDC issuer (GitHub, Azure DevOps, Kubernetes, GCP, AWS) exchange its token for an Entra access token by configuring a federated identity credential (issuer + subject + audience) on an app registration or user-assigned managed identity — no secrets stored.**

```bash
az identity federated-credential create --name gh-main \
  --identity-name id-gha-deploy --resource-group rg-ci \
  --issuer https://token.actions.githubusercontent.com \
  --subject repo:my-org/my-repo:environment:prod \
  --audiences api://AzureADTokenExchange
```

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
```

> **Follow-up trap:** "Login fails with AADSTS70021 (no matching federated identity record)?" — The `subject` doesn't match exactly: e.g., workflow runs on a PR (`pull_request`) or tag, or uses an environment so `sub` is `...:environment:prod` not `...:ref:refs/heads/main`. Subject matching is exact (flexible/wildcard federated credentials exist in preview/limited form — don't over-broaden).

### Q13. What is Privileged Identity Management (PIM)?
**Level:** Intermediate

**PIM provides just-in-time, time-bound, approval-gated activation of Entra roles and Azure RBAC roles, with MFA on activation, justification, access reviews and audit — replacing standing admin access.**

> **Follow-up trap:** "What should never be PIM-eligible only?" — Break-glass emergency accounts: keep 2 cloud-only permanent Global Admins, excluded from Conditional Access lockouts but protected by strong (phishing-resistant) auth and alerted on use.

### Q14. What is Conditional Access?
**Level:** Intermediate

**Conditional Access is Entra's policy engine — if (user/group, app, location, device state, sign-in/user risk) then (grant with MFA/compliant device/authentication strength, or block) — evaluated at token issuance.**

> **Follow-up trap:** "Does Conditional Access apply to service principals/managed identities?" — Standard CA targets users; workload identities need **Conditional Access for workload identities** (Workload ID premium), and managed identities aren't covered.

### Q15. How do custom RBAC roles and deny assignments work?
**Level:** Advanced

**Custom roles define `Actions`, `NotActions`, `DataActions`, `NotDataActions` and `AssignableScopes`; deny assignments block actions even if a role grants them, but you can't create them directly — they're created by Azure (e.g., Deployment Stacks deny settings, managed apps).**

```json
{
  "Name": "VM Operator",
  "Actions": ["Microsoft.Compute/virtualMachines/start/action",
              "Microsoft.Compute/virtualMachines/restart/action",
              "Microsoft.Compute/virtualMachines/read"],
  "NotActions": [],
  "AssignableScopes": ["/subscriptions/<sub>"]
}
```

> **Follow-up trap:** "`NotActions` is a deny?" — No. `NotActions` just subtracts from that role's `Actions`; another role assignment can still grant it. Azure RBAC is additive; only deny assignments truly deny.

### Q16. How does Azure RBAC evaluation work?
**Level:** Intermediate

**RBAC is additive: effective permissions are the union of all role assignments at the scope and its parents for the user and their groups, minus anything blocked by deny assignments; Azure Policy and locks are evaluated separately.**

> **Follow-up trap:** "User removed from a group but still has access?" — Token still valid (until expiry) and group membership claims cached; also check direct assignments at a parent scope (MG/subscription) and inherited assignments you didn't look for: `az role assignment list --assignee <id> --all --include-inherited`.

### Q17. How does AKS integrate with Entra ID for cluster access?
**Level:** Advanced

**With AKS-managed Entra integration users authenticate to the API server with Entra tokens (kubelogin), and authorization is either Kubernetes RBAC bound to Entra groups or Azure RBAC for Kubernetes Authorization (roles like "Azure Kubernetes Service RBAC Reader/Writer/Admin" assigned at cluster or namespace scope).**

```bash
az aks update -g rg -n aks-prod --enable-aad --aad-admin-group-object-ids <groupId> \
  --enable-azure-rbac --disable-local-accounts
az aks get-credentials -g rg -n aks-prod
kubelogin convert-kubeconfig -l azurecli
```

> **Follow-up trap:** "Why disable local accounts?" — The local `clusterAdmin` kubeconfig (`--admin`) bypasses Entra and can't be audited per user or revoked except by rotating cluster certificates.

### Q18. How do you audit who did what in Azure?
**Level:** Basic

**The Activity Log records management-plane operations per subscription (90 days by default — export via diagnostic settings to Log Analytics/Storage/Event Hub for longer); Entra sign-in and audit logs cover identity; resource diagnostic logs cover data-plane operations.**

> **Follow-up trap:** "Who read the secret from Key Vault?" — That's a **data-plane** event; it's only in Key Vault diagnostic logs (`AuditEvent`) if you enabled diagnostic settings, not in the Activity Log.

---

## 3. Networking

### Q19. Explain VNets and subnets in Azure, and how they differ from AWS VPCs.
**Level:** Basic

**A VNet is a regional private network with one or more address spaces; subnets span all availability zones in the region (unlike AWS, where subnets are per-AZ); Azure reserves 5 IPs per subnet.**

Reserved: network address, .1 default gateway, .2 and .3 Azure DNS mapping, broadcast.

Some services need **dedicated/delegated subnets** with naming or size rules: `GatewaySubnet` (VPN/ER gateway), `AzureFirewallSubnet` (/26), `AzureBastionSubnet` (/26 or larger), App Service VNet integration, PostgreSQL Flexible Server, Container Apps environment.

> **Follow-up trap:** "Can you resize a subnet with resources in it?" — Generally only if no resources would fall outside the new range; for in-use subnets it's often blocked. Plan subnet sizes up front, especially for AKS with Azure CNI (non-overlay).

### Q20. NSG vs ASG?
**Level:** Basic

**An NSG is a stateful, priority-ordered allow/deny rule list applied to subnets and/or NICs; an Application Security Group is a logical grouping of NICs you reference in NSG rules instead of IPs.**

```
NSG rule: priority 100  Allow  Source ASG=asg-web  Dest ASG=asg-app  TCP 8080
          priority 110  Allow  Source ASG=asg-app  Dest ASG=asg-db   TCP 5432
          65000 AllowVnetInBound / 65001 AllowAzureLoadBalancerInBound / 65500 DenyAllInBound (defaults)
```

> **Follow-up trap:** "NSG on both subnet and NIC — evaluation order?" — Inbound: subnet NSG first, then NIC NSG; outbound: NIC first, then subnet. Traffic must be allowed by **both**. Also, the default `AllowVnetInBound` allows all traffic within the VNet **and peered VNets** — many people assume subnets are isolated by default; they aren't.

### Q21. What are service tags?
**Level:** Intermediate

**Service tags are Microsoft-maintained groups of IP prefixes for Azure services (e.g., `Storage.WestEurope`, `AzureCloud`, `AzureFrontDoor.Backend`, `Internet`, `VirtualNetwork`) usable in NSG, Firewall and UDR rules, updated automatically.**

> **Follow-up trap:** "Lock an App Gateway or web app to Front Door only by allowing service tag `AzureFrontDoor.Backend`?" — That allows **every** customer's Front Door. Also validate the `X-Azure-FDID` header against your Front Door ID, or use Private Link origins (Premium).

### Q22. What are system routes and UDRs?
**Level:** Intermediate

**Azure creates system routes (VNet local, peering, internet `0.0.0.0/0`, gateway-learned via BGP); user-defined routes in a route table override them by longest prefix match, typically to force traffic through Azure Firewall/NVA (next hop type VirtualAppliance).**

Route selection: longest prefix wins; on a tie, UDR > BGP > system route.

```bash
az network route-table route create -g rg --route-table-name rt-spoke \
  -n default-to-fw --address-prefix 0.0.0.0/0 \
  --next-hop-type VirtualAppliance --next-hop-ip-address 10.0.1.4
```

> **Follow-up trap:** "Forced tunneling 0.0.0.0/0 to the firewall broke AKS/App Gateway?" — Some platform traffic must reach Azure management endpoints directly (App Gateway v2 needs internet for its management; AKS needs FQDN allow rules for egress via Firewall — use `outboundType: userDefinedRouting` and the AKS FQDN tag). Also check asymmetric routing: return traffic must traverse the same firewall.

### Q23. What changed with "default outbound access", and how should VMs reach the internet?
**Level:** Advanced

**Azure is retiring implicit default outbound internet access for VMs (subnets can be created as private subnets, and newer VNet API versions default to private subnets — check the current cut-over date in docs), so outbound must be explicit: NAT Gateway (recommended), Load Balancer outbound rules, public IP on the VM, or Azure Firewall/NVA.**

| Outbound method | Notes |
|---|---|
| NAT Gateway | Associated with subnet, scalable SNAT ports, static egress IPs — default choice |
| LB outbound rules | Manual SNAT port allocation; exhaustion risk |
| Instance public IP | Per-VM, increases attack surface |
| Azure Firewall | Central inspection + egress control (combine with NAT GW for SNAT scale) |

> **Follow-up trap:** "Intermittent outbound connection failures under load?" — **SNAT port exhaustion** (LB outbound rules or default outbound). Fix with NAT Gateway, connection pooling/keep-alive, more public IPs.

### Q24. VNet peering vs VPN Gateway vs ExpressRoute?
**Level:** Intermediate

**Peering connects VNets over the Microsoft backbone (regional or global, non-transitive); VPN Gateway connects networks over encrypted IPsec tunnels across the internet (site-to-site, point-to-site, VNet-to-VNet); ExpressRoute is a private dedicated connection from on-prem via a connectivity provider.**

| | VNet Peering | VPN Gateway | ExpressRoute |
|---|---|---|---|
| Path | Microsoft backbone | Internet (IPsec) | Private circuit via provider |
| Use | VNet ↔ VNet | On-prem/users ↔ Azure | On-prem ↔ Azure (and Microsoft 365 via Microsoft peering) |
| Bandwidth | VM/NIC limits | SKU-dependent, up to several Gbps | 50 Mbps – 10 Gbps (100 Gbps ExpressRoute Direct) |
| Latency | Lowest | Variable | Predictable |
| Encryption | No (backbone) — encrypt in transit at app or VNet encryption | Yes | No by default (MACsec on Direct, or VPN over ER) |
| Transitive | No | With BGP via hub | With Global Reach between on-prem sites |

> **Follow-up trap:** "Spoke A and Spoke B both peer to the hub — can they talk?" — Not by default (non-transitive). Route through the hub firewall/NVA with UDRs, use **Azure Virtual Network Manager** connected groups, or Virtual WAN. Also check "Allow gateway transit" / "Use remote gateways" flags for spokes to use the hub's VPN/ER gateway.

### Q25. Hub-and-spoke vs Azure Virtual WAN?
**Level:** Advanced

**Hub-and-spoke is a customer-managed hub VNet (firewall, gateways, Bastion, DNS) peered to spokes; Virtual WAN is a Microsoft-managed hub with automatic transitive routing between VNets, branches, VPN and ExpressRoute at large scale.**

| | Customer hub-and-spoke | Virtual WAN |
|---|---|---|
| Control | Full (UDRs, any NVA) | Less granular, managed routing |
| Transit | Via firewall/NVA + UDRs | Built in (any-to-any) |
| Scale | Manual | Many branches/regions |
| Security | Azure Firewall in hub VNet | Secured virtual hub (Firewall Manager) / routing intent |

> **Follow-up trap:** "When not to choose Virtual WAN?" — When you need fine-grained custom routing, specific NVAs not supported in the vWAN hub, or a small single-region estate where its cost/complexity isn't justified.

### Q26. Private Endpoint vs Service Endpoint?
**Level:** Intermediate

**A Service Endpoint extends the subnet's identity to a PaaS service over the Azure backbone while the service keeps its public IP (you firewall the service to that subnet); a Private Endpoint puts a private IP (NIC) from your subnet in front of a specific resource instance via Private Link, so it's reachable privately from VNets, peered VNets and on-prem.**

| | Service Endpoint | Private Endpoint |
|---|---|---|
| Service IP | Public | **Private IP in your VNet** |
| Granularity | Whole service type in region (narrow with service endpoint policies for Storage) | Specific resource (and sub-resource like `blob`) |
| On-prem access | No | Yes (via VPN/ER + DNS) |
| Data exfiltration protection | Weak | Strong |
| DNS changes | None | Required (`privatelink.*` private DNS zones) |
| Cost | Free | Hourly + per GB |

> **Follow-up trap:** "Private endpoint created but app still connects to the public IP?" — DNS. The `privatelink.blob.core.windows.net` private DNS zone isn't linked to the VNet, or on-prem/custom DNS doesn't forward to Azure DNS (168.63.129.16) via **Private DNS Resolver**. Also disable public network access on the resource, or the PE adds nothing.

### Q27. How does private DNS work with Private Endpoints and hybrid networks?
**Level:** Advanced

**Each PaaS public FQDN CNAMEs to a `privatelink.*` name; a private DNS zone linked to your VNets returns the PE's private IP, and on-prem resolvers conditionally forward those zones to an Azure DNS Private Resolver inbound endpoint.**

```
app.blob.core.windows.net
  → CNAME app.privatelink.blob.core.windows.net
      inside VNet (zone linked): A 10.1.2.5
      outside:                   public IP
```

Best practice: centralize `privatelink.*` zones in the connectivity subscription and use Azure Policy (DINE) to auto-register PE DNS records.

> **Follow-up trap:** "Two teams created the same `privatelink.blob.core.windows.net` zone in different subscriptions?" — Only one zone with that name can be linked to a given VNet; split zones cause resolution failures. Centralize.

### Q28. What is Azure Firewall and how does it compare to NSGs and NVAs?
**Level:** Intermediate

**Azure Firewall is a managed, stateful, highly available firewall-as-a-service (Basic/Standard/Premium) with network and application (FQDN) rules, DNAT, threat intelligence, and in Premium TLS inspection, IDPS and URL filtering; NSGs are distributed L4 filters; NVAs are third-party appliances you manage.**

Rule processing order: DNAT → network rules → application rules (within Firewall Policy rule collection groups by priority).

> **Follow-up trap:** "FQDN rule for a non-HTTP protocol?" — Application rules are HTTP/S/MSSQL; for other protocols use **FQDNs in network rules**, which require the firewall's DNS proxy enabled and clients using the firewall as DNS so resolution is consistent.

### Q29. Load Balancer vs Application Gateway vs Front Door vs Traffic Manager?
**Level:** Intermediate

**Azure Load Balancer is regional L4 (TCP/UDP); Application Gateway is regional L7 with WAF, path routing and TLS termination; Front Door is global L7 anycast edge (CDN + WAF + global HTTP load balancing); Traffic Manager is global DNS-based routing for any protocol.**

| | Load Balancer | Application Gateway | Front Door | Traffic Manager |
|---|---|---|---|---|
| Scope | Regional (cross-region LB tier exists) | Regional | Global | Global |
| Layer | 4 | 7 | 7 | DNS |
| WAF | No | Yes (WAF v2) | Yes | No |
| TLS termination | No | Yes | Yes (at edge) | No |
| Caching/CDN | No | No | Yes | No |
| Failover speed | Fast | Fast | Fast (anycast) | DNS TTL-bound |
| Non-HTTP | Yes | No | No | Yes |

Decision: HTTP + global → Front Door; HTTP + regional/private → Application Gateway (often behind Front Door); non-HTTP regional → Load Balancer; non-HTTP global → Traffic Manager (or cross-region LB).

> **Follow-up trap:** "Basic Load Balancer?" — Basic SKU LB and Basic public IPs were retired (September 2025) — Standard is closed by default (needs NSG to allow inbound) and zone-redundant. Also: Front Door classic and CDN-from-Microsoft classic are on retirement paths — use Front Door Standard/Premium.

### Q30. What is Application Gateway for Containers vs AGIC?
**Level:** Advanced

**Application Gateway for Containers (AGC) is the newer L7 load balancer for AKS, driven by the Gateway API (and Ingress) via an ALB Controller with near-real-time updates; AGIC is the older Ingress controller that reconfigures a classic App Gateway v2 and suffers slow config propagation.**

Other AKS ingress options: application routing add-on (managed NGINX — note community ingress-nginx retirement plans; check current guidance), Istio-based service mesh add-on gateways.

> **Follow-up trap:** "Why does AGIC cause 502s during deploys?" — App Gateway backend pool updates lag pod changes; pods terminate before removal. Mitigate with `preStop` sleeps and connection draining, or move to AGC.

### Q31. How do you securely access VMs without public IPs?
**Level:** Basic

**Azure Bastion (managed RDP/SSH over TLS from the portal or native client, in `AzureBastionSubnet`) or Just-In-Time VM access via Defender for Cloud; plus Entra ID login for VMs instead of local passwords/keys.**

```bash
az network bastion ssh -n bas-hub -g rg-hub --target-resource-id <vmId> \
  --auth-type AAD
```

> **Follow-up trap:** "Bastion SKUs?" — Developer (free, limited, shared), Basic, Standard (native client, IP-based connection, scaling), Premium (session recording, private-only). Native client / tunneling needs Standard+.

### Q32. What are NSG flow logs vs VNet flow logs and Traffic Analytics?
**Level:** Intermediate

**Network Watcher flow logs capture 5-tuple allow/deny flows; VNet flow logs (the successor — NSG flow logs are being retired, no new ones after mid-2025) log at VNet/subnet/NIC level including encryption status and AVNM rules; Traffic Analytics processes them into Log Analytics insights.**

Other Network Watcher tools: IP flow verify, next hop, connection troubleshoot, packet capture, effective security rules/routes.

```bash
az network nic show-effective-route-table -g rg -n vm1-nic -o table
az network watcher test-ip-flow --vm vm1 -g rg --direction Inbound \
  --protocol TCP --local 10.0.1.4:443 --remote 203.0.113.10:50000
```

> **Follow-up trap:** "VM unreachable — first two checks?" — **Effective security rules** (combined subnet+NIC NSGs) and **effective routes** (a UDR sending traffic to a dead NVA).

### Q33. What is Azure DDoS Protection?
**Level:** Intermediate

**All Azure public IPs get infrastructure-level DDoS protection by default; DDoS Network Protection (per VNet plan) and DDoS IP Protection (per public IP) add adaptive tuning, telemetry, alerting, rapid response support and cost protection.**

> **Follow-up trap:** "Does DDoS protection stop L7 attacks?" — No; pair with WAF on Front Door/App Gateway for HTTP floods and bot traffic.

### Q34. How do availability zones and region pairs factor into networking design?
**Level:** Intermediate

**Use zone-redundant resources (Standard public IP/LB, App Gateway v2, Azure Firewall across zones, zone-redundant gateways) so one zone failure doesn't break ingress/egress; region pairs (where present) give sequential platform updates and prioritized recovery and are typical GRS replication targets.**

> **Follow-up trap:** "NAT Gateway is zone-redundant?" — Classic NAT Gateway is zonal (or no-zone); for zone resiliency deploy per-zone NAT gateways with zonal subnets/resources, or use the newer StandardV2 NAT Gateway which supports zone redundancy — verify current SKU capabilities.

### Q35. What is Azure Virtual Network Manager (AVNM)?
**Level:** Advanced

**AVNM centrally manages connectivity (hub-and-spoke or mesh topologies via network groups) and security admin rules — which are evaluated before NSGs and can't be overridden by app teams — across subscriptions and regions.**

> **Follow-up trap:** "Security admin rule Allow vs Always Allow?" — `Allow` lets traffic continue to NSG evaluation; `Always Allow` bypasses NSGs; `Deny` blocks regardless of NSGs. Great for org-wide "deny RDP/SSH from internet" guardrails.

---

## 4. Virtual Machines & Scale Sets

### Q36. Availability sets vs availability zones?
**Level:** Basic

**Availability sets spread VMs across fault domains (racks) and update domains within one datacenter (99.95% SLA); availability zones place VMs in physically separate datacenters in a region (99.99% SLA for two+ VMs across zones).**

| | Availability set | Availability zones |
|---|---|---|
| Protects against | Rack/host failure, planned maintenance | Whole datacenter failure |
| Latency | Lowest | Slightly higher cross-zone |
| SLA (multi-VM) | 99.95% | 99.99% |
| Combine? | No — a VM is in a set **or** a zone | |

> **Follow-up trap:** "Can you move an existing VM into a zone or availability set?" — Not in place; you recreate it (or use zonal move/Resource Mover tooling) from its disks.

### Q37. VM Scale Sets: Uniform vs Flexible orchestration?
**Level:** Intermediate

**VMSS deploys and autoscales identical VMs; Flexible orchestration (recommended default) manages standard VM resources with zone/fault-domain spreading and mixed Spot/regular instances, while Uniform uses identical scale-set-model instances (legacy-style, used historically by AKS node pools).**

Autoscale rules (metric-based, schedule-based, predictive), automatic OS image upgrades, rolling upgrade policy, instance repair (health extension / LB probe).

> **Follow-up trap:** "Changed the scale set model, but instances didn't change?" — With upgrade policy `Manual`, instances stay on the old model until you `az vmss update-instances`; `Rolling`/`Automatic` apply it.

### Q38. Azure managed disk types?
**Level:** Intermediate

**Standard HDD, Standard SSD, Premium SSD, Premium SSD v2, and Ultra Disk — Premium SSD v2 and Ultra let you set IOPS/throughput independently of size.**

| Type | Use |
|---|---|
| Standard HDD | Dev/test, backup |
| Standard SSD | Light prod, web servers |
| Premium SSD (v1) | Production; performance tied to size tier; bursting |
| Premium SSD v2 | Production DBs; IOPS/throughput tunable independently; sub-ms latency |
| Ultra Disk | Highest IOPS/throughput, tunable live (SAP HANA, top-tier DBs) |

Redundancy: LRS or ZRS disks (ZRS for Premium/Standard SSD v1). Encryption at rest by default (SSE with platform keys; CMK via Disk Encryption Set; encryption at host for temp disk/cache).

> **Follow-up trap:** "Temp disk (D: / /dev/sdb) data after resize/redeploy?" — Lost. It's ephemeral local storage. Ephemeral OS disks (used for AKS nodes) are also non-persistent but fast and free.

### Q39. What are Azure Spot VMs and eviction policies?
**Level:** Intermediate

**Spot VMs use spare capacity at a deep discount with no SLA; when Azure needs capacity (or price exceeds your max), they're evicted with ~30 seconds notice via Scheduled Events, either Deallocated (disks kept, still billed for storage) or Deleted.**

> **Follow-up trap:** "AKS Spot node pool — what's special?" — Spot pools get a taint `kubernetes.azure.com/scalesetpriority=spot:NoSchedule`; workloads need a toleration (and node affinity) to land there. Never run system pool on Spot.

### Q40. Azure VM pricing/commitment options?
**Level:** Basic

**Pay-as-you-go, Reservations (1/3-year for specific VM family/region with instance size flexibility), Azure Savings Plan for Compute (1/3-year hourly spend commitment across services/regions), Spot, and Azure Hybrid Benefit (reuse Windows Server/SQL Server licenses with Software Assurance).**

> **Follow-up trap:** "Reservation or Savings Plan?" — Reservations give bigger discounts for stable, known VM families/regions; Savings Plans are flexible across families/regions/services. Commonly: reservations for the rock-solid baseline, savings plan for the variable steady part.

### Q41. How do you patch and manage VMs at scale?
**Level:** Intermediate

**Azure Update Manager for assessment and scheduled patching (VMs and Arc-enabled servers), Azure Policy/Machine Configuration for configuration compliance, VM extensions / cloud-init / Custom Script Extension for bootstrap, and Azure Compute Gallery for versioned golden images (built with Azure Image Builder or Packer).**

> **Follow-up trap:** "Automation Update Management?" — Retired (with the Log Analytics/MMA agent, retired August 2024). Use Azure Update Manager and Azure Monitor Agent.

---

## 5. AKS

### Q42. What are system vs user node pools in AKS?
**Level:** Basic

**System node pools host critical add-ons (CoreDNS, metrics-server, konnectivity, CSI) and must exist (at least one, Linux); user node pools run application workloads and can scale to zero, use different VM sizes/OS (Windows), Spot, or GPUs.**

```bash
az aks nodepool add -g rg --cluster-name aks-prod -n apppool \
  --mode User --node-count 3 --zones 1 2 3 \
  --enable-cluster-autoscaler --min-count 3 --max-count 20 \
  --node-vm-size Standard_D8ds_v5
az aks nodepool update -g rg --cluster-name aks-prod -n systempool \
  --node-taints CriticalAddonsOnly=true:NoSchedule
```

> **Follow-up trap:** "App pods landing on system nodes?" — Taint the system pool with `CriticalAddonsOnly=true:NoSchedule`. And spread pools across zones 1/2/3 — zones can only be set at pool creation.

### Q43. AKS networking: kubenet vs Azure CNI vs Azure CNI Overlay vs Cilium?
**Level:** Advanced

**Kubenet gives pods IPs from a private CIDR with NAT and route tables (being retired in 2028); Azure CNI (flat/VNet) gives every pod a VNet IP; Azure CNI Overlay gives pods IPs from a private overlay CIDR while nodes use VNet IPs — the recommended default; Azure CNI powered by Cilium adds an eBPF dataplane and network policy.**

| | Kubenet | Azure CNI (VNet IPs) | Azure CNI Overlay | CNI powered by Cilium |
|---|---|---|---|---|
| Pod IPs | Private, NAT'd | VNet IPs | Private overlay CIDR | Overlay or VNet |
| VNet IP consumption | Nodes only | Nodes + all pods (huge) | Nodes only | Depends on mode |
| Pod reachable directly from VNet/on-prem | No | **Yes** | No (SNAT to node IP outbound) | Depends |
| Scale | Max ~400 nodes (route table) | IP-bound | Large | Large |
| Network policy | Calico | Azure NPM/Calico/Cilium | Calico/Cilium | Cilium (built in) |
| Status | **Retiring (March 2028)** | Supported; dynamic IP allocation (pod subnet) variant | **Recommended** | Recommended for policy/observability |

```bash
az aks create -g rg -n aks-prod --network-plugin azure \
  --network-plugin-mode overlay --pod-cidr 192.168.0.0/16 \
  --network-dataplane cilium
```

> **Follow-up trap:** "On-prem system must call pods directly by pod IP?" — Overlay can't do that; use flat Azure CNI (or expose via internal LB/ingress, which is the better design anyway). Also plan for IP exhaustion with flat CNI: (max pods per node + 1) × nodes, plus surge nodes during upgrades.

### Q44. How does AKS workload identity work?
**Level:** Advanced

**AKS exposes an OIDC issuer; you create a user-assigned managed identity (or app registration) with a federated credential whose subject is `system:serviceaccount:<ns>:<sa>`, annotate the Kubernetes ServiceAccount with the client ID, label pods `azure.workload.identity/use: "true"`, and the webhook injects a projected token that the Azure SDK exchanges for an Entra token.**

```bash
az aks update -g rg -n aks-prod --enable-oidc-issuer --enable-workload-identity
ISSUER=$(az aks show -g rg -n aks-prod --query oidcIssuerProfile.issuerUrl -o tsv)
az identity federated-credential create --name payments-fic \
  --identity-name id-payments -g rg --issuer "$ISSUER" \
  --subject system:serviceaccount:payments:payments-api \
  --audiences api://AzureADTokenExchange
```

```yaml
apiVersion: v1
kind: ServiceAccount
metadata:
  name: payments-api
  namespace: payments
  annotations:
    azure.workload.identity/client-id: "<UAMI client id>"
---
# Pod template
metadata:
  labels:
    azure.workload.identity/use: "true"
spec:
  serviceAccountName: payments-api
```

> **Follow-up trap:** "What about AAD Pod Identity?" — Deprecated (it intercepted IMDS calls via NMI DaemonSet); migrate to workload identity. Common failure: missing pod **label** (it's a label, not an annotation, since newer versions), subject mismatch in namespace/SA name, or old SDK without `WorkloadIdentityCredential`.

### Q45. How do you integrate AKS with ACR?
**Level:** Intermediate

**Grant the cluster's kubelet identity the `AcrPull` role on the registry (`az aks update --attach-acr`), so nodes pull images without imagePullSecrets; for private setups use ACR Premium with a private endpoint.**

```bash
az aks update -g rg -n aks-prod --attach-acr acrprod
az aks check-acr -g rg -n aks-prod --acr acrprod.azurecr.io
```

ACR features: geo-replication (Premium), tasks (builds), content trust/notation signing, Defender for Containers scanning, artifact cache (pull-through), repository-scoped tokens, retention for untagged manifests.

> **Follow-up trap:** "ImagePullBackOff with 401 from ACR after recreating the registry?" — The role assignment was on the old ACR resource ID. Also check that ACR public access is disabled but the cluster's VNet has the private endpoint + `privatelink.azurecr.io` DNS linked (and the data endpoint `*.data.azurecr.io` resolves privately).

### Q46. How do you upgrade an AKS cluster safely?
**Level:** Advanced

**Check the supported versions and deprecated APIs, upgrade control plane then node pools one minor version at a time (or with auto-upgrade channels), use max surge, PDBs and planned maintenance windows; node OS image updates are a separate channel.**

```bash
az aks get-upgrades -g rg -n aks-prod -o table
az aks upgrade -g rg -n aks-prod --kubernetes-version 1.33.x --control-plane-only
az aks nodepool upgrade -g rg --cluster-name aks-prod -n apppool \
  --kubernetes-version 1.33.x --max-surge 33%
```

| Channel | Options |
|---|---|
| Cluster auto-upgrade | none, patch, stable, rapid, node-image |
| Node OS auto-upgrade | None, Unmanaged, SecurityPatch, NodeImage |

Support: AKS supports N-2 GA minor versions (~12 months each); **LTS** (Premium tier) extends to 2 years.

> **Follow-up trap:** "Upgrade stuck draining nodes?" — Restrictive PDBs (e.g., `minAvailable` = replicas). Newer AKS lets you set `--drain-timeout`, `--node-soak-duration` and undrainable-node behavior; fix the PDBs or scale replicas first. Blue-green node pools are the low-risk alternative: add a new pool at the new version, cordon/drain old, delete.

### Q47. How does autoscaling work in AKS?
**Level:** Intermediate

**HPA scales pods on metrics, KEDA (managed add-on) scales pods on events (queues, Prometheus, cron) including to zero, the Cluster Autoscaler adds/removes nodes in existing node pools when pods are unschedulable, and Node Auto Provisioning (Karpenter-based) picks optimal VM sizes dynamically.**

> **Follow-up trap:** "Cluster autoscaler doesn't scale up even though pods are Pending?" — Pool already at `max-count`, pod requests exceed largest VM in the pool, zone/PVC affinity can't be satisfied, quota (vCPU per family per region) exhausted, or pending reason isn't resources (taints, node selector).

### Q48. What is a private AKS cluster and what are the access patterns?
**Level:** Advanced

**A private cluster's API server has only a private IP (via private endpoint or API Server VNet Integration), so kubectl/CI must run from a connected network — jump box/Bastion, self-hosted runners in the VNet, VPN/ER — or via `az aks command invoke`.**

```bash
az aks command invoke -g rg -n aks-prod --command "kubectl get pods -A"
```

Alternatives: public API server with **authorized IP ranges**; API Server VNet Integration (no private endpoint/tunnel).

> **Follow-up trap:** "GitHub-hosted runners can't deploy to private AKS?" — They're on the internet. Use self-hosted runners in the VNet (or AKS-hosted runners like ARC), `command invoke`, or a GitOps pull model (Flux/ArgoCD inside the cluster) — pull-based GitOps avoids exposing the API server entirely.

### Q49. AKS egress control: outbound types?
**Level:** Advanced

**`loadBalancer` (default, SNAT via Standard LB), `managedNATGateway`, `userAssignedNATGateway`, `userDefinedRouting` (send 0.0.0.0/0 to Azure Firewall/NVA), and `none` (bring your own, e.g., fully isolated with network-isolated clusters).**

> **Follow-up trap:** "Using userDefinedRouting with Azure Firewall — what must you allow?" — The required AKS FQDNs (use the `AzureKubernetesService` FQDN tag), API server, MCR, ACR, Entra login, Ubuntu/Azure Linux package repos if used, and Azure Monitor endpoints; otherwise nodes fail to register.

### Q50. How do you manage secrets in AKS?
**Level:** Intermediate

**Use the Azure Key Vault provider for Secrets Store CSI Driver (add-on) with workload identity to mount secrets (optionally sync to K8s Secrets), or External Secrets Operator; enable KMS etcd encryption with a Key Vault key for K8s Secrets at rest.**

> **Follow-up trap:** "Secret rotated in Key Vault, pod still uses the old value?" — Enable CSI rotation polling (`--enable-secret-rotation`, interval), and the app must re-read the file (env vars from synced secrets need a pod restart — use Reloader or similar).

### Q51. What is AKS Automatic?
**Level:** Intermediate

**AKS Automatic is an opinionated AKS mode where Azure preconfigures production best practices — node auto-provisioning, Azure CNI Overlay with Cilium, workload identity, managed ingress, deployment safeguards, auto-upgrades, and monitoring — so teams manage workloads rather than node pools.**

> **Follow-up trap:** "Automatic vs Standard?" — Standard gives full control (custom node pools, networking choices); Automatic trades flexibility for guardrails (e.g., blocks some non-compliant configs via deployment safeguards).

### Q52. AKS pricing tiers and SLA?
**Level:** Basic

**Free tier (no financially backed API server SLA, for dev/test), Standard tier (uptime SLA — 99.95% with availability zones, 99.9% without — and higher scale), Premium tier (Standard + LTS).**

> **Follow-up trap:** "Production on Free tier?" — The API server has no financially backed SLA and limited scaling; always Standard for prod.

### Q53. How do you monitor AKS?
**Level:** Intermediate

**Azure Monitor managed service for Prometheus + Azure Managed Grafana for metrics, Container Insights (Azure Monitor Agent → Log Analytics) for logs/inventory, control-plane resource logs via diagnostic settings, and Application Insights/OpenTelemetry for app traces.**

> **Follow-up trap:** "Log Analytics bill exploding from AKS?" — Container stdout ingestion and `kube-audit` diagnostic logs. Use **Basic logs**/auxiliary tables for verbose data, filter namespaces via ConfigMap/DCR, choose `kube-audit-admin` instead of full `kube-audit`, set retention.

### Q54. Troubleshoot: AKS pods can't reach an Azure SQL database over a private endpoint.
**Level:** Advanced

**Check DNS first (does the SQL FQDN resolve to the private IP from inside a pod?), then network path (NSG, UDR/firewall, peering), then the database side (public access disabled is fine, but connection policy/ports and firewall), then auth (workload identity token / Entra login on SQL).**

```bash
kubectl run -it dbg --image=busybox:1.36 --rm -- nslookup mydb.database.windows.net
# expect: mydb.privatelink.database.windows.net -> 10.x.x.x
kubectl run -it nc --image=busybox:1.36 --rm -- nc -zv mydb.database.windows.net 1433
```

> **Follow-up trap:** "DNS resolves the private IP but connection hangs?" — Azure SQL **Redirect** connection policy requires ports **11000–11999** to the database hosts in addition to 1433 (inside Azure). A firewall/NSG allowing only 1433 breaks it; allow the range or use Proxy policy.

---
## 6. App Service, Functions, Container Apps

### Q55. How does App Service work — plans, scaling, and deployment slots?
**Level:** Intermediate

**App Service is managed web hosting where apps run on an App Service Plan (the VM fleet you pay for, by SKU tier); multiple apps can share a plan; scale up = bigger SKU, scale out = more instances (manual, autoscale rules, or automatic scaling); deployment slots are live staging environments you swap with production.**

```bash
az webapp deployment slot create -g rg -n app-prod --slot staging
az webapp deploy -g rg -n app-prod --slot staging --src-path app.zip
az webapp deployment slot swap -g rg -n app-prod --slot staging --target-slot production
```

Slot swap warms up the staging instances first, then swaps routing — near-zero downtime and instant rollback (swap back).

> **Follow-up trap:** "Staging slot connected to the prod DB after swap?" — App settings/connection strings **swap with the code** unless marked **deployment slot setting** (sticky). Mark environment-specific settings sticky. Also: App Service networking — inbound privacy via Private Endpoint, outbound into a VNet via **VNet integration** (they're separate features).

### Q56. Azure Functions hosting plans?
**Level:** Intermediate

**Flex Consumption (recommended serverless: per-execution billing, VNet integration, always-ready instances, fast scale), Consumption (legacy serverless — Linux Consumption is on a retirement path), Premium (Elastic Premium: pre-warmed instances, no cold start, VNet), and Dedicated (App Service plan) — plus hosting in Container Apps.**

| Plan | Cold start | VNet | Scale | Use |
|---|---|---|---|---|
| Flex Consumption | Mitigated with always-ready | Yes | Fast, per-function | Default new serverless |
| Consumption | Yes | No | Event-driven | Legacy/simple |
| Premium | No (pre-warmed) | Yes | Elastic | Latency-sensitive, long-running |
| Dedicated | No (Always On) | Yes | Manual/autoscale | Existing plan capacity |

Key concepts: triggers and bindings, Durable Functions (orchestrations, fan-out/fan-in), host.json, `AzureWebJobsStorage`.

> **Follow-up trap:** "Function stops triggering after you locked down the storage account?" — The Functions runtime depends on its storage account (`AzureWebJobsStorage`) for triggers/leases; network-restricting it requires VNet integration and private endpoints for blob/queue/table (and file where used), or identity-based connections.

### Q57. What is Azure Container Apps and when do you choose it over AKS?
**Level:** Intermediate

**Container Apps is a serverless container platform built on Kubernetes with KEDA autoscaling (including scale-to-zero), Envoy ingress, revisions with traffic splitting, Dapr integration, and jobs — without exposing the Kubernetes API.**

| | Container Apps | AKS | App Service |
|---|---|---|---|
| K8s API access | No | Yes | No |
| Scale to zero | Yes (KEDA) | With KEDA/NAP | No |
| Ops burden | Low | High | Lowest |
| Custom operators/CRDs, service mesh, DaemonSets | No | Yes | No |
| Best for | Microservices, event-driven, APIs | Platform teams, complex workloads | Web apps/APIs (code or container) |

> **Follow-up trap:** "Container Apps revisions — single vs multiple mode?" — Single: new revision replaces old automatically. Multiple: keep several active and split traffic by weight (canary/blue-green) — deactivate old revisions manually.

### Q58. How do you choose Azure compute for a new service?
**Level:** Basic

**VM/VMSS when you need OS control or legacy software; App Service for web apps/APIs with minimal ops; Functions for event-driven short tasks; Container Apps for containerized microservices without Kubernetes ops; AKS when you need full Kubernetes; Batch for HPC/batch jobs.**

> **Follow-up trap:** "Why not just put everything on AKS?" — Operational cost: upgrades, node management, security patching, networking expertise. Choose the highest abstraction that meets requirements.

### Q59. How do you secure App Service / Functions?
**Level:** Intermediate

**Managed identity for outbound auth (Key Vault references in app settings), Private Endpoint for inbound privacy or access restrictions (IP/service tag/Front Door header), VNet integration for outbound, HTTPS-only + minimum TLS, built-in authentication (Easy Auth) with Entra, disable FTP/basic publishing credentials, and Defender for App Service.**

```
@Microsoft.KeyVault(SecretUri=https://kv-prod.vault.azure.net/secrets/DbPassword/)
```

> **Follow-up trap:** "Key Vault reference shows an error in the portal?" — The app's managed identity lacks `Key Vault Secrets User` (or get permission), or Key Vault firewall blocks the app — need VNet integration + route to the KV private endpoint (and set `vnetRouteAllEnabled`/outbound routing accordingly).

---

## 7. Storage

### Q60. What does a storage account contain and what account types exist?
**Level:** Basic

**A storage account is a namespace for Blob (incl. Data Lake Gen2 with hierarchical namespace), Files, Queues, and Tables; General-purpose v2 is the standard type, with Premium block blob, Premium file shares, and Premium page blob types for low latency.**

> **Follow-up trap:** "Enable hierarchical namespace later?" — It's possible to upgrade an existing account to ADLS Gen2 in many cases, but it's one-way and some features aren't compatible — decide at creation for analytics workloads.

### Q61. Explain blob access tiers.
**Level:** Basic

**Hot (frequent access, highest storage cost, lowest access cost), Cool (infrequent, min 30 days), Cold (rarely accessed, min 90 days), and Archive (offline, min 180 days, rehydration takes hours) — managed with lifecycle management policies.**

| Tier | Online | Min retention (early deletion charge) | Retrieval |
|---|---|---|---|
| Hot | Yes | — | ms |
| Cool | Yes | 30 days | ms |
| Cold | Yes | 90 days | ms |
| Archive | **No** | 180 days | Rehydrate: hours (Standard up to ~15h, High priority faster) |

```json
{
  "rules": [{
    "name": "logs", "enabled": true, "type": "Lifecycle",
    "definition": {
      "filters": {"blobTypes": ["blockBlob"], "prefixMatch": ["logs/"]},
      "actions": {"baseBlob": {
        "tierToCool": {"daysAfterModificationGreaterThan": 30},
        "tierToArchive": {"daysAfterModificationGreaterThan": 90},
        "delete": {"daysAfterModificationGreaterThan": 365}}}
    }
  }]
}
```

> **Follow-up trap:** "Read an archived blob directly?" — You can't; rehydrate by changing tier or copying to an online tier first. Archive isn't supported with ZRS/GZRS redundancy.

### Q62. Explain storage redundancy: LRS, ZRS, GRS, RA-GRS, GZRS, RA-GZRS.
**Level:** Intermediate

**LRS keeps 3 copies in one datacenter; ZRS keeps 3 copies across availability zones; GRS = LRS + async copy to the paired region (LRS there, 6 copies total); GZRS = ZRS + async copy to the paired region; RA-* adds read access to the secondary endpoint.**

| Option | Survives | Secondary readable | RPO to secondary |
|---|---|---|---|
| LRS | Disk/rack failure | — | — |
| ZRS | Zone failure | — | — |
| GRS | Region failure (after failover) | No | Async (typically < 15 min, no SLA except with priority replication) |
| RA-GRS | Region failure | **Yes** (`-secondary` endpoint) | Async |
| GZRS | Zone + region | No | Async |
| RA-GZRS | Zone + region | Yes | Async |

> **Follow-up trap:** "After a customer-initiated failover, is my account still geo-redundant?" — After an unplanned failover the account becomes **LRS** in the new primary until you reconfigure geo-redundancy, and any data not yet replicated is lost (check `Last Sync Time`). Planned failover exists for DR drills without data loss.

### Q63. SAS tokens vs access keys vs Entra ID auth?
**Level:** Intermediate

**Access keys give full control over the whole account (like root); SAS tokens grant scoped, time-limited permissions — user delegation SAS (signed with Entra credentials, recommended), service SAS, or account SAS (both signed with an account key); Entra ID RBAC with managed identities is the preferred auth.**

| | Access key | Account/Service SAS | User delegation SAS | Entra ID (RBAC) |
|---|---|---|---|---|
| Signed by | — | Account key | Entra credentials | — |
| Scope | Everything | Configurable | Blob/ADLS | Role + scope |
| Revocation | Rotate key (breaks all) | Rotate key or stored access policy | Revoke user delegation keys | Remove role |
| Audit identity | No | No | Yes (who created it) | Yes |

```bash
az storage blob generate-sas --account-name stapp -c reports -n q3.pdf \
  --permissions r --expiry 2026-12-01T00:00Z --auth-mode login --as-user --https-only
az storage account update -g rg -n stapp --allow-shared-key-access false
```

> **Follow-up trap:** "How do you revoke a leaked account SAS?" — You can't revoke an ad-hoc SAS individually: rotate the account key that signed it (or use **stored access policies** for service SAS so you can delete the policy). This is why you disable shared key access and use user delegation SAS.

### Q64. How do you protect blobs from deletion and ransomware?
**Level:** Intermediate

**Enable soft delete for blobs and containers, blob versioning, point-in-time restore (block blobs), resource locks on the account, immutable storage (time-based retention or legal hold, locked policies for WORM), and Azure Backup vaulted backups for blobs.**

> **Follow-up trap:** "Locked time-based retention policy — can an admin shorten it?" — No; once locked, retention can only be extended, and the account/container can't be deleted while immutable blobs exist. Test unlocked first.

### Q65. How do you restrict network access to a storage account?
**Level:** Intermediate

**Disable public network access and use Private Endpoints (per sub-resource: blob, file, queue, table, dfs, web), or keep public endpoint with the storage firewall allowing selected VNets (service endpoints), IPs, and resource instances / trusted Microsoft services.**

> **Follow-up trap:** "Portal shows 'This request is not authorized' when browsing blobs after locking down?" — Your browser/client is outside the allowed networks; the data-plane calls go from your machine, not from Azure. Use a jump host in the VNet or temporarily allow your IP.

---

## 8. Databases

### Q66. Azure SQL Database vs SQL Managed Instance vs SQL Server on VM?
**Level:** Intermediate

**Azure SQL Database is a fully managed single database/elastic pool (PaaS, DB-scoped features); SQL Managed Instance is near-100% SQL Server compatibility (instance features like SQL Agent, cross-DB queries, CLR) as PaaS in your VNet; SQL Server on VM gives full OS control (IaaS).**

Purchasing: **DTU** (bundled) or **vCore** (General Purpose, Business Critical, Hyperscale), serverless compute (auto-pause) for single DBs.

| Tier | Storage | HA | Use |
|---|---|---|---|
| General Purpose | Remote premium storage | Failover to spare compute | Most workloads |
| Business Critical | Local SSD, Always On AG (4 replicas, 1 readable) | Fast failover, read scale-out | Low latency, high IO |
| Hyperscale | Distributed page servers, up to 100+ TB | Named/HA replicas, fast backups/restore | Large/growing DBs |

> **Follow-up trap:** "Zone redundancy?" — Available for most tiers (General Purpose, Business Critical, Hyperscale) in supported regions — it must be enabled; it isn't automatic.

### Q67. Geo-replication vs failover groups (Azure SQL)?
**Level:** Advanced

**Active geo-replication creates readable secondaries per database (up to 4) with manual failover and per-database endpoints; failover groups manage a group of databases (or a whole Managed Instance) with listener endpoints (`<fog>.database.windows.net` read-write, `<fog>.secondary...` read-only) that stay the same after failover, with optional automatic failover policy.**

> **Follow-up trap:** "Why does the connection string stay valid after failover?" — Apps use the failover-group **listener** DNS name, which is repointed. With geo-replication alone, apps must change connection strings. Also, async replication means forced failover can lose recent transactions (RPO ~seconds).

### Q68. Azure Database for PostgreSQL Flexible Server — HA and networking?
**Level:** Intermediate

**Flexible Server (Single Server was retired March 2025) offers zone-redundant HA (standby in another zone, synchronous) or same-zone HA, read replicas (including cross-region), PITR backups up to 35 days with geo-redundant backup option, and two networking modes: private access (VNet integration into a delegated subnet) or public access with firewall rules + Private Endpoint.**

```bash
az postgres flexible-server create -g rg -n pg-prod --tier GeneralPurpose \
  --sku-name Standard_D4ds_v5 --high-availability ZoneRedundant \
  --zone 1 --standby-zone 2 --vnet vnet-spoke --subnet snet-pg \
  --private-dns-zone pg-prod.private.postgres.database.azure.com
```

> **Follow-up trap:** "Switch from VNet-integrated (private access) to Private Endpoint later?" — The networking mode is chosen at creation; changing it historically required recreating/migrating the server — choose carefully (check current docs for migration options). Also use PgBouncer (built-in) for connection pooling and Entra auth instead of passwords.

### Q69. What are Cosmos DB's consistency levels?
**Level:** Advanced

**Five levels, from strongest to weakest: Strong, Bounded Staleness, Session (default), Consistent Prefix, and Eventual — trading consistency for latency, availability and throughput (RU cost).**

| Level | Guarantee | Typical use |
|---|---|---|
| Strong | Linearizable reads | Financial; not available with multi-region writes |
| Bounded staleness | Reads lag by at most K versions or T time | Global apps needing near-strong |
| Session | Read-your-writes, monotonic within a session | Default; user-centric apps |
| Consistent prefix | No out-of-order reads | Social feeds |
| Eventual | No ordering guarantee | Counters, likes |

> **Follow-up trap:** "Strong consistency across regions costs what?" — Higher write latency (must commit across regions) and 2x RU for reads vs weaker levels; it's incompatible with multi-region writes.

### Q70. How do you design a Cosmos DB partition key, and what is an RU?
**Level:** Advanced

**A Request Unit normalizes the cost of operations (≈1 RU for a 1 KB point read); throughput is provisioned (manual/autoscale) or serverless; the partition key must have high cardinality and spread both storage and request load evenly, ideally appearing in most query filters.**

Limits: a logical partition maxes at 20 GB; cross-partition queries fan out and cost more RUs; hierarchical partition keys help multi-tenant hot spots.

> **Follow-up trap:** "429 Too Many Requests at low average RU?" — Hot logical/physical partition, since provisioned RUs are divided across physical partitions. Fix the key (synthetic/hierarchical), not just the RU number.

---

## 9. Key Vault

### Q71. Key Vault access policies vs Azure RBAC?
**Level:** Intermediate

**Access policies are the legacy vault-level permission model (per identity, per object type — all secrets or none); Azure RBAC for Key Vault is the recommended model — roles like Key Vault Secrets User/Officer, Crypto User, Administrator assignable down to individual secrets, governed by PIM and Azure Policy.**

| | Access policies | Azure RBAC |
|---|---|---|
| Granularity | Vault-wide per object type | Vault or individual secret/key/cert |
| Who can grant | Anyone with `Microsoft.KeyVault/vaults/write` (Contributor!) | Only role-assignment writers (Owner/UAA/RBAC Admin) |
| PIM / Conditions | No | Yes |
| Status | Legacy | Default for newer API versions — recommended |

```bash
az keyvault update -g rg -n kv-prod --enable-rbac-authorization true
az role assignment create --assignee <miObjectId> --role "Key Vault Secrets User" \
  --scope $(az keyvault show -n kv-prod --query id -o tsv)/secrets/DbPassword
```

> **Follow-up trap:** "Why is the access-policy model a privilege-escalation risk?" — A Contributor on the vault can add an access policy granting themselves full secret access. With RBAC, Contributor can't grant data-plane access. Switching models on an existing vault immediately invalidates existing access policies — plan role assignments first.

### Q72. What are soft delete and purge protection in Key Vault?
**Level:** Intermediate

**Soft delete (mandatory, 7–90 days retention) keeps deleted vaults/objects recoverable; purge protection prevents anyone — including admins — from permanently purging them until retention ends.**

> **Follow-up trap:** "Terraform destroy then apply fails: vault name already exists?" — The vault is soft-deleted and its name is reserved; recover it or (if no purge protection) purge it. With purge protection on, you must wait out the retention period or pick a new name.

### Q73. Key Vault Standard vs Premium vs Managed HSM, and how are keys rotated?
**Level:** Advanced

**Standard uses software-protected keys; Premium adds HSM-protected keys (FIPS 140 validated HSMs, multi-tenant); Managed HSM is a single-tenant, customer-controlled HSM pool for strict compliance; keys can auto-rotate via rotation policies, secrets via Event Grid near-expiry events + Functions or service-native rotation.**

> **Follow-up trap:** "Customer-managed key for storage rotated — do you need to re-encrypt?" — No; services using versionless key URIs automatically pick up the new key version (wrapping the data encryption key again), without re-encrypting data.

---

## 10. Monitoring & KQL

### Q74. Azure Monitor vs Log Analytics vs Application Insights?
**Level:** Basic

**Azure Monitor is the umbrella platform (metrics, logs, alerts, workbooks); Log Analytics workspaces store and query log data with KQL; Application Insights is Monitor's APM feature (requests, dependencies, exceptions, traces, availability tests) storing data in a Log Analytics workspace (workspace-based).**

```
Sources: platform metrics ─────────────────► Metrics DB (93 days)
         resource logs ── diagnostic settings ─► Log Analytics / Storage / Event Hub
         VM/AKS ── Azure Monitor Agent + DCR ─► Log Analytics
         apps ── OpenTelemetry/App Insights SDK ─► App Insights (workspace)
         Prometheus ── managed Prometheus ─► Azure Monitor workspace → Managed Grafana
```

> **Follow-up trap:** "Why don't I see resource logs for my Key Vault/AKS?" — Platform **metrics** are automatic, but resource **logs** require diagnostic settings (enforce with Azure Policy DINE).

### Q75. Write basic KQL queries.
**Level:** Intermediate

**KQL is a pipe-based read-only query language: start with a table, then `where`, `project`, `extend`, `summarize`, `join`, `render`.**

```kusto
// Top failing requests in the last hour (App Insights)
AppRequests
| where TimeGenerated > ago(1h) and Success == false
| summarize failures = count() by Name, ResultCode
| top 10 by failures

// p95 latency over time
AppRequests
| where TimeGenerated > ago(24h)
| summarize p95 = percentile(DurationMs, 95) by bin(TimeGenerated, 5m)
| render timechart

// Pods restarting in AKS (Container Insights)
KubePodInventory
| where TimeGenerated > ago(1h)
| summarize restarts = max(PodRestartCount) by Name, Namespace
| where restarts > 3

// Who deleted something (Activity Log)
AzureActivity
| where OperationNameValue endswith "DELETE" and ActivityStatusValue == "Success"
| project TimeGenerated, Caller, ResourceGroup, _ResourceId
```

> **Follow-up trap:** "Query is slow and expensive?" — Filter on `TimeGenerated` first, `where` before `join`/`summarize`, `project` only needed columns, avoid `contains` (use `has` — term index), and query the smallest table/tier.

### Q76. How do alerts work in Azure Monitor?
**Level:** Intermediate

**Alert rules (metric, log search, activity log, Prometheus, smart detection) evaluate a signal and fire to action groups (email, SMS, webhook, Logic App, Function, ITSM, Event Hub); alert processing rules suppress or route alerts (e.g., during maintenance).**

> **Follow-up trap:** "Metric alert vs log alert for CPU?" — Metric alerts are near-real-time and cheap; log alerts query on a schedule (latency + query cost). Use metric alerts where possible; dynamic thresholds to reduce noise.

### Q77. How do you control Log Analytics cost?
**Level:** Intermediate

**Collect less (DCR transformations/filters, avoid verbose tables), use Basic/Auxiliary log plans for high-volume low-query data, set table-level retention and archive, use commitment tiers for predictable volume, and set daily caps for non-prod.**

> **Follow-up trap:** "Daily cap in production?" — Dangerous: data stops being collected once hit, blinding you during an incident (often exactly when log volume spikes).

---

## 11. IaC & DevOps on Azure

### Q78. Bicep vs ARM templates vs Terraform?
**Level:** Intermediate

**ARM templates are Azure's native JSON IaC; Bicep is a cleaner DSL that transpiles to ARM (same engine, day-0 support for new resource types, no state file); Terraform (azurerm/azapi providers) is multi-cloud with a state file, plan, and a large module ecosystem.**

| | ARM JSON | Bicep | Terraform |
|---|---|---|---|
| Language | Verbose JSON | Concise DSL | HCL |
| State | Azure is the state | Azure is the state | State file (azurerm backend in blob, lease locking) |
| New API support | Day 0 | Day 0 | azurerm lags; `azapi` provider gives day 0 |
| Preview | `what-if` | `what-if` | `plan` |
| Drift/deletes | Complete mode (risky) / Deployment Stacks | Deployment Stacks manage deletion & deny settings | Plan shows drift; destroys removed resources |
| Multi-cloud | No | No | Yes |

```bash
az deployment group what-if -g rg-app -f main.bicep -p env=prod
az stack group create -n app-stack -g rg-app -f main.bicep \
  --action-on-unmanage deleteResources --deny-settings-mode denyWriteAndDelete
```

> **Follow-up trap:** "Bicep has no state — how does it know what to delete?" — Incremental deployments **don't delete** resources removed from the template. Use **Deployment Stacks** (`actionOnUnmanage`) for lifecycle management. Terraform state for azurerm: storage account blob backend with Entra auth (`use_azuread_auth`), blob lease for locking, versioning + soft delete for recovery.

### Q79. Azure DevOps vs GitHub Actions for Azure deployments?
**Level:** Intermediate

**Both deploy to Azure well; Azure DevOps offers Boards, Repos, Pipelines (YAML multi-stage, environments with approvals/checks), Artifacts and Test Plans in one suite; GitHub Actions is tightly integrated with GitHub repos, the marketplace, Advanced Security, and is where Microsoft is investing most new DevOps features.**

| | Azure DevOps Pipelines | GitHub Actions |
|---|---|---|
| Auth to Azure | Service connection with **workload identity federation** | `azure/login` with OIDC federated credential |
| Gates | Environments: approvals, checks (business hours, Azure Monitor, REST) | Environments: required reviewers, wait timers, branch rules |
| Templates | `extends`/stage/job templates, required templates checks | Reusable workflows, composite actions |
| Agents | Microsoft-hosted, self-hosted, Managed DevOps Pools / scale set agents | GitHub-hosted (incl. Azure private networking), self-hosted, ARC |
| Security | Pipeline permissions, protected resources | Advanced Security (CodeQL, secret scanning, dependency review) |

> **Follow-up trap:** "Service connection uses a client secret that expired and broke all pipelines?" — Convert it to **workload identity federation** (supported conversion in the UI) — no secrets to expire or leak.

### Q80. How do you deploy to private Azure resources from CI?
**Level:** Advanced

**Run agents inside the network: Azure DevOps Managed DevOps Pools / self-hosted agents in a VNet, GitHub-hosted runners with Azure private networking or self-hosted runners in a VNet; or use pull-based GitOps (Flux/ArgoCD) inside AKS so CI only pushes images and Git changes.**

> **Follow-up trap:** "Temporarily open the firewall to the hosted agent IP during deploy?" — Fragile and insecure (shared IP ranges, race conditions, left-open rules). Network-injected agents or pull-based GitOps are the proper fixes.

### Q81. How do you structure Terraform for multiple Azure subscriptions/environments?
**Level:** Advanced

**Separate state per environment/component (one backend key per env per stack), separate root modules or directories per env calling shared versioned modules (Azure Verified Modules), provider aliases for cross-subscription resources (e.g., private DNS in connectivity sub), and per-env pipeline identities with least-privilege RBAC.**

```hcl
terraform {
  backend "azurerm" {
    resource_group_name  = "rg-tfstate"
    storage_account_name = "sttfstateprod"
    container_name       = "tfstate"
    key                  = "prod/network.tfstate"
    use_azuread_auth     = true
    use_oidc             = true
  }
}
provider "azurerm" {
  features {}
  subscription_id = var.app_subscription_id
}
provider "azurerm" {
  alias           = "connectivity"
  features {}
  subscription_id = var.connectivity_subscription_id
}
```

> **Follow-up trap:** "State lock stuck in azurerm?" — It's a blob **lease**; after confirming no run is active, `terraform force-unlock <id>` (or break the lease on the blob). Never break it while another apply is running.

### Q82. What is Azure Verified Modules (AVM) and why use it?
**Level:** Basic

**AVM is Microsoft's official, consistently-structured library of Bicep and Terraform modules (resource modules and pattern modules) with built-in best practices like diagnostics, locks, RBAC and private endpoints — the supported successor to older community module sets (CARML, TFVM).**

> **Follow-up trap:** "Pin module versions?" — Always pin (`version = "x.y.z"`); upgrades can change defaults/resources. Test upgrades in non-prod.

---

## 12. Security, Backup, DR & Cost

### Q83. What is Microsoft Defender for Cloud?
**Level:** Intermediate

**Defender for Cloud is a CNAPP: free foundational CSPM (Secure Score, recommendations against the Microsoft Cloud Security Benchmark), paid Defender CSPM (attack path analysis, cloud security explorer, agentless scanning, code-to-cloud), and workload protection plans (Servers, Containers, Storage, SQL, Key Vault, App Service, APIs, AI) — across Azure, AWS and GCP.**

> **Follow-up trap:** "Defender for Containers — what does it cover?" — Registry/runtime vulnerability assessment (agentless), runtime threat detection on nodes (sensor DaemonSet), K8s control-plane audit-log analysis, and admission policy via Azure Policy/Gatekeeper.

### Q84. Azure Backup vs Azure Site Recovery?
**Level:** Intermediate

**Azure Backup protects data with point-in-time recovery (VMs, disks, files, SQL/SAP HANA in VMs, blobs, AKS, PostgreSQL) to Recovery Services or Backup vaults; Azure Site Recovery replicates whole VMs (Azure-to-Azure, VMware/Hyper-V/physical to Azure) continuously for failover — Backup is for RPO in hours/days and data corruption; ASR is for minutes-level RTO/RPO disaster recovery.**

| | Azure Backup | Azure Site Recovery |
|---|---|---|
| Goal | Restore data/points in time | Fail over running workloads |
| RPO | Backup frequency (hourly–daily) | Seconds–minutes (continuous replication) |
| RTO | Hours (restore) | Minutes (recovery plans) |
| Protects against ransomware/deletion | Yes (soft delete, immutable vault, MUA) | Limited — replicates corruption too (use recovery points) |
| Testing | Restore drills | **Test failover** into isolated VNet with no prod impact |

> **Follow-up trap:** "Ransomware deleted backups too?" — Enable **soft delete** (always-on option), **immutable vaults** (locked), and **multi-user authorization** via Resource Guard in a separate tenant/subscription so a compromised admin can't disable protection.

### Q85. Explain DR strategies on Azure with RTO/RPO.
**Level:** Advanced

**Same patterns as any cloud — backup/restore (hours), pilot light/warm standby (ASR replication or scaled-down secondary region, minutes–hours), and active-active multi-region (near-zero) — implemented with GZRS/RA-GZRS storage, SQL failover groups, Cosmos DB multi-region writes, ASR, and Front Door/Traffic Manager for global failover.**

| Strategy | Azure building blocks | RPO / RTO |
|---|---|---|
| Backup & restore | Azure Backup with cross-region restore, GRS backups, IaC | Hours / hours |
| Pilot light | ASR for VMs, geo-replicated DB, IaC for the rest | Minutes / tens of minutes–hours |
| Warm standby | Scaled-down AKS/App Service in region 2, SQL failover group, ACR geo-replication | Seconds–minutes / minutes |
| Active-active | Front Door + both regions live, Cosmos DB multi-region writes | ~0 / ~0 |

> **Follow-up trap:** "Region pair guarantees capacity in a disaster?" — No. Paired regions give prioritized recovery and sequential updates, not reserved capacity. Use **capacity reservations** for critical DR VMs, and note not every region has a pair (some newer regions are unpaired) — choose secondaries explicitly.

### Q86. How do you manage and optimize Azure costs?
**Level:** Intermediate

**Cost Management + Billing for visibility (cost analysis, budgets with action groups, anomaly alerts, exports), tagging and policy for allocation, Azure Advisor for rightsizing/idle resources, then commitments (Reservations, Savings Plan), Azure Hybrid Benefit, Spot, autoscale/auto-shutdown, and storage tiering.**

Checklist:
- Delete orphaned disks, public IPs, NICs, old snapshots; deallocate (not just stop from OS) VMs.
- Right-size AKS: cluster autoscaler/NAP, Spot user pools, correct requests; AKS cost analysis add-on.
- Log Analytics ingestion control (biggest surprise item).
- Dev/Test subscriptions for non-prod pricing.
- Private endpoint/Firewall/NAT data processing charges — design hub traffic carefully.

> **Follow-up trap:** "VM shut down from inside the OS still billed?" — Yes. Status "Stopped" still bills compute; only **Stopped (deallocated)** stops compute billing (disks still bill).

### Q87. How do you secure an Azure subscription baseline?
**Level:** Advanced

**Policy-driven landing zone: Entra with MFA/Conditional Access and PIM, no standing Owner, managed identities/WIF for workloads, deny public endpoints via Policy (require Private Endpoints), diagnostic settings everywhere to a central workspace, Defender for Cloud plans, Key Vault with RBAC and purge protection, network hub with Firewall and DDoS, and resource locks on critical shared resources.**

> **Follow-up trap:** "Biggest real-world Azure misconfiguration?" — Storage accounts with shared-key/anonymous access, over-privileged service principals with long-lived secrets (often Contributor at subscription), NSGs allowing RDP/SSH from Internet, and Key Vaults on access policies where Contributors can grant themselves secrets.

---

## 13. AWS ↔ Azure Mapping & HA Design

### Q88. Map common AWS services to Azure equivalents.
**Level:** Basic

**Most AWS services have a direct Azure counterpart, but the models differ in important places — subnets are regional in Azure, identity is centered on Entra ID, and resource groups have no AWS equivalent.**

| Area | AWS | Azure |
|---|---|---|
| Hierarchy | Organizations, OUs, accounts | Management groups, subscriptions, resource groups |
| Guardrails | SCPs / RCPs, Config rules | Azure Policy |
| Landing zone | Control Tower | Azure Landing Zones (CAF) |
| Identity (workforce) | IAM Identity Center | Entra ID |
| Workload identity | IAM roles, instance profiles | Managed identities |
| OIDC CI federation | IAM OIDC provider + AssumeRoleWithWebIdentity | Federated identity credentials (WIF) |
| K8s pod identity | IRSA / EKS Pod Identity | AKS Workload Identity |
| Network | VPC (AZ-scoped subnets) | VNet (regional subnets) |
| Firewall rules | Security groups / NACLs | NSGs / ASGs |
| Routing | Route tables | Route tables (UDRs) |
| Outbound NAT | NAT Gateway | NAT Gateway |
| Hub routing | Transit Gateway / Cloud WAN | Hub-spoke + peering / Virtual WAN |
| Private service access | Interface endpoint (PrivateLink) | Private Endpoint (Private Link) |
| Gateway endpoint | S3/DynamoDB gateway endpoints | Service endpoints |
| Dedicated link | Direct Connect | ExpressRoute |
| L4 LB | NLB | Azure Load Balancer |
| L7 LB | ALB | Application Gateway |
| Global edge L7 + CDN | CloudFront (+ Global Accelerator) | Front Door |
| DNS routing | Route 53 | Azure DNS + Traffic Manager |
| WAF / DDoS | AWS WAF / Shield | Azure WAF / DDoS Protection |
| VMs / autoscale | EC2 / ASG | VMs / VMSS |
| Managed K8s | EKS | AKS |
| Serverless containers | Fargate, App Runner, ECS | Container Apps, ACI |
| PaaS web | Elastic Beanstalk / App Runner | App Service |
| Functions | Lambda | Azure Functions |
| Registry | ECR | ACR |
| Object storage | S3 | Blob Storage |
| File storage | EFS / FSx | Azure Files / Azure NetApp Files |
| Block storage | EBS | Managed Disks |
| Relational | RDS / Aurora | Azure SQL / PostgreSQL & MySQL Flexible Server |
| NoSQL | DynamoDB | Cosmos DB |
| Cache | ElastiCache | Azure Managed Redis (successor to Azure Cache for Redis) |
| Queue | SQS | Storage Queues / Service Bus queues |
| Pub/sub | SNS | Service Bus topics / Event Grid |
| Event bus | EventBridge | Event Grid |
| Streaming | Kinesis / MSK | Event Hubs (Kafka-compatible) |
| Secrets / keys | Secrets Manager / Parameter Store / KMS | Key Vault / App Configuration / Managed HSM |
| Metrics + logs | CloudWatch | Azure Monitor + Log Analytics |
| APM / tracing | X-Ray / Application Signals | Application Insights |
| API audit | CloudTrail | Activity Log (+ Entra audit logs) |
| Config compliance | AWS Config | Azure Policy compliance / Resource Graph |
| Security posture | Security Hub / GuardDuty / Inspector | Defender for Cloud |
| SIEM | Security Lake + 3rd party | Microsoft Sentinel |
| Backup / DR | AWS Backup / Elastic Disaster Recovery | Azure Backup / Site Recovery |
| IaC native | CloudFormation / CDK | ARM / Bicep |
| Bastion | Session Manager | Azure Bastion |
| Patching | SSM Patch Manager | Azure Update Manager |
| Cost | Cost Explorer, Budgets, Savings Plans | Cost Management, Budgets, Reservations / Savings Plan |

> **Follow-up trap:** "Biggest conceptual difference that bites AWS engineers on Azure?" — Subnets span zones (zonal placement is on the resource, not the subnet), NSG default rules allow all VNet-internal traffic including peered VNets, Azure RBAC is additive with Policy as the deny mechanism (no SCP-style principal ceilings), and resource groups act as lifecycle boundaries.

### Q89. Design a highly available, secure web application on Azure. (Full answer)
**Level:** Advanced

**Put Front Door Premium with WAF at the global edge, route privately (Private Link origins) to a zone-redundant regional stack in a spoke VNet — AKS or Container Apps/App Service spread across three availability zones — backed by zone-redundant Azure SQL/PostgreSQL Flexible Server and Azure Managed Redis, with all PaaS behind Private Endpoints, workload identity for secrets in Key Vault, hub-and-spoke networking with Azure Firewall for egress, full observability, and a secondary region sized to the agreed RTO/RPO.**

```
Users
  │
Azure Front Door Premium  (global anycast, TLS, caching, WAF policy, health probes)
  │   Private Link origin (no public ingress to region)
  ▼
┌──────────── Region 1 (primary) — spoke VNet, peered to hub ─────────────┐
│ snet-agw : Application Gateway v2 / AGC (zone-redundant, internal)      │
│ snet-aks : AKS Standard tier, CNI Overlay+Cilium, node pools zones 1-3  │
│            system pool (tainted) + user pools (autoscaler/NAP)          │
│            workload identity → Key Vault, SQL, Storage                  │
│ snet-pe  : Private Endpoints → Azure SQL (zone-redundant, failover grp) │
│            Key Vault (RBAC, purge protection), Storage (GZRS), ACR      │
│            Azure Managed Redis (zone-redundant)                         │
│ Outbound : UDR 0.0.0.0/0 → hub Azure Firewall (FQDN allow-list)         │
└──────────────────────────────────────────────────────────────────────────┘
Hub VNet: Azure Firewall (zones), Bastion, DNS Private Resolver, VPN/ER GW,
          centralized privatelink.* DNS zones
Region 2 (secondary): same IaC, warm standby (scaled-down AKS), SQL failover
          group secondary, ACR geo-replica, GZRS read access; Front Door fails over
```

**1. Edge:** Front Door Premium terminates TLS near users, caches static content, applies WAF (managed default rule set + bot manager + rate limiting), and health-probes origins in both regions. Private Link origins mean the regional ingress has no public IP. (Alternative for single-region: public App Gateway WAF v2 with zone redundancy.)

**2. Compute:** AKS Standard tier (uptime SLA) with node pools across zones 1/2/3, topology spread constraints and PDBs for every deployment, HPA/KEDA for pods, cluster autoscaler/NAP for nodes. Or, for lower ops burden, Container Apps (zone-redundant environment) or App Service Premium v3 with zone redundancy (≥3 instances) and deployment slots.

**3. Data:** Azure SQL Database (Business Critical or Hyperscale, zone-redundant) with an **auto-failover group** to region 2, apps using the listener endpoint; or PostgreSQL Flexible Server with zone-redundant HA + cross-region read replica. Azure Managed Redis zone-redundant for sessions/cache. Blob Storage on GZRS/RA-GZRS. All with Private Endpoints and public network access disabled.

**4. Identity & secrets:** No secrets in code or pipelines: workload identity (UAMI + federated credentials) for pods, Entra auth to SQL/Storage/Redis, Key Vault (RBAC model, purge protection) via the CSI driver for anything that must be a secret; Entra-integrated AKS with local accounts disabled; PIM for humans.

**5. Network & security:** Hub-and-spoke, NSGs per subnet, Azure Firewall Premium for egress allow-listing and IDPS, DDoS Network Protection on the hub/public IPs, centralized private DNS zones, Azure Policy enforcing no public IPs/endpoints, diagnostic settings, allowed SKUs/regions; Defender for Cloud (CSPM + Containers + SQL + Key Vault + Storage).

**6. Observability:** Application Insights (OpenTelemetry) for traces, managed Prometheus + Managed Grafana for metrics, Container Insights and resource logs into Log Analytics; SLO-based alerts (availability, p95 latency, error rate) to action groups; Front Door and WAF logs for edge visibility.

**7. Delivery:** Bicep/Terraform (AVM modules) for everything, pipelines with workload identity federation, image build → scan → sign → push to ACR, GitOps (Flux/ArgoCD) for AKS manifests with progressive delivery (canary via Gateway API/Argo Rollouts), backward-compatible DB migrations.

**8. Resilience & DR:**

| Failure | Mitigation | Result |
|---|---|---|
| Node/pod failure | Replicas, PDBs, autoscaling | Transparent |
| Zone failure | Zone-redundant LB/AppGW/AKS pools/SQL/Redis/Storage | Transparent (brief DB failover blip — apps retry) |
| Region failure | Front Door failover to warm standby; SQL failover group; ACR geo-replica; IaC to scale region 2 | Minutes RTO, seconds RPO |
| Data corruption / ransomware | SQL PITR + LTR, blob versioning/soft delete/immutability, Azure Backup immutable vault with MUA | Restore to point in time |

Run chaos experiments (Azure Chaos Studio) and scheduled DR drills (failover group planned failover, ASR test failover).

**9. Cost:** Reservations/Savings Plan for baseline nodes and SQL vCores, Spot user pool for batch/non-critical workloads, autoscaling to real demand, Log Analytics cost controls, budgets and anomaly alerts per subscription; decide warm-standby vs active-active by business RTO/RPO, not by default.

> **Follow-up trap:** "Front Door is your single point of failure?" — It's a globally distributed service with a high SLA, but it has had incidents; for extreme requirements keep a documented fallback (e.g., Traffic Manager/DNS-based path to regional App Gateway with WAF) and short DNS TTLs. Also call out the remaining risks: DNS resolution of private endpoints during failover (DNS zones and resolvers must exist in both regions), SQL failover-group RPO for forced failover, and quota/capacity in the secondary region — reserve capacity for critical tiers.
