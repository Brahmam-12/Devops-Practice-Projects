# Scenario 34: Terraform Drift / Unexpected Destroy in Plan

> Locking, force-unlock and state-file recovery are covered in [12-Terraform-State-Conflicts](../12-Terraform-State-Conflicts/README.md). This scenario is about **why the plan wants to destroy or replace things** and how to stop it safely.

## Symptom
- A one-line PR change and `terraform plan` shows `Plan: 4 to add, 0 to change, 4 to destroy`
- `# aws_db_instance.main must be replaced` with `-/+` — on a production database
- `# module.vpc.aws_subnet.private[1] will be destroyed` after removing one item from a list
- Plan shows changes nobody made in code ("Objects have changed outside of Terraform")
- After a provider version bump, dozens of resources show `~ update in-place` or replacement
- A previous apply failed halfway; the next plan wants to recreate resources that partly exist

---

## 1. Understand the Architecture

```
terraform plan:
  1. Refresh: read every resource in state from the cloud API   → "actual"
  2. Compare actual vs configuration (.tf + variables)           → "desired"
  3. For each difference decide: create (+), update in-place (~), destroy (-),
     replace (-/+ destroy-then-create, or +/- create-then-destroy with create_before_destroy)

Why a REPLACE happens:
  The provider schema marks some attributes ForceNew ("forces replacement").
  e.g. aws_db_instance.identifier, aws_instance.ami / subnet_id / availability_zone,
       azurerm_kubernetes_cluster default_node_pool vm_size (rotated via temporary pool in newer providers),
       azurerm_storage_account.account_replication_type (some transitions), any resource "name" in Azure.

Why a DESTROY happens:
  The resource ADDRESS in state no longer exists in config. Terraform tracks identity by address:
    aws_subnet.private[1]            (count → index)
    aws_subnet.private["eu-west-1b"] (for_each → key)
    module.network.aws_subnet.private["eu-west-1b"]
  Rename a resource, move it into a module, change count → for_each, remove a list element:
  → old address gone = destroy, new address = create.
```

---

## 2. Identify Why

```bash
terraform plan -out=tfplan
terraform show -no-color tfplan | grep -E "must be replaced|will be destroyed|forces replacement"
# -/+ resource "aws_db_instance" "main" {
#       ~ identifier = "prod-db" -> "prod-postgres" # forces replacement

# Machine-readable: list every delete/replace action
terraform show -json tfplan | jq -r '
  .resource_changes[] | select(.change.actions | index("delete"))
  | "\(.change.actions | join(",")) \(.address)  replace_paths=\(.change.replace_paths // [] | tostring)"'

# Does the plan say anything changed OUTSIDE Terraform?
terraform plan -refresh-only
# "Objects have changed outside of Terraform" → drift (console change, another tool, auto-scaling)

git diff origin/main -- '*.tf' '*.tfvars' .terraform.lock.hcl
```

| Plan text | Category |
|-----------|----------|
| `# forces replacement` next to an attribute | ForceNew attribute changed (by you or by drift) |
| Old address destroyed + similar new address created | Address change: rename, module move, count/for_each |
| `Objects have changed outside of Terraform` | Drift |
| Changes only after `.terraform.lock.hcl` changed | Provider upgrade (new defaults / schema) |
| `is tainted, so must be replaced` | Previous apply failed mid-create |

---

## 3. Troubleshooting Strategy

### Step 1: Rule zero — do not apply

**Why:** a replace on a stateful resource (RDS, disk, storage account, Key Vault, AKS) is data loss. Stop the pipeline; require a human to read every `-` and `-/+` line.

---

### Step 2: Address changes → `moved` block (TF 1.1+)

**count → for_each index shift:**
```hcl
# Before: count over ["a","b","c"]. Removing "a" shifts b→[0], c→[1] → Terraform destroys/recreates all.
# After: for_each keyed by stable values.
resource "aws_subnet" "private" {
  for_each          = var.private_subnets          # { "eu-west-1a" = "10.0.1.0/24", ... }
  availability_zone = each.key
  cidr_block        = each.value
  vpc_id            = aws_vpc.main.id
}

moved { from = aws_subnet.private[0]  to = aws_subnet.private["eu-west-1a"] }
moved { from = aws_subnet.private[1]  to = aws_subnet.private["eu-west-1b"] }
```

**Rename / move into module:**
```hcl
moved {
  from = aws_s3_bucket.logs
  to   = module.logging.aws_s3_bucket.this
}
```
```bash
terraform plan    # should now show "has moved to" and 0 to destroy
# Legacy/CLI alternative (not reviewable in PR, avoid in teams):
terraform state mv 'aws_s3_bucket.logs' 'module.logging.aws_s3_bucket.this'
```

---

### Step 3: ForceNew attribute → decide what you actually want

```bash
terraform show -json tfplan | jq '.resource_changes[] | select(.address=="aws_db_instance.main") | .change.replace_paths'
# [["identifier"]]
```
- Change was accidental → revert it.
- Value is computed/changed by something else (drift, AMI data source returning newest AMI) → pin it or `ignore_changes`.
- Replacement is truly needed → plan a migration (snapshot/restore, blue/green), or `create_before_destroy` for stateless resources.

```hcl
data "aws_ami" "app" { most_recent = true ... }   # new AMI weekly → instance replaced weekly!

resource "aws_instance" "app" {
  ami = data.aws_ami.app.id
  lifecycle {
    ignore_changes = [ami]        # roll AMIs deliberately via ASG/launch template instead
  }
}
```

---

### Step 4: Drift → decide who is right

```bash
terraform plan -refresh-only           # shows what changed outside TF, no infra changes
# Option A: the manual change is WRONG → normal `terraform apply` reverts it to code
# Option B: the manual change is RIGHT → update the .tf to match, plan shows no changes
# Option C: accept reality into state without changing infra
terraform apply -refresh-only          # updates state only (replaces deprecated `terraform refresh`)
```
Find who changed it: AWS CloudTrail (`eventName=ModifyDBInstance`), Azure Activity Log (`az monitor activity-log list --resource-id ...`).

---

### Step 5: Provider upgrade

```bash
git diff .terraform.lock.hcl                     # which provider moved, from what version
terraform init -upgrade=false                    # use the locked version
# Read provider CHANGELOG / upgrade guide (major versions: AWS v5→v6, azurerm v3→v4 changed defaults & resources)
```
Pin providers with `~>` constraints and commit `.terraform.lock.hcl`; upgrade in a dedicated PR whose plan must be empty or explained.

---

### Step 6: Apply failed halfway

```bash
terraform plan
# aws_instance.app is tainted, so must be replaced      ← create succeeded in cloud but provisioning failed
terraform untaint aws_instance.app                       # if the resource is actually fine
# Resource created in cloud but NOT in state (crash before state write) → plan tries to create a duplicate
# → "already exists" error → bring it in with an import block
```

```hcl
import {
  to = aws_s3_bucket.logs
  id = "prod-app-logs-bucket"
}
# terraform plan -generate-config-out=generated.tf   ← TF 1.5+ drafts HCL for imported resources
```

---

### Step 7: Removing from Terraform without destroying → `removed` block (TF 1.7+)

```hcl
removed {
  from = aws_db_instance.legacy
  lifecycle { destroy = false }     # forget it from state, leave the real DB running
}
```

---

## 4. Root Cause Analysis + Fix

| Root Cause | Evidence | Fix |
|-----------|----------|-----|
| ForceNew attribute changed | `# forces replacement` in plan | Revert, pin value, or planned migration |
| count index shift | `[1]` destroyed, `[0]` updated after list edit | Switch to `for_each` + `moved` blocks |
| Rename / module refactor | old address destroyed, new created | `moved` block |
| Manual console change | `-refresh-only` shows drift; CloudTrail/Activity Log | Revert via apply, or codify, or `apply -refresh-only` |
| Data source returns new value | `most_recent` AMI / `latest` image changes | Pin version or `ignore_changes` |
| Provider upgrade | `.terraform.lock.hcl` changed | Pin, read upgrade guide, isolate upgrade PR |
| Failed apply | tainted resource / duplicate-exists error | `untaint`, `import` block |
| Stop managing a resource | need it out of state, not deleted | `removed` block with `destroy = false` |
| Another tool also manages it | values flip every apply | Single owner; `ignore_changes` on fields the other tool owns (e.g. ASG desired_capacity, AKS node_count with autoscaler) |

---

## 5. Fix Commands

```bash
# Guardrails in CI — fail the pipeline if a plan deletes anything without approval
terraform plan -out=tfplan -lock-timeout=5m
DELETES=$(terraform show -json tfplan | jq '[.resource_changes[] | select(.change.actions | index("delete"))] | length')
[ "$DELETES" -gt 0 ] && echo "Plan contains $DELETES delete/replace actions - manual approval required" && exit 1

# Targeted apply — emergency only; leaves the rest of the graph unreconciled
terraform apply -target='aws_security_group.app'

# Force a deliberate replacement (replaces deprecated `terraform taint`)
terraform apply -replace='aws_instance.app'
```

```hcl
resource "aws_db_instance" "main" {
  lifecycle {
    prevent_destroy       = true          # plan ERRORS if destroy/replace is needed
    create_before_destroy = false
    ignore_changes        = [password]    # rotated by Secrets Manager
  }
}
```

---

## Prevention
- `prevent_destroy` on stateful resources (DBs, storage, Key Vault, KMS keys) plus cloud-side protection: RDS `deletion_protection`, Azure resource locks (`CanNotDelete`)
- Plan output posted to the PR; automated policy (OPA/Conftest, Sentinel, or the jq gate above) blocks deletes without approval
- `for_each` with stable keys instead of `count` for anything that is a set of named things
- Every refactor PR uses `moved` blocks — reviewers expect "0 to destroy"
- Scheduled drift detection: nightly `terraform plan -detailed-exitcode` (exit 2 = drift) → alert
- Read-only console access in prod; changes only via pipeline
- Avoid `-target` in normal workflows; it hides dependency changes and causes more drift

---

## Interview Answer

**Q: "Your plan shows it's going to destroy and recreate the production database. What do you do?"**

> "I don't apply. I look at the plan for the `# forces replacement` annotation, or run `terraform show -json` and check `replace_paths` to see exactly which attribute is forcing it. If it's an address change — someone renamed the resource or moved it into a module — I add a `moved` block and the plan should go to zero destroys. If it's a ForceNew attribute, I check whether it changed in code, through a data source, through a provider upgrade, or through drift with `plan -refresh-only`. Then I revert, pin, or ignore_changes. If the replace is genuinely needed I plan a migration with a snapshot rather than letting Terraform do it. And the database should already have prevent_destroy and deletion_protection so the plan would fail instead of being one click away."

**Q: "Someone changed a security group in the console. How do you handle drift?"**

> "`terraform plan -refresh-only` shows what changed outside Terraform without proposing infra changes. Then it's a decision: if the change was wrong, a normal apply reverts it to code; if it was a legitimate hotfix, I codify it in the .tf so code and reality match. CloudTrail tells me who did it. Long-term I run scheduled drift detection with -detailed-exitcode and remove write access to the console in prod."

**Q (hard follow-up): "You removed the first element from a `count`-based list of three subnets and the plan wants to replace or destroy all three — two of them have running workloads. Fix it without downtime."**

> "That's index shift: with count, identity is the position, so removing the first element makes [0] take the second subnet's values and [1] take the third's — changed CIDR and AZ force replacement on both — and [2] is destroyed. The fix is to convert to for_each with stable keys like the AZ name, and add moved blocks mapping each old index to its new key — for the subnets I'm keeping. Then the plan shows only the one subnet I actually removed being destroyed. I verify with plan that it says 'has moved to' and that destroys equal exactly what I intend before merging. `terraform state mv` does the same but isn't reviewable in a PR, so I prefer moved blocks."
