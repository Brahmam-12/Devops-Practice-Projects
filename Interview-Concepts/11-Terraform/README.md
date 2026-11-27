# Terraform — Interview Concepts

**How to use:** Read the bold one-liner first and say it out loud as your opening answer. Then use the explanation and code to go deeper. Learn every **Follow-up trap**, because that is where interviewers separate "has used Terraform" from "has run Terraform in production". Version notes reflect Terraform 1.x as of late 2026. Where a feature only exists in newer releases, that is called out.

## Table of Contents

1. [IaC Fundamentals & Tool Comparison](#1-iac-fundamentals--tool-comparison) (Q1–Q8)
2. [Core Workflow & CLI](#2-core-workflow--cli) (Q9–Q17)
3. [Providers, Version Constraints & Lock File](#3-providers-version-constraints--lock-file) (Q18–Q24)
4. [State](#4-state) (Q25–Q34)
5. [Remote Backends & State Locking](#5-remote-backends--state-locking) (Q35–Q43)
6. [Import, Refactoring & Drift](#6-import-refactoring--drift) (Q44–Q55)
7. [Language: Resources, Data Sources, Variables, Locals, Outputs](#7-language-resources-data-sources-variables-locals-outputs) (Q56–Q68)
8. [Meta-Arguments: count, for_each, dynamic, depends_on, lifecycle](#8-meta-arguments-count-for_each-dynamic-depends_on-lifecycle) (Q69–Q81)
9. [Provisioners, null_resource & terraform_data](#9-provisioners-null_resource--terraform_data) (Q82–Q85)
10. [Modules](#10-modules) (Q86–Q94)
11. [Environments, Multi-Account & Multi-Region](#11-environments-multi-account--multi-region) (Q95–Q101)
12. [Secrets Handling](#12-secrets-handling) (Q102–Q106)
13. [Code Quality, Testing & Policy as Code](#13-code-quality-testing--policy-as-code) (Q107–Q113)
14. [CI/CD, HCP Terraform & OpenTofu](#14-cicd-hcp-terraform--opentofu) (Q114–Q120)
15. [Production Scenarios & Troubleshooting](#15-production-scenarios--troubleshooting) (Q121–Q132)
16. [Built-in Functions & Expressions](#16-built-in-functions--expressions) (Q133–Q140)

---

## 1. IaC Fundamentals & Tool Comparison

### Q1. What is Infrastructure as Code and why does it matter?
**Level:** Basic

**IaC means you define infrastructure in versioned, machine-readable files and let a tool create and change it, instead of clicking in a console. You get repeatability, code review, audit history and fast rebuilds.**

Benefits interviewers want to hear:
- **Repeatability:** dev, staging and prod come from the same code with different inputs.
- **Review and audit:** every change goes through a PR and `git log` shows who changed what.
- **Disaster recovery:** you can rebuild a region from code.
- **Drift detection:** the tool can compare reality with the code.
- **Self-service:** platform teams publish modules that app teams consume.

> **Follow-up trap:** "Is a bash script that calls the AWS CLI IaC?" Technically it is code, but it is *imperative* and usually not idempotent. Running it twice creates two VPCs. Real IaC tools track desired state and converge to it.

### Q2. Declarative vs imperative IaC — explain with an example.
**Level:** Basic

**Declarative: you describe the end state ("3 instances exist") and the tool works out the steps. Imperative: you write the steps ("create an instance, 3 times").**

```hcl
# Declarative: change 3 -> 5 and Terraform creates only 2 more
resource "aws_instance" "web" {
  count         = 3
  ami           = "ami-0abc123"
  instance_type = "t3.micro"
}
```
```bash
# Imperative: running this twice gives you 6 instances
for i in 1 2 3; do aws ec2 run-instances --image-id ami-0abc123 --instance-type t3.micro; done
```
Terraform is declarative. Ansible is mostly procedural (tasks run in order) but its modules are idempotent. Pulumi uses imperative languages to build a declarative resource graph.

> **Follow-up trap:** "Is Terraform 100% declarative?" Mostly. Provisioners, `local-exec` and the ordering forced by `depends_on` are imperative escape hatches. That is why they are discouraged.

### Q3. Terraform vs CloudFormation vs Bicep — when do you choose which?
**Level:** Intermediate

**Terraform is multi-cloud and multi-provider with its own state file. CloudFormation (AWS) and Bicep (Azure) are cloud-native, keep state inside the cloud service and get day-0 support for new features.**

| | Terraform | CloudFormation | Bicep |
|---|---|---|---|
| Scope | Any provider (AWS, Azure, GCP, K8s, GitHub, Datadog…) | AWS only | Azure only |
| State | State file you manage (backend) | Managed by the AWS stack | No state file. Azure Resource Manager is the source of truth |
| Language | HCL | JSON/YAML (CDK on top) | Bicep DSL that compiles to ARM JSON |
| Preview | `terraform plan` | Change sets | `what-if` |
| Drift | `plan` / `-refresh-only` | Drift detection | `what-if` (partial) |
| New service support | Provider release lag (usually days) | Usually at or near launch | Day-0 (any ARM API version) |
| Rollback | No automatic rollback | Automatic stack rollback | No automatic rollback (incremental deployment) |

Choose Terraform when you have multiple clouds or SaaS providers, or one team standard. Choose Bicep or CloudFormation when you are single-cloud and want no state management or need day-0 APIs.

> **Follow-up trap:** "CloudFormation rolls back on failure. Does Terraform?" No. Terraform has no transactional rollback. A failed apply leaves partial infrastructure, and the state records what *was* created. You fix the problem and re-apply, or revert the code and apply again.

### Q4. Terraform vs Pulumi?
**Level:** Intermediate

**Pulumi lets you write IaC in general-purpose languages (TypeScript, Python, Go, C#) and still builds a declarative graph with state. Terraform uses HCL, which is deliberately limited.**

- Pulumi advantages: real loops, classes, unit tests in the language you already use, IDE support.
- Terraform advantages: a much larger ecosystem, HCL is easy for ops engineers to read, and it is harder to write "clever" unreadable infrastructure.
- Both keep state. Pulumi Cloud is the default backend, but S3 or Azure Blob also work.
- Pulumi can use Terraform providers through a bridge.

> **Follow-up trap:** "Isn't general-purpose code always better?" Not for infrastructure. Unlimited expressiveness makes plans harder to review and invites side effects. Many teams *prefer* HCL's constraints.

### Q5. Terraform vs Ansible — do they overlap?
**Level:** Basic

**Terraform provisions infrastructure (VPCs, clusters, databases) and tracks it in state. Ansible configures what runs inside servers (packages, files, services) and keeps no state. They complement each other.**

| | Terraform | Ansible |
|---|---|---|
| Primary job | Provisioning (day 0/1) | Configuration management, app deploy (day 1/2) |
| Model | Declarative + state file | Procedural tasks, idempotent modules, no state |
| Deletion | Removing code destroys the resource | Removing a task does nothing. You must write `state: absent` |
| Agent | None (API calls) | None (SSH/WinRM) |

A common pattern: Terraform creates VMs and writes a dynamic inventory, or tags the VMs. Ansible then configures them. With immutable infrastructure (Packer images, containers) you often need no config management at all.

> **Follow-up trap:** "Can Ansible create AWS resources?" Yes (`amazon.aws` modules), but without state it cannot detect that something should be deleted, and it has no plan/graph. Using it for provisioning gets painful at scale.

### Q6. What is mutable vs immutable infrastructure, and where does Terraform fit?
**Level:** Intermediate

**Mutable means you patch servers in place. Immutable means you replace them with new ones built from a new image. Terraform encourages immutability: many attribute changes force replacement (`-/+` in a plan).**

Immutable flow: Packer builds an AMI → Terraform updates the launch template → the Auto Scaling Group instance refresh rolls out new instances. There is no SSH, no configuration drift and rollback is "use the old AMI".

> **Follow-up trap:** "Why does changing `user_data` replace my EC2 instance?" `user_data` only runs at first boot, so the provider marks it as ForceNew (in recent AWS provider versions, controlled by `user_data_replace_on_change`). Know which attributes force replacement *before* applying to prod — read the plan.

### Q7. What is HCL and what are the main block types?
**Level:** Basic

**HCL (HashiCorp Configuration Language) is a declarative language built from blocks, arguments and expressions. The main blocks are `terraform`, `provider`, `resource`, `data`, `variable`, `locals`, `output` and `module`. Newer ones are `import`, `moved`, `removed`, `check` and `ephemeral`.**

```hcl
terraform {
  required_version = ">= 1.9"
  required_providers {
    aws = { source = "hashicorp/aws", version = "~> 6.0" }
  }
  backend "s3" { }
}
provider "aws" { region = var.region }
resource "aws_s3_bucket" "logs" { bucket = "${local.prefix}-logs" }
data "aws_caller_identity" "me" {}
variable "region" { type = string }
locals { prefix = "app-${terraform.workspace}" }
output "bucket_arn" { value = aws_s3_bucket.logs.arn }
module "vpc" { source = "./modules/vpc" }
```
Terraform loads **all `.tf` files in a directory** as one configuration. File names (`main.tf`, `variables.tf`) are only convention.

> **Follow-up trap:** "Does file order matter?" No. Terraform builds a dependency graph from references, not from file or block order.

### Q8. What does "idempotent" mean in Terraform?
**Level:** Basic

**Applying the same configuration twice gives the same result. The second `apply` reports "No changes" because state, config and real infrastructure already match.**

If a second plan *does* show changes with no code changes, you have a "perpetual diff". Common causes: the provider normalises a value (JSON policy whitespace, case in an ARN), a value is computed from `timestamp()`, or something external keeps changing the resource. Fix it with `jsonencode()`, `lifecycle { ignore_changes }` or by removing the external writer.

> **Follow-up trap:** "Using `timestamp()` in a tag — what happens?" It shows a diff on every plan, because `timestamp()` is evaluated on every run. Use `plantimestamp()` only for checks, or `time_static` from the `time` provider for a fixed value.

---

## 2. Core Workflow & CLI

### Q9. Explain the core Terraform workflow.
**Level:** Basic

**Write → `init` → `plan` → `apply`. Later `destroy` when the infrastructure is no longer needed. `fmt` and `validate` run before plan in CI.**

```bash
terraform init              # download providers & modules, configure backend
terraform fmt -check -recursive
terraform validate          # syntax + internal consistency (no API calls for resources)
terraform plan -out=tfplan  # refresh + diff, save the exact plan
terraform apply tfplan      # apply exactly what was reviewed
terraform destroy           # plan + apply a full delete
```

> **Follow-up trap:** "Why `plan -out` then `apply tfplan` instead of just `apply`?" A plain `apply` creates a *new* plan, which may differ from the one you reviewed if someone else changed things in between. A saved plan is applied exactly. If the state changed since the plan was made, Terraform refuses it as stale.

### Q10. What exactly does `terraform init` do?
**Level:** Basic

**It initialises the working directory. It configures the backend (and migrates state if the backend changed), downloads providers into `.terraform/providers`, downloads modules into `.terraform/modules`, and creates or updates `.terraform.lock.hcl`.**

Useful flags:
```bash
terraform init -upgrade                       # allow newer provider/module versions within constraints
terraform init -reconfigure                   # ignore existing backend config, don't migrate
terraform init -migrate-state                 # move state to a newly configured backend
terraform init -backend-config=prod.s3.tfbackend   # partial backend config
terraform init -backend=false                 # e.g. for validate in CI without credentials
```
It is safe to run many times (idempotent).

> **Follow-up trap:** "You added a new module block and plan fails with 'Module not installed'. Why?" Modules and providers are installed only by `init`. Run `terraform init` again whenever you add or change a module source or version, or a provider.

### Q11. What happens internally during `terraform plan`?
**Level:** Intermediate

**Terraform loads config and state, refreshes each managed resource by reading it from the provider API, reads data sources, builds the dependency graph and diffs desired state against refreshed state. It then prints the actions: create `+`, update in place `~`, destroy `-`, replace `-/+` or `+/-`, and read `<=`.**

Steps:
1. Parse config and evaluate variables.
2. Acquire the state lock (if the backend supports it).
3. **Refresh:** call the provider's Read for every resource in state, to detect drift.
4. Build the graph and evaluate expressions. Unknown values show as `(known after apply)`.
5. The provider "plans" each resource change (PlanResourceChange), which decides whether a change needs replacement.
6. Output the plan and release the lock.

`plan` never changes real infrastructure. In recent versions it does not write the refreshed state either, unless you use `apply -refresh-only`.

> **Follow-up trap:** "Plan is very slow on a large state — how do you speed it up?" Use `-refresh=false` (risky: you miss drift), `-target` (an emergency tool only), raise `-parallelism` (default 10), and the real fix: **split the state** into smaller root modules.

### Q12. What does `-/+` vs `+/-` mean in a plan?
**Level:** Intermediate

**`-/+` means destroy first, then create the replacement (the default). `+/-` means create the replacement first, then destroy the old one. You get `+/-` when `create_before_destroy = true`.**

The line `# forces replacement` in the plan points at the attribute that caused it. Always look for it in prod reviews.

> **Follow-up trap:** "Can create_before_destroy fail?" Yes, if the resource has a unique name (an S3 bucket name, an IAM role name, a security group name in the same VPC). The new resource can't be created while the old one exists. Use `name_prefix` or a random suffix.

### Q13. What is `terraform apply -auto-approve` and when is it acceptable?
**Level:** Basic

**It skips the interactive "yes" prompt. It is acceptable only in automation where the plan has already been reviewed and approved, ideally `apply tfplan` (a saved plan never prompts anyway).**

Never run `apply -auto-approve` without a saved plan in production pipelines. The plan computed at apply time may differ from what was reviewed in the PR.

> **Follow-up trap:** "Does `terraform destroy -auto-approve` need extra protection?" Yes. Guard prod with `prevent_destroy` on critical resources, separate IAM roles for destroy, and pipeline approvals.

### Q14. What does `terraform destroy` do and how do you destroy just one resource?
**Level:** Basic

**`destroy` plans and applies deletion of everything in the state, in reverse dependency order. It is an alias for `terraform apply -destroy`. To remove one resource, delete it from the code and apply (preferred), or use `-target` in emergencies.**

```bash
terraform plan -destroy -out=destroy.tfplan
terraform apply destroy.tfplan
terraform destroy -target=aws_instance.debug   # emergency only
```

> **Follow-up trap:** "Why is `-target` discouraged?" It applies a partial graph. The state can end up inconsistent with the code, and later plans show surprises. Terraform itself prints a warning that it is for exceptional situations.

### Q15. What do `terraform fmt` and `terraform validate` check?
**Level:** Basic

**`fmt` rewrites files to canonical style (indentation, aligned `=`). `validate` checks syntax, references, types and required arguments without contacting cloud APIs. Neither checks whether the infrastructure will actually work.**

```bash
terraform fmt -check -diff -recursive   # CI: fail if not formatted
terraform validate -json
```
`validate` needs `init` (providers are required for schema checks). In CI you can run `terraform init -backend=false` first.

> **Follow-up trap:** "Validate passed but apply failed with 'InvalidParameterValue'. Why?" `validate` only knows the provider schema. It cannot know that an instance type does not exist in a region, or that a CIDR overlaps. Use `tflint` with cloud rulesets plus a real plan.

### Q16. What does `terraform output`, `terraform console` and `terraform graph` do?
**Level:** Basic

**`output` reads output values from state. `console` is a REPL for testing expressions against the current state. `graph` emits the dependency graph in DOT format.**

```bash
terraform output -raw db_endpoint
terraform output -json | jq .
echo 'cidrsubnet("10.0.0.0/16", 8, 2)' | terraform console   # "10.0.2.0/24"
terraform graph | dot -Tsvg > graph.svg
```

> **Follow-up trap:** "Does `terraform output` show sensitive values?" They are redacted in the normal listing, but `terraform output -raw name` or `-json` prints them in plain text. Sensitive marking is a display feature, not encryption.

### Q17. What is `TF_LOG` and how do you debug a provider issue?
**Level:** Intermediate

**`TF_LOG` turns on detailed logs (TRACE, DEBUG, INFO, WARN, ERROR). `TF_LOG_PATH` writes them to a file. `TF_LOG_PROVIDER` / `TF_LOG_CORE` split provider logs from core logs.**

```bash
export TF_LOG=DEBUG TF_LOG_PATH=./tf.log
terraform apply
grep -i "HTTP/1.1 4" tf.log    # find failing API calls
```
TRACE logs show the raw API requests and responses. That is how you prove "the provider sent X and AWS returned Y" when you open a provider issue.

> **Follow-up trap:** "Is it safe to attach TRACE logs to a GitHub issue?" No. They can contain secrets, tokens and request bodies. Redact first.

---

## 3. Providers, Version Constraints & Lock File

### Q18. What is a provider and how does Terraform talk to it?
**Level:** Basic

**A provider is a plugin (a separate binary) that translates Terraform resources into API calls for a platform. Terraform Core talks to it over gRPC using the plugin protocol. Core does graph and state work. The provider does CRUD.**

```hcl
terraform {
  required_providers {
    aws     = { source = "hashicorp/aws",     version = "~> 6.0" }
    azurerm = { source = "hashicorp/azurerm", version = "~> 4.0" }
  }
}
provider "aws" {
  region = "us-east-1"
  default_tags { tags = { ManagedBy = "terraform" } }
}
provider "azurerm" {
  features {}
  subscription_id = var.subscription_id   # required explicitly in azurerm 4.x
}
```
The source address format is `[hostname/]namespace/type`. The default hostname is `registry.terraform.io`.

> **Follow-up trap:** "What if you omit `required_providers`?" Terraform guesses `hashicorp/<name>` with no version pin. That breaks for third-party providers (e.g. `integrations/github`) and gives non-reproducible builds.

### Q19. Explain version constraint operators, especially `~>`.
**Level:** Basic

**`=` is exact, `!=` excludes, `>`, `>=`, `<`, `<=` are ranges, and `~>` is the "pessimistic" operator: only the rightmost given version component may increase.**

| Constraint | Allows |
|---|---|
| `~> 5.0` | `>= 5.0, < 6.0` |
| `~> 5.31` | `>= 5.31, < 6.0` |
| `~> 5.31.0` | `>= 5.31.0, < 5.32.0` |
| `>= 1.9, < 2.0` | explicit range |

Best practice: **root modules** pin tightly (`~> 6.12`) and commit the lock file. **Reusable modules** declare only a minimum (`>= 5.0`) so they don't conflict with callers.

> **Follow-up trap:** "`~> 5.0` vs `~> 5.0.0`?" The first allows any 5.x. The second allows only 5.0.x patches. People confuse these constantly.

### Q20. What is `.terraform.lock.hcl` and should you commit it?
**Level:** Intermediate

**The dependency lock file records the exact provider versions selected and their checksums (hashes). Commit it, so every machine and CI run uses the same provider builds. It covers providers only, not modules.**

```hcl
provider "registry.terraform.io/hashicorp/aws" {
  version     = "6.12.0"
  constraints = "~> 6.0"
  hashes = [
    "h1:abc...",
    "zh:def...",
  ]
}
```
- `terraform init` respects the lock file. `terraform init -upgrade` picks newer versions within constraints and rewrites it.
- **Multi-platform hashes:** developers on macOS/Windows and CI on Linux need hashes for every platform:
```bash
terraform providers lock -platform=linux_amd64 -platform=darwin_arm64 -platform=windows_amd64
```

> **Follow-up trap:** "CI fails with 'the cached package does not match any of the checksums recorded'. Why?" The lock file only has hashes for the platform where someone ran `init` (e.g. a Mac). Run `terraform providers lock` for all platforms and commit the result.

### Q21. How are module versions locked if the lock file doesn't cover them?
**Level:** Intermediate

**By the `version` argument (for registry modules) or a pinned `?ref=` tag or commit SHA (for Git sources). Nothing else locks them.**

```hcl
module "vpc" {
  source  = "terraform-aws-modules/vpc/aws"
  version = "6.0.1"
}
module "eks" {
  source = "git::https://github.com/org/tf-modules.git//eks?ref=v3.4.2"
}
```

> **Follow-up trap:** "Is `ref=main` OK?" No. Any push to main silently changes prod on the next `init`. Pin to a tag, or to a commit SHA for highest assurance (tags can be moved).

### Q22. How do you configure the same provider for two regions or two accounts?
**Level:** Intermediate

**Declare multiple `provider` blocks with `alias`, then select one per resource with `provider = aws.<alias>`, or pass one to a module with `providers = { ... }`.**

```hcl
provider "aws" { region = "us-east-1" }
provider "aws" {
  alias  = "dr"
  region = "us-west-2"
  assume_role { role_arn = "arn:aws:iam::222222222222:role/terraform" }
}

resource "aws_s3_bucket" "replica" {
  provider = aws.dr
  bucket   = "app-replica-usw2"
}

module "dr_vpc" {
  source    = "./modules/vpc"
  providers = { aws = aws.dr }
}
```
Inside a module that needs two providers, declare them with `configuration_aliases`:
```hcl
terraform {
  required_providers {
    aws = { source = "hashicorp/aws", configuration_aliases = [aws.primary, aws.replica] }
  }
}
```

> **Follow-up trap:** "Can you use `for_each` on a provider block to create one per region?" Not in Terraform (provider configurations are static). OpenTofu added `for_each` on providers in recent versions. In Terraform you declare each alias explicitly, or use a separate root module per region.

### Q23. Why should reusable modules not contain `provider` blocks?
**Level:** Advanced

**A module with its own provider block can't be used with `count`/`for_each`/`depends_on`, can't be given a different provider by the caller, and you cannot remove the module without errors (Terraform needs the provider config to destroy its resources). Providers belong in the root module and are passed down.**

Modules should declare only `required_providers` (source + minimum version). This is the "legacy module with provider block" problem.

> **Follow-up trap:** "You deleted a module block and plan errors with 'Provider configuration not present'. Why?" The resources in state need their provider to be destroyed, but the provider block was inside the module you deleted. Add the provider back, destroy, then remove it.

### Q24. How do you upgrade a major provider version safely (e.g. AWS 5 → 6, azurerm 3 → 4)?
**Level:** Advanced

**Read the upgrade guide, upgrade in a branch, run `init -upgrade`, fix deprecations and removed arguments, and require a plan with zero unintended changes before merging. Roll out env by env.**

Steps:
1. Upgrade to the latest *minor* of the current major first and clear all deprecation warnings.
2. Change the constraint, `terraform init -upgrade`.
3. `terraform plan` in every environment. Look for `forces replacement` and state migration warnings.
4. Commit the new lock file. Apply to dev → staging → prod.
5. Keep state backups (versioned backend) in case the provider upgrades the state schema and you need to roll back.

> **Follow-up trap:** "Can you roll back a provider version after apply?" Not always. Providers can upgrade the resource schema version in state. An older provider may refuse to read it. That is why you restore state from a backend version, not just the version constraint.

---

## 4. State

### Q25. What is the Terraform state file and why does Terraform need it?
**Level:** Basic

**State (`terraform.tfstate`) is a JSON mapping between resources in your code and real objects in the cloud (by ID), plus their last known attributes. Terraform needs it to know what it manages, compute diffs, order deletes and perform well on large infrastructure.**

Why not just query the cloud every time?
1. **Mapping:** `aws_instance.web` ↔ `i-0abc123`. Many resources have no reliable name-based lookup.
2. **Metadata:** dependencies (needed to destroy in the right order after the code is gone), provider used, schema versions.
3. **Performance:** caching attributes. You can skip refresh on huge infrastructure.
4. **Ownership:** Terraform only touches what is in state. It does not delete things you created by hand.

> **Follow-up trap:** "If you delete the state file, what happens on the next apply?" Terraform thinks nothing exists and tries to create everything again. That fails with name conflicts or creates duplicates. The existing resources become unmanaged orphans. You would have to `import` everything back.

### Q26. What is inside a state file?
**Level:** Intermediate

**Top-level metadata (`version`, `terraform_version`, `serial`, `lineage`), `outputs`, and a `resources` array with mode, type, name, provider, and per-instance `attributes`, `dependencies` and `schema_version`.**

```json
{
  "version": 4,
  "terraform_version": "1.13.0",
  "serial": 42,
  "lineage": "3f1c...-uuid",
  "outputs": { "vpc_id": { "value": "vpc-0abc", "type": "string" } },
  "resources": [{
    "mode": "managed",
    "type": "aws_db_instance",
    "name": "main",
    "provider": "provider[\"registry.terraform.io/hashicorp/aws\"]",
    "instances": [{
      "schema_version": 2,
      "attributes": { "id": "db-1", "password": "SuperSecret!" },
      "sensitive_attributes": [],
      "dependencies": ["aws_db_subnet_group.main"]
    }]
  }]
}
```
- **serial:** increases on every write. Used to detect stale pushes.
- **lineage:** a UUID set when the state is created. It stops you pushing state from a *different* configuration over this one.

> **Follow-up trap:** "What protects you from `terraform state push` overwriting a newer state?" Terraform refuses if the lineage differs or the serial is lower than the remote one, unless you use `-force`. Never use `-force` without understanding why.

### Q27. Does state contain secrets? How do you protect it?
**Level:** Intermediate

**Yes. State stores every attribute in plain text, including DB passwords, generated keys and secrets read from data sources. `sensitive = true` only hides values from CLI output. Treat state as a secret.**

Protection:
- Remote backend with **encryption at rest** (S3 SSE-KMS, Azure Storage encryption) and TLS.
- **Least-privilege access** to the bucket/container. Separate state per env so dev engineers can't read prod state.
- Enable **versioning** and block public access.
- Never commit `*.tfstate` to Git (add it to `.gitignore`).
- Avoid secrets in state: let the service generate and store them (`manage_master_user_password = true` on RDS), use **ephemeral resources/write-only arguments** (newer Terraform), or use OpenTofu's client-side state encryption.

> **Follow-up trap:** "I marked the variable `sensitive`, so it's not in state, right?" Wrong. It is still in state in plain text. `sensitive` only redacts plan/apply output.

### Q28. Local state vs remote state?
**Level:** Basic

**Local state is a file on your laptop: no sharing, no locking, easy to lose. Remote state lives in a shared backend (S3, Azure Blob, GCS, HCP Terraform) with locking, encryption and versioning. Teams must use remote state.**

> **Follow-up trap:** "Where does Terraform keep a local cache when using remote state?" The backend config sits in `.terraform/terraform.tfstate` (backend metadata only, not the real state). The real state is fetched into memory each run. Don't confuse the two files.

### Q29. Explain `terraform state list`, `show`, `mv`, `rm`, `pull`, `push`.
**Level:** Intermediate

**These commands inspect or surgically edit state without touching real infrastructure.**

```bash
terraform state list                                   # all addresses
terraform state list 'module.vpc.*'
terraform state show aws_instance.web                  # attributes of one resource
terraform state mv aws_instance.web aws_instance.app   # rename address (refactor)
terraform state mv 'aws_instance.web[0]' 'aws_instance.web["a"]'
terraform state rm aws_s3_bucket.legacy                # forget it; real bucket stays
terraform state pull > backup.tfstate                  # download current remote state
terraform state push fixed.tfstate                     # upload (dangerous)
```
Modern alternatives that go through plan/review: the `moved` block (instead of `state mv`), the `removed` block (instead of `state rm`), the `import` block (instead of `terraform import`).

> **Follow-up trap:** "Does `state rm` delete the resource?" No. It only removes it from state. The real resource keeps running, unmanaged. People think it destroys things, and others think it is harmless — it can cause duplicates if the code still declares the resource (next apply creates a new one).

### Q30. Why prefer `moved`/`removed`/`import` blocks over state CLI commands?
**Level:** Intermediate

**Blocks are declarative, version-controlled, reviewed in a PR, shown in `plan` and applied by the pipeline in every environment. CLI state commands are manual, one-off, environment-specific and invisible to reviewers.**

If you have 5 environments, a `state mv` must be run 5 times by someone with state write access. A `moved` block is merged once and every env's pipeline applies it.

> **Follow-up trap:** "When do you still need `terraform state` commands?" Moving resources *between* different state files (block-based refactoring only works within one state, although `removed` + `import` can achieve it), recovering from corruption, and debugging.

### Q31. What does "refresh" mean and what is `-refresh-only`?
**Level:** Intermediate

**Refresh reads the real infrastructure and updates the in-memory state. `terraform plan -refresh-only` shows only drift (what changed outside Terraform) without proposing config changes. `apply -refresh-only` accepts that drift into state.**

```bash
terraform plan -refresh-only     # what drifted?
terraform apply -refresh-only    # accept reality into state (no infra changes)
```
`terraform refresh` (the old standalone command) is deprecated because it silently overwrote state with no review. `-refresh-only` shows you first.

> **Follow-up trap:** "After `apply -refresh-only`, is the drift fixed?" No. State now matches reality, but your *code* still says something else. The next normal plan proposes to revert the drift, unless you also update the code.

### Q32. What is drift and how do you detect and handle it?
**Level:** Intermediate

**Drift is when real infrastructure differs from what Terraform last recorded (someone clicked in the console, an autoscaler changed something, a script modified tags). Detect it with a scheduled `plan` (exit code 2 means changes). Then either revert it (apply), adopt it (update code), or ignore it (`ignore_changes`).**

```bash
terraform plan -detailed-exitcode -refresh-only
# 0 = no changes, 1 = error, 2 = changes present
```
Production pattern: a nightly pipeline runs `plan -detailed-exitcode` per state and alerts on exit code 2. HCP Terraform has built-in drift detection.

Prevention: remove console write access in prod (read-only roles, SCPs/Azure Policy), break-glass roles only.

> **Follow-up trap:** "An HPA/ASG keeps changing desired_capacity and Terraform keeps reverting it. Fix?" `lifecycle { ignore_changes = [desired_capacity] }`. That attribute is owned by the autoscaler, not Terraform.

### Q33. What is a partial state / orphaned resource and how does it happen?
**Level:** Advanced

**An orphan is a real resource Terraform created but no longer tracks (state lost, `state rm`, apply crashed before saving state). It keeps costing money and can block names. Find orphans with tags (`ManagedBy=terraform`, `Stack=<name>`) and cloud inventory, then import or delete them.**

How it happens:
- The Terraform process was killed (CI timeout, OOM) after the API created the resource but before state was written.
- The state write to the backend failed. Terraform then writes `errored.tfstate` locally. **Push that file**, don't throw it away.

> **Follow-up trap:** "Apply errors with 'Failed to persist state to backend' — what do you do?" Terraform saves `errored.tfstate` in the working directory. Fix backend access and run `terraform state push errored.tfstate`. In CI, upload that file as an artifact on failure, or it is lost with the runner.

### Q34. What is `terraform show` vs `terraform state show`?
**Level:** Basic

**`terraform show` prints the whole state or a saved plan file in human or JSON form. `terraform state show <addr>` prints one resource from state.**

```bash
terraform show -json tfplan | jq '.resource_changes[] | select(.change.actions | index("delete"))'
```
The JSON plan output is what policy tools (OPA/conftest, Checkov plan scan, Sentinel) consume.

> **Follow-up trap:** "How do you fail CI if a plan deletes anything?" Parse `terraform show -json tfplan` and fail if any `resource_changes[].change.actions` contains `"delete"`. Or use an OPA/Sentinel policy.

---

## 5. Remote Backends & State Locking

### Q35. What is a backend?
**Level:** Basic

**The backend decides where state is stored and how it is locked. Common ones are `s3`, `azurerm`, `gcs`, `remote`/`cloud` (HCP Terraform), `kubernetes`, `pg`, `http` and `local`.**

Backend blocks **cannot use variables or locals**. They are evaluated before anything else. Use partial configuration instead:
```hcl
terraform { backend "s3" {} }
```
```bash
terraform init -backend-config=env/prod.s3.tfbackend
```
```hcl
# env/prod.s3.tfbackend
bucket       = "acme-tfstate-prod"
key          = "network/terraform.tfstate"
region       = "us-east-1"
use_lockfile = true
encrypt      = true
```

> **Follow-up trap:** "Why can't I write `bucket = var.bucket` in the backend?" The backend must be known before Terraform can load state or evaluate variables. Use `-backend-config` files, CLI flags, or a wrapper like Terragrunt.

### Q36. Configure an S3 backend with DynamoDB locking. What is the newer alternative?
**Level:** Intermediate

**The classic setup is an S3 bucket (versioning + encryption) for state and a DynamoDB table with a `LockID` string partition key for locking. Newer Terraform (lockfile introduced in 1.10, GA in 1.11) supports S3-native locking with `use_lockfile = true`: it writes a `.tflock` object using S3 conditional writes, so DynamoDB is no longer needed. DynamoDB locking is deprecated.**

```hcl
# Legacy
terraform {
  backend "s3" {
    bucket         = "acme-tfstate"
    key            = "prod/network.tfstate"
    region         = "us-east-1"
    encrypt        = true
    kms_key_id     = "alias/tfstate"
    dynamodb_table = "tf-locks"      # deprecated
  }
}

# Current
terraform {
  backend "s3" {
    bucket       = "acme-tfstate"
    key          = "prod/network.tfstate"
    region       = "us-east-1"
    encrypt      = true
    use_lockfile = true              # S3 native locking
  }
}
```
Migration: set both `use_lockfile = true` and `dynamodb_table` during the transition (both locks are taken), then remove `dynamodb_table`.

Bucket hardening: versioning ON, SSE-KMS, Block Public Access, bucket policy that denies non-TLS, optional MFA delete / Object Lock, lifecycle rule for old versions.

> **Follow-up trap:** "What permissions does `use_lockfile` need?" `s3:GetObject`, `s3:PutObject` and `s3:DeleteObject` on `<key>.tflock` as well as on the state key. A tightly scoped IAM policy that only allows the `.tfstate` key breaks locking.

### Q37. Configure the azurerm backend. How does locking work there?
**Level:** Intermediate

**State is a blob in an Azure Storage container. Locking uses a native blob lease: Terraform acquires a lease on the state blob and other runs fail to acquire it. No extra table is needed.**

```hcl
terraform {
  backend "azurerm" {
    resource_group_name  = "rg-tfstate"
    storage_account_name = "sttfstateprod001"
    container_name       = "tfstate"
    key                  = "prod/network.tfstate"
    use_azuread_auth     = true     # Entra ID RBAC instead of storage keys
    use_oidc             = true     # workload identity federation from CI
  }
}
```
Hardening: soft delete and **versioning** on blobs, `Storage Blob Data Contributor` RBAC instead of access keys (disable shared key access), private endpoint or firewall, resource lock on the storage account.

> **Follow-up trap:** "A run crashed and the blob shows 'leased'. How do you fix it?" `terraform force-unlock <LOCK_ID>`, or break the lease (`az storage blob lease break` or the portal) after confirming that no run is actually active.

### Q38. What is state locking and what happens when two engineers run apply at the same time?
**Level:** Intermediate

**Locking makes write operations exclusive. The first `plan`/`apply` acquires the lock, and the second fails immediately with "Error acquiring the state lock" showing who holds it. Without locking, both would write state and one would overwrite the other, giving a corrupted or lost state.**

```
Error: Error acquiring the state lock
Lock Info:
  ID:        8b1c2a3d-...
  Path:      acme-tfstate/prod/network.tfstate
  Operation: OperationTypeApply
  Who:       alice@laptop
  Created:   2026-11-27 09:12:44 UTC
```
Use `-lock-timeout=5m` to wait instead of failing at once.

Real-world answer: locking prevents corruption, but the *process* fix is that **humans don't apply to prod**. Only the pipeline applies, with a concurrency group per state, so runs queue.

> **Follow-up trap:** "Locking is on. Can two people still cause problems?" Yes. Alice plans, Bob applies a different change, then Alice applies her old saved plan. Terraform detects the stale plan (state serial changed) and refuses. But if Alice runs plain `apply`, she gets a fresh plan that silently includes Bob's state. Review what you approve.

### Q39. When and how do you use `terraform force-unlock`?
**Level:** Intermediate

**Only when a lock is stale because the process that held it died (CI runner killed, laptop closed). Verify that no run is active, then `terraform force-unlock <LOCK_ID>`.**

```bash
terraform force-unlock 8b1c2a3d-...
```
Checklist before unlocking: check the "Who" and "Created" fields, check CI for a running job, ask the person. Unlocking during an active apply invites concurrent writes and corruption.

> **Follow-up trap:** "With DynamoDB locking, can you just delete the item?" You can, and it has the same effect as force-unlock. But it is riskier: you can also delete the `-md5` digest item by mistake, which then causes "state data in S3 does not have the expected content" errors.

### Q40. What was the DynamoDB "digest" / checksum error, and why did it happen?
**Level:** Advanced

**With the DynamoDB lock table, Terraform also stores an MD5 digest of the state (item `<bucket>/<key>-md5`) to detect S3 consistency issues. If someone edits the state object directly in S3, the digest no longer matches and Terraform errors with the expected and actual checksum.**

Fix: if you are sure the S3 object is correct, update or delete the digest item in DynamoDB to the value Terraform reports. Since S3 became strongly consistent and native locking arrived, this mechanism matters less.

> **Follow-up trap:** "Is it OK to restore a state file by uploading an old S3 version via the console?" Use `terraform state push` (which checks lineage and serial) or restore the version *and* fix the digest. Uploading by hand bypasses Terraform's safety checks.

### Q41. How do you bootstrap the backend itself (chicken-and-egg)?
**Level:** Intermediate

**The state bucket/storage account must exist before any configuration can use it. Create it with a small separate "bootstrap" configuration using local state (then optionally migrate that state into the bucket), or with a script/CLI, or with CloudFormation/Bicep.**

```bash
cd bootstrap && terraform init && terraform apply   # local state
# add backend "s3" {...} to bootstrap, then:
terraform init -migrate-state
```

> **Follow-up trap:** "Should the backend bucket be managed by the same state it stores?" Avoid it. If that state breaks, you can't fix the bucket with Terraform. Keep bootstrap separate and protect it with `prevent_destroy`.

### Q42. How do you migrate state from local to S3, or from one backend to another?
**Level:** Intermediate

**Change the backend block and run `terraform init -migrate-state`. Terraform copies the state to the new backend after confirmation. Back up first with `terraform state pull`.**

```bash
terraform state pull > pre-migration-backup.tfstate
# edit backend block
terraform init -migrate-state
terraform plan   # must show "No changes"
```

> **Follow-up trap:** "`init -reconfigure` vs `-migrate-state`?" `-reconfigure` ignores the old backend and starts fresh. If you use it by mistake when you meant to migrate, the new backend has empty state and the next plan wants to create everything.

### Q43. How do you structure state keys for many environments and components?
**Level:** Intermediate

**One state per environment per component (blast radius isolation), with a predictable key like `<env>/<component>/terraform.tfstate`, and ideally separate buckets or accounts per env for access isolation.**

```
s3://acme-tfstate-prod/network/terraform.tfstate
s3://acme-tfstate-prod/eks/terraform.tfstate
s3://acme-tfstate-prod/apps-data/terraform.tfstate
s3://acme-tfstate-dev/network/terraform.tfstate
```

> **Follow-up trap:** "Why not one state for everything?" Huge blast radius (one bad apply touches all), slow plans, lock contention between teams, and everyone needs access to everything.

---

## 6. Import, Refactoring & Drift

### Q44. How do you bring an existing resource under Terraform management?
**Level:** Intermediate

**Import it: write a resource block and map it to the real ID. Use the `import` block (Terraform 1.5+, reviewable in plan) or the older `terraform import` CLI command (writes state immediately). Then run plan until it shows no changes.**

```hcl
import {
  to = aws_s3_bucket.logs
  id = "acme-prod-logs"
}
resource "aws_s3_bucket" "logs" {
  bucket = "acme-prod-logs"
}
```
```bash
terraform plan    # shows "1 to import"
terraform apply
```
CLI version:
```bash
terraform import aws_s3_bucket.logs acme-prod-logs
```

> **Follow-up trap:** "Does import create the configuration?" The CLI does not. The `import` block can, with `terraform plan -generate-config-out=generated.tf`. The generated code is a starting point: clean it up, remove computed/default attributes, and replace hard-coded IDs with references.

### Q45. `terraform import` CLI vs `import` block — compare.
**Level:** Intermediate

**The import block is declarative: it is part of the code, appears in plan, gets PR review, runs in CI and can generate config. The CLI is imperative: it writes state immediately with no plan, is run by hand per environment, and leaves no record in Git.**

| | `terraform import` CLI | `import` block |
|---|---|---|
| Review | None | In plan & PR |
| Config generation | No | `-generate-config-out` |
| Bulk | One per command | `for_each` on import blocks (1.7+) |
| Works with HCP Terraform remote runs | Awkward | Yes |
| Leftover | Nothing | Block can stay or be removed after apply (it's a no-op once imported) |

```hcl
import {
  for_each = var.existing_buckets          # map name => bucket
  to       = aws_s3_bucket.this[each.key]
  id       = each.value
}
```

> **Follow-up trap:** "Where can an import block live?" Only in the **root module**. `to` can point at a resource inside a child module (`module.x.aws_s3_bucket.y`), but the block itself must be in the root.

### Q46. How do you find the import ID for a resource?
**Level:** Basic

**Look at the "Import" section at the bottom of the resource's provider documentation. The format differs per resource: an S3 bucket uses the bucket name, an EC2 instance the instance ID, Azure resources the full ARM resource ID, and some resources use composite IDs.**

```bash
# Azure: full resource ID
terraform import azurerm_resource_group.rg /subscriptions/<sub>/resourceGroups/rg-app
# AWS security group rule: composite
# aws_vpc_security_group_ingress_rule uses the rule id: sgr-0abc...
```

> **Follow-up trap:** "Import succeeded but plan wants to change/replace it. Why?" Your HCL doesn't match reality (missing tags, different defaults, a ForceNew attribute differs). Adjust the code until plan is clean *before* anyone applies — or you'll destroy the thing you just imported.

### Q47. How do you import hundreds of existing resources?
**Level:** Advanced

**Generate import blocks from a cloud inventory (script, or tools like Terraformer, `aztfexport` for Azure, or the AWS Console's "export" features), use `-generate-config-out`, then refactor the generated code into modules with `moved` blocks. Do it component by component, not all at once.**

```bash
aztfexport resource-group rg-legacy          # Azure: generates HCL + import blocks
terraform plan -generate-config-out=gen.tf
```

> **Follow-up trap:** "Why not just use the raw generated code?" It hard-codes every attribute and ID with no variables, modules or references. It works, but it is unmaintainable. Treat it as a migration step, then refactor.

### Q48. What is the `moved` block and when do you use it?
**Level:** Intermediate

**`moved` (Terraform 1.1+) tells Terraform that a resource's address changed (rename, moved into a module, count → for_each) so it updates state instead of destroying and recreating the resource.**

```hcl
# Rename
moved {
  from = aws_instance.web
  to   = aws_instance.app
}
# Move into a module
moved {
  from = aws_vpc.main
  to   = module.network.aws_vpc.this
}
# count -> for_each
moved {
  from = aws_subnet.private[0]
  to   = aws_subnet.private["us-east-1a"]
}
```
Plan shows `# aws_instance.web has moved to aws_instance.app` with no destroy.

> **Follow-up trap:** "Can `moved` change a resource type, e.g. `aws_s3_bucket_object` → `aws_s3_object`?" Not in general. `moved` only works for the same type. Cross-type moves work only if the provider explicitly supports it (some providers added this in recent versions). Otherwise use `removed` + `import`.

### Q49. When can you delete a `moved` block?
**Level:** Advanced

**Only after every state that uses this code has applied it. For a shared module consumed by others, keep `moved` blocks for a long time (often forever) because you don't know when callers will upgrade.**

If you delete it too early, an environment that hasn't applied yet sees a destroy + create.

> **Follow-up trap:** "Can you chain moves (A→B, later B→C)?" Yes. Keep both blocks. Terraform follows the chain so states that are still at A end up at C.

### Q50. What is the `removed` block?
**Level:** Intermediate

**`removed` (Terraform 1.7+) declares that a resource should leave Terraform management. With `lifecycle { destroy = false }` it is forgotten from state but kept in the cloud. It is the reviewable replacement for `terraform state rm`.**

```hcl
removed {
  from = aws_s3_bucket.legacy_logs
  lifecycle {
    destroy = false
  }
}
```
Use cases: handing a resource to another team or state, moving it to a different tool, or splitting state (remove here, import there).

> **Follow-up trap:** "What if you just delete the resource block without `removed`?" Terraform plans to **destroy** the real resource. Deleting code means deleting infrastructure. That is the most common accidental-prod-deletion story.

### Q51. Taint vs `-replace` — what's the difference?
**Level:** Intermediate

**Both force a resource to be destroyed and recreated. `terraform taint` (deprecated) marks it in state immediately with no preview. `terraform apply -replace=ADDR` (0.15.2+) makes the replacement part of a plan you can review.**

```bash
terraform plan  -replace="aws_instance.web[0]"
terraform apply -replace="aws_instance.web[0]"
```
Terraform also taints resources automatically when creation fails partway, e.g. a provisioner fails. They show as `(tainted)` and are replaced on the next apply.

> **Follow-up trap:** "A resource is tainted but you don't want it replaced. How?" `terraform untaint ADDR`.

### Q52. How do you rename a module or move resources between modules without downtime?
**Level:** Advanced

**Add `moved` blocks for every resource address (or a single block for the whole module instance) and confirm plan shows only moves.**

```hcl
moved {
  from = module.eks_cluster
  to   = module.eks
}
```
A module-level move carries all resources inside it.

> **Follow-up trap:** "You switched a module call from `count = 1` to no count. Plan wants to recreate. Why?" The address changed from `module.x[0]` to `module.x`. Add `moved { from = module.x[0] to = module.x }`.

### Q53. How do you move a resource from one state file to another?
**Level:** Advanced

**There is no single block for cross-state moves. Use `removed { lifecycle { destroy = false } }` in the source and an `import` block in the destination, applied in that order. The old CLI way is `terraform state mv -state-out` or `state rm` + `import`.**

Order to avoid a gap or double ownership:
1. Add the resource + `import` block to the destination. Plan, apply.
2. Add `removed` (destroy = false) to the source. Plan (must show "forget", not destroy), apply.

For a brief period both states claim the resource, so don't change it in between.

> **Follow-up trap:** "Which order is dangerous?" Removing from the source first is safe for the resource, but if the import fails you have an orphan. Importing first means both states manage it. Never let both pipelines apply conflicting changes during the window.

### Q54. What are `check` blocks?
**Level:** Advanced

**`check` blocks (1.5+) run assertions about your infrastructure during plan and apply that produce **warnings**, not errors. They can contain a scoped data source, so they are good for continuous validation (e.g. "the health endpoint returns 200").**

```hcl
check "api_health" {
  data "http" "health" {
    url = "https://${aws_lb.api.dns_name}/healthz"
  }
  assert {
    condition     = data.http.health.status_code == 200
    error_message = "API health check returned ${data.http.health.status_code}"
  }
}
```

> **Follow-up trap:** "check vs precondition/postcondition?" Pre/postconditions *block* the apply (errors) and are tied to one resource. `check` blocks only warn and never block, so they are for ongoing health, not guarding changes.

### Q55. Preconditions and postconditions — give an example.
**Level:** Advanced

**`lifecycle` `precondition` validates assumptions before Terraform creates or changes a resource. `postcondition` validates the result after. Either one failing stops the run with your error message.**

```hcl
data "aws_ami" "app" {
  most_recent = true
  owners      = ["self"]
  filter { name = "name", values = ["app-*"] }
}

resource "aws_instance" "app" {
  ami           = data.aws_ami.app.id
  instance_type = var.instance_type
  lifecycle {
    precondition {
      condition     = data.aws_ami.app.architecture == "arm64"
      error_message = "AMI must be arm64 for Graviton instance types."
    }
    postcondition {
      condition     = self.public_ip == ""
      error_message = "App instances must not have a public IP."
    }
  }
}
```
Outputs can also have preconditions.

> **Follow-up trap:** "Variable validation vs precondition?" Validation checks a single input value early. Preconditions can reference other resources and data sources. (In recent Terraform, 1.9+, variable validation can reference other variables too.)

---

## 7. Language: Resources, Data Sources, Variables, Locals, Outputs

### Q56. Resource vs data source?
**Level:** Basic

**A `resource` is something Terraform creates, updates and deletes (it owns its lifecycle). A `data` source only reads an existing object, which may be managed elsewhere, and never changes it.**

```hcl
data "aws_vpc" "shared" {
  tags = { Name = "shared-vpc" }
}
resource "aws_subnet" "app" {
  vpc_id     = data.aws_vpc.shared.id
  cidr_block = "10.20.5.0/24"
}
```

> **Follow-up trap:** "When is a data source read — plan or apply?" Normally during plan. If its arguments depend on values unknown until apply (e.g. the ID of a resource being created), or it has `depends_on` on a resource with pending changes, the read is deferred to apply and shows `<= read (data resources)`. Everything downstream becomes "known after apply", which makes plans noisy.

### Q57. What are the variable types in Terraform?
**Level:** Basic

**Primitives: `string`, `number`, `bool`. Collections: `list(T)`, `set(T)`, `map(T)`. Structural: `object({...})`, `tuple([...])`. Plus `any`.**

```hcl
variable "subnets" {
  type = map(object({
    cidr   = string
    az     = string
    public = optional(bool, false)    # optional attribute with default (1.3+)
  }))
}
variable "allowed_ports" {
  type    = set(number)
  default = [443, 8443]
}
```

> **Follow-up trap:** "list vs set?" A list is ordered, allows duplicates and is indexed by number. A set is unordered and unique, so you can't index it (`var.s[0]` fails). Use `tolist()` or iterate with `for_each`.

### Q58. How do you validate variable input?
**Level:** Intermediate

**Add `validation` blocks with a `condition` and an `error_message`. They run at plan time and give clear errors before any API call.**

```hcl
variable "environment" {
  type = string
  validation {
    condition     = contains(["dev", "staging", "prod"], var.environment)
    error_message = "environment must be dev, staging or prod."
  }
}
variable "cidr" {
  type = string
  validation {
    condition     = can(cidrnetmask(var.cidr))
    error_message = "cidr must be a valid IPv4 CIDR."
  }
}
```
In recent versions (1.9+), the condition can also reference other variables, locals and data sources.

> **Follow-up trap:** "Why `can()` here?" `cidrnetmask` raises an error on invalid input. `can()` turns the error into `false` so validation can report a clean message.

### Q59. What does `sensitive = true` on a variable or output do?
**Level:** Intermediate

**It redacts the value as `(sensitive value)` in plan/apply output and propagates "sensitivity" to anything derived from it. It does NOT encrypt it or keep it out of state.**

```hcl
variable "db_password" {
  type      = string
  sensitive = true
}
output "conn" {
  value     = "postgres://app:${var.db_password}@${aws_db_instance.main.address}"
  sensitive = true    # required; otherwise Terraform errors because the value derives from a sensitive one
}
```

> **Follow-up trap:** "How do you read a sensitive output in a pipeline?" `terraform output -raw conn` prints it in clear text, so mask it in CI logs. Better: don't pass secrets through outputs at all — write them to a secret manager.

### Q60. What is the variable precedence order?
**Level:** Intermediate

**From lowest to highest: default in the `variable` block → `TF_VAR_name` environment variables → `terraform.tfvars` → `terraform.tfvars.json` → `*.auto.tfvars` / `*.auto.tfvars.json` (in lexical filename order) → `-var` and `-var-file` on the command line (in the order given; the last one wins).**

```bash
export TF_VAR_region=us-west-2           # loses to any tfvars file that sets region
terraform apply -var-file=prod.tfvars -var="instance_count=5"   # -var given last wins
```
If a required variable (no default) has no value, Terraform prompts interactively. In CI always pass `-input=false` so it fails instead of hanging.

> **Follow-up trap:** "Does `prod.tfvars` load automatically?" No. Only `terraform.tfvars`, `terraform.tfvars.json` and `*.auto.tfvars(.json)` load automatically. Others need `-var-file`.

### Q61. What are locals and when should you use them instead of variables?
**Level:** Basic

**Locals are named expressions computed inside the module. They can't be set from outside. Use them to avoid repetition and to name derived values. Use variables only for genuine inputs.**

```hcl
locals {
  name_prefix = "${var.project}-${var.environment}"
  common_tags = merge(var.extra_tags, {
    Project     = var.project
    Environment = var.environment
    ManagedBy   = "terraform"
  })
  private_subnets = { for k, s in var.subnets : k => s if !s.public }
}
```

> **Follow-up trap:** "Can a local reference a resource attribute?" Yes. Locals can reference resources, data sources and other locals (no cycles). Variable *defaults* cannot reference anything.

### Q62. What are outputs used for?
**Level:** Basic

**Outputs expose values from a module: from child modules to the caller, and from root modules to the CLI, pipelines and other states (via `terraform_remote_state`).**

```hcl
output "vpc_id" {
  description = "ID of the VPC"
  value       = aws_vpc.this.id
}
output "private_subnet_ids" {
  value = [for s in aws_subnet.private : s.id]
}
```

> **Follow-up trap:** "Can you reference a resource inside a child module directly from root?" No. `module.vpc.aws_vpc.this.id` is invalid. Only `module.vpc.<output_name>` works. Modules are encapsulated.

### Q63. What does "known after apply" mean and why does it cause problems?
**Level:** Advanced

**Some values (IDs, ARNs, IPs) only exist after the API creates the resource, so at plan time they are unknown. Unknowns flow into everything that uses them. They break things when used in `count`, `for_each` keys or provider configuration, which must be known at plan time.**

```
Error: Invalid for_each argument
The "for_each" map includes keys derived from resource attributes that cannot be determined until apply
```
Fix: build keys from static values (names, variables), not from generated IDs.

```hcl
# Bad: keys are IDs that don't exist yet
for_each = toset(aws_subnet.private[*].id)
# Good: static keys, unknown values are fine
for_each = { for k, s in aws_subnet.private : k => s.id }
```

> **Follow-up trap:** "So values can be unknown and only keys must be known?" Correct. That distinction solves most "Invalid for_each argument" errors. The alternative of `-target`-applying the dependency first is a hack.

### Q64. Explain conditional, for and splat expressions.
**Level:** Basic

**Conditional `cond ? a : b`, for-expressions `[for x in list : f(x)]` / `{for k, v in map : k => v}` with an optional `if` filter, and splat `resource[*].attr`.**

```hcl
instance_type = var.environment == "prod" ? "m7g.large" : "t4g.small"
upper_names   = [for n in var.names : upper(n)]
cidrs_by_az   = { for s in var.subnets : s.az => s.cidr... }  # "..." groups duplicate keys into lists
ids           = aws_instance.web[*].id
```

> **Follow-up trap:** "Splat on a `for_each` resource?" `aws_instance.web[*].id` doesn't work on a map of instances. Use `values(aws_instance.web)[*].id` or a for-expression.

### Q65. What are string templates and heredocs in HCL?
**Level:** Basic

**`"${expr}"` inserts values into strings. `%{ if }` / `%{ for }` directives allow logic. Heredocs (`<<EOT`, or indented `<<-EOT`) give multi-line strings.**

```hcl
user_data = <<-EOT
  #!/bin/bash
  echo "env=${var.environment}" > /etc/app.env
  %{ for p in var.packages ~}
  dnf install -y ${p}
  %{ endfor ~}
EOT
```
For IAM policies, use `jsonencode()` or the `aws_iam_policy_document` data source instead of heredoc JSON. It avoids whitespace diffs and syntax errors.

> **Follow-up trap:** "Need a literal `${` in a string (e.g. a shell variable in user_data)?" Escape it as `$${`.

### Q66. What is `null` used for in Terraform?
**Level:** Intermediate

**Setting an argument to `null` is the same as omitting it, so the provider default applies. This lets you make arguments conditional without duplicating blocks.**

```hcl
resource "aws_instance" "app" {
  key_name = var.enable_ssh ? var.key_name : null
}
variable "kms_key_arn" {
  type    = string
  default = null
}
```

> **Follow-up trap:** "Caller passes `null` to a module variable that has a default. Which value wins?" By default `null` wins. With `nullable = false` (1.1+) on the variable, the default is used instead.

### Q67. What are `terraform.workspace`, `path.module` and `path.root`?
**Level:** Basic

**`terraform.workspace` is the current workspace name. `path.module` is the directory of the module where the expression is written. `path.root` is the root module directory. `path.cwd` is the current working directory.**

```hcl
user_data = templatefile("${path.module}/templates/init.sh.tftpl", { env = var.environment })
```

> **Follow-up trap:** "Why does `file("./scripts/x.sh")` fail when called from a module?" Relative paths resolve against the working directory, not the module. Always use `${path.module}` inside modules.

### Q68. What are ephemeral values (ephemeral variables, outputs and resources)?
**Level:** Advanced

**Ephemeral values (recent versions, 1.10+) exist only during a single run and are never written to state or plan files. Ephemeral resources open a value (e.g. read a secret), use it and close it without persisting it. Write-only arguments (1.11+) let you pass such a value into a managed resource.**

```hcl
ephemeral "aws_secretsmanager_secret_version" "db" {
  secret_id = aws_secretsmanager_secret.db.id
}

resource "aws_db_instance" "main" {
  # ...
  password_wo         = ephemeral.aws_secretsmanager_secret_version.db.secret_string
  password_wo_version = 2     # bump to rotate; write-only values are never diffed
}

variable "token" {
  type      = string
  ephemeral = true            # usable only where ephemeral values are accepted
}
```

> **Follow-up trap:** "How does Terraform know to update a write-only password if it never stores it?" It can't diff it. That is why write-only arguments come with a companion `*_wo_version` argument. You increment it to trigger an update.

---

## 8. Meta-Arguments: count, for_each, dynamic, depends_on, lifecycle

### Q69. What are the meta-arguments in Terraform?
**Level:** Basic

**Meta-arguments work on any resource type: `count`, `for_each`, `depends_on`, `provider`, `lifecycle`. Modules support `count`, `for_each`, `depends_on` and `providers`.**

> **Follow-up trap:** "Can you use `count` and `for_each` on the same resource?" No. They are mutually exclusive.

### Q70. count vs for_each — what's the difference and which should you prefer?
**Level:** Intermediate

**`count` creates N instances addressed by index (`[0]`, `[1]`). `for_each` creates one instance per map key or set element, addressed by key (`["web"]`). Prefer `for_each` for anything with identity, because removing an item doesn't shift other addresses.**

```hcl
resource "aws_iam_user" "c" {
  count = length(var.users)            # ["alice","bob","carol"]
  name  = var.users[count.index]
}
resource "aws_iam_user" "f" {
  for_each = toset(var.users)
  name     = each.value
}
```
Use `count` for "0 or 1" conditional resources or N truly identical things:
```hcl
resource "aws_nat_gateway" "this" {
  count = var.enable_nat ? 1 : 0
  # ...
}
```

> **Follow-up trap:** "for_each over a list?" Not allowed directly. It needs a map or a set of strings. Convert with `toset()` or `{ for x in list : x.name => x }`.

### Q71. Explain the count index-shift problem.
**Level:** Intermediate

**With `count`, instances are addressed by position. Removing an element from the middle of the list shifts every later element to a new index, so Terraform updates, replaces or destroys all of them.**

```hcl
users = ["alice", "bob", "carol"]   # [0]=alice [1]=bob [2]=carol
users = ["alice", "carol"]          # remove bob
# Plan: [1] renamed bob -> carol (update/replace), [2] (old carol) destroyed
```
For IAM users that means deleting carol's access keys. For subnets it means replacement and downtime.

With `for_each`, removing `bob` only destroys `aws_iam_user.f["bob"]`.

Migrate existing `count` resources with `moved` blocks:
```hcl
moved {
  from = aws_iam_user.c[0]
  to   = aws_iam_user.f["alice"]
}
moved {
  from = aws_iam_user.c[2]
  to   = aws_iam_user.f["carol"]
}
```

> **Follow-up trap:** "Is `for_each` always safe?" Changing a *key* (renaming "bob" to "robert") still destroys and recreates that instance. Choose stable keys.

### Q72. What is a dynamic block?
**Level:** Intermediate

**A `dynamic` block generates repeated *nested* blocks (like `ingress` or `setting`) from a collection, inside one resource. It doesn't create multiple resources.**

```hcl
resource "aws_security_group" "web" {
  name   = "web"
  vpc_id = var.vpc_id

  dynamic "ingress" {
    for_each = var.ingress_rules
    content {
      from_port   = ingress.value.port
      to_port     = ingress.value.port
      protocol    = "tcp"
      cidr_blocks = ingress.value.cidrs
    }
  }
}
```
Use `iterator = rule` to rename the loop variable. Emit an optional block 0 or 1 times with `for_each = var.x == null ? [] : [var.x]`.

> **Follow-up trap:** "Should you use dynamic blocks everywhere?" No. Overuse makes code hard to read. For security groups specifically, the recommended pattern is separate `aws_vpc_security_group_ingress_rule` resources with `for_each`, not inline rules.

### Q73. How does Terraform determine resource ordering (the DAG)?
**Level:** Intermediate

**From references. If resource B uses an attribute of A (`aws_subnet.x.vpc_id = aws_vpc.main.id`), Terraform adds an implicit dependency A → B. It builds a directed acyclic graph, walks it in topological order and runs independent nodes in parallel (default parallelism 10). Destroy walks the graph in reverse.**

The graph also contains provider nodes, variable/local/output nodes and module boundaries. A cycle (A references B, B references A) is an error: `Error: Cycle: ...`. You can view it with `terraform graph`.

> **Follow-up trap:** "How do you break a cycle, e.g. two security groups that reference each other?" Create both groups with no inline rules, then add separate rule resources that reference both groups.

### Q74. When do you need `depends_on`?
**Level:** Intermediate

**Only for hidden dependencies that Terraform can't see through references. Classic case: an instance needs an IAM policy *attached* to its role before boot, but only references the instance profile.**

```hcl
resource "aws_instance" "app" {
  iam_instance_profile = aws_iam_instance_profile.app.name
  depends_on           = [aws_iam_role_policy_attachment.s3_read]
}
```

> **Follow-up trap:** "What's the cost of `depends_on` on a data source or module?" On a data source, it defers the read to apply time whenever the dependency has pending changes, so values become "known after apply" and plans get noisy. On a module, *every* resource in the module waits for the dependency. Prefer references and use `depends_on` on specific resources.

### Q75. Explain the lifecycle arguments.
**Level:** Intermediate

**`create_before_destroy`, `prevent_destroy`, `ignore_changes`, `replace_triggered_by`, plus `precondition`/`postcondition`.**

```hcl
resource "aws_launch_template" "app" {
  name_prefix = "app-"
  lifecycle {
    create_before_destroy = true                 # new one exists before old one goes
  }
}
resource "aws_db_instance" "main" {
  lifecycle {
    prevent_destroy = true                       # any plan that destroys this errors
    ignore_changes  = [engine_version]           # minor auto-upgrades by AWS
  }
}
resource "aws_ecs_service" "api" {
  lifecycle {
    ignore_changes       = [desired_count]       # owned by autoscaling
    replace_triggered_by = [terraform_data.redeploy]
  }
}
```

> **Follow-up trap:** "Does `prevent_destroy` protect the resource if someone deletes the resource block?" No. The protection is removed with the block, and Terraform plans a destroy. Add cloud-side protection: `deletion_protection = true` on RDS, ALB deletion protection, Azure resource locks.

### Q76. When would you use `ignore_changes = all`, and why is it dangerous?
**Level:** Advanced

**It makes Terraform create the resource and then never update it. It is acceptable for resources another system fully takes over after creation, but it hides all drift and the code stops describing reality.**

> **Follow-up trap:** "Are ignored attributes still refreshed into state?" Yes. State gets the real value; only the *diff* is suppressed. And `ignore_changes` does not prevent replacement if a different, non-ignored ForceNew attribute changes.

### Q77. What does `replace_triggered_by` do?
**Level:** Advanced

**(1.2+) It forces replacement of a resource when a referenced resource or attribute changes, even if the resource itself has no diff.**

```hcl
resource "terraform_data" "app_version" {
  input = var.app_version
}
resource "aws_instance" "app" {
  # ...
  lifecycle {
    replace_triggered_by = [terraform_data.app_version]
  }
}
```
It only accepts references to managed resources (or their attributes), not variables. That is why `terraform_data` is used as a wrapper.

> **Follow-up trap:** "Why not just put the version in user_data?" That works if user_data forces replacement, but `replace_triggered_by` makes the intent explicit and works for resources with no suitable attribute.

### Q78. How does `create_before_destroy` propagate?
**Level:** Advanced

**If a resource has `create_before_destroy = true`, Terraform also applies it to the resources it depends on that are replaced in the same run, because otherwise the graph would contain a cycle. So you can see CBD behaviour on resources where you never set it.**

> **Follow-up trap:** "Why does a security group with CBD fail with a name conflict or DependencyViolation?" A fixed `name` collides with the old group, and ENIs may still reference the old one. Use `name_prefix` and let dependents switch first.

### Q79. How do you conditionally create a resource or a whole module?
**Level:** Basic

**`count = condition ? 1 : 0` (or `for_each` with an empty map). It works on modules too (0.13+). Reference it with `[0]` or `one()`.**

```hcl
module "bastion" {
  source = "./modules/bastion"
  count  = var.enable_bastion ? 1 : 0
}
output "bastion_ip" {
  value = one(module.bastion[*].public_ip)   # null when disabled
}
```

> **Follow-up trap:** "You add `count = 1` to an existing module?" Its address changes from `module.bastion` to `module.bastion[0]`. Add a `moved` block or it gets recreated.

### Q80. Can you use `count`/`for_each` on modules, and what changes?
**Level:** Intermediate

**Yes (0.13+). Each instance gets its own address (`module.service["api"]`), and the module reference becomes a map or list of objects.**

```hcl
module "service" {
  for_each = var.services        # { api = {...}, worker = {...} }
  source   = "./modules/ecs-service"
  name     = each.key
  cpu      = each.value.cpu
}
output "service_urls" {
  value = { for k, m in module.service : k => m.url }
}
```

> **Follow-up trap:** "Can that module contain a provider block?" No. Modules with their own provider blocks can't use `count`, `for_each` or `depends_on`.

### Q81. How do you iterate over nested data (e.g. users × groups)?
**Level:** Advanced

**Flatten the nested structure into a list of objects with `flatten()` and a nested for, then turn it into a map with a unique composite key for `for_each`.**

```hcl
locals {
  memberships = flatten([
    for user, groups in var.user_groups : [
      for g in groups : { user = user, group = g }
    ]
  ])
}
resource "aws_iam_user_group_membership" "m" {
  for_each = { for m in local.memberships : "${m.user}:${m.group}" => m }
  user     = each.value.user
  groups   = [each.value.group]
}
```
`setproduct()` is the alternative when you need a full cartesian product.

> **Follow-up trap:** "Why the composite key?" `for_each` keys must be unique and stable. `"user:group"` is both, so adding one membership doesn't disturb the others.

---

## 9. Provisioners, null_resource & terraform_data

### Q82. What are provisioners and why are they a "last resort"?
**Level:** Intermediate

**Provisioners (`local-exec`, `remote-exec`, `file`) run scripts during resource create or destroy. They are a last resort because Terraform can't model what they do: no plan, no drift detection, no idempotency, they need network/SSH access, and a failure taints the resource.**

```hcl
resource "aws_instance" "app" {
  # ...
  provisioner "remote-exec" {
    inline = ["sudo dnf install -y nginx"]
    connection {
      type        = "ssh"
      host        = self.public_ip
      user        = "ec2-user"
      private_key = file("~/.ssh/id_ed25519")
    }
  }
}
```
Better alternatives: `user_data`/cloud-init, pre-baked images (Packer), configuration management (Ansible), or proper provider resources.

> **Follow-up trap:** "What about `when = destroy` and `on_failure = continue`?" A destroy-time provisioner runs before deletion and can only reference `self`. `on_failure = continue` ignores errors instead of tainting. Destroy provisioners do not run if the resource block has already been removed from config, so they are unreliable for cleanup.

### Q83. null_resource vs terraform_data?
**Level:** Intermediate

**`terraform_data` (built in since 1.4) replaces `null_resource` from the `hashicorp/null` provider. It needs no extra provider, uses `triggers_replace` instead of `triggers`, and can store an `input` that is exposed as `output`.**

```hcl
# Old
resource "null_resource" "migrate" {
  triggers = { version = var.app_version }
  provisioner "local-exec" { command = "./migrate.sh" }
}
# New
resource "terraform_data" "migrate" {
  triggers_replace = [var.app_version]
  provisioner "local-exec" { command = "./migrate.sh" }
}
```
In recent versions you can migrate with `moved { from = null_resource.migrate  to = terraform_data.migrate }`.

> **Follow-up trap:** "`triggers_replace` accepts a variable but `replace_triggered_by` doesn't. Why?" `triggers_replace` is a normal argument of the resource. `replace_triggered_by` is a lifecycle meta-argument that only accepts resource references. Combining them is the trick for "replace X when variable Y changes".

### Q84. How do you run a script once after infrastructure is created (e.g. a DB migration)?
**Level:** Advanced

**Prefer doing it outside Terraform (a pipeline step, a Kubernetes Job, a Lambda). If you must, use `terraform_data` with `local-exec` and `triggers_replace` keyed on whatever should cause a re-run.**

> **Follow-up trap:** "Why not in Terraform?" Terraform isn't a deployment orchestrator. Script output isn't tracked, retries aren't safe, and the runner needs network access to private resources.

### Q85. How do you pass data from Terraform to a configuration tool like Ansible?
**Level:** Intermediate

**Expose outputs or generate an inventory file (`local_file` + `templatefile`). Better: tag resources and let Ansible's dynamic inventory discover them. Don't call Ansible from a provisioner.**

```hcl
resource "local_file" "inventory" {
  filename = "${path.root}/inventory.ini"
  content  = templatefile("${path.module}/inventory.tftpl", { hosts = aws_instance.app[*].private_ip })
}
```

> **Follow-up trap:** "Why is tag-based dynamic inventory better?" It keeps working when instances are replaced by an ASG outside Terraform, and needs no Terraform run to update the inventory.

---

## 10. Modules

### Q86. What is a module and what is the standard structure?
**Level:** Basic

**A module is any directory of `.tf` files. The root module is where you run Terraform. Child modules are called with `module` blocks. Standard layout: `main.tf`, `variables.tf`, `outputs.tf`, `versions.tf`, `README.md`, `examples/`, `tests/`.**

```
modules/vpc/
├── main.tf
├── variables.tf
├── outputs.tf
├── versions.tf        # required_providers only, no provider blocks
├── README.md          # generated with terraform-docs
├── examples/basic/
└── tests/vpc.tftest.hcl
```

> **Follow-up trap:** "Is a module that wraps one resource a good module?" Usually not. It only adds indirection. Modules should encode an opinionated *composition* (VPC + subnets + routes + NAT + flow logs) or organisational standards.

### Q87. What module sources can you use?
**Level:** Basic

**Local paths, the public registry, a private registry (HCP Terraform or self-hosted), Git (HTTPS/SSH with `ref`), S3, GCS and HTTP archives.**

```hcl
source = "./modules/vpc"
source = "terraform-aws-modules/eks/aws"            # plus version = "..."
source = "app.terraform.io/acme/vpc/aws"            # private registry plus version
source = "git::ssh://git@github.com/acme/tf-modules.git//vpc?ref=v2.1.0"
source = "s3::https://s3.amazonaws.com/acme-modules/vpc-2.1.0.zip"
```
The `//` separates the repository from a subdirectory.

> **Follow-up trap:** "Can you use `version` with a Git source?" No. `version` only works with registry sources. For Git, use `?ref=`.

### Q88. How do you version and release internal modules?
**Level:** Intermediate

**Semantic versioning with Git tags or a private registry. Major = breaking change (renamed variables, removed outputs, resource replacement). Minor = new optional features. Patch = fixes. Consumers pin a version and upgrade on purpose.**

Module repo pipeline: `fmt`, `validate`, `tflint`, `terraform test`, Checkov/Trivy, `terraform-docs`, then tag. Ship `moved` blocks with any release that renames internal resources, so consumers don't get replacements.

> **Follow-up trap:** "How do you version many modules in one monorepo?" Prefix the tags (`vpc/v1.4.0`, `eks/v3.0.0`) and use `?ref=vpc/v1.4.0`. Registry publishing in HCP Terraform traditionally expects one module per repo named `terraform-<provider>-<name>` (tag-based); newer registry options support branch/monorepo publishing.

### Q89. What is module composition, and why keep module trees shallow?
**Level:** Advanced

**Composition means the root module wires small modules together by passing outputs into inputs, instead of nesting modules deep inside modules. Shallow trees are easier to reuse, test and refactor.**

```hcl
module "network" { source = "../modules/network" }
module "eks" {
  source     = "../modules/eks"
  vpc_id     = module.network.vpc_id
  subnet_ids = module.network.private_subnet_ids
}
```
Dependency inversion: modules accept IDs as inputs rather than creating or looking up everything themselves.

> **Follow-up trap:** "Module A needs a value from module B, and B needs one from A?" That's a design cycle. Extract the shared piece into a third module or resource, or split it into separate applies.

### Q90. What should be a variable vs hard-coded inside a module?
**Level:** Intermediate

**Expose what callers legitimately need to vary (names, sizes, CIDRs, feature flags). Hard-code organisational guardrails (encryption on, public access blocked, logging on). Too many variables turns a module into a pass-through.**

> **Follow-up trap:** "How do you allow many optional settings without hundreds of variables?" Accept an `object` type with `optional()` attributes and defaults. Keep security-critical defaults non-overridable.

### Q91. How do you document and test modules?
**Level:** Intermediate

**Generate README input/output tables with `terraform-docs`, ship runnable `examples/`, and test with `terraform test` (native) or Terratest (Go) in the module's own CI.**

```bash
terraform-docs markdown table --output-file README.md ./modules/vpc
```

> **Follow-up trap:** "Is `terraform validate` on the module a test?" No. It only checks syntax and types. Tests must plan or apply with real inputs and assert the results.

### Q92. Public registry modules (e.g. terraform-aws-modules) — use them or write your own?
**Level:** Intermediate

**Use them for well-understood building blocks (VPC, EKS, RDS). They are battle-tested and save time. Wrap them in a thin internal module to enforce org defaults and shield callers from upstream breaking changes. Pin versions and read changelogs.**

> **Follow-up trap:** "What are the risks?" Supply chain (a compromised module runs with your cloud credentials), major-version jumps that replace resources, and a huge option surface that makes misconfiguration easy. Mirror or vendor critical modules.

### Q93. How do modules share values, and how do separate states share values?
**Level:** Intermediate

**Within one state, modules share values through outputs and inputs. Across states, read the other state's outputs with `terraform_remote_state`, or (preferred) look up the real resources with data sources or a parameter store. See Q100.**

> **Follow-up trap:** "Should a child module read `terraform_remote_state` itself?" Avoid it. It hides a dependency on another team's state layout inside the module. Pass the values in as variables.

### Q94. Root module vs child module vs "stack"?
**Level:** Advanced

**A root module is a deployable unit with a backend and its own state. A child module is a reusable library. A "stack" (HCP Terraform Stacks, Terragrunt stacks) is an orchestration layer above root modules that deploys several components across many environments/regions with ordered dependencies.**

> **Follow-up trap:** "Can you call a root module as a child module?" Technically yes, but it usually breaks because of provider blocks, backend config and hard-coded values inside it. Design reusable code as child modules from the start.

---

## 11. Environments, Multi-Account & Multi-Region

### Q95. What are Terraform CLI workspaces?
**Level:** Intermediate

**Workspaces let one configuration and one backend hold multiple named states (`default`, `dev`, `prod`). Switching workspace switches which state file is used. The code stays the same.**

```bash
terraform workspace new dev
terraform workspace select prod
terraform workspace list
```
```hcl
locals {
  sizes = { dev = "t4g.small", prod = "m7g.large" }
  instance_type = local.sizes[terraform.workspace]
}
```
In S3, non-default workspace state lives at `env:/<workspace>/<key>` (configurable with `workspace_key_prefix`).

> **Follow-up trap:** "HCP Terraform workspaces = CLI workspaces?" No. An HCP Terraform workspace is a full unit (its own variables, permissions, VCS link, run history). A CLI workspace is just another state file in the same backend with the same credentials.

### Q96. Workspaces vs directory-per-environment — which do you use for dev/staging/prod?
**Level:** Advanced

**For real environment isolation use separate directories (or separate root configs/stacks) per environment, each with its own backend and credentials, calling shared versioned modules. CLI workspaces are fine for short-lived, identical copies (feature/test environments).**

| | CLI workspaces | Directory per env |
|---|---|---|
| Backend & credentials | Shared (same bucket, same role) | Separate per env (separate accounts possible) |
| Differences between envs | `terraform.workspace` conditionals | Different tfvars / module versions |
| Risk | Forget `workspace select` → apply dev change to prod | Clear which env you're in by path |
| Promote module version dev → prod | Not possible (same code) | Pin v1.3 in prod, v1.4 in dev |
| Code duplication | None | Small (thin root modules) |

```
live/
├── dev/   { main.tf, backend.tf, dev.tfvars }
├── staging/
└── prod/
modules/ (versioned)
```

> **Follow-up trap:** "Why is 'same code for all envs' a problem?" You can't test a change in dev without it also being the code for prod. With directories plus versioned modules, prod only changes when you bump its module version.

### Q97. What is Terragrunt and what does it solve?
**Level:** Intermediate

**Terragrunt is a thin wrapper around Terraform/OpenTofu that keeps configurations DRY: it generates backend and provider blocks, passes inputs, declares dependencies between root modules and can run many of them at once.**

```hcl
# live/prod/eks/terragrunt.hcl
include "root" { path = find_in_parent_folders("root.hcl") }

terraform { source = "git::https://github.com/acme/modules.git//eks?ref=v3.2.0" }

dependency "vpc" { config_path = "../vpc" }

inputs = {
  vpc_id     = dependency.vpc.outputs.vpc_id
  subnet_ids = dependency.vpc.outputs.private_subnet_ids
}
```
```hcl
# live/root.hcl
remote_state {
  backend = "s3"
  generate = { path = "backend.tf", if_exists = "overwrite" }
  config = {
    bucket       = "acme-tfstate-${get_aws_account_id()}"
    key          = "${path_relative_to_include()}/terraform.tfstate"
    region       = "us-east-1"
    encrypt      = true
    use_lockfile = true
  }
}
```
`terragrunt run --all plan` (older syntax: `run-all plan`) runs every unit in dependency order.

> **Follow-up trap:** "Downsides?" Another tool to learn and version, harder debugging, and `run --all apply` across many units has a large blast radius. HCP Terraform Stacks and plain directory layouts are the alternatives.

### Q98. How do you manage multiple AWS accounts from Terraform?
**Level:** Advanced

**The pipeline authenticates once (ideally OIDC) to a central identity, then each provider assumes a role in the target account. Usually one state per account/component, so a run only has the permissions of that account's role.**

```hcl
provider "aws" {
  region = "us-east-1"
  assume_role {
    role_arn     = "arn:aws:iam::${var.account_id}:role/terraform-deployer"
    session_name = "tf-${var.environment}"
    external_id  = var.external_id    # optional
  }
  default_tags { tags = local.common_tags }
}
```
Azure equivalent: one `azurerm` provider per subscription (`subscription_id`, with aliases), authenticated with workload identity federation.

> **Follow-up trap:** "Why not one IAM user with access keys in all accounts?" Long-lived keys leak, and one credential with access to every account is a single point of compromise. Use OIDC + per-account roles with least privilege, plus a separate read-only role for `plan` on PRs.

### Q99. How do you deploy the same stack to multiple regions (e.g. for DR)?
**Level:** Advanced

**Either one root module per region (cleanest isolation and independent blast radius), or one root with aliased providers passed to a regional module. Region-specific values (AMI IDs, AZs) come from data sources, not hard-coded values.**

```hcl
provider "aws" {
  alias  = "use1"
  region = "us-east-1"
}
provider "aws" {
  alias  = "usw2"
  region = "us-west-2"
}

module "app_use1" {
  source    = "./modules/app"
  providers = { aws = aws.use1 }
}
module "app_usw2" {
  source    = "./modules/app"
  providers = { aws = aws.usw2 }
}
```

> **Follow-up trap:** "If the primary region is down, can you run Terraform for the DR region?" Only if the state backend and CI aren't in the failed region. Put DR state in a bucket in another region (or replicate the bucket) and make sure the DR root doesn't depend on reading primary-region state or data sources.

### Q100. `terraform_remote_state` vs data sources for cross-stack references?
**Level:** Advanced

**`terraform_remote_state` reads another state's *outputs*. It is simple but couples you to that state's backend location and requires read access to the whole state, including its secrets. Data sources (or SSM Parameter Store / App Configuration) look up the real resource and are the looser, safer coupling.**

```hcl
# Option 1: remote state
data "terraform_remote_state" "network" {
  backend = "s3"
  config = {
    bucket = "acme-tfstate-prod"
    key    = "network/terraform.tfstate"
    region = "us-east-1"
  }
}
vpc_id = data.terraform_remote_state.network.outputs.vpc_id

# Option 2: data source by tag (preferred)
data "aws_vpc" "main" {
  tags = { Name = "prod-main" }
}

# Option 3: producer publishes to SSM, consumer reads it
data "aws_ssm_parameter" "vpc_id" {
  name = "/platform/prod/vpc_id"
}
```

> **Follow-up trap:** "Why is remote_state a security concern?" Reading outputs requires read access to the entire state file, which may contain DB passwords. HCP Terraform's `tfe_outputs` data source reads outputs only, which is better.

### Q101. How do you split ownership between Terraform-managed cloud infra and ArgoCD-managed Kubernetes manifests?
**Level:** Advanced

**Draw one clear line: Terraform owns the cloud and the cluster "platform" (VPC, EKS/AKS, node groups, IAM/workload identity, DNS zones, databases, and the ArgoCD bootstrap itself). ArgoCD owns everything inside the cluster that changes with app releases (Deployments, Services, Ingress, most add-ons). No object is managed by both.**

Practical pattern:
1. Terraform creates the cluster, IRSA/Pod Identity or Azure workload identity roles, and installs ArgoCD (Helm release) plus one root "app-of-apps" `Application`.
2. Terraform publishes cloud values the apps need (role ARNs, bucket names) to Git (a generated values file via PR), to the ArgoCD cluster secret as annotations, or to a ConfigMap — ArgoCD ApplicationSets read them.
3. ArgoCD syncs app manifests from Git. Terraform never applies `kubernetes_manifest` for app resources.
4. Cloud resources needed by apps either stay in Terraform, or are created via Crossplane/ACK/ASO from Git if app teams need self-service.

> **Follow-up trap:** "What breaks if both manage the same object?" Endless fights: Terraform reverts ArgoCD's change, ArgoCD self-heals it back, and each plan shows drift. Also, a `terraform destroy` of the cluster while ArgoCD-created LoadBalancers/PVs still exist leaves orphaned ELBs and EBS volumes that block VPC deletion. Delete the apps (and their LBs) first.

---

## 12. Secrets Handling

### Q102. How do you handle secrets in Terraform?
**Level:** Intermediate

**Don't put secrets in code or tfvars. Avoid having them in state where possible: let the cloud generate and store them, read them at runtime with ephemeral resources, pass them via write-only arguments, or give the app a reference to the secret, not the value. When secrets must touch Terraform, mark them sensitive and lock down the state.**

Ranked options:
1. **Service-managed secrets:** `manage_master_user_password = true` (RDS stores the password in Secrets Manager; Terraform never sees it).
2. **Ephemeral resources + write-only arguments** (recent Terraform): the value is never stored in state or plan.
3. **Reference, not value:** pass the secret ARN / Key Vault secret URI to the app, which fetches it at runtime with its identity.
4. **Read from Vault/Key Vault/Secrets Manager via data source:** works, but the value ends up in state.
5. **CI-injected `TF_VAR_x`** from the CI secret store: keeps it out of Git but it still lands in state.

> **Follow-up trap:** "`random_password` is fine, right?" Its result is stored in state in plain text. It is acceptable only if the state is properly protected. Use an ephemeral random password resource (available in recent versions of the `random` provider) with a write-only argument where supported.

### Q103. How do you use HashiCorp Vault with Terraform?
**Level:** Advanced

**Two directions: Terraform *configures* Vault (mounts, policies, auth roles) using the `vault` provider, and Terraform *consumes* Vault secrets — ideally dynamic, short-lived cloud credentials (Vault AWS/Azure secrets engines) so Terraform never holds long-lived keys.**

```hcl
provider "vault" {}   # VAULT_ADDR + token from JWT/OIDC auth in CI

ephemeral "vault_kv_secret_v2" "db" {
  mount = "kv"
  name  = "prod/db"
}
```
HCP Terraform also supports "dynamic provider credentials" from Vault.

> **Follow-up trap:** "Using `data "vault_generic_secret"` — is the secret safe?" It is written to state. Prefer ephemeral resources in recent provider versions.

### Q104. How do you work with Azure Key Vault in Terraform without leaking secrets?
**Level:** Advanced

**Create the Key Vault (RBAC mode, purge protection, private endpoint) with Terraform. Let apps read secrets at runtime with managed identity. If Terraform must create a secret, generate it ephemerally and use a write-only `value_wo` (in recent azurerm versions), or create the secret outside Terraform.**

```hcl
resource "azurerm_key_vault" "kv" {
  name                       = "kv-app-prod-001"
  location                   = azurerm_resource_group.rg.location
  resource_group_name        = azurerm_resource_group.rg.name
  tenant_id                  = data.azurerm_client_config.current.tenant_id
  sku_name                   = "standard"
  rbac_authorization_enabled = true    # older azurerm: enable_rbac_authorization
  purge_protection_enabled   = true
}

resource "azurerm_role_assignment" "app_reads_secrets" {
  scope                = azurerm_key_vault.kv.id
  role_definition_name = "Key Vault Secrets User"
  principal_id         = azurerm_user_assigned_identity.app.principal_id
}
```

> **Follow-up trap:** "`terraform destroy` then re-apply fails with 'vault already exists in deleted state'. Why?" Soft delete keeps the vault name reserved. Recover it, purge it (impossible with purge protection until retention ends), or use a new name.

### Q105. A secret was committed in a `.tfvars` file. What do you do?
**Level:** Intermediate

**Rotate the secret immediately (assume it's compromised), then remove it from the code, purge it from Git history if needed (git filter-repo, then force-push and coordinate), and add prevention: `.gitignore` for `*.tfvars` containing secrets, pre-commit secret scanning (gitleaks), and GitHub push protection.**

> **Follow-up trap:** "Isn't deleting it in a new commit enough?" No. It stays in history, forks and clones. Rotation is the only real fix; history rewriting is cleanup.

### Q106. How do you keep secrets out of CI logs when running Terraform?
**Level:** Intermediate

**Mark variables and outputs `sensitive`, never `echo` plan JSON or outputs that contain secrets, use the CI platform's secret masking, and don't upload state or plan files as public artifacts — plan files contain secret values too.**

> **Follow-up trap:** "Is the saved plan file (`tfplan`) safe to upload as a PR artifact?" No. It is a binary zip that contains the full config, variable values and prior state, including sensitive values. Keep it in short-lived, access-controlled storage.

---

## 13. Code Quality, Testing & Policy as Code

### Q107. What does tflint do that `terraform validate` doesn't?
**Level:** Intermediate

**tflint is a pluggable linter. With provider rulesets (AWS, Azure, GCP) it catches invalid instance types, deprecated syntax, unused variables, missing `required_providers` versions and naming conventions — things `validate` can't know.**

```hcl
# .tflint.hcl
plugin "aws" {
  enabled = true
  version = "0.40.0"
  source  = "github.com/terraform-linters/tflint-ruleset-aws"
}
rule "terraform_naming_convention" { enabled = true }
```
```bash
tflint --init && tflint --recursive
```

> **Follow-up trap:** "Does tflint check security?" Not its focus. Use Checkov, Trivy (which absorbed tfsec) or KICS for security misconfigurations.

### Q108. Checkov vs tfsec vs Trivy — what are they for?
**Level:** Intermediate

**They are static IaC security scanners: they flag misconfigurations like public S3 buckets, unencrypted volumes, 0.0.0.0/0 on SSH and missing logging. tfsec has been merged into Trivy (`trivy config`). Checkov covers Terraform, CloudFormation, K8s, Helm and Dockerfiles, and can scan plan JSON.**

```bash
checkov -d . --framework terraform
terraform show -json tfplan > plan.json && checkov -f plan.json   # resolves variables/modules
trivy config .
```
Suppress with justification inline:
```hcl
resource "aws_s3_bucket" "public_site" {
  #checkov:skip=CKV_AWS_20:Public website bucket by design
  bucket = "acme-www"
}
```

> **Follow-up trap:** "Why scan the plan JSON instead of the .tf files?" Static file scans can't resolve variables, module internals or computed values. The plan shows the real final values.

### Q109. How does native `terraform test` work?
**Level:** Advanced

**`terraform test` (1.6+) runs `*.tftest.hcl` files. Each file contains `run` blocks that `plan` or `apply` the module with given variables and check `assert` conditions. Resources created with `apply` are destroyed at the end. Mock providers (1.7+) let you test without cloud credentials.**

```hcl
# tests/vpc.tftest.hcl
variables {
  cidr = "10.0.0.0/16"
  azs  = ["us-east-1a", "us-east-1b"]
}

run "plan_creates_two_private_subnets" {
  command = plan
  assert {
    condition     = length(aws_subnet.private) == 2
    error_message = "Expected 2 private subnets"
  }
}

run "rejects_bad_cidr" {
  command = plan
  variables { cidr = "not-a-cidr" }
  expect_failures = [var.cidr]
}
```
```hcl
mock_provider "aws" {}    # unit-style tests, no real API calls
```

> **Follow-up trap:** "Plan-only tests vs apply tests?" Plan tests are fast and free but can't check "known after apply" values or real API behaviour. Apply tests catch real errors (IAM, quotas, naming) but cost time and money. Use both, plan tests on every PR and apply tests nightly or on release.

### Q110. What is Terratest and when would you choose it over `terraform test`?
**Level:** Intermediate

**Terratest is a Go library that runs `terraform init/apply`, then lets you make real assertions with Go code (HTTP calls to the deployed app, SSH, AWS SDK checks), then destroys. Choose it for end-to-end, behaviour-level tests across tools.**

```go
func TestVpc(t *testing.T) {
    opts := &terraform.Options{TerraformDir: "../examples/basic"}
    defer terraform.Destroy(t, opts)
    terraform.InitAndApply(t, opts)
    vpcID := terraform.Output(t, opts, "vpc_id")
    assert.NotEmpty(t, vpcID)
}
```

> **Follow-up trap:** "What if the test crashes before Destroy?" Resources leak. Run tests in a dedicated sandbox account with a scheduled cleanup tool (cloud-nuke, aws-nuke) and unique name prefixes per test.

### Q111. What pre-commit hooks would you use for Terraform?
**Level:** Basic

**`terraform_fmt`, `terraform_validate`, `terraform_tflint`, `terraform_docs`, `terraform_checkov` or `terraform_trivy` from the `pre-commit-terraform` project, plus `gitleaks` for secrets.**

```yaml
repos:
  - repo: https://github.com/antonbabenko/pre-commit-terraform
    rev: v1.96.1
    hooks:
      - id: terraform_fmt
      - id: terraform_validate
      - id: terraform_tflint
      - id: terraform_docs
      - id: terraform_checkov
  - repo: https://github.com/gitleaks/gitleaks
    rev: v8.21.2
    hooks:
      - id: gitleaks
```

> **Follow-up trap:** "Are pre-commit hooks enough?" No. Developers can skip them (`--no-verify`). CI must run the same checks as a required status check.

### Q112. Sentinel vs OPA for Terraform policy as code?
**Level:** Advanced

**Both evaluate a plan against rules before apply. Sentinel is HashiCorp's policy language, built into HCP Terraform/Enterprise with advisory, soft-mandatory and hard-mandatory levels. OPA (Rego) is open source and general-purpose; you run it via conftest in any CI, and HCP Terraform also supports OPA policy sets.**

```rego
# policy/deny_public_ingress.rego (conftest on plan JSON)
package main
import rego.v1

deny contains msg if {
  rc := input.resource_changes[_]
  rc.type == "aws_vpc_security_group_ingress_rule"
  rc.change.after.cidr_ipv4 == "0.0.0.0/0"
  rc.change.after.from_port == 22
  msg := sprintf("%s opens SSH to the world", [rc.address])
}
```
```bash
terraform show -json tfplan > plan.json
conftest test plan.json --policy policy/
```

> **Follow-up trap:** "Static scanners (Checkov) vs policy-as-code (OPA)?" Scanners ship hundreds of generic best-practice rules. OPA/Sentinel enforce *your* org rules (allowed regions, mandatory tags, max instance size, "no deletes in prod without approval"). Most mature setups use both.

### Q113. How do you estimate cost changes in a Terraform PR?
**Level:** Intermediate

**Run Infracost against the plan and post the monthly cost diff as a PR comment. Add a policy that requires extra approval if the cost increase exceeds a threshold.**

```bash
infracost breakdown --path plan.json --format json --out-file infracost.json
infracost comment github --path infracost.json --repo $REPO --pull-request $PR --github-token $TOKEN
```

> **Follow-up trap:** "Can it price usage-based services (S3 requests, Lambda invocations)?" Only with a usage file you provide. Otherwise it shows them as usage-dependent.

---

## 14. CI/CD, HCP Terraform & OpenTofu

### Q114. Design a CI/CD pipeline for Terraform.
**Level:** Advanced

**PR: fmt → validate → tflint → security scan → plan (read-only role) → policy check → post plan as PR comment. Merge to main: re-plan or use the saved plan, require manual approval for prod, apply with the write role. One state per run, serialized with a concurrency lock.**

```yaml
# .github/workflows/terraform.yml (simplified)
name: terraform
on:
  pull_request:
    paths: ["live/prod/network/**"]
  push:
    branches: [main]
    paths: ["live/prod/network/**"]
permissions:
  id-token: write
  contents: read
  pull-requests: write
concurrency:
  group: tf-prod-network
  cancel-in-progress: false        # never cancel a running apply
jobs:
  plan:
    runs-on: ubuntu-latest
    defaults: { run: { working-directory: live/prod/network } }
    steps:
      - uses: actions/checkout@v4
      - uses: hashicorp/setup-terraform@v3
        with: { terraform_version: 1.13.x }
      - uses: aws-actions/configure-aws-credentials@v4
        with:
          role-to-assume: arn:aws:iam::111111111111:role/gha-tf-plan   # read-only
          aws-region: us-east-1
      - run: terraform fmt -check -recursive
      - run: terraform init -input=false
      - run: terraform validate
      - run: terraform plan -input=false -lock-timeout=5m -out=tfplan
      - run: terraform show -json tfplan > plan.json && conftest test plan.json -p ../../../policy
  apply:
    if: github.event_name == 'push'
    needs: plan
    runs-on: ubuntu-latest
    environment: prod            # required reviewers gate
    defaults: { run: { working-directory: live/prod/network } }
    steps:
      - uses: actions/checkout@v4
      - uses: hashicorp/setup-terraform@v3
      - uses: aws-actions/configure-aws-credentials@v4
        with:
          role-to-assume: arn:aws:iam::111111111111:role/gha-tf-apply
          aws-region: us-east-1
      - run: terraform init -input=false
      - run: terraform plan -input=false -out=tfplan
      - run: terraform apply -input=false tfplan
```
Key design points: separate plan and apply roles; `environment` approval for prod; path filters so only affected stacks run; plan output in the PR; no local applies to prod.

> **Follow-up trap:** "The approver approved the PR plan, but apply re-plans on main. Isn't that a gap?" Yes — main may have moved. Options: apply the exact saved plan artifact from the merge commit's plan job (and Terraform rejects it if stale), or use Atlantis/HCP Terraform which lock the state from plan to apply.

### Q115. How does a pipeline authenticate to AWS/Azure without static keys?
**Level:** Intermediate

**OIDC federation: the CI platform issues a short-lived signed JWT for the job, and the cloud trusts that issuer and exchanges the token for temporary credentials. AWS: an IAM OIDC provider + a role trust policy on `sub`. Azure: a federated credential on an app registration or user-assigned managed identity.**

```json
{
  "Effect": "Allow",
  "Principal": { "Federated": "arn:aws:iam::111111111111:oidc-provider/token.actions.githubusercontent.com" },
  "Action": "sts:AssumeRoleWithWebIdentity",
  "Condition": {
    "StringEquals": {
      "token.actions.githubusercontent.com:aud": "sts.amazonaws.com",
      "token.actions.githubusercontent.com:sub": "repo:acme/infra:environment:prod"
    }
  }
}
```
For the azurerm provider and backend, set `use_oidc = true` (plus `ARM_CLIENT_ID`, `ARM_TENANT_ID`, `ARM_SUBSCRIPTION_ID`).

> **Follow-up trap:** "What's the most common OIDC misconfiguration?" A wildcard `sub` like `repo:acme/*` or no `sub` condition at all, which lets any repo or branch (including a fork PR workflow) assume the prod role. Scope it to repo + environment or branch.

### Q116. What is Atlantis?
**Level:** Intermediate

**Atlantis is a self-hosted PR automation server: it runs `terraform plan` when a PR opens and posts the output, and runs `apply` when someone comments `atlantis apply`, while holding a per-project lock until the PR merges or closes.**

> **Follow-up trap:** "Apply-before-merge — good or bad?" It ensures main always reflects what was actually applied successfully, but main can lag if PRs are applied then not merged. Protect it with "require approval" and "mergeable" apply requirements.

### Q117. What does HCP Terraform (formerly Terraform Cloud) provide?
**Level:** Intermediate

**Managed remote state with locking and history, remote plan/apply runs, VCS-driven workflows, a private module and provider registry, variable sets, team RBAC, Sentinel/OPA policy, cost estimation, drift detection and health checks, run tasks, dynamic provider credentials (OIDC) and, in recent versions, Stacks. Terraform Enterprise is the self-hosted version.**

```hcl
terraform {
  cloud {
    organization = "acme"
    workspaces { tags = ["app:payments"] }
  }
}
```

> **Follow-up trap:** "`cloud` block vs `backend "remote"`?" The `cloud` block (1.1+) is the current way to integrate with HCP Terraform. `backend "remote"` is the legacy form.

### Q118. What is OpenTofu and how does it differ from Terraform?
**Level:** Intermediate

**OpenTofu is the open-source (MPL-2.0) fork of Terraform created in 2023 after HashiCorp moved Terraform to the Business Source License. It is community-governed under the Linux Foundation, is largely a drop-in replacement, and has added features of its own.**

OpenTofu-specific features (recent versions): client-side **state and plan encryption**, `for_each` on provider blocks, early evaluation of variables in backend/module source blocks, `-exclude` flag, and its own registry. Terraform-only features include HCP Terraform integration and Stacks. The two have diverged on newer features, so "drop-in" is weaker the newer the code.

```hcl
# OpenTofu state encryption
terraform {
  encryption {
    key_provider "aws_kms" "main" {
      kms_key_id = "alias/tofu-state"
      region     = "us-east-1"
      key_spec   = "AES_256"
    }
    method "aes_gcm" "main" { keys = key_provider.aws_kms.main }
    state { method = method.aes_gcm.main }
  }
}
```

> **Follow-up trap:** "Can you switch back from OpenTofu to Terraform?" Usually yes for plain configs, but not if you used OpenTofu-only features (encrypted state can't be read by Terraform) or if state was written by a version Terraform doesn't recognise. Test migration on a copy of the state.

### Q119. Should humans ever run `terraform apply` locally against prod?
**Level:** Intermediate

**No, except in a documented break-glass procedure. Prod apply happens only through the pipeline, with review, an audit trail and short-lived credentials. Engineers get read-only access (or plan-only) to prod.**

> **Follow-up trap:** "What about emergencies when CI is down?" A break-glass role with MFA, time-boxed access, recorded session, and a post-incident PR that makes the code match what was done.

### Q120. How do you promote infrastructure changes dev → staging → prod?
**Level:** Advanced

**Version the modules and promote the *version*: dev's root pins `v1.5.0`, and after validation you bump staging, then prod, each through its own PR and plan. Alternatively a single PR touches all envs but the pipeline applies them sequentially with gates between them.**

> **Follow-up trap:** "Why not just use the same `main` branch code for all envs at once?" A bad change reaches prod at the same time as dev. Staged promotion gives you a soak period and a clear rollback (re-pin the previous version).

---

## 15. Production Scenarios & Troubleshooting

### Q121. `terraform apply` failed halfway. What state are you in and what do you do?
**Level:** Advanced

**Terraform is not transactional. Resources that succeeded are created and recorded in state. The failed one is either not created or created and marked tainted. Nothing is rolled back. Read the error, fix the cause, run plan again (it shows only what's left), and apply.**

Steps:
1. Don't panic or delete state. Read the first error (later errors are often cascading).
2. If the state lock is stuck because the process died, confirm no run is active, then `force-unlock`.
3. If the error was "Failed to persist state", push `errored.tfstate`.
4. Run `terraform plan`. Tainted resources show as replace. Resources created but not recorded (crash) show as "create" and fail with "already exists" — import them.
5. Fix the root cause (quota, IAM permission, name conflict, dependency timing) and re-apply.
6. If you need to roll back, revert the commit and apply. That's a forward change, not a magic rollback.

> **Follow-up trap:** "Apply timed out creating an RDS instance, but AWS shows it creating. What now?" The resource is likely tainted in state. If it finishes healthy, `terraform untaint` it, otherwise Terraform replaces it on the next apply, which could destroy a now-working DB.

### Q122. The state file is corrupted or wrong. How do you recover?
**Level:** Advanced

**Stop all runs (lock or disable the pipeline). Restore the last good version from backend versioning (S3 versioning / blob versioning / HCP Terraform state history), push it with `terraform state push`, then run `plan -refresh-only` to reconcile with reality and import or remove anything that changed since that version.**

```bash
aws s3api list-object-versions --bucket acme-tfstate-prod --prefix network/terraform.tfstate
aws s3api get-object --bucket acme-tfstate-prod --key network/terraform.tfstate \
    --version-id <good-version> restored.tfstate
terraform state pull > corrupted-backup.tfstate       # keep evidence
terraform state push restored.tfstate                 # fails if serial is lower...
terraform state push -force restored.tfstate          # ...only after verifying
terraform plan -refresh-only
```
Prevention: versioning on the backend, locking, no manual edits, pipeline-only applies.

> **Follow-up trap:** "Can you edit the JSON by hand?" As a last resort, on a pulled copy: increment `serial`, keep `lineage`, validate JSON, then push. Prefer `state rm`/`import`/`moved` over hand edits.

### Q123. Someone deleted the state file and there's no backup. What now?
**Level:** Advanced

**The infrastructure still exists but is unmanaged. Re-create a state by importing everything: write `import` blocks for each resource (using tags/inventory to find IDs), generate config where missing, plan until it shows no changes. Do it per component, starting with foundational resources.**

> **Follow-up trap:** "Why not just apply and let it recreate?" It would try to create duplicates. Names collide (failure) or you get two of everything (cost, split traffic), and data stores would be new and empty.

### Q124. How and why do you split a large Terraform state?
**Level:** Advanced

**Split when plans are slow, blast radius is too large, or different teams/change frequencies share one state. Split along lifecycle and ownership lines (network, cluster, data, apps). Mechanically: create the new root module, `import` (or `state mv -state-out`) the resources into it, and `removed { destroy = false }` them from the old one. Replace references with data sources or outputs.**

Typical layering:
```
00-bootstrap  (state bucket, CI roles)
10-network    (VPC, subnets, TGW)       changes rarely
20-platform   (EKS/AKS, node pools)     
30-data       (RDS, Redis, S3)          prevent_destroy everywhere
40-apps       (per-service infra)       changes often
```

> **Follow-up trap:** "How do you verify the split didn't change anything?" Both the old and new states must plan "No changes" after the move. Any create/destroy means an address or attribute doesn't match.

### Q125. Someone changed a security group in the console. How do you handle it?
**Level:** Intermediate

**Detect it (`plan -refresh-only`, drift alerts). Decide: if the change was wrong, apply to revert. If it was needed (an incident fix), put it into code and apply so code and reality match. Then fix the process: remove console write access in prod and use break-glass roles.**

> **Follow-up trap:** "What if it's a rule added outside Terraform on a security group that uses inline rules?" Terraform removes it on the next apply, because inline rules are authoritative. With separate rule resources, Terraform only manages its own rules and ignores unknown ones. Know whether a resource is authoritative (e.g. `aws_iam_policy_attachment` is exclusive and dangerous; `aws_iam_role_policy_attachment` is not).

### Q126. A resource was deleted outside Terraform. What happens on the next plan?
**Level:** Intermediate

**Refresh finds it missing, the provider removes it from state, and plan proposes to create it again. If you don't want it back, remove it from code (or add a `removed` block).**

> **Follow-up trap:** "What if Terraform errors on refresh instead of noticing the deletion?" Some providers return an error (e.g. permission denied, or a parent resource is gone). Then `terraform state rm` the dangling address and re-plan.

### Q127. The plan shows your production database will be replaced. What do you do?
**Level:** Advanced

**Stop and find the `# forces replacement` attribute. Usually it's an unintended change: an engine major version, identifier, subnet group, `availability_zone`, KMS key, or a module upgrade that renamed something. Fix the code (revert, use `moved`, or `ignore_changes`), until the plan is in-place or no-op. Only replace deliberately, with a backup/migration plan.**

Guardrails that should already exist: `prevent_destroy = true`, `deletion_protection = true`, a CI policy that blocks any plan containing delete on `aws_db_instance`/`azurerm_*_server`, final snapshots enabled.

> **Follow-up trap:** "The attribute is a password change — will that replace?" No, password updates are in place for RDS. Identifier, engine (major), storage encryption and `snapshot_identifier` changes are the usual replace triggers.

### Q128. "State was written by a newer version of Terraform" — what happened?
**Level:** Intermediate

**Someone ran a newer Terraform version against the state. Terraform states record the version, and older CLIs may refuse to read state written by newer ones. Align everyone on one version via `required_version` and a version manager (tfenv, mise, asdf) and pin the version in CI.**

```hcl
terraform {
  required_version = "~> 1.13.0"
}
```

> **Follow-up trap:** "Can you just downgrade the state?" Not supported. Restore a pre-upgrade backup, or upgrade everyone. That's why versions are pinned.

### Q129. Plans are slow and hit API rate limits. How do you fix it?
**Level:** Advanced

**Split the state (fewer resources per plan), reduce data sources that list large collections, lower `-parallelism` if throttled (or raise it if not), avoid hundreds of `for_each` instances in one state, and use provider retry settings (`max_retries` on AWS).**

> **Follow-up trap:** "Is `-refresh=false` a good permanent fix?" No. You stop detecting drift and may plan against stale data. Use it only for quick iterative checks.

### Q130. What does "Provider produced inconsistent result after apply" mean?
**Level:** Advanced

**The provider returned a value after apply that differs from what it promised in the plan. It's a provider bug or an eventual-consistency issue (e.g. the API normalised a value). Retrying usually works. If it repeats, upgrade the provider, or file an issue with TRACE logs.**

> **Follow-up trap:** "Is the resource created?" Often yes. Check state and the cloud. If it exists in the cloud but not in state, import it.

### Q131. When is `-target` legitimately used?
**Level:** Intermediate

**For exceptional recovery: applying a single fix during an incident, or working around "unknown for_each keys" when a dependency must exist first. It is not a normal workflow. Always follow with a full plan that shows no unexpected changes.**

```bash
terraform apply -target=module.network.aws_route_table.private
terraform plan    # must be clean afterwards
```

> **Follow-up trap:** "Does `-target` include dependencies?" Yes. It includes everything the target depends on, not just the single resource — which can be more than you expected.

### Q132. How would you rename resources in a shared module used by 40 teams without causing replacements?
**Level:** Advanced

**Release the rename as a module version that includes `moved` blocks for every renamed address, mark it clearly in the changelog, keep the `moved` blocks indefinitely, and verify with a plan test against a real or fixture state that plan shows only moves.**

> **Follow-up trap:** "One team skipped two versions — does it still work?" Yes, as long as all intermediate `moved` blocks are still there (they chain).

---

## 16. Built-in Functions & Expressions

### Q133. How does `lookup()` work, and is it still needed?
**Level:** Basic

**`lookup(map, key, default)` returns the value for a key, or the default if the key is missing. Without a default, `var.map["key"]` is equivalent; `lookup` is mainly useful for the default.**

```hcl
instance_type = lookup(var.instance_types, var.environment, "t4g.small")
```

> **Follow-up trap:** "Nested lookups on objects?" `lookup` only looks one level deep. For nested optional attributes use `try(var.cfg.db.size, "small")`.

### Q134. What does `merge()` do and what is its precedence?
**Level:** Basic

**`merge()` combines maps or objects. When keys clash, the last argument wins. It's a shallow merge.**

```hcl
tags = merge(local.common_tags, var.extra_tags, { Name = "app-${var.env}" })
```

> **Follow-up trap:** "Deep merge of nested maps?" `merge` is shallow — a nested map in a later argument replaces the earlier one entirely. You need nested for-expressions or a module for deep merging.

### Q135. `try()` vs `can()`?
**Level:** Intermediate

**`try(a, b, c)` returns the first expression that evaluates without an error. `can(expr)` returns `true`/`false` depending on whether the expression succeeds. Use `try` for fallbacks and `can` for validation conditions.**

```hcl
port    = try(var.config.listener.port, 443)
is_cidr = can(cidrhost(var.cidr, 0))
```

> **Follow-up trap:** "Can `try` catch any error?" Only errors in evaluating that expression (missing attribute, type conversion). It doesn't catch reference errors to things that don't exist in config at all, or provider/apply errors.

### Q136. `coalesce()` vs `coalescelist()`?
**Level:** Basic

**`coalesce` returns the first argument that isn't null or an empty string. `coalescelist` returns the first non-empty list.**

```hcl
name    = coalesce(var.name_override, "${local.prefix}-app")
subnets = coalescelist(var.subnet_ids, data.aws_subnets.default.ids)
```

> **Follow-up trap:** "`coalesce("", "x")`?" Returns `"x"`. Empty strings are skipped, which surprises people who expected an empty string to be a valid value.

### Q137. Use `cidrsubnet()` to carve subnets from a VPC CIDR.
**Level:** Intermediate

**`cidrsubnet(prefix, newbits, netnum)` adds `newbits` to the prefix length and picks subnet number `netnum`. `cidrsubnets(prefix, newbits...)` allocates several consecutive subnets of possibly different sizes.**

```hcl
cidrsubnet("10.0.0.0/16", 8, 0)    # 10.0.0.0/24
cidrsubnet("10.0.0.0/16", 8, 10)   # 10.0.10.0/24
cidrsubnet("10.0.0.0/16", 4, 1)    # 10.0.16.0/20

locals {
  azs     = ["us-east-1a", "us-east-1b", "us-east-1c"]
  private = { for i, az in local.azs : az => cidrsubnet(var.vpc_cidr, 4, i) }      # /20s
  public  = { for i, az in local.azs : az => cidrsubnet(var.vpc_cidr, 8, 48 + i) } # /24s after
}
cidrsubnets("10.0.0.0/16", 4, 4, 8, 8)   # ["10.0.0.0/20","10.0.16.0/20","10.0.32.0/24","10.0.33.0/24"]
```

> **Follow-up trap:** "What happens if you add an AZ in the middle of the list?" Every later subnet gets a different `netnum` and a new CIDR, so they are replaced. Key the netnum to a stable index per AZ, not list position.

### Q138. How does `templatefile()` work?
**Level:** Intermediate

**`templatefile(path, vars)` renders a file using HCL template syntax with only the variables you pass. Use it for user_data, config files and policies instead of large inline heredocs.**

```hcl
user_data = templatefile("${path.module}/templates/cloud-init.yaml.tftpl", {
  env      = var.environment
  packages = ["nginx", "amazon-cloudwatch-agent"]
})
```
```yaml
# cloud-init.yaml.tftpl
packages:
%{ for p in packages ~}
  - ${p}
%{ endfor ~}
write_files:
  - path: /etc/app/env
    content: "ENV=${env}"
```

> **Follow-up trap:** "Can the template reference `var.x` or resources directly?" No. Only the variables passed in the map. That's intentional and keeps templates testable.

### Q139. What do `flatten`, `zipmap`, `keys`, `values`, `setproduct` and `distinct` do?
**Level:** Intermediate

**Collection helpers: `flatten` removes nesting from lists of lists, `zipmap(keys, values)` builds a map from two lists, `keys`/`values` extract from maps (sorted by key), `setproduct` builds a cartesian product, and `distinct` removes duplicates.**

```hcl
flatten([["a", "b"], ["c"]])              # ["a","b","c"]
zipmap(["web", "api"], [80, 8080])        # { api = 8080, web = 80 }
setproduct(["dev", "prod"], ["eu", "us"]) # [["dev","eu"],["dev","us"],["prod","eu"],["prod","us"]]
distinct(["a", "a", "b"])                 # ["a","b"]
```

> **Follow-up trap:** "Does `values(map)` keep insertion order?" Maps have no insertion order in Terraform. `keys` and `values` return results sorted lexically by key.

### Q140. When do you use `jsonencode`, `yamldecode`, `file` and `filebase64`?
**Level:** Basic

**`jsonencode`/`yamlencode` turn HCL values into strings (IAM policies, K8s values). `jsondecode`/`yamldecode` parse files into HCL values (config-driven Terraform). `file` reads a file as text. `filebase64` reads binary files.**

```hcl
policy = jsonencode({
  Version = "2012-10-17"
  Statement = [{ Effect = "Allow", Action = ["s3:GetObject"], Resource = "${aws_s3_bucket.b.arn}/*" }]
})

locals {
  teams = yamldecode(file("${path.module}/teams.yaml"))    # drive for_each from YAML
}
```

> **Follow-up trap:** "Why does my IAM policy show a diff every plan when written as a heredoc?" AWS normalises JSON (key order, whitespace, single-string vs list). `jsonencode` or `aws_iam_policy_document` produces normalised output and stops the perpetual diff.
