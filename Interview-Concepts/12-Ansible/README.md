# Ansible — Interview Concepts

**How to use:** Lead with the bold one-liner, then expand with the explanation and the example. The **Follow-up trap** is the question interviewers ask next to check you have actually run Ansible against real fleets. Content reflects `ansible-core` 2.x and Ansible Automation Platform as of late 2026.

## Table of Contents

1. [Fundamentals & Architecture](#1-fundamentals--architecture) (Q1–Q8)
2. [Inventory](#2-inventory) (Q9–Q13)
3. [Ad-hoc Commands, Playbooks & Modules](#3-ad-hoc-commands-playbooks--modules) (Q14–Q20)
4. [Variables, Facts & Templates](#4-variables-facts--templates) (Q21–Q28)
5. [Handlers, Roles & Galaxy](#5-handlers-roles--galaxy) (Q29–Q34)
6. [Loops, Conditionals & Error Handling](#6-loops-conditionals--error-handling) (Q35–Q41)
7. [Execution Control: forks, strategy, serial & Performance](#7-execution-control-forks-strategy-serial--performance) (Q42–Q46)
8. [Security: Vault, become, no_log](#8-security-vault-become-no_log) (Q47–Q50)
9. [Testing, Tooling, AWX & Scenarios](#9-testing-tooling-awx--scenarios) (Q51–Q56)

---

## 1. Fundamentals & Architecture

### Q1. What is Ansible and what does "agentless" mean?
**Level:** Basic

**Ansible is an automation tool for configuration management, application deployment and orchestration. "Agentless" means no daemon runs on managed nodes: the control node connects over SSH (Linux) or WinRM/SSH (Windows), copies a small Python module, runs it and removes it.**

What managed Linux nodes need: SSH access and Python (for most modules). Network devices use `network_cli`/`httpapi` connections and need no Python on the device.

> **Follow-up trap:** "Can Ansible manage a host with no Python?" Yes, partly. The `raw` module just runs a command over SSH. A common bootstrap is `ansible host -m raw -a "dnf install -y python3"`, then normal modules work.

### Q2. Explain the Ansible architecture.
**Level:** Basic

**A control node runs `ansible`/`ansible-playbook`. It reads an inventory (which hosts), playbooks (what to do) and config (`ansible.cfg`), then uses connection plugins to push modules to managed nodes and collects JSON results.**

Components:
- **Control node:** Linux/macOS (not Windows natively; use WSL or a container).
- **Managed nodes:** the targets.
- **Inventory:** static file or dynamic plugin.
- **Modules:** units of work (`ansible.builtin.package`, `amazon.aws.ec2_instance`).
- **Plugins:** extend core behaviour (connection, inventory, lookup, filter, callback, become, strategy).
- **Collections:** the distribution format for modules, plugins and roles.

> **Follow-up trap:** "Where do modules execute — control node or target?" On the target (except "action plugins" like `template` or `copy`, which do part of the work on the control node first, and modules run with `delegate_to: localhost`).

### Q3. Push vs pull model — which does Ansible use?
**Level:** Basic

**Ansible is push by default: the control node initiates changes. `ansible-pull` inverts it: each node clones a Git repo and runs a playbook against itself on a schedule. Chef and Puppet are pull-based with agents.**

```bash
ansible-pull -U https://github.com/acme/config.git -i localhost, site.yml
```

> **Follow-up trap:** "When is pull better?" Very large fleets or autoscaling nodes that appear without anyone knowing (they configure themselves on boot), and hosts behind NAT the control node can't reach.

### Q4. Ansible vs Terraform vs Chef vs Puppet?
**Level:** Intermediate

**Terraform provisions infrastructure with state. Ansible configures systems and orchestrates procedures, agentless, in YAML. Chef (Ruby DSL) and Puppet (Puppet DSL) are agent-based, pull-model config management tools that continuously enforce state.**

| | Ansible | Terraform | Puppet | Chef |
|---|---|---|---|---|
| Main use | Config mgmt, app deploy, orchestration | Provisioning | Config mgmt | Config mgmt |
| Agent | No | No | Yes | Yes |
| Model | Push (procedural tasks, idempotent modules) | Declarative + state | Declarative, pull | Procedural Ruby, pull |
| Language | YAML + Jinja2 | HCL | Puppet DSL | Ruby DSL |
| Drift enforcement | Only when you run it | `plan` detects | Agent every ~30 min | Agent on interval |
| Ordering | Top to bottom | Dependency graph | Resource graph | Top to bottom |

> **Follow-up trap:** "Can Ansible detect drift like Terraform?" Only by running in check mode (`--check --diff`) and seeing what would change. There's no state file to compare against.

### Q5. What is `ansible.cfg` and in what order is it found?
**Level:** Basic

**It configures Ansible defaults (inventory path, forks, become, SSH settings). Ansible uses the first one found: `ANSIBLE_CONFIG` env var → `./ansible.cfg` in the current directory → `~/.ansible.cfg` → `/etc/ansible/ansible.cfg`. Files are not merged.**

```ini
[defaults]
inventory = ./inventory
forks = 30
host_key_checking = True
roles_path = ./roles
stdout_callback = yaml       # older; newer: callback_result_format = yaml

[ssh_connection]
pipelining = True
ssh_args = -o ControlMaster=auto -o ControlPersist=60s
```

> **Follow-up trap:** "Why does Ansible ignore my `ansible.cfg` in the project folder?" If the directory is world-writable, Ansible refuses to load it for security reasons. Common in Vagrant/WSL mounted folders.

### Q6. What are collections and why must you use FQCNs?
**Level:** Intermediate

**Collections package modules, plugins and roles with their own versioning (e.g. `amazon.aws`, `community.general`, `kubernetes.core`). A fully qualified collection name (`ansible.builtin.copy`) makes it unambiguous which module runs.**

```yaml
- name: Install nginx
  ansible.builtin.package:
    name: nginx
    state: present
```
```yaml
# collections/requirements.yml
collections:
  - name: amazon.aws
    version: ">=9.0.0,<10.0.0"
  - name: kubernetes.core
```

> **Follow-up trap:** "`ansible` vs `ansible-core` packages?" `ansible-core` is the engine plus `ansible.builtin`. The `ansible` package is `ansible-core` plus a curated set of community collections. In production you usually install `ansible-core` and pin collections in `requirements.yml`, or use an execution environment.

### Q7. What does idempotency mean in Ansible and how do you achieve it?
**Level:** Basic

**Running a playbook again produces no further changes once the system is in the desired state, and reports `changed=0`. Use state-based modules (`package`, `service`, `template`, `lineinfile`) rather than `command`/`shell`, and when you must use commands, guard them with `creates`, `removes` or `changed_when`.**

```yaml
- name: Initialise app DB (only once)
  ansible.builtin.command: /opt/app/bin/init-db
  args:
    creates: /var/lib/app/.initialised

- name: Check cluster status
  ansible.builtin.command: kubectl get nodes
  changed_when: false
```

> **Follow-up trap:** "Is `lineinfile` always idempotent?" Only if the `regexp` matches the line *after* the change too. A regexp that matches only the old value causes a new line to be added every run.

### Q8. What languages/formats does Ansible use?
**Level:** Basic

**Playbooks, inventories and variables are YAML. Templating and expressions use Jinja2. Modules are usually Python (PowerShell for Windows). Inventories can also be INI.**

> **Follow-up trap:** "Why does `msg: {{ var }}` fail to parse?" A YAML value that starts with `{{` must be quoted: `msg: "{{ var }}"`. Otherwise YAML reads it as a dictionary.

---

## 2. Inventory

### Q9. What is a static inventory? Show INI and YAML.
**Level:** Basic

**A file listing hosts and groups, with optional variables. Groups can contain child groups. `all` and `ungrouped` exist implicitly.**

```ini
[web]
web1.example.com
web2.example.com ansible_host=10.0.1.12

[db]
db1.example.com ansible_user=admin

[prod:children]
web
db

[prod:vars]
env=prod
```
```yaml
all:
  children:
    prod:
      children:
        web:
          hosts:
            web1.example.com:
            web2.example.com: { ansible_host: 10.0.1.12 }
        db:
          hosts:
            db1.example.com: { ansible_user: admin }
      vars:
        env: prod
```

> **Follow-up trap:** "Where should variables live — in the inventory file or in `group_vars/`?" In `group_vars/<group>.yml` and `host_vars/<host>.yml` next to the inventory or playbook. Inventory-file vars become hard to manage and can't be vault-encrypted per file.

### Q10. What is dynamic inventory? Give an AWS example.
**Level:** Intermediate

**An inventory plugin queries a source (AWS, Azure, VMware, a CMDB) at runtime and builds hosts and groups from tags. It's essential for cloud and autoscaling environments where IPs change.**

```yaml
# inventory/aws_ec2.yml  (file name must end in aws_ec2.yml/.yaml)
plugin: amazon.aws.aws_ec2
regions: [us-east-1]
filters:
  instance-state-name: running
  tag:Environment: prod
keyed_groups:
  - key: tags.Role
    prefix: role
hostnames:
  - private-ip-address
compose:
  ansible_host: private_ip_address
```
```bash
ansible-inventory -i inventory/aws_ec2.yml --graph
ansible-playbook -i inventory/aws_ec2.yml site.yml --limit role_web
```
Azure equivalent: `azure.azcollection.azure_rm` plugin with `keyed_groups` on tags.

> **Follow-up trap:** "Inventory plugin vs inventory script?" Scripts are the old way (an executable that prints JSON). Plugins are the current standard: YAML configured, cacheable, and they support `keyed_groups`/`compose`.

### Q11. How do you target a subset of hosts?
**Level:** Basic

**Use host patterns in `hosts:` and `--limit` on the command line: groups, unions (`web:db`), intersections (`web:&prod`), exclusions (`web:!web3`), wildcards and regexes.**

```bash
ansible-playbook site.yml --limit 'web:&prod:!web3*'
ansible-playbook site.yml --limit @site.retry      # hosts from a file
ansible-playbook site.yml --list-hosts
```

> **Follow-up trap:** "What's the safety risk of `hosts: all`?" One wrong `-i` and you configure every host. Use explicit groups and require `--limit` (or a `hosts: "{{ target }}"` variable) for dangerous playbooks.

### Q12. What are behavioural inventory variables?
**Level:** Basic

**Special variables that control how Ansible connects: `ansible_host`, `ansible_port`, `ansible_user`, `ansible_connection` (ssh, local, winrm, network_cli, docker, aws_ssm), `ansible_ssh_private_key_file`, `ansible_python_interpreter`, `ansible_become*`.**

> **Follow-up trap:** "How do you reach private EC2 instances without a bastion?" Use the `community.aws.aws_ssm` connection plugin (SSM Session Manager) or SSH with `ProxyJump` through a bastion in `ansible_ssh_common_args`.

### Q13. How do you use multiple inventories (dev/prod)?
**Level:** Intermediate

**Keep a separate inventory directory per environment, each with its own `group_vars`, and pass it with `-i`. Never mix prod and non-prod hosts in one inventory.**

```
inventories/
├── dev/
│   ├── hosts.yml
│   └── group_vars/all.yml
└── prod/
    ├── aws_ec2.yml
    └── group_vars/all/{vars.yml,vault.yml}
```

> **Follow-up trap:** "Can you pass several `-i` sources at once?" Yes, and they're merged, which is handy for combining a dynamic plugin with a static file of extra groups — but dangerous if it accidentally mixes envs.

---

## 3. Ad-hoc Commands, Playbooks & Modules

### Q14. Ad-hoc commands vs playbooks?
**Level:** Basic

**Ad-hoc commands run a single module against hosts from the CLI for quick, one-off tasks. Playbooks are YAML files with ordered plays and tasks: repeatable, version-controlled and reviewable.**

```bash
ansible web -m ansible.builtin.ping
ansible web -m ansible.builtin.service -a "name=nginx state=restarted" -b
ansible all -m ansible.builtin.setup -a "filter=ansible_distribution*"
ansible db -m ansible.builtin.shell -a "df -h /var" --one-line
```

> **Follow-up trap:** "You restarted nginx on prod with an ad-hoc command. What's the problem?" No record in Git, no review, and no ordering (all hosts at once by default, up to `forks`). For anything risky, write a playbook with `serial`.

### Q15. What is the structure of a playbook?
**Level:** Basic

**A playbook is a list of plays. Each play maps a host pattern to tasks, plus variables, become settings, handlers and roles.**

```yaml
- name: Configure web servers
  hosts: web
  become: true
  vars:
    nginx_port: 8080
  pre_tasks:
    - name: Update apt cache
      ansible.builtin.apt:
        update_cache: true
        cache_valid_time: 3600
  roles:
    - common
  tasks:
    - name: Deploy nginx config
      ansible.builtin.template:
        src: nginx.conf.j2
        dest: /etc/nginx/nginx.conf
        validate: nginx -t -c %s
      notify: Reload nginx
  handlers:
    - name: Reload nginx
      ansible.builtin.service:
        name: nginx
        state: reloaded
```
Order within a play: `pre_tasks` → handlers → `roles` → `tasks` → handlers → `post_tasks` → handlers.

> **Follow-up trap:** "What does `validate:` do on `template`?" It runs the command on the rendered temporary file before replacing the real file. A broken config never gets installed. Interviewers love this one.

### Q16. command vs shell vs raw vs script?
**Level:** Basic

**`command` runs a binary directly with no shell (no pipes, redirects, env expansion) — safest. `shell` runs through `/bin/sh` so pipes and `&&` work. `raw` sends a command over SSH with no Python and no module wrapping. `script` copies a local script and runs it remotely.**

```yaml
- ansible.builtin.command: /usr/bin/systemctl is-active nginx
- ansible.builtin.shell: set -o pipefail && journalctl -u app | tail -n 50
  args:
    executable: /bin/bash
```

> **Follow-up trap:** "Why prefer `command` over `shell`?" `shell` is open to injection if any variable contains `;` or `$(...)`, and both are non-idempotent. Always look for a real module first.

### Q17. What are `changed_when` and `failed_when`?
**Level:** Intermediate

**They override how Ansible decides whether a task changed something or failed, usually based on the registered output. They make command tasks idempotent and accurate.**

```yaml
- name: Apply DB migrations
  ansible.builtin.command: /opt/app/bin/migrate
  register: mig
  changed_when: "'No migrations to apply' not in mig.stdout"
  failed_when: mig.rc != 0 and 'already applied' not in mig.stderr
```

> **Follow-up trap:** "Why does an always-'changed' task matter?" It triggers handlers every run (needless restarts) and hides real changes in reports. Reviewers can't tell if anything actually changed.

### Q18. Modules vs plugins?
**Level:** Intermediate

**Modules do work on the target and return JSON. Plugins extend Ansible itself and run on the control node: connection, inventory, lookup, filter, callback, become, cache, strategy, vars.**

> **Follow-up trap:** "Does a `lookup` run on the target?" No. Lookups always run on the control node. `lookup('file', '/etc/hosts')` reads the control node's file, not the remote host's. Use `slurp` or `fetch` for remote files.

### Q19. What are `import_*` vs `include_*`?
**Level:** Advanced

**`import_*` (import_tasks, import_role, import_playbook) is static: processed at parse time, so tags and `when` apply to every imported task, and you can't loop over it. `include_*` (include_tasks, include_role) is dynamic: processed at runtime, can be looped and conditionally loaded, but tags/when apply only to the include statement.**

```yaml
- ansible.builtin.import_tasks: hardening.yml      # static
- ansible.builtin.include_tasks: "{{ ansible_os_family | lower }}.yml"   # dynamic, var in name
- ansible.builtin.include_role:
    name: app
  loop: "{{ apps }}"
```

> **Follow-up trap:** "`--list-tasks` doesn't show my included tasks, and `--tags x` skips them. Why?" Dynamic includes aren't known until runtime. Tag the include itself, use `apply: { tags: [x] }`, or switch to `import_tasks`.

### Q20. How do you write a custom module?
**Level:** Advanced

**A Python script that uses `AnsibleModule` to parse arguments, does the work idempotently, supports check mode, and exits with JSON via `exit_json(changed=...)` or `fail_json(msg=...)`. Put it in `library/` or in a collection's `plugins/modules/`.**

```python
from ansible.module_utils.basic import AnsibleModule

def main():
    module = AnsibleModule(
        argument_spec=dict(name=dict(type="str", required=True),
                           state=dict(type="str", default="present", choices=["present", "absent"])),
        supports_check_mode=True,
    )
    exists = check_exists(module.params["name"])
    want = module.params["state"] == "present"
    if exists == want:
        module.exit_json(changed=False)
    if not module.check_mode:
        apply_change(module.params["name"], want)
    module.exit_json(changed=True)

if __name__ == "__main__":
    main()
```

> **Follow-up trap:** "Why must the module support check mode explicitly?" Without `supports_check_mode=True`, Ansible skips the task in `--check` runs, so your dry run silently misses it.

---

## 4. Variables, Facts & Templates

### Q21. Explain variable precedence.
**Level:** Advanced

**Ansible has about 22 precedence levels. Remember the shape: role defaults are lowest, inventory vars are low, play/role/task vars are higher, `set_fact`/registered vars are higher still, and extra vars (`-e`) always win.**

Simplified, lowest → highest:
1. Role `defaults/main.yml`
2. Inventory `group_vars/all` → `group_vars/<group>` → inventory host vars → `host_vars/<host>`
3. Host facts
4. Play `vars`, `vars_prompt`, `vars_files`
5. Role `vars/main.yml`
6. Block vars → task vars
7. `include_vars`
8. `set_fact` / registered vars
9. Role params / include params
10. **Extra vars (`-e`)** — always win

Within inventory, a child group beats its parent, and same-level groups are merged alphabetically (override with `ansible_group_priority`).

> **Follow-up trap:** "A user wants to override a role setting — put it in role `vars/` or `defaults/`?" `defaults/`. Role `vars/` beat inventory and play vars, so users can't override them except with `-e`. Use `vars/` only for internal constants.

### Q22. What are facts and how do you control fact gathering?
**Level:** Basic

**Facts are system information collected by the `setup` module at the start of a play (OS, IPs, memory, disks), available as `ansible_facts`. Disable gathering to speed up plays that don't need it, or gather a subset.**

```yaml
- hosts: web
  gather_facts: false
  tasks:
    - ansible.builtin.setup:
        gather_subset: [network, "!hardware"]
    - ansible.builtin.debug:
        msg: "{{ ansible_facts['default_ipv4']['address'] }}"
```
Fact caching (`fact_caching = jsonfile` or `redis`) reuses facts between runs.

> **Follow-up trap:** "What are custom facts?" Files in `/etc/ansible/facts.d/*.fact` (INI/JSON, or executables that print JSON) on the target. They appear under `ansible_local`.

### Q23. `vars` vs `set_fact` vs `register`?
**Level:** Intermediate

**`vars` defines static values (lazily evaluated templates). `register` stores a task's result. `set_fact` creates a host-scoped variable at runtime with high precedence, evaluated once.**

```yaml
- ansible.builtin.command: cat /opt/app/VERSION
  register: ver
  changed_when: false
- ansible.builtin.set_fact:
    app_version: "{{ ver.stdout | trim }}"
```

> **Follow-up trap:** "Is a registered variable from a skipped task defined?" Yes. It's registered with `skipped: true` and no `stdout`, so `ver.stdout` fails later. Guard with `when: ver is not skipped` or use `default('')`.

### Q24. What are magic variables?
**Level:** Intermediate

**Built-in variables Ansible always provides: `hostvars`, `groups`, `group_names`, `inventory_hostname`, `ansible_play_hosts`, `ansible_check_mode`, `role_path`, `playbook_dir`, etc.**

```yaml
# Build an upstream block from all web hosts' IPs
upstream backend {
{% for h in groups['web'] %}
  server {{ hostvars[h]['ansible_facts']['default_ipv4']['address'] }}:8080;
{% endfor %}
}
```

> **Follow-up trap:** "`hostvars[h]['ansible_facts']` is undefined for some hosts. Why?" Facts weren't gathered for those hosts in this run (they weren't in the play, or were limited out). Gather facts for the group first or enable fact caching.

### Q25. How do Jinja2 templates work in Ansible?
**Level:** Basic

**The `template` module renders a `.j2` file on the control node with all host variables and copies the result to the target. Jinja2 gives you `{{ }}` expressions, `{% %}` control flow and filters.**

```jinja
# templates/app.conf.j2
# Managed by Ansible - do not edit
listen {{ app_port | default(8080) }};
workers {{ ansible_facts['processor_vcpus'] * 2 }};
{% if env == 'prod' %}
log_level warn;
{% else %}
log_level debug;
{% endif %}
```
```yaml
- ansible.builtin.template:
    src: app.conf.j2
    dest: /etc/app/app.conf
    owner: app
    mode: "0640"
    backup: true
  notify: Restart app
```

> **Follow-up trap:** "`copy` vs `template`?" `copy` sends the file unchanged. `template` renders Jinja2 first. Using `copy` on a `.j2` file installs raw `{{ }}` markers.

### Q26. Name common filters you use.
**Level:** Intermediate

**`default`, `mandatory`, `to_nice_yaml`/`to_json`, `from_json`, `combine`, `dict2items`/`items2dict`, `selectattr`/`map`, `regex_replace`, `b64encode`, `password_hash`, `ipaddr` (now `ansible.utils.ipaddr`).**

```yaml
merged: "{{ base_config | combine(env_config, recursive=true) }}"
names:  "{{ users | selectattr('active') | map(attribute='name') | list }}"
pw:     "{{ plain_pw | password_hash('sha512') }}"
```

> **Follow-up trap:** "`default(omit)` — what is it for?" It removes the module parameter entirely when the variable is undefined, so the module's own default applies instead of an empty value.

### Q27. What are lookups?
**Level:** Intermediate

**Lookup plugins fetch data on the control node from files, environment variables, password stores, vaults or APIs during templating.**

```yaml
ssh_key:  "{{ lookup('ansible.builtin.file', 'files/id_ed25519.pub') }}"
token:    "{{ lookup('ansible.builtin.env', 'API_TOKEN') }}"
db_pass:  "{{ lookup('amazon.aws.aws_secret', 'prod/db/password') }}"
```

> **Follow-up trap:** "`lookup` vs `query`?" `query` (or `wantlist=True`) always returns a list. `lookup` returns a comma-joined string by default, which breaks loops over multiple values.

### Q28. How do you prompt for or pass variables at runtime?
**Level:** Basic

**`-e` / `--extra-vars` (key=value, JSON or `@file.yml`), and `vars_prompt` for interactive input.**

```bash
ansible-playbook deploy.yml -e "app_version=2.4.1" -e @secrets.yml
```

> **Follow-up trap:** "`-e count=5` — is it a number?" `key=value` extra vars are strings. Use JSON (`-e '{"count": 5}'`) or the `int` filter if you need real types.

---

## 5. Handlers, Roles & Galaxy

### Q29. What are handlers and when do they run?
**Level:** Basic

**Handlers are tasks that run only when notified by a task that reported `changed`. They run once at the end of the play (or at `flush_handlers`), no matter how many tasks notified them, in the order they are defined, not the order notified.**

```yaml
tasks:
  - ansible.builtin.template: { src: nginx.conf.j2, dest: /etc/nginx/nginx.conf }
    notify: Reload nginx
  - ansible.builtin.meta: flush_handlers   # run now, before the smoke test
  - ansible.builtin.uri: { url: "http://localhost/healthz" }
handlers:
  - name: Reload nginx
    ansible.builtin.service: { name: nginx, state: reloaded }
```
`listen:` lets several handlers subscribe to one topic.

> **Follow-up trap:** "A task notified a handler, then a later task failed. Does the handler run?" No — by default the host fails and pending handlers are lost, leaving changed config without a reload. Use `--force-handlers` or `force_handlers: true` in the play.

### Q30. What is a role and what is its directory structure?
**Level:** Basic

**A role is a reusable, self-contained unit of tasks, handlers, templates, files and variables with a fixed layout. Create one with `ansible-galaxy role init`.**

```
roles/nginx/
├── defaults/main.yml     # lowest-precedence, user-overridable
├── vars/main.yml         # high-precedence internal constants
├── tasks/main.yml
├── handlers/main.yml
├── templates/nginx.conf.j2
├── files/
├── meta/main.yml         # dependencies, platforms
└── meta/argument_specs.yml  # input validation
```

> **Follow-up trap:** "What does `meta/argument_specs.yml` do?" It validates role inputs (types, required, choices) before the role runs, like Terraform variable validation.

### Q31. defaults vs vars in a role?
**Level:** Intermediate

**`defaults/` holds values users are meant to override (lowest precedence of all). `vars/` holds values the role needs fixed (higher than inventory and play vars).**

> **Follow-up trap:** See Q21 — putting user settings in `vars/` is the most common role design mistake.

### Q32. What is Ansible Galaxy and how do you manage dependencies?
**Level:** Basic

**Galaxy is the public hub for roles and collections. You pin dependencies in `requirements.yml` and install them with `ansible-galaxy`. Private Automation Hub serves internal content.**

```yaml
# requirements.yml
roles:
  - name: geerlingguy.docker
    version: 7.4.1
  - src: git+https://github.com/acme/ansible-role-base.git
    version: v1.3.0
    name: base
collections:
  - name: community.general
    version: ">=10.0.0"
```
```bash
ansible-galaxy install -r requirements.yml
ansible-galaxy collection install -r requirements.yml
```

> **Follow-up trap:** "Should you commit downloaded roles?" Usually no — pin versions and install in CI. But do pin: an unpinned Galaxy role can change underneath you.

### Q33. Role dependencies — how and what are the pitfalls?
**Level:** Advanced

**Declare them in `meta/main.yml` under `dependencies`. They run before the role. A dependency runs only once per play with the same parameters, unless `allow_duplicates: true`.**

> **Follow-up trap:** "Why avoid deep meta dependencies?" They hide execution order and make precedence confusing. Prefer explicit roles in the playbook, or `include_role` where needed.

### Q34. How do you structure a large Ansible repository?
**Level:** Intermediate

**Separate inventories per environment, shared roles (or collections), thin playbooks per purpose (`site.yml` importing `web.yml`, `db.yml`), pinned requirements, and an `ansible.cfg` in the repo root.**

```
ansible/
├── ansible.cfg
├── inventories/{dev,prod}/
├── playbooks/{site.yml,web.yml,patch.yml}
├── roles/
├── collections/requirements.yml
└── .ansible-lint
```

> **Follow-up trap:** "Roles or collections for internal reuse?" For anything shared across teams, package roles in a versioned collection (with plugins and modules) and publish to Private Automation Hub or Git.

---

## 6. Loops, Conditionals & Error Handling

### Q35. How do loops work?
**Level:** Basic

**Use `loop` (current) over a list; `with_*` is the older style. `loop_control` sets the loop variable name, labels and pauses.**

```yaml
- name: Create users
  ansible.builtin.user:
    name: "{{ item.name }}"
    groups: "{{ item.groups }}"
  loop: "{{ users }}"
  loop_control:
    label: "{{ item.name }}"      # keeps output readable, hides other fields
- name: Install packages in ONE transaction (faster)
  ansible.builtin.package:
    name: "{{ packages }}"
    state: present
```

> **Follow-up trap:** "Why pass a list to `package` instead of looping?" One package-manager transaction instead of N, which is much faster and resolves dependencies together.

### Q36. How do conditionals work?
**Level:** Basic

**`when:` takes a raw Jinja2 expression (no `{{ }}`). A list means AND. It applies per loop item.**

```yaml
- ansible.builtin.apt: { name: nginx }
  when:
    - ansible_facts['os_family'] == "Debian"
    - env == "prod"
- ansible.builtin.dnf: { name: nginx }
  when: ansible_facts['os_family'] == "RedHat"
```

> **Follow-up trap:** "`when: my_flag` where my_flag is the string 'false'?" A non-empty string is truthy. Use `my_flag | bool`.

### Q37. Explain block / rescue / always.
**Level:** Intermediate

**`block` groups tasks. `rescue` runs only if a task in the block fails (like catch). `always` runs regardless (like finally). It enables rollback logic.**

```yaml
- name: Deploy with rollback
  block:
    - ansible.builtin.unarchive:
        src: "app-{{ version }}.tar.gz"
        dest: /opt/app/releases/{{ version }}
    - ansible.builtin.file:
        src: /opt/app/releases/{{ version }}
        dest: /opt/app/current
        state: link
    - ansible.builtin.uri:
        url: http://localhost:8080/healthz
      register: hc
      retries: 10
      delay: 3
      until: hc.status == 200
  rescue:
    - ansible.builtin.file:
        src: /opt/app/releases/{{ previous_version }}
        dest: /opt/app/current
        state: link
    - ansible.builtin.fail:
        msg: "Deploy of {{ version }} failed, rolled back"
  always:
    - ansible.builtin.service: { name: app, state: restarted }
```

> **Follow-up trap:** "If `rescue` succeeds, is the host still failed?" No — a successful rescue clears the failure and the play continues for that host (the run summary shows `rescued=1`). Re-raise with `fail` if you want the host to fail.

### Q38. `ignore_errors` vs `failed_when` vs `any_errors_fatal`?
**Level:** Intermediate

**`ignore_errors: true` continues after a failure (still reported as failed/ignored). `failed_when` redefines failure. `any_errors_fatal: true` stops the whole play for all hosts as soon as any one host fails.**

> **Follow-up trap:** "Does `ignore_errors` handle unreachable hosts?" No. Use `ignore_unreachable: true` for that.

### Q39. What are `retries`/`until`, `async`/`poll` and `wait_for`?
**Level:** Intermediate

**`until` + `retries` + `delay` re-runs a task until a condition is met. `async` + `poll` runs long tasks in the background without the SSH connection timing out (poll 0 = fire and forget, check later with `async_status`). `wait_for` waits for a port, file or string.**

```yaml
- ansible.builtin.command: /opt/backup/run.sh
  async: 3600
  poll: 0
  register: job
- ansible.builtin.async_status:
    jid: "{{ job.ansible_job_id }}"
  register: res
  until: res.finished
  retries: 120
  delay: 30
```

> **Follow-up trap:** "How do you reboot and wait?" Use `ansible.builtin.reboot` (it handles reconnects). Don't do `shell: reboot` + `wait_for_connection` by hand.

### Q40. What do `delegate_to`, `run_once` and `local_action` do?
**Level:** Intermediate

**`delegate_to` runs a task on a different host but in the context of the current host (e.g. remove the host from a load balancer). `run_once` runs a task only for the first host in the batch. `local_action` is shorthand for delegating to localhost.**

```yaml
- name: Drain from ALB
  community.aws.elb_target:
    target_group_arn: "{{ tg_arn }}"
    target_id: "{{ ec2_id }}"
    state: absent
  delegate_to: localhost
- name: Run DB migration once
  ansible.builtin.command: /opt/app/bin/migrate
  run_once: true
```

> **Follow-up trap:** "`run_once` with `serial: 2` — how many times does it run?" Once per *batch*, not once per play. Use a separate play for truly once-only tasks.

### Q41. What are tags and how do you use them?
**Level:** Basic

**Tags label tasks, blocks, roles or plays so you can run (`--tags`) or skip (`--skip-tags`) parts of a playbook. Special tags: `always`, `never`, `tagged`, `untagged`, `all`.**

```yaml
- ansible.builtin.template: { src: app.conf.j2, dest: /etc/app/app.conf }
  tags: [config]
- ansible.builtin.command: /opt/app/bin/reset-db
  tags: [never, reset]       # runs only with --tags reset
```
```bash
ansible-playbook site.yml --tags config --list-tasks
```

> **Follow-up trap:** "Running only `--tags config` skips the task that registers a variable the config task needs. What happens?" The variable is undefined and the task fails. Tag the dependency too, or mark it `always`.

---

## 7. Execution Control: forks, strategy, serial & Performance

### Q42. What are forks?
**Level:** Basic

**`forks` is how many hosts Ansible works on in parallel (default 5). Raise it (e.g. 30–100) for large fleets if the control node has enough CPU and memory.**

```bash
ansible-playbook site.yml -f 50
```

> **Follow-up trap:** "Does forks control rolling updates?" No. Forks is throughput. Use `serial` to limit how many hosts change at once for availability.

### Q43. What are strategies (linear, free, host_pinned, debug)?
**Level:** Intermediate

**`linear` (default): every host finishes task N before any host starts task N+1. `free`: each host runs through the play as fast as it can. `host_pinned`: like free, but a fork stays with a host until it finishes. `debug`: interactive debugger on failure.**

```yaml
- hosts: all
  strategy: free
```

> **Follow-up trap:** "Why is a linear play slow with one slow host?" Every other host waits for it at each task. `free` helps when tasks are independent per host.

### Q44. How do you do a zero-downtime rolling update with Ansible?
**Level:** Advanced

**Use `serial` to update hosts in batches, take each host out of the load balancer before changing it, health-check it, put it back, and use `max_fail_percentage` to stop the rollout if a batch fails.**

```yaml
- name: Rolling deploy
  hosts: web
  serial: [1, "25%", "50%"]     # canary 1 host, then 25%, then 50% batches
  max_fail_percentage: 0
  pre_tasks:
    - name: Remove from target group
      community.aws.elb_target:
        target_group_arn: "{{ tg_arn }}"
        target_id: "{{ ec2_id }}"
        state: absent
      delegate_to: localhost
    - ansible.builtin.wait_for:
        timeout: 30       # connection draining
  roles:
    - app
  post_tasks:
    - ansible.builtin.uri:
        url: "http://{{ ansible_host }}:8080/healthz"
      register: hc
      until: hc.status == 200
      retries: 20
      delay: 5
      delegate_to: localhost
    - name: Add back to target group
      community.aws.elb_target:
        target_group_arn: "{{ tg_arn }}"
        target_id: "{{ ec2_id }}"
        state: present
      delegate_to: localhost
```

> **Follow-up trap:** "`max_fail_percentage: 0` vs `any_errors_fatal`?" `max_fail_percentage` is checked per batch, so a failure stops later batches. `any_errors_fatal` aborts immediately for all hosts, even mid-batch. Note the threshold must be *exceeded*: 25% failures with `max_fail_percentage: 25` doesn't abort.

### Q45. What is `throttle`?
**Level:** Advanced

**`throttle: N` limits a single task to N concurrent hosts, independent of `forks` and `serial`. Use it for tasks that hit a shared resource (an API with rate limits, a license server).**

```yaml
- ansible.builtin.uri:
    url: https://api.example.com/register
    method: POST
  throttle: 2
```

> **Follow-up trap:** "Can throttle be higher than forks/serial?" It has no effect beyond them — it can only reduce concurrency.

### Q46. How do you make Ansible faster?
**Level:** Intermediate

**Enable SSH pipelining and ControlPersist, raise forks, disable or subset fact gathering, use fact caching, use the `free` strategy where safe, avoid loops that call a module per item, and use `async` for long tasks.**

```ini
[defaults]
forks = 50
gathering = smart
fact_caching = jsonfile
fact_caching_connection = /tmp/ansible_facts
callbacks_enabled = ansible.posix.profile_tasks

[ssh_connection]
pipelining = True
ssh_args = -o ControlMaster=auto -o ControlPersist=60s
```

> **Follow-up trap:** "Pipelining fails with sudo — why?" Pipelining needs `requiretty` disabled in sudoers (the default on modern distros, but not on some older RHEL images).

---

## 8. Security: Vault, become, no_log

### Q47. What is Ansible Vault and how do you use it?
**Level:** Basic

**Vault encrypts files or single variables with AES-256 so secrets can be committed. Decryption happens at runtime with a password provided by prompt, file or script.**

```bash
ansible-vault create group_vars/prod/vault.yml
ansible-vault edit group_vars/prod/vault.yml
ansible-vault encrypt_string 'S3cr3t!' --name 'db_password'
ansible-playbook site.yml --vault-password-file ~/.vault_pass   # or --ask-vault-pass
```
Convention: `vault.yml` holds `vault_db_password`, and plain `vars.yml` maps `db_password: "{{ vault_db_password }}"`, so you can grep variable names without decrypting.

> **Follow-up trap:** "Is Vault enough for production secrets?" It works, but the vault password becomes the master secret and rotation is manual. Many teams read secrets at runtime from HashiCorp Vault, AWS Secrets Manager or Azure Key Vault via lookups instead.

### Q48. What are vault IDs?
**Level:** Intermediate

**Vault IDs let you use different passwords for different secrets (e.g. dev vs prod) in the same run, labelled `--vault-id label@source`.**

```bash
ansible-vault encrypt --vault-id prod@prompt group_vars/prod/vault.yml
ansible-playbook site.yml --vault-id dev@~/.vault_dev --vault-id prod@/usr/local/bin/get-vault-pass.sh
```

> **Follow-up trap:** "Can a dev engineer decrypt prod secrets?" Not if prod uses a different vault ID password that only the pipeline (or prod operators) has.

### Q49. What is `become` and how does it work?
**Level:** Basic

**`become` escalates privileges on the target, using `sudo` by default (or `su`, `pbrun`, `doas`, `runas` on Windows). Set it per play, block or task, with `become_user` to choose the target user.**

```yaml
- hosts: db
  become: true
  tasks:
    - ansible.builtin.command: psql -c "select 1"
      become_user: postgres
```

> **Follow-up trap:** "Becoming an unprivileged user (postgres) fails with 'Failed to set permissions on the temporary files'. Why?" Ansible must make its temp module file readable by the second unprivileged user. Install `acl` on the target (setfacl), enable pipelining, or (insecure) `allow_world_readable_tmpfiles`.

### Q50. What does `no_log` do?
**Level:** Basic

**`no_log: true` hides a task's arguments and results from output and logs, so secrets don't leak in CI logs or AWX job output.**

```yaml
- ansible.builtin.user:
    name: app
    password: "{{ app_password | password_hash('sha512') }}"
  no_log: true
```

> **Follow-up trap:** "Debugging a failing `no_log` task?" You see only "the output has been hidden". Temporarily make it conditional (`no_log: "{{ not debug_mode | default(false) }}"`) in a non-prod environment — never disable it in prod pipelines.

---

## 9. Testing, Tooling, AWX & Scenarios

### Q51. What do check mode and diff mode do?
**Level:** Basic

**`--check` is a dry run: modules that support it report what would change without changing anything. `--diff` shows line-by-line changes for files and templates. Together they give a preview, like `terraform plan`.**

```bash
ansible-playbook site.yml --check --diff --limit web1
```
```yaml
- ansible.builtin.command: /opt/app/bin/status
  check_mode: false     # always run, even in --check (read-only command)
  changed_when: false
```

> **Follow-up trap:** "Why does check mode fail on a task that depends on a package installed earlier?" In check mode the package wasn't actually installed, so the later task (e.g. a service start) fails. Check mode is not a perfect simulation. Use `when: not ansible_check_mode` or `ignore_errors: "{{ ansible_check_mode }}"` carefully.

### Q52. How do you test Ansible roles?
**Level:** Intermediate

**`ansible-lint` for style and best practices, `--syntax-check`, and Molecule to spin up containers or VMs, converge the role, run it twice to check idempotency, and verify with assertions (Ansible verify playbooks or Testinfra).**

```bash
ansible-lint
ansible-playbook site.yml --syntax-check
molecule test      # create → converge → idempotence → verify → destroy
```

> **Follow-up trap:** "What does Molecule's idempotence step check?" It runs converge a second time and fails if any task reports `changed`. That catches non-idempotent `command`/`shell` tasks.

### Q53. What is AWX / Ansible Automation Platform?
**Level:** Intermediate

**AWX is the open-source upstream of Red Hat Ansible Automation Platform's automation controller: a web UI and REST API for running playbooks with RBAC, credential storage, job templates, schedules, workflows, surveys, inventory sync and audit logs.**

Key concepts: Projects (Git repos), Inventories (with dynamic sources), Credentials (machine, cloud, vault — injected, never shown), Job Templates, Workflow Templates (chained jobs with success/failure paths), Execution Environments. AWX is installed on Kubernetes with the AWX Operator.

> **Follow-up trap:** "Why not just run playbooks from Jenkins/GitHub Actions?" You can. AWX adds credential isolation (users run jobs without seeing SSH keys), RBAC per inventory, self-service surveys and a central audit trail. Many teams trigger AWX job templates from CI via the API.

### Q54. What are execution environments?
**Level:** Advanced

**Execution environments (EEs) are container images that bundle `ansible-core`, collections, Python libraries and system packages, so every run (laptop, CI, AWX) uses the same dependencies. They are built with `ansible-builder` and run locally with `ansible-navigator`.**

```yaml
# execution-environment.yml
version: 3
images:
  base_image:
    name: quay.io/ansible/creator-ee:latest   # pin a digest in practice
dependencies:
  galaxy: requirements.yml
  python: requirements.txt
```
```bash
ansible-builder build -t registry.example.com/ee-platform:1.4.0
ansible-navigator run site.yml --eei registry.example.com/ee-platform:1.4.0 -m stdout
```

> **Follow-up trap:** "What problem do EEs solve?" "Works on my machine": different collection versions or missing Python libs (boto3, azure SDKs) between laptops and AWX.

### Q55. A playbook failed on 3 of 100 hosts. How do you handle it?
**Level:** Intermediate

**Read the per-host error in the recap, fix the cause, then re-run only on the failed hosts (`--limit` with their names or the `.retry` file if enabled). Because playbooks are idempotent, re-running against all hosts is also safe.**

```bash
ansible-playbook site.yml --limit web17,web42,web88
ansible-playbook site.yml --start-at-task "Deploy app config" --limit web17
```

> **Follow-up trap:** "Is `--start-at-task` safe?" Tasks before it are skipped, so registered variables or facts they set won't exist. Use it for debugging, not as a standard recovery path.

### Q56. How do you run Ansible from a CI/CD pipeline securely?
**Level:** Advanced

**Run in a pinned execution environment or container, pull the SSH key / vault password from the CI secret store (or use short-lived SSH certificates or SSM), lint and `--check --diff` on PRs, apply on merge with approvals for prod, and use `serial` for rolling changes.**

```yaml
# GitHub Actions excerpt
- name: Run playbook
  env:
    ANSIBLE_HOST_KEY_CHECKING: "True"
  run: |
    echo "$VAULT_PASS" > .vault_pass && chmod 600 .vault_pass
    ansible-playbook -i inventories/prod playbooks/web.yml \
      --vault-password-file .vault_pass --diff
    rm -f .vault_pass
```

> **Follow-up trap:** "Should you disable host key checking in CI to stop the prompts?" No, that enables man-in-the-middle attacks. Pre-populate `known_hosts` from a trusted source, or use SSH certificates / SSM connections.
