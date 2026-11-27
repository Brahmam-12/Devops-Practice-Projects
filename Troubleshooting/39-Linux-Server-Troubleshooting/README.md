# Scenario 39: Linux Server Troubleshooting

## Symptom
- Server "slow", SSH laggy, load average 40 on an 8-core box
- `No space left on device` but `du` says the disk is half empty
- `No space left on device` while `df -h` shows free space
- App errors: `Too many open files` / `Address already in use`
- Service won't start after reboot; process randomly killed; TLS/Kerberos/token errors from clock drift

---

## 1. Understand the Architecture

```
Load average = avg number of tasks RUNNABLE (R) + in UNINTERRUPTIBLE sleep (D)
               over 1 / 5 / 15 minutes
   → high load + high CPU  = CPU bound
   → high load + low CPU + high iowait / many D-state = disk/NFS bound
   Compare to core count: nproc

Disk space vs inodes:
   df -h   = blocks used        df -i = inodes used (one per file)
   Deleting a file only frees blocks when the LAST open file handle is closed

Memory:
   "free" low is normal (page cache). Look at "available".
   When memory+swap exhausted → kernel OOM killer picks the highest oom_score process.

USE method (Brendan Gregg): for each resource (CPU, memory, disk, network)
   check Utilization, Saturation, Errors.
```

---

## 2. Identify — the first 60 seconds

```bash
uptime                     # load averages, trend 1 vs 15 min
dmesg -T | tail -30        # OOM kills, disk/IO errors, NIC resets, segfaults
vmstat 1 5                 # r (run queue), b (blocked), si/so (swap), wa (iowait), st (steal)
mpstat -P ALL 1 3          # per-CPU — one core pegged = single-threaded bottleneck
pidstat 1 3                # per-process CPU
iostat -xz 1 3             # %util, await, aqu-sz per disk
free -m                    # available memory, swap use
sar -n DEV 1 3             # network throughput
sar -n TCP,ETCP 1 3        # retransmits
top / htop                 # sort by CPU (P) / memory (M)
```

---

## 3. Troubleshooting Strategy

### Step 1: High load average

**Why:** Load alone doesn't say CPU — must classify it.

```bash
nproc
vmstat 1 5
ps -eo state,pid,cmd | awk '$1 ~ /D/'     # processes stuck in uninterruptible IO
top -H -p <pid>                           # threads of a hot process
```
**Output meaning:**
- `r` >> cores, `us`/`sy` high → CPU saturation; find process with `pidstat`.
- `b` high, `wa` high, D-state processes → storage or hung NFS mount; `iostat -x` shows `%util ~100` and high `await`.
- `st` (steal) high on a VM → noisy neighbour / burstable instance out of CPU credits (AWS T-series, Azure B-series).
- `sy` very high → syscalls, context switching, lock contention; `perf top` to profile.

---

### Step 2: Disk full but `du` disagrees

**Why:** A deleted file still held open by a process keeps its blocks allocated. Classic: someone `rm`'d a 40 GB log while the app writes to it.

```bash
df -h /
du -xsh / 2>/dev/null          # -x stays on one filesystem
lsof +L1                       # open files with link count 0 (deleted)
lsof -nP | grep '(deleted)'
```
**Output meaning:** Big `(deleted)` entries → restart/reload the process, or truncate without restart: `: > /proc/<pid>/fd/<fd>`. Other df/du mismatch causes: files hidden under a mount point (data written before the mount), and filesystem reserved blocks (5% for root on ext4).

---

### Step 3: Disk "full" with free space — inodes

```bash
df -i
# IUse% 100% → out of inodes
for d in /var /tmp /home; do echo "$d $(find $d -xdev -type f | wc -l)"; done
```
**Output meaning:** Millions of tiny files: PHP sessions, mail queue, cache dirs, container layers, a runaway job writing one file per event. Delete them (`find /path -type f -mtime +7 -delete`). Inode count on ext4 is fixed at mkfs; XFS allocates dynamically.

---

### Step 4: Memory pressure and the OOM killer

```bash
free -m
dmesg -T | grep -iE 'killed process|out of memory|oom'
journalctl -k --since "1 hour ago" | grep -i oom
ps aux --sort=-rss | head
cat /proc/<pid>/oom_score
```
**Output meaning:** `Out of memory: Killed process 1234 (java)` → kernel OOM. `si/so` non-zero in vmstat constantly → thrashing swap, latency collapses. In containers, a cgroup memory limit triggers OOM even when the host has free memory. Protect critical daemons with `OOMScoreAdjust=-900` in the systemd unit.

---

### Step 5: Zombie processes

```bash
ps -eo pid,ppid,stat,cmd | awk '$3 ~ /Z/'
```
**Output meaning:** Zombies (`Z`/`<defunct>`) use no CPU/memory, only a PID table slot. You can't kill a zombie — kill or fix the **parent** (it isn't calling `wait()`). If the parent dies, init (PID 1) reaps them. In containers, a non-init PID 1 (e.g. a shell script) causes zombie buildup → use `tini` / `docker run --init`. Thousands of zombies → PID exhaustion (`fork: Resource temporarily unavailable`).

---

### Step 6: Too many open files

```bash
ulimit -n                                 # current shell soft limit
cat /proc/<pid>/limits | grep 'open files'
ls /proc/<pid>/fd | wc -l
cat /proc/sys/fs/file-nr                  # system-wide allocated / max
ss -s                                     # socket counts, many TIME-WAIT/CLOSE-WAIT?
```
**Output meaning:** FD count near limit → leak (count grows forever, often sockets in `CLOSE_WAIT` = app not closing connections) or legitimately low limit (1024 default). For systemd services `/etc/security/limits.conf` does NOT apply — set `LimitNOFILE=` in the unit.

---

### Step 7: Port already in use

```bash
ss -tulpn | grep ':8080'
lsof -i :8080
```
**Output meaning:** Another process (or an old instance not stopped) owns the port. `TIME_WAIT` sockets don't block `listen` if the app sets `SO_REUSEADDR`. Binding < 1024 as non-root needs `CAP_NET_BIND_SERVICE`. Also check that the app listens on `0.0.0.0` not `127.0.0.1` when "port is open but unreachable".

---

### Step 8: systemd unit failed

```bash
systemctl --failed
systemctl status myapp -l --no-pager
journalctl -u myapp -b --no-pager -n 100      # this boot
journalctl -u myapp --since "10 min ago" -f
systemd-analyze verify /etc/systemd/system/myapp.service
systemctl cat myapp                            # effective unit incl. drop-ins
```
**Output meaning:** `status=203/EXEC` → binary path wrong / not executable / wrong shebang; `status=217/USER` → user doesn't exist; `start request repeated too quickly` → hit `StartLimitBurst`, run `systemctl reset-failed myapp`. Forgot `systemctl daemon-reload` after editing the unit. Dependency not ready → `After=network-online.target` + `Wants=network-online.target`.

---

### Step 9: Time sync

```bash
timedatectl
chronyc tracking ; chronyc sources -v
```
**Output meaning:** `System clock synchronized: no` or large offset → TLS "certificate not yet valid", AWS SigV4 `RequestTimeTooSkewed` (>5 min), Kerberos failures, JWT `iat`/`nbf` rejects, broken log correlation. On AWS use the Time Sync Service `169.254.169.123`; Azure VMs use host time (VMICTimeSync) / chrony with PTP.

---

## 4. Root Cause Analysis

| Root Cause | Evidence | Fix |
|-----------|----------|-----|
| CPU saturation | `r` > cores, `us` high | Scale up/out, profile hot process |
| IO bound / hung NFS | `wa` high, D-state procs, `%util` 100 | Faster disk/IOPS, fix mount (`soft`,`timeo`) |
| CPU steal / credits | `st` high | Move off burstable instance |
| Deleted-but-open files | `lsof +L1` shows large files | Restart process / truncate fd; use logrotate `copytruncate` or signal reopen |
| Inode exhaustion | `df -i` 100% | Delete small files, fix producer |
| OOM killer | `dmesg` Killed process | Fix leak, add memory, set limits, `OOMScoreAdjust` |
| Zombies | `Z` state, same PPID | Fix/restart parent, use init in containers |
| FD limit / leak | fd count ≈ limit, CLOSE_WAIT | `LimitNOFILE`, fix connection handling |
| Port conflict | `ss -tulpn` shows other PID | Stop old process / change port |
| Unit failure | `journalctl -u` exit code | Fix path/user/deps, `daemon-reload` |
| Clock skew | `timedatectl` unsynced | Enable chronyd, correct NTP source |

---

## 5. Fix Commands

```bash
# Free space held by deleted file without restart
lsof +L1 | awk 'NR>1 && $7>1e9 {print $2, $4}'      # pid, fd (fd has trailing r/w/u)
: > /proc/<pid>/fd/<fd-number>

# Clean journal
journalctl --vacuum-size=500M

# Raise FD limit for a systemd service
sudo systemctl edit myapp     # add:  [Service]  LimitNOFILE=65536
sudo systemctl daemon-reload && sudo systemctl restart myapp

# Reset failed unit
sudo systemctl reset-failed myapp && sudo systemctl start myapp

# Force time sync
sudo systemctl enable --now chronyd && sudo chronyc makestep
```

---

## Prevention
- Monitor disk **and** inode usage, FD counts, load per core, steal, swap-in rate (node_exporter + alerts at 80/90%).
- logrotate with `postrotate` signal or `copytruncate`; never `rm` active logs.
- Set `LimitNOFILE`, `OOMScoreAdjust`, `Restart=on-failure` in units; manage units via config management.
- Separate `/var/log` and data volumes so logs can't fill root.
- Enforce chrony/NTP in base images (Packer golden AMI).

---

## Interview Answer

**Q: "A Linux server has load average 30 on 8 cores and users say it's slow. What do you do?"**

> "Load average counts runnable plus uninterruptible tasks, so it doesn't mean CPU by itself. I run `vmstat 1` — if the run queue is high and user/system CPU is high, it's CPU saturation and I find the process with `pidstat` or `top`. If the blocked column and iowait are high with processes in D-state, it's IO — `iostat -x` for disk utilization and await, or a hung NFS mount. If steal is high on a VM it's the hypervisor or exhausted burst credits. I also check `dmesg` for OOM kills or disk errors and `free` for swapping. That's the USE method: utilization, saturation and errors per resource."

**Q: "`df` says the disk is 100% full but `du` only accounts for 50%. Why?"** (hard follow-up)

> "Most likely a file was deleted while a process still has it open — its blocks aren't freed until the last descriptor closes. `lsof +L1` lists them. I either restart or reload the process, or truncate it in place through `/proc/<pid>/fd/<n>` if a restart isn't acceptable. Other causes are data written into a directory that's now hidden under a mount point, and ext4's reserved blocks. And if df shows free space but writes fail, I check `df -i` for inode exhaustion."

**Q: "You can't kill a zombie process with kill -9. Why, and what do you do?"**

> "A zombie has already exited; it's only an entry in the process table waiting for its parent to read its exit status with wait(). There's nothing to signal. I find the parent PPID and either fix it or restart it; once the parent dies, PID 1 adopts and reaps the zombies. In containers this happens when PID 1 is an app or shell that doesn't reap children, so I use tini or `--init`."
