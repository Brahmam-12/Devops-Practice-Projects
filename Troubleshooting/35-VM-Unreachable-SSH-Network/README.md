# Scenario 35: VM Unreachable — SSH / Network Failures (EC2 + Azure VM)

## Symptom
- `ssh: connect to host 3.250.x.x port 22: Connection timed out`
- `ssh: connect to host ... port 22: Connection refused`
- `Permission denied (publickey)` / `WARNING: UNPROTECTED PRIVATE KEY FILE!`
- The VM is "running" in the console and status checks pass, but the app on port 443 is unreachable
- Instance in private subnet cannot reach the internet (`yum`/`apt` hang, `curl` to an API times out)
- It worked yesterday; today nothing connects (after a reboot, a disk filling, or a "small" network change)

---

## 1. Understand the Architecture

```
AWS path:  Client → Internet → IGW → Route table (subnet) → NACL (subnet, stateless)
                                → Security Group (ENI, stateful) → OS firewall → sshd

Azure path: Client → Internet → Public IP → NSG on subnet → NSG on NIC → OS firewall → sshd
            (both NSGs must allow; effective rules = intersection)

Security Group (AWS):  STATEFUL  — allow inbound 22, response is allowed automatically
                       Allow rules only; evaluated as a whole
NACL (AWS):            STATELESS — must allow inbound 22 AND outbound ephemeral 1024-65535
                       (the return traffic). Rules evaluated in number order, first match wins, explicit DENY exists
NSG (Azure):           STATEFUL, priority-ordered (100-4096, lowest first), allow AND deny,
                       default rules: AllowVnetInBound, AllowAzureLoadBalancerInBound, DenyAllInBound (65500)

Error type tells you the layer:
  Connection timed out    → packets are DROPPED: SG/NSG/NACL, route, no public IP, IGW missing, OS firewall DROP
  Connection refused      → packet reached the host, nothing listening (sshd down) or REJECT rule
  Permission denied (publickey) → network is FINE; auth problem (key, user, permissions)
  Host key verification failed  → IP reused by a new instance; old entry in known_hosts
```

---

## 2. Identify Which Layer

```bash
ssh -vvv -i key.pem ec2-user@3.250.10.20       # where does it stop? TCP connect vs auth
nc -vz -w 5 3.250.10.20 22                     # pure TCP test
curl -v telnet://3.250.10.20:22                # if nc missing — should print "SSH-2.0-OpenSSH..."

# Am I connecting to the right IP? (public IP changes on stop/start unless Elastic IP / static)
aws ec2 describe-instances --instance-ids i-0abc --query \
  'Reservations[].Instances[].{State:State.Name,Pub:PublicIpAddress,Priv:PrivateIpAddress,Subnet:SubnetId,SG:SecurityGroups}'
az vm show -d -g rg-app -n vm-app --query "{power:powerState, pub:publicIps, priv:privateIps}"

# Is MY source IP the one the rule allows? (corporate VPN / home IP changed)
curl -s https://checkip.amazonaws.com
```

---

## 3. Troubleshooting Strategy

### Step 1: Let the cloud tell you which rule blocks it

**Why:** checking SG/NACL/route/NSG by hand is slow and error-prone; both clouds have path analyzers.

```bash
# AWS VPC Reachability Analyzer (config analysis, no packets sent)
aws ec2 create-network-insights-path --source igw-0abc --destination i-0abc \
  --protocol tcp --destination-port 22
aws ec2 start-network-insights-analysis --network-insights-path-id nip-0abc
aws ec2 describe-network-insights-analyses --network-insights-analysis-ids nia-0abc \
  --query 'NetworkInsightsAnalyses[0].{reachable:NetworkPathFound,explain:Explanations}'
# Explanation names the exact blocking component: "acl-0xyz ... no rule allows", "sg-0abc ...", "rtb ..."

# Azure Network Watcher — IP flow verify (which NSG rule allows/denies)
az network watcher test-ip-flow -g rg-app --vm vm-app --direction Inbound --protocol TCP \
  --local 10.0.1.4:22 --remote 203.0.113.50:50000
# Access: Deny   RuleName: DefaultRule_DenyAllInBound

# Effective NSG rules / effective routes on the NIC
az network nic list-effective-nsg -g rg-app -n vm-app-nic
az network nic show-effective-route-table -g rg-app -n vm-app-nic -o table
```

---

### Step 2: Security Group / NSG

```bash
aws ec2 describe-security-groups --group-ids sg-0abc \
  --query 'SecurityGroups[].IpPermissions[?ToPort==`22`]'
# Allowed from 10.0.0.0/8 only, but you are on the internet → timeout

az network nsg rule list -g rg-app --nsg-name vm-app-nsg -o table
# Check BOTH subnet NSG and NIC NSG. A Deny at priority 100 beats Allow at 300.
```

---

### Step 3: NACL (stateless — the classic trap)

```bash
aws ec2 describe-network-acls --filters Name=association.subnet-id,Values=subnet-0abc \
  --query 'NetworkAcls[].Entries[].[RuleNumber,Egress,Protocol,PortRange.From,PortRange.To,CidrBlock,RuleAction]' --output table
```
**What output means:** inbound 22 allowed but outbound only allows 80/443 → SYN reaches the host, SYN-ACK to the client's ephemeral port (e.g. 51234) is dropped → **timeout**, while SG looks perfect. Outbound must allow 1024-65535 (Linux uses 32768-60999; NAT/ELB/Windows clients vary, so allow the full range). Same applies in reverse for the VM's outbound calls.

---

### Step 4: Routing — public IP, IGW, NAT

```bash
aws ec2 describe-route-tables --filters Name=association.subnet-id,Values=subnet-0abc \
  --query 'RouteTables[].Routes[]'
# Public subnet needs:  0.0.0.0/0 → igw-xxx   AND the instance needs a public IP / EIP
# Private subnet needs: 0.0.0.0/0 → nat-xxx   (NAT GW itself in a PUBLIC subnet)
# No subnet association = uses main route table (often private!) 

# Azure: a UDR 0.0.0.0/0 → firewall/NVA makes inbound-to-public-IP replies go asymmetric → timeout
az network nic show-effective-route-table -g rg-app -n vm-app-nic -o table
# Note: Azure is retiring default outbound access — new VNets/subnets default to private subnets
#       → VMs without a public IP need NAT GW / LB outbound rules / firewall for egress
```

---

### Step 5: Network is fine — get inside without SSH

```bash
# AWS SSM Session Manager (needs SSM agent + IAM instance profile AmazonSSMManagedInstanceCore
# + egress to ssm/ssmmessages/ec2messages endpoints, via NAT or VPC endpoints)
aws ssm start-session --target i-0abc

# AWS EC2 Serial Console (Nitro, works even if network/sshd is broken; needs a password-enabled OS user)
aws ec2-instance-connect send-serial-console-ssh-public-key --instance-id i-0abc \
  --serial-port 0 --ssh-public-key file://key.pub
# Console screenshot / system log for boot errors (fstab, kernel panic, disk full)
aws ec2 get-console-output --instance-id i-0abc --latest --output text | tail -50

# Azure
az serial-console connect -g rg-app -n vm-app                      # needs boot diagnostics enabled
az vm run-command invoke -g rg-app -n vm-app --command-id RunShellScript \
  --scripts "systemctl status sshd --no-pager; df -h; ss -tlnp | grep :22; iptables -S | head"
az vm boot-diagnostics get-boot-log -g rg-app -n vm-app | tail -50
```

---

### Step 6: Inside the OS

```bash
systemctl status sshd             # down? failed config (sshd -t to validate)
sudo sshd -t                      # syntax error in sshd_config after an edit = sshd won't restart
ss -tlnp | grep ':22'             # listening on 0.0.0.0 or only 127.0.0.1? different port?
df -h /  ; df -i /                # disk / inodes full → sshd can't write, logins fail
sudo iptables -S ; sudo nft list ruleset ; sudo ufw status ; sudo firewall-cmd --list-all
journalctl -u sshd --since "1 hour ago"
# Permissions sshd enforces (StrictModes): ~ not group/world writable, ~/.ssh 700, authorized_keys 600
ls -ld ~ ~/.ssh ~/.ssh/authorized_keys
```

### Client-side auth errors

```bash
chmod 400 key.pem                                   # "UNPROTECTED PRIVATE KEY FILE" → key ignored
# Windows: icacls key.pem /inheritance:r /grant:r "%USERNAME%:R"
# Wrong user: ec2-user (Amazon Linux/RHEL), ubuntu (Ubuntu), admin (Debian), azureuser (Azure default)
ssh-keygen -R 3.250.10.20                           # stale known_hosts entry
# Lost key on AWS: EC2 Instance Connect / SSM to add a new key; Azure: az vm user update --ssh-key-value
```

---

## 4. Root Cause Analysis + Fix

| Root Cause | Evidence | Fix |
|-----------|----------|-----|
| SG / NSG doesn't allow your IP | timeout; Reachability Analyzer / IP flow verify names the rule | Allow your CIDR (or use SSM/Bastion — no port 22) |
| NACL missing outbound ephemeral | timeout; SG correct; NACL egress has no 1024-65535 | Add egress ephemeral rule |
| Subnet NSG denies, NIC NSG allows | `list-effective-nsg` shows deny | Fix subnet NSG rule priority |
| No public IP / IP changed | describe-instances has no PublicIp, or new IP after stop/start | Elastic IP / static public IP, or connect privately |
| No IGW route / wrong route table | rtb has no 0.0.0.0/0 → igw | Associate correct route table |
| Private subnet no egress | outbound curls hang; no NAT route | NAT GW route or VPC endpoints |
| UDR asymmetric routing (Azure) | inbound to public IP times out, effective routes 0/0 → NVA | Inbound via firewall DNAT / Bastion, or route exception |
| sshd down / bad config | connection refused; `sshd -t` errors | Fix config via serial console / run-command |
| Disk full | `df -h` 100%; boot log errors | Clean logs / expand volume |
| OS firewall | refused or timeout; iptables/ufw/firewalld rule | Allow 22 / fix rules |
| Key / user / permissions | `Permission denied (publickey)` | chmod 400, correct user, reset key |

---

## 5. Fix Commands

```bash
# AWS: allow SSH from your IP only
aws ec2 authorize-security-group-ingress --group-id sg-0abc --protocol tcp --port 22 \
  --cidr "$(curl -s https://checkip.amazonaws.com)/32"
# NACL egress ephemeral
aws ec2 create-network-acl-entry --network-acl-id acl-0abc --egress --rule-number 120 \
  --protocol tcp --port-range From=1024,To=65535 --cidr-block 0.0.0.0/0 --rule-action allow

# Azure: allow SSH from your IP, priority above the deny
az network nsg rule create -g rg-app --nsg-name vm-app-nsg -n allow-ssh-myip --priority 110 \
  --access Allow --protocol Tcp --direction Inbound --destination-port-ranges 22 \
  --source-address-prefixes "$(curl -s https://checkip.amazonaws.com)/32"

# Azure: reset SSH config + key without logging in (VMAccess extension)
az vm user reset-ssh -g rg-app -n vm-app
az vm user update -g rg-app -n vm-app -u azureuser --ssh-key-value ~/.ssh/id_ed25519.pub

# AWS: broken root volume (fstab/disk full) and no console access → stop, detach root volume,
# attach to a rescue instance, mount, fix /etc/fstab or free space, reattach as root device, start
```

---

## Prevention
- No port 22 open to the internet: SSM Session Manager (AWS) or Azure Bastion / JIT access; audit sessions
- Enable EC2 Serial Console access at account level and Azure boot diagnostics in advance — you can't enable them usefully once locked out with no other access
- SSM agent + instance profile baked into every AMI; VPC endpoints for SSM in private subnets
- Keep NACLs at default (allow all) unless there's a clear need; do segmentation in SGs/NSGs
- Elastic IP / static public IP or DNS for anything humans connect to
- Disk usage alerts at 80% (CloudWatch agent / Azure Monitor agent); log rotation
- Validate `sshd -t` in config management before restarting sshd

---

## Interview Answer

**Q: "You can't SSH into an EC2 instance. Walk me through it."**

> "The error tells me the layer. Permission denied means the network works and it's key, user, or file permissions. Connection refused means I reached the host but nothing's listening — sshd down, wrong port, or a REJECT rule. Timeout means packets are dropped: security group, NACL, route table, missing IGW or public IP, or the OS firewall. For timeouts I run VPC Reachability Analyzer from the IGW to the instance on port 22 — it names the blocking component. Classic gotcha: the NACL allows inbound 22 but not outbound ephemeral ports, and because NACLs are stateless the SYN-ACK is dropped. If the network is fine but the OS is broken, I don't need SSH: SSM Session Manager or the EC2 Serial Console gets me in to check sshd, disk space, and firewall rules."

**Q: "Security group vs NACL — and the Azure equivalent?"**

> "Security groups attach to ENIs, are stateful, allow-only, and evaluate all rules together. NACLs attach to subnets, are stateless so return traffic needs its own rule, support explicit deny, and are evaluated in rule-number order. Azure NSGs are stateful but support both allow and deny with priorities, and can be on the subnet and the NIC — inbound traffic must be allowed by both. IP flow verify in Network Watcher tells you which rule decided."

**Q (hard follow-up): "SG allows 22 from your IP, NACL allows everything, route to IGW exists, instance has a public IP, sshd is running — still timeout. What else?"**

> "Check the things outside the instance and VPC config: my source IP may not be what I think — a corporate proxy or VPN egress IP. The corporate firewall may block outbound 22. The instance might have multiple ENIs and the reply leaves through the wrong one — asymmetric routing — or the OS has a default route through a secondary interface. Inside the OS, iptables/nftables or firewalld could be dropping silently, which also shows as timeout, not refused. On Azure, a UDR sending 0.0.0.0/0 to a firewall causes the reply to a public-IP connection to go through the NVA and get dropped. I'd confirm with VPC Flow Logs: ACCEPT inbound plus no outbound record points at OS or routing; REJECT points at SG/NACL. Then serial console or SSM to inspect the OS."
