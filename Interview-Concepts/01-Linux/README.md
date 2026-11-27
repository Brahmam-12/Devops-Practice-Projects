# Linux — Interview Concepts

**How to use:** Read the bold one-liner first. That is what you say in the first 10 seconds. Then use the explanation to go deeper, and rehearse the follow-up trap, because that is where interviewers separate people who memorised from people who operated systems.

## Table of Contents
1. [Basics](#basics) — Q1–Q22
2. [Intermediate](#intermediate) — Q23–Q50
3. [Advanced / Tricky](#advanced--tricky) — Q51–Q74

---

## Basics

### Q1. What is the Linux kernel, and how is it different from a distribution?
**Level:** Basic

**The kernel is the core that manages CPU scheduling, memory, devices, filesystems and system calls. A distribution is the kernel plus userland (GNU tools, init system, package manager, defaults).**

- Kernel: `uname -r` → e.g. `6.8.0-45-generic`.
- Distro families: Debian/Ubuntu (`apt`, `.deb`), RHEL/Rocky/Alma/Fedora/Amazon Linux (`dnf`/`yum`, `.rpm`), Alpine (`apk`, musl libc, used for small containers).
- User space talks to the kernel only via **system calls** (`open`, `read`, `fork`, `execve`, `mmap`...).

> **Follow-up trap:** "Is Alpine a good base image for everything?" — musl libc differs from glibc. DNS resolution behaviour and some Python wheels/JVM builds behave differently. Prebuilt binaries linked against glibc won't run without compat layers.

### Q2. Explain the Linux boot process.
**Level:** Basic

**Firmware (BIOS/UEFI) → bootloader (GRUB2) → kernel + initramfs → init (systemd, PID 1) → targets/services → login.**

1. **BIOS/UEFI**: POST, finds a boot device. UEFI reads the EFI System Partition (`/boot/efi`). BIOS reads the MBR.
2. **GRUB2**: shows the menu and loads `vmlinuz` and `initramfs` with kernel parameters (`/proc/cmdline`).
3. **Kernel**: decompresses, initialises hardware and memory, mounts the **initramfs** as a temporary root. It loads the drivers needed to find the real root (LVM, RAID, LUKS, NVMe).
4. **switch_root** to the real root filesystem, then executes `/sbin/init` → systemd.
5. **systemd** reaches `default.target` (usually `multi-user.target` or `graphical.target`), starting units in parallel based on dependencies.

```bash
systemd-analyze            # total boot time
systemd-analyze blame      # slowest units
systemd-analyze critical-chain
```

> **Follow-up trap:** "The server boots to an emergency shell after you edited `/etc/fstab`. What do you do?" — Fix or comment out the bad line, or add `nofail` to the entry. Run `mount -a` to validate before rebooting. On cloud VMs, use the serial console, or attach the root disk to a rescue instance.

### Q3. What is PID 1 and why is it special?
**Level:** Basic

**PID 1 is the init process (systemd on most distros). It adopts orphaned processes and reaps zombies. The kernel does not apply default signal handlers to it, and if it dies the kernel panics.**

- In containers, your app often becomes PID 1. It ignores SIGTERM unless it installs a handler, and it won't reap zombies. Use `tini` / `docker run --init`, or exec-form `ENTRYPOINT`.

> **Follow-up trap:** "Why does my container take 10 seconds to stop?" — PID 1 ignored SIGTERM (often a shell-form `CMD` where `/bin/sh` is PID 1 and doesn't forward signals), so Docker sent SIGKILL after the grace period.

### Q4. What is systemd? Name common systemctl commands.
**Level:** Basic

**systemd is the init system and service manager. It manages units (services, sockets, timers, mounts, targets) with dependency ordering, cgroup tracking and journald logging.**

```bash
systemctl status nginx
systemctl start|stop|restart|reload nginx
systemctl enable --now nginx     # start at boot and now
systemctl is-enabled nginx
systemctl list-units --failed
systemctl daemon-reload          # after editing unit files
systemctl cat nginx              # show the effective unit and drop-ins
systemctl edit nginx             # create a drop-in override
```

> **Follow-up trap:** "What's the difference between `restart` and `reload`?" — `reload` sends the configured ExecReload (often SIGHUP) to re-read config without dropping connections. `restart` stops and starts the service.

### Q5. Write a minimal systemd service unit.
**Level:** Basic

**A unit has `[Unit]` (description, ordering), `[Service]` (how to run it) and `[Install]` (which target wants it).**

```ini
# /etc/systemd/system/myapp.service
[Unit]
Description=My App
After=network-online.target
Wants=network-online.target

[Service]
User=myapp
WorkingDirectory=/opt/myapp
ExecStart=/opt/myapp/bin/server --port 8080
Restart=on-failure
RestartSec=5
EnvironmentFile=-/etc/myapp/env
LimitNOFILE=65536

[Install]
WantedBy=multi-user.target
```

Then run `systemctl daemon-reload && systemctl enable --now myapp`.

> **Follow-up trap:** "`After=` vs `Requires=` vs `Wants=`?" — `After/Before` only control **ordering**. `Requires/Wants` control **dependency** (whether it gets pulled in). You usually need both.

### Q6. Explain Linux file permissions (rwx, octal).
**Level:** Basic

**Each file has owner/group/other permission triplets of read(4), write(2), execute(1). `chmod 750` = owner rwx, group r-x, other none.**

- For directories: `r` = list names, `w` = create/delete entries (needs `x` too), `x` = traverse/enter.
- `chmod u+x file`, `chown user:group file`, `ls -l`, `stat file`.

> **Follow-up trap:** "Can a user delete a file they have no write permission on?" — Yes, if they have `w`+`x` on the **directory**. Deletion modifies the directory, not the file. That is why the sticky bit exists.

### Q7. What are SUID, SGID and the sticky bit?
**Level:** Basic

**SUID (4000) runs an executable as the file owner. SGID (2000) runs as the file group, or on directories makes new files inherit the dir's group. The sticky bit (1000) on a directory lets only the owner delete their own files (e.g. `/tmp`).**

```bash
ls -l /usr/bin/passwd    # -rwsr-xr-x  -> SUID root
ls -ld /tmp              # drwxrwxrwt  -> sticky
chmod 4755 bin; chmod 2775 shared/; chmod 1777 /scratch
find / -perm -4000 -type f 2>/dev/null   # audit SUID binaries
```

Capital `S`/`T` means the special bit is set but the underlying `x` is not.

> **Follow-up trap:** "Does SUID work on shell scripts?" — No. Linux ignores SUID on interpreted scripts for security reasons (race conditions). Use sudo rules or capabilities instead.

### Q8. What is umask?
**Level:** Basic

**umask removes permission bits from the defaults for new files (666) and directories (777). With umask 022, files get 644 and directories 755.**

`umask` shows the current value. `umask 027` makes files 640 and dirs 750. Set it per-user in shell profiles, or per-service via `UMask=` in systemd.

> **Follow-up trap:** "Why don't new files get execute even with umask 000?" — The base for regular files is 666. Execute is never granted by default.

### Q9. What is an inode?
**Level:** Basic

**An inode is the on-disk data structure that stores a file's metadata: type, permissions, owner, size, timestamps, link count and pointers to data blocks. It does NOT store the filename. Names live in directory entries that map name → inode number.**

```bash
ls -i file; stat file; df -i     # inode usage per filesystem
```

> **Follow-up trap:** "Disk shows 40% used but you get 'No space left on device'?" — Inode exhaustion (millions of tiny files, e.g. session files or mail queue). Check with `df -i`. The other classic cause is a deleted-but-open file (Q46).

### Q10. Hard link vs soft (symbolic) link?
**Level:** Basic

**A hard link is another directory entry pointing to the same inode. A symlink is a separate file whose content is a path to the target.**

| | Hard link | Symlink |
|---|---|---|
| Same inode | Yes | No (own inode) |
| Cross filesystem | No | Yes |
| Link to directory | No (except `.`/`..`) | Yes |
| Target deleted | Data survives (link count > 0) | Dangling link |

```bash
ln file hard; ln -s /path/target soft; readlink -f soft
```

> **Follow-up trap:** "When is a file's data actually freed?" — When the link count reaches 0 **and** no process still has it open.

### Q11. Explain the Linux filesystem hierarchy (FHS).
**Level:** Basic

**`/etc` config, `/var` variable data (logs, spool, lib), `/usr` read-only programs and libraries, `/home` users, `/tmp` temporary, `/proc` and `/sys` kernel virtual filesystems, `/dev` device nodes, `/boot` kernel and initramfs, `/opt` third-party apps.**

Modern distros use **usrmerge**: `/bin` → `/usr/bin`, `/lib` → `/usr/lib` symlinks.

> **Follow-up trap:** "Is `/tmp` cleared on reboot?" — It depends. If `/tmp` is tmpfs (RAM), yes. Otherwise `systemd-tmpfiles` cleans it per `tmpfiles.d` rules. Don't rely on either.

### Q12. What is the difference between a process and a thread?
**Level:** Basic

**A process has its own address space and resources. Threads are execution units within a process that share memory, file descriptors and so on. In Linux both are "tasks" created via `clone()` with different sharing flags.**

```bash
ps -eLf | head          # show threads (LWP)
top -H -p <pid>         # per-thread CPU
cat /proc/<pid>/status | grep Threads
```

> **Follow-up trap:** "One Java process uses 400% CPU. How do you find the hot thread?" — Run `top -H -p PID` to get the TID. Convert it to hex (`printf '%x' TID`) and match `nid=0x...` in `jstack PID`.

### Q13. What are process states (R, S, D, Z, T)?
**Level:** Basic

**R running/runnable, S interruptible sleep, D uninterruptible sleep (usually I/O), Z zombie (exited, not reaped), T stopped/traced.**

`ps -eo pid,stat,cmd`. Processes in D state cannot be killed even with SIGKILL until the I/O returns (for example a hung NFS server).

> **Follow-up trap:** "D-state processes count towards load average." — Yes, on Linux. That is why load can be high while the CPU sits idle (Q27).

### Q14. What is a zombie process and an orphan process?
**Level:** Basic

**A zombie has exited, but its parent hasn't called `wait()` to read its exit status. Only a process-table entry remains. An orphan is a running process whose parent died. It gets re-parented to PID 1 (or a subreaper), which reaps it.**

You can't kill a zombie because it is already dead. Kill or fix the **parent**, and then init reaps it.

```bash
ps -eo pid,ppid,stat,cmd | awk '$3 ~ /Z/'
```

> **Follow-up trap:** "Are zombies harmful?" — They use no CPU or memory, but each holds a PID. Thousands of them can exhaust `pid_max` or a cgroup's `pids.max`, and then fork fails.

### Q15. Common signals and what they do?
**Level:** Basic

**SIGTERM (15) is a polite request to terminate and can be caught. SIGKILL (9) is an immediate kill that cannot be caught. SIGHUP (1) usually means reload config. SIGINT (2) is Ctrl+C. SIGSTOP/SIGCONT pause and resume. SIGCHLD is sent to the parent when a child changes state.**

```bash
kill -TERM <pid>; kill -9 <pid>; kill -l; pkill -HUP nginx
```

> **Follow-up trap:** "Why not always `kill -9`?" — The process can't flush buffers, close connections, remove lock or PID files, or deregister from service discovery. That risks data corruption. Send TERM, wait, then KILL. That is exactly what Kubernetes does with `terminationGracePeriodSeconds`.

### Q16. How do you check disk usage?
**Level:** Basic

**`df -h` shows filesystem-level usage. `du -sh` shows directory-level usage. A mismatch between them usually means deleted-but-open files or files hidden under a mount point.**

```bash
df -hT
du -xh --max-depth=1 / 2>/dev/null | sort -h
ncdu -x /
```

> **Follow-up trap:** "`du` says 10G but `df` says 50G used — where's the rest?" — Deleted files still held open (`lsof +L1`), files under a directory that was later mounted over, or reserved blocks (ext4 reserves 5% for root by default).

### Q17. What is the difference between `su` and `sudo`?
**Level:** Basic

**`su` switches to another user and needs **that user's** password. `sudo` runs a command as another user (root by default) using **your own** password, governed by fine-grained rules in `/etc/sudoers` and logged.**

```bash
sudo -i          # root login shell
sudo -u app cmd  # run as app
sudo -l          # what can I run?
visudo           # always edit sudoers with visudo (syntax check)
```

```
# /etc/sudoers.d/deploy
deploy ALL=(root) NOPASSWD: /usr/bin/systemctl restart myapp
```

> **Follow-up trap:** "Is `deploy ALL=(ALL) NOPASSWD: /usr/bin/vim` safe?" — No. vim can spawn a shell (`:!bash`) as root. The same applies to less, find, awk, tar and others (see GTFOBins). Use `sudoedit` to edit files.

### Q18. Where are user accounts and passwords stored?
**Level:** Basic

**`/etc/passwd` holds users (name:x:UID:GID:gecos:home:shell). `/etc/shadow` holds password hashes and aging info (root-readable only). `/etc/group` holds groups.**

```bash
useradd -m -s /bin/bash -G docker alice
usermod -aG wheel alice      # -a is critical, without it you replace groups
passwd -l alice              # lock
chage -l alice               # password aging
id alice; getent passwd alice
```

> **Follow-up trap:** "You added yourself to the `docker` group but still get permission denied." — Group membership is evaluated at login. Log out and back in, or run `newgrp docker`. Also note that docker group membership is effectively root.

### Q19. How do you view and follow logs?
**Level:** Basic

**On systemd systems use `journalctl`. Classic text logs live in `/var/log` (syslog/messages, auth.log/secure, kern.log).**

```bash
journalctl -u nginx -f                 # follow a unit
journalctl -u nginx --since "1 hour ago" -p err
journalctl -b -1                       # previous boot
journalctl -k                          # kernel messages (dmesg)
journalctl --disk-usage; journalctl --vacuum-size=500M
tail -F /var/log/nginx/error.log       # -F survives rotation
```

> **Follow-up trap:** "Why are journal logs gone after a reboot?" — `Storage=auto` with no `/var/log/journal` directory means volatile storage in `/run`. Create the directory or set `Storage=persistent` in `journald.conf`.

### Q20. What is cron and the crontab format?
**Level:** Basic

**cron runs scheduled jobs. The format is `min hour day-of-month month day-of-week command`.**

```cron
# m  h  dom mon dow  command
*/5  *  *   *   *    /opt/scripts/health.sh >> /var/log/health.log 2>&1
0    2  *   *   0    /opt/scripts/backup.sh
```

`crontab -e`, `crontab -l`, system jobs in `/etc/cron.d/` (with a user field) and `/etc/cron.{daily,hourly}`.

> **Follow-up trap:** "The script works manually but not in cron." — cron has a minimal environment: tiny `PATH`, no profile, different working directory and `sh` instead of bash. Use absolute paths, set `PATH=` at the top of the crontab, redirect output to see errors, and remember that `%` must be escaped in crontab.

### Q21. What are systemd timers and why prefer them over cron?
**Level:** Basic

**Timers are units that trigger a service on a schedule. They provide journald logging, dependencies, resource limits, `Persistent=true` to catch up on missed runs, and randomized delay.**

```ini
# backup.timer
[Timer]
OnCalendar=*-*-* 02:00:00
Persistent=true
RandomizedDelaySec=10m
[Install]
WantedBy=timers.target
```

`systemctl list-timers`, `systemd-analyze calendar "Mon *-*-* 02:00"`.

> **Follow-up trap:** "How do you prevent overlapping runs?" — A systemd service won't start again while it's still active. With cron, use `flock -n /tmp/job.lock script.sh`.

### Q22. How do you install packages and find which package owns a file?
**Level:** Basic

**Use `apt` / `dnf` for installs with dependency resolution, and `dpkg` / `rpm` for low-level package queries.**

| Task | Debian/Ubuntu | RHEL family |
|---|---|---|
| Install | `apt install nginx` | `dnf install nginx` |
| Search | `apt search x` | `dnf search x` |
| Owner of file | `dpkg -S /usr/bin/curl` | `rpm -qf /usr/bin/curl` |
| Files in pkg | `dpkg -L curl` | `rpm -ql curl` |
| Which pkg provides | `apt-file search bin/dig` | `dnf provides */dig` |
| Pin/hold | `apt-mark hold pkg` | `dnf versionlock add pkg` |

> **Follow-up trap:** "`apt update` vs `apt upgrade`?" — `update` refreshes package indexes only. `upgrade` installs newer versions. In Dockerfiles, run `apt-get update && apt-get install -y --no-install-recommends ... && rm -rf /var/lib/apt/lists/*` in **one** RUN layer so the index is never stale-cached.

---

## Intermediate

### Q23. What is a file descriptor? What are 0, 1, 2?
**Level:** Intermediate

**A file descriptor is a per-process integer handle to an open file, socket, pipe or device. 0 = stdin, 1 = stdout, 2 = stderr.**

```bash
ls -l /proc/<pid>/fd
lsof -p <pid>
cmd > out.log 2>&1      # stdout to file, then stderr to where stdout points
cmd 2>&1 > out.log      # WRONG order: stderr goes to the terminal
ulimit -n               # max open fds for the shell
```

> **Follow-up trap:** "'Too many open files' in production — fix?" — Check the process limit with `cat /proc/PID/limits`. Raise it via `LimitNOFILE=` in the systemd unit (`/etc/security/limits.conf` does NOT apply to systemd services), and check `fs.file-max`. Also investigate an fd leak: is `ls /proc/PID/fd | wc -l` growing over time?

### Q24. How do you find which process is using a port or file?
**Level:** Intermediate

**Use `ss -ltnp` for listening TCP sockets with the owning process, and `lsof -i :PORT` or `fuser` for files and ports.**

```bash
ss -ltnp 'sport = :8080'
lsof -i :8080
fuser -v 8080/tcp
lsof /var/log/app.log
fuser -vm /mnt/data         # who blocks umount
```

> **Follow-up trap:** "`umount: target is busy`?" — Find holders with `fuser -vm` or `lsof +f -- /mnt`. A common culprit is a shell whose cwd is inside the mount. `umount -l` (lazy) detaches now and cleans up later.

### Q25. What is `/proc` and what useful things live there?
**Level:** Intermediate

**`/proc` is a virtual filesystem the kernel generates on the fly. It exposes per-process information (`/proc/PID/...`) and system state and tunables (`/proc/sys`).**

| Path | Use |
|---|---|
| `/proc/PID/status, cmdline, environ, fd/, maps, limits, cgroup` | Process introspection |
| `/proc/cpuinfo, meminfo, loadavg, uptime` | System info |
| `/proc/sys/net/ipv4/ip_forward` | Kernel tunable (sysctl) |
| `/proc/mounts`, `/proc/net/tcp` | Mounts, sockets |
| `/proc/pressure/{cpu,memory,io}` | PSI pressure stall info |

> **Follow-up trap:** "How do you recover a deleted log file that a process still has open?" — `cp /proc/PID/fd/N /tmp/recovered.log`.

### Q26. What is sysctl? Give examples you'd tune.
**Level:** Intermediate

**sysctl reads and writes kernel parameters under `/proc/sys`. Persist them in `/etc/sysctl.d/*.conf`.**

```bash
sysctl net.ipv4.ip_forward
sysctl -w net.core.somaxconn=4096
cat /etc/sysctl.d/99-tuning.conf
#   vm.swappiness = 10
#   net.ipv4.ip_local_port_range = 1024 65000
#   fs.inotify.max_user_watches = 524288
#   net.ipv4.tcp_tw_reuse = 1
sysctl --system   # reload all
```

> **Follow-up trap:** "Why does Kubernetes need `net.ipv4.ip_forward=1` and `bridge-nf-call-iptables=1`?" — Nodes route pod traffic, and bridged pod traffic must pass through iptables for Services and NetworkPolicy to work.

### Q27. What does load average mean?
**Level:** Intermediate

**Load average is the 1, 5 and 15-minute exponentially damped average of tasks that are runnable (R) **plus** in uninterruptible sleep (D). Compare it to the CPU core count.**

- Load 8 on 8 cores means roughly fully busy. Load 8 on 2 cores means a queue.
- High load with low CPU% usually means I/O wait or D-state (disk, NFS).

```bash
uptime; nproc; cat /proc/loadavg
vmstat 1        # r = run queue, b = blocked, wa = iowait
cat /proc/pressure/cpu   # PSI: better signal of real contention
```

> **Follow-up trap:** "Load is 30 but `top` shows CPU 90% idle." — Look for D-state processes (`ps -eo stat,pid,cmd | grep ^D`), a hung NFS mount, or a saturated disk (`iostat -x 1` showing `%util` and `await`).

### Q28. Explain the `free -h` output: buffers, cache, available.
**Level:** Intermediate

**Linux uses idle RAM as page cache. "free" is low on purpose. The number that matters is **available**: the memory that can be given to apps without swapping, including reclaimable cache.**

```
              total   used   free  shared  buff/cache  available
Mem:           15Gi   4.1Gi  0.5Gi  0.2Gi     10Gi        10.8Gi
```

- **buffers**: block device metadata cache. **cache**: file contents (page cache).
- `echo 3 > /proc/sys/vm/drop_caches` drops clean cache. Use it for benchmarking only, never as a "fix".

> **Follow-up trap:** "Monitoring alerts at 95% memory used." — If the alert uses `total - free`, it's wrong. Alert on `MemAvailable`, swap activity (`si`/`so` in vmstat) or PSI memory pressure.

### Q29. What is swap and what is swappiness?
**Level:** Intermediate

**Swap is disk space used to page out anonymous memory. `vm.swappiness` (0–200, default 60) biases reclaim between dropping page cache and swapping out anonymous pages.**

```bash
swapon --show; free -h; vmstat 1   # si/so columns
fallocate -l 2G /swapfile && chmod 600 /swapfile && mkswap /swapfile && swapon /swapfile
```

> **Follow-up trap:** "Why did Kubernetes require swap off?" — Memory limits and QoS assumed no swap, which makes eviction predictable. Since K8s 1.28+ there's beta `NodeSwap` support (`LimitedSwap`) on cgroup v2, but most production clusters still run without swap.

### Q30. What is the OOM killer?
**Level:** Intermediate

**When the kernel can't reclaim enough memory, the OOM killer picks a process by `oom_score` (mostly memory usage, adjusted by `oom_score_adj` from -1000 to 1000) and SIGKILLs it.**

```bash
dmesg -T | grep -i -E "killed process|out of memory"
journalctl -k | grep -i oom
cat /proc/<pid>/oom_score
echo -1000 > /proc/<pid>/oom_score_adj   # never kill (use sparingly)
```

There are two kinds: **global OOM** (whole node) and **cgroup OOM** (container exceeded its `memory.max`). In K8s the second shows as `OOMKilled`, exit code 137.

> **Follow-up trap:** "Exit code 137 — always OOM?" — 137 = 128 + 9 (SIGKILL). It could be OOM, or a kill after the grace period expired, or a liveness failure kill. Check `kubectl describe pod` → `Last State: Reason: OOMKilled` and the node's `dmesg`.

### Q31. What is overcommit?
**Level:** Intermediate

**Linux lets processes allocate more virtual memory than exists, because most allocations are never fully touched. `vm.overcommit_memory`: 0 = heuristic (default), 1 = always allow, 2 = strict (commit limit = swap + ratio × RAM).**

This is why `malloc` rarely fails and the OOM killer exists: the failure happens later, when pages are actually touched.

> **Follow-up trap:** "Redis warns to set `overcommit_memory=1`. Why?" — Redis BGSAVE forks. Copy-on-write means the fork rarely needs double the memory, but heuristic mode may refuse the fork.

### Q32. What are cgroups?
**Level:** Intermediate

**Control groups organise processes hierarchically and **limit and account** resources: CPU, memory, I/O, PIDs. They are what enforce container resource limits.**

- **cgroup v2** (unified hierarchy) is the default on modern distros and required by recent K8s features. Files: `cpu.max`, `memory.max`, `memory.high`, `pids.max`, `io.max`.
- systemd places every service in its own cgroup: `systemd-cgls`, `systemd-cgtop`.

```bash
stat -fc %T /sys/fs/cgroup     # cgroup2fs => v2
cat /sys/fs/cgroup/system.slice/nginx.service/memory.current
systemctl set-property myapp.service MemoryMax=512M CPUQuota=50%
```

> **Follow-up trap:** "How do K8s CPU limits map to cgroups?" — `limits.cpu: 500m` becomes `cpu.max = 50000 100000` (CFS quota/period). Requests become `cpu.weight`. Hitting the quota causes **throttling**, not killing. Memory over the limit causes OOM kill.

### Q33. What are namespaces?
**Level:** Intermediate

**Namespaces isolate what a process can **see**. Cgroups limit what it can **use**. Together they make containers.**

| Namespace | Isolates |
|---|---|
| pid | Process IDs (container sees own PID 1) |
| net | Interfaces, routes, iptables, ports |
| mnt | Mount table |
| uts | Hostname |
| ipc | SysV IPC, POSIX queues |
| user | UID/GID mapping (rootless containers) |
| cgroup | cgroup root view |
| time | Clock offsets |

```bash
lsns
unshare --pid --fork --mount-proc bash     # mini-container
nsenter -t <pid> -n ip addr                # enter container's net ns from host
```

> **Follow-up trap:** "The container image has no shell or tools. How do you debug its network?" — From the node, run `nsenter -t $(pidof app) -n tcpdump -i any`, or use `kubectl debug` with an ephemeral container.

### Q34. What are Linux capabilities?
**Level:** Intermediate

**Capabilities split root's power into units (`CAP_NET_BIND_SERVICE`, `CAP_NET_ADMIN`, `CAP_SYS_ADMIN`, `CAP_CHOWN`...) so a process gets only what it needs.**

```bash
setcap 'cap_net_bind_service=+ep' /usr/bin/myserver   # bind :80 without root
getcap /usr/bin/ping
capsh --print
```

In K8s: `securityContext.capabilities: { drop: ["ALL"], add: ["NET_BIND_SERVICE"] }`.

> **Follow-up trap:** "Why is `CAP_SYS_ADMIN` dangerous?" — It is "the new root": it allows mount, many namespace operations and BPF. It enables container escapes.

### Q35. How does `find` work? Give useful examples.
**Level:** Intermediate

**`find` walks a directory tree and filters by name, type, size, time, perms or owner, then runs actions.**

```bash
find /var/log -name "*.log" -mtime +7 -delete
find / -xdev -type f -size +500M -exec ls -lh {} + 2>/dev/null
find . -type f -name "*.sh" ! -perm -u+x
find /data -user olduser -exec chown newuser {} +
find . -type f -newer ref.txt
find . -name "*.tmp" -print0 | xargs -0 rm -f     # safe with spaces
```

`-mtime +7` means modified more than 7 full days ago. `-exec ... {} +` batches arguments, while `\;` runs once per file.

> **Follow-up trap:** "`-delete` placement?" — `find . -delete -name '*.tmp'` deletes **everything**, because expressions evaluate left to right. Always put `-delete` last and test with `-print` first.

### Q36. grep essentials.
**Level:** Intermediate

```bash
grep -rn "ERROR" /var/log/app/          # recursive with line numbers
grep -i -v "debug" file                 # case-insensitive, invert
grep -E "5[0-9]{2} " access.log         # extended regex
grep -c "timeout" app.log               # count
grep -o 'user=[a-z]*' file | sort | uniq -c | sort -rn
grep -A3 -B2 "Exception" app.log        # context
grep -l "TODO" -r src/                  # file names only
grep -F "a.b*c" file                    # fixed string, no regex
```

**grep filters lines by pattern. Use `-E` for extended regex, `-F` for literal strings (faster), `-r` for recursive, `-o` for only the match, and `-c` to count.**

> **Follow-up trap:** "Why does `ps aux | grep nginx` show the grep itself?" — The grep process's own command line matches. Use `pgrep -a nginx` or `grep [n]ginx`.

### Q37. awk essentials.
**Level:** Intermediate

**awk processes text by records (lines) and fields (`$1..$NF`). The pattern `{ action }` form makes it good for column extraction and aggregation.**

```bash
awk '{print $1}' access.log | sort | uniq -c | sort -rn | head   # top IPs
awk -F: '$3 >= 1000 {print $1}' /etc/passwd                     # human users
awk '$9 >= 500 {c++} END {print c+0}' access.log               # 5xx count
awk '{sum+=$10} END {printf "%.2f MB\n", sum/1024/1024}' access.log
awk 'NR==10, NR==20' file                                       # line range
awk '{a[$1]+=$2} END {for (k in a) print k, a[k]}' data.txt     # group by
```

> **Follow-up trap:** "Print the last column?" — `$NF`. Second to last is `$(NF-1)`.

### Q38. sed essentials.
**Level:** Intermediate

**sed is a stream editor for substitution, deletion and in-place edits.**

```bash
sed 's/old/new/g' file
sed -i.bak 's/^PermitRootLogin.*/PermitRootLogin no/' /etc/ssh/sshd_config
sed -n '10,20p' file           # print range
sed '/^#/d; /^$/d' file        # strip comments and blank lines
sed -i 's|/old/path|/new/path|g' conf   # alternate delimiter
sed -n '/START/,/END/p' file
```

> **Follow-up trap:** "`sed -i` on macOS fails." — BSD sed requires an argument: `sed -i '' 's/a/b/' file`. GNU sed accepts `-i` alone.

### Q39. How do SSH keys work?
**Level:** Intermediate

**The client proves possession of a private key. The server has the matching public key in `~/.ssh/authorized_keys` and verifies a signature over session data. The private key never leaves the client.**

```bash
ssh-keygen -t ed25519 -C "you@laptop"
ssh-copy-id -i ~/.ssh/id_ed25519.pub user@host
chmod 700 ~/.ssh; chmod 600 ~/.ssh/authorized_keys ~/.ssh/id_ed25519
```

The server is also authenticated by its **host key**, recorded in `~/.ssh/known_hosts` (that is the "authenticity of host can't be established" prompt).

> **Follow-up trap:** "Key auth fails even though the key is in authorized_keys." — Permissions: sshd's `StrictModes` rejects group/world-writable `~`, `~/.ssh` or `authorized_keys`. Also check SELinux contexts (`restorecon -Rv ~/.ssh`), and debug with `ssh -vvv` plus server-side `journalctl -u sshd`.

### Q40. Show a useful `~/.ssh/config` including a bastion/jump host.
**Level:** Intermediate

**`~/.ssh/config` defines per-host aliases, users, keys, and jump hosts via `ProxyJump`.**

```sshconfig
Host bastion
  HostName 203.0.113.10
  User ec2-user
  IdentityFile ~/.ssh/bastion.pem

Host 10.0.*
  User ec2-user
  ProxyJump bastion
  IdentityFile ~/.ssh/private.pem

Host *
  ServerAliveInterval 30
  ControlMaster auto
  ControlPath ~/.ssh/cm-%r@%h:%p
  ControlPersist 10m
```

Then `ssh 10.0.1.25` hops through the bastion. One-off: `ssh -J bastion user@10.0.1.25`.

> **Follow-up trap:** "`ProxyJump` vs agent forwarding (`-A`)?" — ProxyJump tunnels TCP through the bastion, and your key stays local. With `-A`, anyone with root on the bastion can use your agent socket. Prefer ProxyJump, or better, AWS SSM Session Manager / Azure Bastion with no open port 22 at all.

### Q41. SSH tunnels: local, remote, dynamic.
**Level:** Intermediate

```bash
ssh -L 5432:db.internal:5432 bastion     # local: localhost:5432 -> db via bastion
ssh -R 8080:localhost:3000 server        # remote: server:8080 -> your laptop:3000
ssh -D 1080 bastion                      # dynamic SOCKS proxy
ssh -N -f -L ...                         # no shell, background
```

**`-L` forwards a local port to a remote destination. `-R` exposes a local service on the remote side. `-D` creates a SOCKS proxy.**

> **Follow-up trap:** "How to reach a private RDS from your laptop without a bastion?" — Use SSM port forwarding: `aws ssm start-session --document-name AWS-StartPortForwardingSessionToRemoteHost`.

### Q42. How do you harden sshd?
**Level:** Intermediate

**Disable password and root login, use keys only, restrict users, keep it updated, and limit network exposure.**

```
PasswordAuthentication no
PermitRootLogin no
KbdInteractiveAuthentication no
AllowGroups ssh-users
MaxAuthTries 3
```

Run `sshd -t` to validate before `systemctl reload sshd`. **Keep your current session open** while testing in a new one. Add fail2ban, a security group restricted to known IPs, or no port 22 at all with SSM.

> **Follow-up trap:** "You locked yourself out." — Use the cloud serial console, SSM, or detach the root volume and fix it from a rescue instance. That is why you test from a second session.

### Q43. What is LVM? Walk through extending a filesystem.
**Level:** Intermediate

**LVM abstracts disks: Physical Volumes (PV) → Volume Group (VG) pool → Logical Volumes (LV) that can be resized, snapshotted and span disks.**

```bash
pvcreate /dev/nvme1n1
vgextend vg_data /dev/nvme1n1
lvextend -r -L +50G /dev/vg_data/lv_app    # -r resizes the FS too
# or separately:
resize2fs /dev/vg_data/lv_app      # ext4
xfs_growfs /mnt/app                # xfs (by mount point)
pvs; vgs; lvs
```

> **Follow-up trap:** "Can you shrink XFS?" — No. XFS can only grow. ext4 can shrink, but only offline (unmount, `e2fsck -f`, `resize2fs`, then `lvreduce`), in that order.

### Q44. You increased an EBS / Azure disk size. What else is needed?
**Level:** Intermediate

**The block device grows, but the partition and filesystem don't. Grow the partition (`growpart`), then the PV if LVM (`pvresize`), then the filesystem.**

```bash
lsblk
growpart /dev/nvme0n1 1
pvresize /dev/nvme0n1p1           # if LVM
resize2fs /dev/nvme0n1p1          # ext4, or xfs_growfs /
```

> **Follow-up trap:** "Can you do it online?" — Yes, for growing on modern kernels with ext4 and XFS. No reboot is needed.

### Q45. What does `/etc/fstab` contain? What are UUIDs and `nofail`?
**Level:** Intermediate

**fstab lists filesystems to mount at boot: device, mountpoint, type, options, dump, fsck order. Use UUIDs because device names like `/dev/sdb` or `nvme1n1` can change between boots.**

```
UUID=3f1c...  /data  xfs  defaults,nofail,noatime  0 2
```

`blkid` shows UUIDs, and `mount -a` tests the file. `nofail` prevents the boot from hanging when the disk is missing, which matters for detachable cloud volumes.

> **Follow-up trap:** "NVMe device names swapped after a stop/start on AWS." — That is exactly why you use UUIDs or labels.

### Q46. Disk is full but you deleted the big log file and space didn't come back. Why?
**Level:** Intermediate

**A process still holds the file open. The inode isn't freed until the last file descriptor closes.**

```bash
lsof +L1 | grep deleted            # open files with link count 0
: > /proc/<pid>/fd/<fd>            # truncate in place to free space now
systemctl reload/restart <service> # or restart the holder
```

Prevention: use logrotate with `copytruncate` for apps that can't reopen logs, or with `postrotate` to send a reopen signal (`USR1`/`HUP`).

> **Follow-up trap:** "What's the risk of `copytruncate`?" — Log lines written between the copy and the truncate are lost.

### Q47. How does logrotate work?
**Level:** Intermediate

**logrotate runs daily (cron or systemd timer). It rotates, compresses and prunes logs per the rules in `/etc/logrotate.d/`.**

```
/var/log/myapp/*.log {
    daily
    rotate 14
    compress
    delaycompress
    missingok
    notifempty
    create 0640 myapp myapp
    postrotate
        systemctl kill -s HUP myapp.service
    endscript
}
```

Test with `logrotate -d /etc/logrotate.d/myapp` (dry run) and force with `-f`.

> **Follow-up trap:** "Why `delaycompress`?" — The app may still write to the just-rotated file until it reopens. Compressing it immediately would lose those writes.

### Q48. How do you check what's eating CPU, memory and I/O?
**Level:** Intermediate

**Start with `top`/`htop`. Then go specific: `vmstat` (overview), `mpstat -P ALL` (per CPU), `pidstat` (per process), `iostat -x` (disks), `iotop` (per-process I/O), `sar` (history).**

The "60-second checklist" (Brendan Gregg): `uptime`, `dmesg -T | tail`, `vmstat 1`, `mpstat -P ALL 1`, `pidstat 1`, `iostat -xz 1`, `free -m`, `sar -n DEV 1`, `sar -n TCP,ETCP 1`, `top`.

> **Follow-up trap:** "What does high `%st` in top mean?" — Steal time: the hypervisor is giving your vCPU to other guests. On AWS burstable instances (t3) it often means CPU credits are exhausted.

### Q49. What do `us`, `sy`, `wa`, `si` mean in top/vmstat CPU?
**Level:** Intermediate

**us = user code, sy = kernel, ni = niced, id = idle, wa = idle while waiting on I/O, hi/si = hardware/software interrupts, st = steal.**

- High `sy` suggests syscall-heavy work, lots of context switches, or locks.
- High `wa` suggests a storage bottleneck.
- High `si` suggests heavy network packet processing.

> **Follow-up trap:** "Is high iowait a CPU problem?" — No. The CPU is idle and some task is waiting on I/O. Investigate the disks.

### Q50. What is `nice` / `renice` and `ionice`?
**Level:** Intermediate

**nice sets CPU scheduling priority from -20 (highest) to 19 (lowest). ionice sets the I/O scheduling class and priority.**

```bash
nice -n 10 ./backup.sh
renice -n 5 -p <pid>
ionice -c3 -p <pid>     # idle class: only uses disk when idle
```

> **Follow-up trap:** "Can a regular user lower niceness?" — No. Only root (or `CAP_SYS_NICE`) can increase priority below the current value.

---

## Advanced / Tricky

### Q51. What happens when you run a command like `ls` in bash?
**Level:** Advanced

**The shell parses and expands the line. It checks aliases, functions and builtins, then searches `PATH`. It `fork()`s a child, the child `execve()`s the binary, the dynamic loader maps shared libraries, and the parent `wait()`s for the exit status.**

Details: the kernel reads the ELF header and maps segments. `ld-linux.so` resolves `.so` dependencies (`ldd /bin/ls`). File descriptors 0, 1 and 2 are inherited. Inspect it with `strace -f ls`.

> **Follow-up trap:** "Why is `cd` a builtin?" — A child process can't change its parent's working directory, so `cd` must run inside the shell itself.

### Q52. fork vs exec vs clone, and what is copy-on-write?
**Level:** Advanced

**`fork()` duplicates the process. `exec()` replaces the current process image with a new program. `clone()` is the underlying syscall with flags controlling what is shared (threads, namespaces). Copy-on-write means fork shares physical pages read-only until one side writes, so forking is cheap.**

> **Follow-up trap:** "A process using 10 GB forks. Does memory double?" — Not immediately. It only grows as pages get written. Under strict overcommit, though, the fork can still fail.

### Q53. How does strace help? Give a real debugging example.
**Level:** Advanced

**strace traces system calls, so you can see what a process is really doing: which files it opens, what it's blocked on, and which errors come back.**

```bash
strace -f -e trace=open,openat,connect -p <pid>
strace -c -p <pid>            # syscall summary / counts
strace -tt -T ./app           # timestamps + time in each syscall
```

Example: an app hangs at start. strace shows `connect(... 10.0.5.20:5432 ...)` blocking, which reveals the DB unreachable. Or `openat("/etc/app/conf.yml") = -1 ENOENT` reveals a wrong config path.

> **Follow-up trap:** "Can you strace in production?" — Use care. It uses ptrace and can slow the target heavily. Prefer eBPF tools (`bpftrace`, `opensnoop`, `execsnoop`, `tcpconnect` from bcc) for low overhead.

### Q54. What is eBPF and why does DevOps care?
**Level:** Advanced

**eBPF runs sandboxed, verified programs inside the kernel, attached to hooks (syscalls, network, tracepoints) without kernel modules. It powers modern observability (Pixie, bpftrace), networking (Cilium replacing kube-proxy iptables) and security (Falco, Tetragon).**

> **Follow-up trap:** "Why is Cilium faster than iptables kube-proxy at scale?" — iptables evaluates rules linearly (O(n) Service chains). eBPF uses hash-map lookups.

### Q55. Explain virtual memory, RSS, VSZ and PSS.
**Level:** Advanced

**VSZ is all virtual address space mapped (including unused reservations). RSS is physical memory resident right now, with shared libraries counted fully in each process. PSS divides shared pages proportionally among their users.**

```bash
ps -o pid,vsz,rss,cmd -p <pid>
smem -tk                 # PSS / USS
cat /proc/<pid>/smaps_rollup
```

> **Follow-up trap:** "The sum of RSS across processes is greater than RAM. How?" — Shared pages are counted multiple times. Use PSS.

### Q56. A container's memory usage keeps climbing but the app's heap is stable. Why?
**Level:** Advanced

**cgroup memory includes **page cache** charged to the cgroup (files the container reads or writes), kernel memory, tmpfs (`emptyDir: medium: Memory`) and off-heap/native allocations, not just the heap.**

Check `memory.stat` in the container's cgroup (`anon`, `file`, `shmem`). Page cache is usually reclaimable before an OOM. tmpfs and anonymous memory are not. Kubernetes uses `working_set` = usage − inactive_file for eviction decisions.

> **Follow-up trap:** "Java container OOMKilled while the heap is at 60%?" — Metaspace, thread stacks, direct buffers and JIT code all live outside the heap. Use `-XX:MaxRAMPercentage=75` and leave headroom.

### Q57. What is the page cache and dirty page writeback?
**Level:** Advanced

**Writes go to page cache as "dirty" pages. Kernel flusher threads write them to disk later, per `vm.dirty_ratio` / `vm.dirty_background_ratio`. `fsync()` forces the data to disk.**

If dirty pages exceed `dirty_ratio`, writers block synchronously, which causes latency spikes on write-heavy hosts.

> **Follow-up trap:** "The power fails after `write()` returned success. Is the data safe?" — Not unless the application called `fsync`/`fdatasync`. Databases rely on fsync semantics.

### Q58. What are hugepages and Transparent Huge Pages (THP)?
**Level:** Advanced

**Hugepages (2 MB / 1 GB instead of 4 KB pages) reduce TLB misses. THP lets the kernel do this automatically. That can cause latency spikes (compaction, khugepaged), so many databases (Redis, MongoDB, Oracle) recommend `never` or `madvise`.**

```bash
cat /sys/kernel/mm/transparent_hugepage/enabled
```

> **Follow-up trap:** "Kubernetes and hugepages?" — Request them explicitly as a resource: `hugepages-2Mi: 1Gi`. Requests must equal limits.

### Q59. Explain SELinux / AppArmor at a high level.
**Level:** Advanced

**These are Mandatory Access Control systems that restrict processes beyond normal Unix permissions. SELinux (RHEL family) uses labels/contexts and policies. AppArmor (Ubuntu/SUSE) uses path-based profiles.**

```bash
getenforce; sestatus
ls -Z /var/www/html
restorecon -Rv /var/www/html
ausearch -m avc -ts recent       # denials
semanage port -a -t http_port_t -p tcp 8081
```

> **Follow-up trap:** "Apache can't read files you moved into `/var/www`." — `mv` keeps the original SELinux context, while `cp` gets the destination's. Fix with `restorecon`. Never "fix" it with `setenforce 0` in production.

### Q60. What is `ulimit` vs `/etc/security/limits.conf` vs systemd limits?
**Level:** Advanced

**`ulimit` shows or sets per-shell resource limits (soft ≤ hard). `limits.conf` applies via PAM at **login sessions**. systemd services ignore PAM limits and use `LimitNOFILE=`, `LimitNPROC=` and so on in the unit file.**

Verify the **real** limits with `cat /proc/<pid>/limits`.

> **Follow-up trap:** "You raised nofile in limits.conf and restarted the service, but it didn't change." — The service is started by systemd, not via a login. Set `LimitNOFILE` in the unit.

### Q61. How do you troubleshoot a server that is slow to SSH into?
**Level:** Advanced

**Usually it's reverse DNS lookup (`UseDNS`), GSSAPI auth attempts, a high-load or swapping server, or a full disk blocking logging.**

Run `ssh -vvv` to see where it stalls. Set `UseDNS no` in sshd_config and `GSSAPIAuthentication no` on the client. Check `uptime`, `free` and `df`.

> **Follow-up trap:** "It hangs right after 'Authenticated'." — PAM or session setup: an NFS home directory, slow profile scripts, or `systemd-logind` issues.

### Q62. Kernel panic vs oops vs hung task?
**Level:** Advanced

**A panic is a fatal kernel error and the system halts or reboots. An oops is a kernel bug where the offending task is killed and the system continues, possibly unstable. A hung task warning means a task stayed in D state longer than `hung_task_timeout_secs`.**

Capture panics with kdump (`kdump`/`crash`). Set `kernel.panic=10` to auto-reboot.

> **Follow-up trap:** "How do you get logs from a crashed cloud VM?" — EC2 "Get system log"/screenshot, Azure boot diagnostics/serial console, and a persistent journal plus central log shipping.

### Q63. What is the difference between `/dev/null`, `/dev/zero`, `/dev/random` and `/dev/urandom`?
**Level:** Advanced

**`/dev/null` discards writes and returns EOF on reads. `/dev/zero` returns infinite zero bytes. `/dev/urandom` returns cryptographically secure randomness without blocking once seeded. Since kernel 5.6, `/dev/random` blocks only until initial seeding, so they're effectively the same.**

```bash
dd if=/dev/zero of=test bs=1M count=1024 oflag=direct   # crude disk write test
head -c 32 /dev/urandom | base64
```

> **Follow-up trap:** "Is `dd` a good disk benchmark?" — Not really. Use `fio` with realistic block sizes, queue depth and direct I/O.

### Q64. How does DNS resolution work on a Linux host?
**Level:** Advanced

**glibc's resolver follows `/etc/nsswitch.conf` (`hosts: files dns`). It checks `/etc/hosts`, then the nameservers in `/etc/resolv.conf`. On systemd-resolved hosts that's the stub `127.0.0.53`.**

```bash
getent hosts example.com     # uses nsswitch (what apps see)
dig example.com              # queries DNS directly, bypasses /etc/hosts
resolvectl status
```

> **Follow-up trap:** "`dig` works but the app can't resolve." — `dig` bypasses nsswitch. Test with `getent`. In K8s pods, `ndots:5` plus search domains cause multiple lookups. Alpine/musl handles search domains differently from glibc.

### Q65. How do you audit who did what on a server?
**Level:** Advanced

**Use `last`/`lastb` for logins, `/var/log/auth.log` or `secure` for sudo and ssh, `journalctl _COMM=sudo`, and `auditd` rules for file and syscall auditing.**

```bash
auditctl -w /etc/passwd -p wa -k passwd_changes
ausearch -k passwd_changes
```

> **Follow-up trap:** "Can root wipe these logs?" — Yes, locally. That is why you ship logs off-host in real time (CloudWatch, Azure Monitor, SIEM).

### Q66. What is `chroot` and how does it differ from a container?
**Level:** Advanced

**chroot only changes the apparent root directory for a process. It provides no PID, network or user isolation and no resource limits, and root can escape it. Containers combine namespaces, cgroups, capabilities, seccomp and LSMs, plus `pivot_root`.**

> **Follow-up trap:** "Where is chroot still used?" — In rescue mode: mount the broken root filesystem, `chroot /mnt/sysroot`, then reinstall GRUB or reset a password.

### Q67. How do you reset a lost root password?
**Level:** Advanced

**At GRUB, edit the kernel line and add `rd.break` (RHEL) or `init=/bin/bash`. Remount root read-write, run `passwd`, and on SELinux systems `touch /.autorelabel`.**

```
mount -o remount,rw /sysroot; chroot /sysroot; passwd root; touch /.autorelabel; exit; exit
```

On cloud VMs use the provider's mechanisms instead: EC2 user data / SSM, or Azure VMAccess "reset password".

> **Follow-up trap:** "Why is this a security concern?" — Physical or console access means root. Protect it with a GRUB password and disk encryption.

### Q68. What is seccomp?
**Level:** Advanced

**seccomp filters which syscalls a process may make. Docker and containerd apply a default profile that blocks around 40+ dangerous syscalls. In K8s, set `seccompProfile: { type: RuntimeDefault }`.**

> **Follow-up trap:** "A container fails with 'Operation not permitted' on a syscall that works on the host." — Likely seccomp, a missing capability or AppArmor. Test with `--security-opt seccomp=unconfined` to isolate the cause, never as the fix.

### Q69. How does the Linux network stack relate to iptables/nftables?
**Level:** Advanced

**Netfilter hooks (PREROUTING, INPUT, FORWARD, OUTPUT, POSTROUTING) process packets. iptables and nftables are front ends that program rules into the tables (filter, nat, mangle, raw). conntrack tracks connection state.**

```bash
iptables -L -n -v; iptables -t nat -L -n
nft list ruleset
conntrack -L | wc -l; sysctl net.netfilter.nf_conntrack_max
```

> **Follow-up trap:** "Random packet drops on a busy NAT node or K8s node." — conntrack table full. `dmesg` shows `nf_conntrack: table full, dropping packet`. Raise `nf_conntrack_max` and investigate connection churn.

### Q70. What's an ephemeral port exhaustion and TIME_WAIT problem?
**Level:** Advanced

**Each outbound connection uses a local port from `ip_local_port_range` (default 32768–60999, about 28k). Closed connections sit in TIME_WAIT for 60s. High-rate short connections to one destination can exhaust ports, causing `EADDRNOTAVAIL` / "cannot assign requested address".**

Fixes: connection pooling and keep-alive (the real fix), a wider port range, `tcp_tw_reuse=1`, and more source IPs. **Don't** use `tcp_tw_recycle` (removed in 4.12, it broke NAT clients).

> **Follow-up trap:** "Which side holds TIME_WAIT?" — The side that closes first (the active closer).

### Q71. What is the difference between `kill`, `pkill`, `killall`, and how do you kill a process tree?
**Level:** Advanced

**`kill` targets a PID. `pkill` matches by pattern or attributes. `killall` matches by exact name. To kill a tree, kill the **process group** (`kill -- -PGID`), or stop the systemd unit, which kills its whole cgroup.**

```bash
ps -o pid,pgid,cmd -p <pid>
kill -TERM -- -<pgid>
systemctl kill --signal=SIGTERM myapp
```

> **Follow-up trap:** "Why does `systemctl stop` reliably kill forked children while `kill PID` doesn't?" — systemd tracks every process through the unit's cgroup (`KillMode=control-group`).

### Q72. Explain `/etc/hosts`, `/etc/resolv.conf`, `/etc/nsswitch.conf` and hostname management.
**Level:** Advanced

**`hosts` holds static mappings, `resolv.conf` holds nameservers and search domains, and `nsswitch.conf` sets the lookup order. Set the hostname persistently with `hostnamectl set-hostname`.**

On cloud and DHCP systems, `resolv.conf` is often managed by systemd-resolved, NetworkManager or cloud-init. Manual edits get overwritten, so configure the manager (netplan, `nmcli`, `resolved.conf`).

> **Follow-up trap:** "Your edit to resolv.conf disappears after a reboot." — It's a managed symlink. Use the owning tool.

### Q73. How do you make a configuration change on 200 servers safely?
**Level:** Advanced

**Don't SSH loop by hand. Use configuration management (Ansible), or better, immutable infrastructure (bake an image with Packer and roll it out via ASG/VMSS). Roll out in batches with a canary, health checks and automatic rollback.**

Ansible: `serial: 10%`, `max_fail_percentage`, `--check --diff` first. Prefer SSM Run Command / Azure Run Command with rate limits over open SSH.

> **Follow-up trap:** "What is configuration drift and how do you prevent it?" — Hand changes make servers diverge from code. Prevent it with immutable images, no SSH access, and periodic converge or detection.

### Q74. A production Linux server is "slow". Walk through your approach.
**Level:** Advanced

**Define "slow" first (latency? which endpoint? since when? what changed?). Then use the USE method (Utilization, Saturation, Errors) on CPU, memory, disk and network, and correlate with recent deploys or changes.**

1. `uptime`: load trend. `dmesg -T | tail`: OOM, disk errors, conntrack.
2. `vmstat 1`: run queue, swap si/so, wa.
3. `top`/`pidstat`: who is consuming. `%st` for steal.
4. `iostat -xz 1`: `await`, `%util`. `df -h`, `df -i`.
5. `ss -s`, `sar -n DEV,TCP,ETCP 1`: retransmits, connection counts.
6. App level: logs, slow queries, dependency latency (APM traces).
7. Recent changes: deploys, config, kernel, traffic spike.

> **Follow-up trap:** "Everything looks normal on the box." — Then it's downstream (DB, DNS, external API), the network path (packet loss, MTU), or contention from a noisy neighbour, or burst credits on the cloud volume/instance (gp2/t3). Check APM traces and cloud metrics (EBS `VolumeQueueLength`, `BurstBalance`).
