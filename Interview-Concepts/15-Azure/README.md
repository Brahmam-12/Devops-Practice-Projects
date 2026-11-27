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
