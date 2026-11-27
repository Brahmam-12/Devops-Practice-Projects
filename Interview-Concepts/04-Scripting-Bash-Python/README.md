# Scripting (Bash + Python) — Interview Concepts

**How to use:** Give the bold one-liner first. For "write a script" questions, talk through the edge cases out loud (empty input, spaces in filenames, non-zero exits, idempotency) before writing the code. Interviewers grade the thinking as much as the syntax.

## Table of Contents
1. [Basics — Bash](#basics--bash) — Q1–Q20
2. [Intermediate — Bash](#intermediate--bash) — Q21–Q36
3. [Python for DevOps](#python-for-devops) — Q37–Q52
4. [Advanced / Tricky](#advanced--tricky) — Q53–Q58
5. [Write-a-Script Questions (with full solutions)](#write-a-script-questions-with-full-solutions) — Q59–Q70

---

## Basics — Bash

### Q1. What is a shebang and why does it matter?
**Level:** Basic

**The first line `#!/path/to/interpreter` tells the kernel which interpreter runs the script when it's executed directly (`./script.sh`). `#!/usr/bin/env bash` finds bash on `PATH`, which makes it portable across systems where bash lives in different places.**

```bash
#!/usr/bin/env bash
```

> **Follow-up trap:** "`sh script.sh` vs `./script.sh`?" — `sh script.sh` ignores the shebang and runs it with `sh` (dash on Debian/Ubuntu), so bashisms (`[[ ]]`, arrays) break. `./script.sh` needs execute permission and uses the shebang.

### Q2. How do you declare and use variables? Rules?
**Level:** Basic

**`name=value` with no spaces around `=`. Reference it with `"$name"` or `"${name}"`. Variables are untyped strings by default and local to the shell unless exported.**

```bash
env="prod"
echo "Deploying to ${env}-cluster"
readonly REGION="us-east-1"
export AWS_PROFILE=ops          # visible to child processes
count=$((count + 1))            # arithmetic
```

> **Follow-up trap:** "`name = value` fails — why?" — Bash parses it as the command `name` with arguments `=` and `value`.

### Q3. Single quotes vs double quotes vs no quotes?
**Level:** Basic

**Single quotes are fully literal (no expansion). Double quotes expand `$var`, `$(cmd)` and `\` escapes but prevent word splitting and globbing. Unquoted variables get split on IFS (spaces/newlines) and glob-expanded, which is the #1 source of bash bugs.**

```bash
f="my file.txt"
rm $f        # tries to remove "my" and "file.txt"
rm "$f"      # correct
echo '$HOME' # prints $HOME literally
```

> **Follow-up trap:** "When is it OK not to quote?" — Almost never. Inside `[[ ]]` and on the right side of an assignment, splitting doesn't happen. Rule: always quote expansions unless you specifically want splitting.

### Q4. What are exit codes, and what is `$?`?
**Level:** Basic

**Every command returns 0–255. 0 = success and non-zero = failure. `$?` holds the exit code of the last command.**

```bash
grep -q "ERROR" app.log
echo $?      # 0 found, 1 not found, 2 error
exit 3       # script's exit code
```

Conventions: 1 general error, 2 misuse, 126 not executable, 127 command not found, 128+N killed by signal N (130 = Ctrl+C, 137 = SIGKILL, 143 = SIGTERM).

> **Follow-up trap:** "`$?` after `echo $?`?" — `$?` is overwritten by every command, including `echo` or a test. Save it immediately: `rc=$?`.

### Q5. Explain `set -euo pipefail`.
**Level:** Basic

**`-e` exits on any command failure, `-u` errors on unset variables, and `-o pipefail` makes a pipeline fail if **any** command in it fails (not just the last). Together they make scripts fail fast instead of continuing in a broken state.**

```bash
#!/usr/bin/env bash
set -Eeuo pipefail     # -E: ERR trap inherited by functions/subshells
IFS=$'\n\t'
```

> **Follow-up trap:** "Where does `set -e` NOT exit?" — Commands in `if`/`while` conditions, commands followed by `||` or `&&` (except the last), negated with `!`, and failures inside command substitution in some contexts (e.g. `local x=$(false)`, because `local` returns 0). So `set -e` is a safety net, not error handling. Check critical commands explicitly.

### Q6. Why does `local var=$(cmd)` hide failures?
**Level:** Basic

**The exit status is that of `local` (always 0), not of `cmd`. Declare and assign separately.**

```bash
local out
out=$(cmd)        # now set -e / $? see cmd's failure
```

> **Follow-up trap:** The same applies to `export var=$(cmd)` and `readonly var=$(cmd)`.

### Q7. `$@` vs `$*` vs `$#` vs `$0` vs `$1`?
**Level:** Basic

**`$0` = script name, `$1..$9`/`${10}` = positional args, `$#` = arg count. `"$@"` expands to each argument as a separate word, preserving spaces. `"$*"` joins all arguments into one string (separated by the first char of IFS).**

```bash
# ./s.sh "a b" c
for a in "$@"; do echo "[$a]"; done   # [a b] [c]
for a in "$*"; do echo "[$a]"; done   # [a b c]
for a in $@;  do echo "[$a]"; done    # [a] [b] [c]   (broken)
```

Other specials: `$$` (PID of the shell), `$!` (PID of the last background job), `$_` (last argument of the previous command).

> **Follow-up trap:** "How do you forward all args to another command correctly?" — Always `"$@"`, quoted.

### Q8. `[ ]` vs `[[ ]]` vs `(( ))`?
**Level:** Basic

**`[` is the POSIX `test` command (quote everything). `[[ ]]` is a bash keyword: safer (no word splitting), supports `&&`/`||`, pattern matching and regex `=~`. `(( ))` is arithmetic evaluation.**

```bash
[[ -f "$file" && -r "$file" ]]
[[ $branch == release/* ]]          # glob match
[[ $ver =~ ^v([0-9]+)\.([0-9]+) ]] && echo "${BASH_REMATCH[1]}"
(( count > 10 )) && echo big
[ "$a" = "$b" ]                     # string compare (POSIX)
[ "$n" -gt 5 ]                      # numeric compare
```

> **Follow-up trap:** "`[ $var = foo ]` errors with 'unary operator expected'." — `$var` is empty and unquoted, so the test becomes `[ = foo ]`. Quote it, or use `[[ ]]`.

### Q9. Common file test operators?
**Level:** Basic

| Test | True if |
|---|---|
| `-e` | exists |
| `-f` | regular file |
| `-d` | directory |
| `-s` | size > 0 |
| `-r / -w / -x` | readable / writable / executable |
| `-L` | symlink |
| `-z "$s"` | string empty |
| `-n "$s"` | string non-empty |
| `f1 -nt f2` | f1 newer than f2 |

**Use `-f`/`-d` for type, `-s` for non-empty, `-z`/`-n` for strings.**

> **Follow-up trap:** "`-e` on a broken symlink?" — False, because it follows the link. Use `-L` to detect the link itself.

### Q10. Write the loop forms in bash.
**Level:** Basic

```bash
for host in web1 web2 web3; do ssh "$host" uptime; done
for i in {1..5}; do echo "$i"; done
for ((i=0; i<10; i++)); do echo "$i"; done
while read -r line; do echo "$line"; done < file.txt
until curl -sf http://localhost:8080/health; do sleep 2; done
for f in /var/log/*.log; do [[ -e $f ]] || continue; gzip "$f"; done
```

**`for` over lists/ranges/globs, C-style `for ((...))`, `while read` for lines, `until` for retry loops.**

> **Follow-up trap:** "Why not `for line in $(cat file)`?" — It splits on **words**, not lines, and globs them. Use `while IFS= read -r line`.

### Q11. Why `while IFS= read -r line`?
**Level:** Basic

**`IFS=` stops trimming of leading/trailing whitespace. `-r` stops backslashes being treated as escapes. Together they read each line exactly as written.**

```bash
while IFS= read -r line || [[ -n $line ]]; do   # also handles a last line without newline
  printf '%s\n' "$line"
done < input.txt
```

> **Follow-up trap:** "Variables set inside `cat file | while read ...` are empty after the loop." — The pipe runs the loop in a **subshell**. Use redirection `done < file`, process substitution `done < <(cmd)`, or `shopt -s lastpipe`.

### Q12. How do functions work in bash? Return values?
**Level:** Basic

**Functions take positional args (`$1`...) and `return` an exit status (0–255) only. To return data, `echo` it and capture with `$(...)`, or set a global or nameref variable.**

```bash
get_version() {
  local file="$1"
  [[ -f $file ]] || return 1
  grep -oP '"version":\s*"\K[^"]+' "$file"
}
if ver=$(get_version package.json); then echo "v=$ver"; else echo "no file" >&2; fi
```

> **Follow-up trap:** "`return 300`?" — It wraps modulo 256 (44). Exit/return codes are 8-bit.

### Q13. What is command substitution vs process substitution?
**Level:** Basic

**Command substitution `$(cmd)` replaces itself with cmd's stdout as a string. Process substitution `<(cmd)` gives a file path (`/dev/fd/N`) that streams cmd's output, so commands that need files can consume it.**

```bash
today=$(date +%F)
diff <(kubectl get cm app -o yaml -n dev) <(kubectl get cm app -o yaml -n prod)
```

> **Follow-up trap:** "Backticks vs `$()`?" — `$()` nests cleanly and is more readable. Backticks are legacy.

### Q14. Redirections: `>`, `>>`, `2>`, `2>&1`, `&>`, `/dev/null`, `tee`.
**Level:** Basic

```bash
cmd > out.txt          # stdout overwrite
cmd >> out.txt         # append
cmd 2> err.txt         # stderr
cmd > all.log 2>&1     # both (order matters)
cmd &> all.log         # bash shorthand for both
cmd 2>/dev/null        # discard errors
cmd | tee -a run.log   # screen + file
echo "error" >&2       # write to stderr
```

**`>` redirects stdout, `2>` redirects stderr, `2>&1` points stderr to wherever stdout currently points, so it must come after `> file`.**

> **Follow-up trap:** "`sudo echo x > /etc/file` gives permission denied." — The redirection is done by **your** shell, not by sudo. Use `echo x | sudo tee /etc/file`.

### Q15. What is a here-doc and a here-string?
**Level:** Basic

**A here-doc feeds a multi-line block as stdin. Quoting the delimiter (`<<'EOF'`) disables expansion. `<<-` strips leading tabs. A here-string `<<<` feeds a single string.**

```bash
cat > /etc/myapp.conf <<EOF
host=${DB_HOST}
port=5432
EOF

ssh host bash <<'EOF'
echo "Runs remotely; \$HOME is the remote HOME: $HOME"
EOF

grep -c x <<< "$var"
kubectl apply -f - <<EOF
apiVersion: v1
kind: Namespace
metadata: { name: ${NS} }
EOF
```

> **Follow-up trap:** "Your remote here-doc expanded variables locally." — An unquoted `EOF` expands on the local side before sending. Use `<<'EOF'` for remote-side expansion.

### Q16. Arrays and associative arrays in bash.
**Level:** Basic

```bash
servers=(web1 web2 "db 1")
echo "${servers[0]}"; echo "${#servers[@]}"
for s in "${servers[@]}"; do echo "$s"; done
servers+=(web3)

declare -A port=([web]=80 [db]=5432)
port[cache]=6379
for k in "${!port[@]}"; do echo "$k=${port[$k]}"; done
mapfile -t lines < file.txt     # read file into array
```

**Indexed arrays use `()`. Associative arrays need `declare -A` (bash 4+). Always iterate with `"${arr[@]}"`.**

> **Follow-up trap:** "Associative arrays fail on macOS." — macOS ships bash 3.2 (GPLv2). Install a newer bash or avoid them.

### Q17. Parameter expansion tricks?
**Level:** Basic

```bash
${var:-default}     # use default if unset/empty
${var:=default}     # assign default
${var:?must be set} # error and exit if unset/empty
${var:+alt}         # alt if set
${#var}             # length
${file%.tar.gz}     # strip shortest suffix -> name
${path##*/}         # basename
${path%/*}          # dirname
${var/old/new}      # replace first; ${var//old/new} all
${var^^} ${var,,}   # upper / lower
${var:0:7}          # substring (e.g. short SHA)
```

**Parameter expansion does defaults, validation, trimming and substitution without spawning external processes.**

> **Follow-up trap:** "`:-` vs `-`?" — `${var-default}` applies only if unset. `${var:-default}` also applies if set but empty.

### Q18. What does `trap` do?
**Level:** Basic

**`trap` runs a command when the shell receives a signal or pseudo-signal (`EXIT`, `ERR`, `INT`, `TERM`). It's used for cleanup and error reporting.**

```bash
tmpdir=$(mktemp -d)
cleanup() { rm -rf "$tmpdir"; }
trap cleanup EXIT
trap 'echo "Error on line $LINENO: $BASH_COMMAND" >&2' ERR
trap 'echo "interrupted"; exit 130' INT TERM
```

> **Follow-up trap:** "Does an EXIT trap run on SIGKILL?" — No. Nothing can catch SIGKILL.

### Q19. How do you debug a bash script?
**Level:** Basic

**Use `bash -x script.sh` or `set -x` to trace each command after expansion. Use `bash -n` for syntax checking and **ShellCheck** for static analysis of common bugs.**

```bash
export PS4='+ ${BASH_SOURCE}:${LINENO}:${FUNCNAME[0]:-main}: '
set -x; ...; set +x
shellcheck deploy.sh
```

> **Follow-up trap:** "`set -x` in CI leaks secrets." — It prints expanded variables. Turn tracing off around secret handling (`set +x`), and rely on masked secrets in the CI.

### Q20. How do you schedule a script with cron safely?
**Level:** Basic

**Use absolute paths, set PATH and the environment explicitly, redirect output to a log, prevent overlapping runs with `flock`, and make the script idempotent.**

```cron
SHELL=/bin/bash
PATH=/usr/local/bin:/usr/bin:/bin
MAILTO=""
*/10 * * * * flock -n /var/lock/cleanup.lock /opt/scripts/cleanup.sh >> /var/log/cleanup.log 2>&1
```

> **Follow-up trap:** "`date +%F` in a crontab line breaks." — `%` is a newline in crontab and must be escaped `\%`. Put logic in a script instead.

---

## Intermediate — Bash

### Q21. `source script.sh` vs `./script.sh`?
**Level:** Intermediate

**`source` (or `.`) runs the file in the **current** shell, so variables, functions and `cd` persist. `./script.sh` runs in a child process, so changes vanish when it exits.**

> **Follow-up trap:** "Why does `exit` in a sourced file close your terminal?" — It exits the current shell. Use `return` in sourced files.

### Q22. Subshells — what creates them, and why care?
**Level:** Intermediate

**`( ... )`, pipelines (each side), `$(...)` and `&` background jobs run in subshells. Variable changes inside don't propagate back.**

```bash
(cd /tmp && do_stuff)   # cwd unaffected after
{ cmd1; cmd2; } > log   # group in current shell (note spaces and ;)
```

> **Follow-up trap:** "`count=0; cat f | while read l; do ((count++)); done; echo $count` prints 0." — See Q11: the loop ran in a subshell.

### Q23. How do you parse command-line options in bash?
**Level:** Intermediate

**Use `getopts` for short options (built-in, POSIX), or a `while case` loop over `$1` with `shift` for long options.**

```bash
usage() { echo "Usage: $0 -e <env> [-n] [--tag TAG]" >&2; exit 2; }
DRY_RUN=false; TAG=latest; ENV=""
while [[ $# -gt 0 ]]; do
  case "$1" in
    -e|--env) ENV="$2"; shift 2 ;;
    -n|--dry-run) DRY_RUN=true; shift ;;
    --tag) TAG="$2"; shift 2 ;;
    -h|--help) usage ;;
    *) echo "Unknown option $1" >&2; usage ;;
  esac
done
[[ -n $ENV ]] || usage
```

> **Follow-up trap:** "`getopt` vs `getopts`?" — `getopts` is a bash builtin (short options only). `getopt` (util-linux) supports long options but isn't portable to macOS/BSD.

### Q24. How do you run commands in parallel and wait for them?
**Level:** Intermediate

```bash
pids=()
for h in web1 web2 web3; do
  ssh "$h" 'sudo systemctl restart app' & pids+=($!)
done
fail=0
for p in "${pids[@]}"; do wait "$p" || fail=1; done
exit $fail

# or bounded concurrency:
xargs -P 4 -I{} ssh {} uptime < hosts.txt
parallel -j 8 ./process.sh ::: *.csv
```

**Background with `&`, collect PIDs with `$!`, and `wait <pid>` to get each exit code. `xargs -P` or GNU parallel bound the concurrency.**

> **Follow-up trap:** "Plain `wait` with no args — what exit code?" — 0, regardless of child failures (in most bash versions). Wait on each PID to catch failures.

### Q25. How do you implement retries with backoff in bash?
**Level:** Intermediate

```bash
retry() {
  local max=$1 delay=$2; shift 2
  local n=1
  until "$@"; do
    if (( n >= max )); then echo "Failed after $n attempts: $*" >&2; return 1; fi
    echo "Attempt $n failed; retrying in ${delay}s" >&2
    sleep "$delay"; ((n++)); delay=$((delay * 2))
  done
}
retry 5 2 curl -sf https://api.example.com/health
```

**Loop `until` the command succeeds, cap the attempts, and double the delay each time. Pass the command as `"$@"` so arguments are preserved.**

> **Follow-up trap:** "Why add jitter?" — So that many clients retrying at the same moment don't stampede the recovering service. Add `$((RANDOM % 3))` to the delay.

### Q26. How do you make a script idempotent?
**Level:** Intermediate

**Check state before changing it, so running twice gives the same result: `mkdir -p`, `grep -q || echo >>`, `id user || useradd`, `ln -sfn`, `kubectl apply` (declarative), and "create if not exists" API calls.**

```bash
grep -qxF 'vm.swappiness = 10' /etc/sysctl.d/99.conf || echo 'vm.swappiness = 10' >> /etc/sysctl.d/99.conf
id deploy &>/dev/null || useradd -m deploy
```

> **Follow-up trap:** "Why does idempotency matter in CI/CD?" — Pipelines get retried after partial failures. Non-idempotent steps (append to a file, create a duplicate resource) break on the rerun.

### Q27. How do you safely create temp files?
**Level:** Intermediate

**Use `mktemp` for unique, securely-permissioned files, and clean up with `trap ... EXIT`.**

```bash
tmp=$(mktemp) ; trap 'rm -f "$tmp"' EXIT
```

> **Follow-up trap:** "Why not `/tmp/myscript.tmp`?" — Collisions between concurrent runs, plus symlink attacks in world-writable `/tmp`.

### Q28. How do you read secrets in scripts without leaking them?
**Level:** Intermediate

**Pull them at runtime from a secret store (Vault, AWS Secrets Manager, Azure Key Vault) or CI secret variables. Never hardcode or echo them, keep them out of command-line args (visible in `ps` and `/proc/*/cmdline`), and disable `set -x` around them.**

```bash
DB_PASS=$(aws secretsmanager get-secret-value --secret-id prod/db --query SecretString --output text | jq -r .password)
mysql --defaults-extra-file=<(printf '[client]\npassword=%s\n' "$DB_PASS") -u app
```

> **Follow-up trap:** "`curl -u user:$TOKEN` — what's wrong?" — The token shows up in the process list and possibly shell history. Use `-H @headerfile`, `--netrc-file`, or env/config files.

### Q29. How do you process JSON in bash?
**Level:** Intermediate

**Use `jq`. Don't grep or sed JSON.**

```bash
aws ec2 describe-instances --filters Name=instance-state-name,Values=running \
 | jq -r '.Reservations[].Instances[] | [.InstanceId, (.Tags[]? | select(.Key=="Name") | .Value)] | @tsv'
kubectl get pods -A -o json | jq -r '.items[] | select(.status.phase!="Running") | "\(.metadata.namespace)/\(.metadata.name)"'
jq '.replicas = 3' values.json > tmp && mv tmp values.json
yq '.image.tag = "1.4.2"' -i values.yaml     # YAML equivalent (mikefarah/yq)
```

> **Follow-up trap:** "`jq` output has quotes." — Use `-r` for raw strings.

### Q30. How do you check that required commands and variables exist at the start of a script?
**Level:** Intermediate

```bash
for cmd in kubectl jq aws; do
  command -v "$cmd" >/dev/null || { echo "Missing: $cmd" >&2; exit 127; }
done
: "${CLUSTER_NAME:?CLUSTER_NAME must be set}"
```

**Validate preconditions up front ("fail fast"): use `command -v` for tools and `${VAR:?}` for required environment.**

> **Follow-up trap:** "`which` vs `command -v`?" — `command -v` is a POSIX builtin and recognises builtins, functions and aliases. `which` is an external binary with inconsistent behaviour across systems.

### Q31. What is `xargs` and when do you need `-0`?
**Level:** Intermediate

**`xargs` builds command lines from stdin. `-0` (paired with `find -print0`) splits on NUL so filenames with spaces or newlines are safe. `-n` limits args per command, `-P` runs in parallel, `-I{}` substitutes.**

```bash
find . -name '*.log' -print0 | xargs -0 -r gzip
```

> **Follow-up trap:** "`-r`?" — It doesn't run the command if input is empty (GNU). Otherwise `gzip` would run with no args.

### Q32. How do you log properly from a bash script?
**Level:** Intermediate

```bash
log() { printf '%s [%s] %s\n' "$(date -u +%FT%TZ)" "$1" "${*:2}" >&2; }
log INFO "Starting deploy to $ENV"
log ERROR "Health check failed"
exec > >(tee -a /var/log/deploy.log) 2>&1    # mirror all output to a file
logger -t deploy "done"                      # to syslog/journald
```

**Use timestamped, levelled messages to stderr (stdout stays clean for data), optionally tee'd to a file or sent to syslog via `logger`.**

> **Follow-up trap:** "Why log to stderr?" — So a function's stdout can be captured (`x=$(fn)`) without log lines polluting the value.

### Q33. How do you compare versions in bash?
**Level:** Intermediate

```bash
version_ge() { [[ "$(printf '%s\n' "$2" "$1" | sort -V | head -n1)" == "$2" ]]; }
version_ge "1.29.3" "1.28.0" && echo ok
```

**Use `sort -V` (natural version sort). String comparison gets `1.10 < 1.9` wrong.**

> **Follow-up trap:** "Pre-release tags like `1.2.0-rc1`?" — `sort -V` doesn't follow SemVer precedence. Use a real SemVer library for release logic.

### Q34. `exec` in scripts — two uses?
**Level:** Intermediate

**1) `exec cmd` replaces the shell with cmd (same PID). That's essential in Docker entrypoint scripts so the app becomes PID 1 and receives signals. 2) `exec >file 2>&1` redirects all later output of the script.**

```bash
#!/bin/sh
# docker-entrypoint.sh
set -e
envsubst < /tpl/config.tmpl > /app/config.yml
exec "$@"            # app replaces shell, receives SIGTERM directly
```

> **Follow-up trap:** "Without `exec`, what happens on `docker stop`?" — The shell is PID 1 and doesn't forward SIGTERM. After 10s Docker sends SIGKILL, so there's no graceful shutdown.

### Q35. How would you make a bash script portable (POSIX sh)?
**Level:** Intermediate

**Avoid bashisms: use `[ ]` not `[[ ]]`, no arrays, `$(( ))` is fine, `=` not `==`, `printf` not `echo -e`, no `function` keyword or `local` (widely supported, but not POSIX). Test with `dash` and `shellcheck -s sh`.**

> **Follow-up trap:** "Why would you care in DevOps?" — Alpine and distroless-ish images often lack bash. BusyBox `sh` is all there is.

### Q36. How do you handle errors with line numbers and a stack trace?
**Level:** Intermediate

```bash
set -Eeuo pipefail
on_err() {
  local rc=$?
  echo "ERROR rc=$rc at ${BASH_SOURCE[1]}:${BASH_LINENO[0]}: ${BASH_COMMAND}" >&2
  for ((i=1; i<${#FUNCNAME[@]}; i++)); do echo "  at ${FUNCNAME[$i]} (${BASH_SOURCE[$i]}:${BASH_LINENO[$((i-1))]})" >&2; done
  exit "$rc"
}
trap on_err ERR
```

**Combine `set -E` (so the ERR trap is inherited) with an ERR trap that prints `BASH_COMMAND`, `LINENO` and the `FUNCNAME` stack.**

> **Follow-up trap:** "ERR trap not firing inside functions?" — You forgot `-E` (errtrace).

---

## Python for DevOps

### Q37. Why use Python over Bash, and when?
**Level:** Basic

**Use Bash for gluing commands, short file and process tasks, and container entrypoints. Switch to Python when logic grows: data structures, JSON/YAML/API work, error handling, testing, cloud SDKs (boto3, Azure SDK), concurrency, or anything over about 100 lines.**

> **Follow-up trap:** "Is Python always available on servers and images?" — No. Minimal and distroless images don't have it. Ship a container or a single binary (Go) for tooling if needed.

### Q38. What is a virtual environment and why use it?
**Level:** Basic

**A venv is an isolated Python environment with its own interpreter link and site-packages. It avoids dependency conflicts between projects and with system Python (which distros now protect, PEP 668 "externally-managed-environment").**

```bash
python3 -m venv .venv
source .venv/bin/activate      # Windows: .venv\Scripts\activate
pip install -r requirements.txt
pip freeze > requirements.txt
# modern: uv venv && uv pip install -r requirements.txt  (fast); or poetry / pipx for CLIs
```

> **Follow-up trap:** "`pip install` fails with 'externally-managed-environment' on Ubuntu 24.04." — PEP 668 blocks system-wide pip installs. Use a venv, `pipx` for CLI tools, or apt packages. Don't use `--break-system-packages` on servers.

### Q39. How do you pin dependencies reproducibly?
**Level:** Basic

**Pin exact versions with hashes (lock files: `pip-compile --generate-hashes`, `uv lock`, `poetry.lock`). Install from the lock in CI and Docker, and update via automated PRs (Dependabot/Renovate).**

> **Follow-up trap:** "`requests>=2` in requirements — problem?" — Non-reproducible builds. A new major/minor version can break you silently. Supply-chain risk too.

### Q40. How do you run shell commands from Python safely?
**Level:** Intermediate

**Use `subprocess.run()` with a **list** of args (no `shell=True`), `check=True` to raise on failure, `capture_output=True, text=True` to read output, and a `timeout`.**

```python
import subprocess

result = subprocess.run(
    ["kubectl", "get", "pods", "-n", "prod", "-o", "json"],
    capture_output=True, text=True, check=True, timeout=30,
)
print(result.stdout)
```

```python
try:
    subprocess.run(["systemctl", "restart", "app"], check=True, timeout=60)
except subprocess.CalledProcessError as e:
    print(f"failed rc={e.returncode} stderr={e.stderr}")
except subprocess.TimeoutExpired:
    print("timed out")
```

> **Follow-up trap:** "Why avoid `shell=True` and `os.system`?" — Shell injection: `subprocess.run(f"ls {user_input}", shell=True)` with input `; rm -rf /` runs that command. `os.system` also gives you no output capture and poor error handling.

### Q41. How do you make HTTP calls with retries and timeouts in Python?
**Level:** Intermediate

**Use `requests` with an explicit `timeout` (the default is none, so it can hang forever), `raise_for_status()`, and a `Session` with urllib3 `Retry` for transient errors.**

```python
import requests
from requests.adapters import HTTPAdapter
from urllib3.util.retry import Retry

session = requests.Session()
retry = Retry(total=5, backoff_factor=1, status_forcelist=[429, 500, 502, 503, 504],
              allowed_methods=["GET", "PUT", "DELETE"])
session.mount("https://", HTTPAdapter(max_retries=retry))

resp = session.get("https://api.example.com/v1/status",
                   headers={"Authorization": f"Bearer {token}"}, timeout=(3, 10))
resp.raise_for_status()
data = resp.json()
```

> **Follow-up trap:** "Why isn't POST in `allowed_methods`?" — It isn't idempotent. Retrying can duplicate side effects.

### Q42. What is boto3? Client vs resource vs paginator?
**Level:** Intermediate

**boto3 is the AWS SDK for Python. A **client** is a low-level 1:1 mapping of API calls returning dicts. A **resource** is a higher-level object API (feature-frozen, so new code should prefer clients). **Paginators** handle `NextToken` loops automatically.**

```python
import boto3

ec2 = boto3.client("ec2", region_name="us-east-1")
paginator = ec2.get_paginator("describe_instances")
for page in paginator.paginate(Filters=[{"Name": "instance-state-name", "Values": ["running"]}]):
    for r in page["Reservations"]:
        for i in r["Instances"]:
            name = next((t["Value"] for t in i.get("Tags", []) if t["Key"] == "Name"), "-")
            print(i["InstanceId"], i["InstanceType"], name)
```

> **Follow-up trap:** "Your script only finds 50 of 400 resources." — You didn't paginate. Most list/describe APIs return pages.

### Q43. How does boto3 find credentials? What should CI use?
**Level:** Intermediate

**Credential chain order: explicit params → env vars (`AWS_ACCESS_KEY_ID`...) → web identity token (OIDC, `AWS_WEB_IDENTITY_TOKEN_FILE`, used by EKS IRSA) → shared credentials/config files and SSO profiles → container credentials (ECS task role, EKS Pod Identity) → EC2 instance metadata (IMDS) role.**

In CI use **OIDC federation** (GitHub Actions `aws-actions/configure-aws-credentials` with `role-to-assume`) for short-lived credentials, with no static keys stored anywhere.

> **Follow-up trap:** "The script works locally but uses the wrong account in CI." — An env var or profile higher in the chain overrides. Print `boto3.client('sts').get_caller_identity()` at start.

### Q44. How do you handle AWS API errors and throttling in boto3?
**Level:** Intermediate

```python
import boto3
from botocore.config import Config
from botocore.exceptions import ClientError

cfg = Config(retries={"max_attempts": 10, "mode": "adaptive"})
s3 = boto3.client("s3", config=cfg)
try:
    s3.head_object(Bucket="my-bucket", Key="data.csv")
except ClientError as e:
    code = e.response["Error"]["Code"]
    if code in ("404", "NoSuchKey"):
        print("missing")
    elif code in ("403", "AccessDenied"):
        raise SystemExit("permission denied - check IAM policy")
    else:
        raise
```

**Catch `botocore.exceptions.ClientError` and branch on `Error.Code`. Configure `standard` or `adaptive` retry mode for throttling.**

> **Follow-up trap:** "Use waiters instead of `sleep` loops." — For example `ec2.get_waiter("instance_running").wait(InstanceIds=[...])`.

### Q45. Azure SDK for Python equivalent?
**Level:** Intermediate

**Use `azure-identity`'s `DefaultAzureCredential` (env → workload identity → managed identity → Azure CLI login...) plus a management or data-plane client.**

```python
from azure.identity import DefaultAzureCredential
from azure.mgmt.compute import ComputeManagementClient

cred = DefaultAzureCredential()
compute = ComputeManagementClient(cred, subscription_id)
for vm in compute.virtual_machines.list_all():
    print(vm.name, vm.location)
```

> **Follow-up trap:** "Why `DefaultAzureCredential`?" — The same code works on a laptop (CLI login), in AKS (workload identity) and on a VM (managed identity) with no secrets.

### Q46. How do you parse JSON and YAML in Python?
**Level:** Intermediate

```python
import json, yaml   # pip install pyyaml

with open("config.json") as f:
    cfg = json.load(f)
print(json.dumps(cfg, indent=2))

with open("values.yaml") as f:
    values = yaml.safe_load(f)
values["image"]["tag"] = "1.4.2"
with open("values.yaml", "w") as f:
    yaml.safe_dump(values, f, sort_keys=False)

# multi-document K8s manifests
with open("all.yaml") as f:
    for doc in yaml.safe_load_all(f):
        if doc: print(doc["kind"], doc["metadata"]["name"])
```

**`json.load/dumps` for JSON. `yaml.safe_load`/`safe_dump` for YAML. Use `safe_load_all` for multi-doc manifests.**

> **Follow-up trap:** "Why `safe_load` not `load`?" — `yaml.load` with the full loader can construct arbitrary Python objects (code execution). Also, PyYAML drops comments on round-trip; use `ruamel.yaml` to preserve them.

### Q47. Exception handling best practices in Python scripts?
**Level:** Intermediate

**Catch specific exceptions, add context, log, and exit non-zero so CI notices. Use `finally` / context managers for cleanup. Never use a bare `except:` that swallows errors.**

```python
import logging, sys
logging.basicConfig(level=logging.INFO, format="%(asctime)s %(levelname)s %(message)s")
log = logging.getLogger(__name__)

def main() -> int:
    try:
        deploy()
    except FileNotFoundError as e:
        log.error("config missing: %s", e); return 2
    except Exception:
        log.exception("unexpected failure"); return 1
    return 0

if __name__ == "__main__":
    sys.exit(main())
```

> **Follow-up trap:** "Script prints the traceback but CI shows green." — You caught the exception and exited 0. Exit codes are the contract with CI.

### Q48. What is `if __name__ == "__main__":` for?
**Level:** Basic

**Code under it runs only when the file is executed directly, not when it's imported. That makes functions reusable and testable.**

> **Follow-up trap:** "How would you unit-test a script that calls AWS?" — Structure it as functions and mock with `moto` (AWS mocks) or `unittest.mock`/`botocore.stub.Stubber`.

### Q49. How do you build a CLI in Python?
**Level:** Intermediate

```python
import argparse
p = argparse.ArgumentParser(description="Scale a deployment")
p.add_argument("deployment")
p.add_argument("-n", "--namespace", default="default")
p.add_argument("-r", "--replicas", type=int, required=True)
p.add_argument("--dry-run", action="store_true")
args = p.parse_args()
```

**Use `argparse` (stdlib) for typed args, defaults, help and validation. Click or Typer suit larger CLIs.**

> **Follow-up trap:** "Config precedence?" — CLI flag > env var > config file > default. Implement it explicitly.

### Q50. How do you do concurrency in Python for I/O-bound DevOps tasks?
**Level:** Advanced

**Use `concurrent.futures.ThreadPoolExecutor` for I/O-bound work (API calls, SSH). The GIL is released during I/O. Use `ProcessPoolExecutor` for CPU-bound work, and `asyncio` with aiohttp for very high concurrency.**

```python
from concurrent.futures import ThreadPoolExecutor, as_completed
import requests

urls = ["https://a.example.com/health", "https://b.example.com/health"]
def check(u):
    try:
        return u, requests.get(u, timeout=5).status_code
    except requests.RequestException as e:
        return u, str(e)

with ThreadPoolExecutor(max_workers=20) as ex:
    for fut in as_completed(ex.submit(check, u) for u in urls):
        print(*fut.result())
```

> **Follow-up trap:** "Is boto3 thread-safe?" — Clients are generally thread-safe. **Sessions and resources are not.** Create one client per thread or share one client, never one session across threads.

### Q51. How do you read environment variables and config securely in Python?
**Level:** Intermediate

```python
import os
db_host = os.environ["DB_HOST"]                 # KeyError if missing: fail fast
log_level = os.getenv("LOG_LEVEL", "INFO")
```

**Use `os.environ[...]` for required values (fail fast) and `os.getenv` with defaults for optional ones. Load secrets from a secret manager at runtime, and never log them.**

> **Follow-up trap:** "`.env` files?" — Fine for local development (python-dotenv), but never commit them. In K8s use Secrets via External Secrets / CSI driver.

### Q52. pathlib, shutil and glob for file operations?
**Level:** Intermediate

```python
from pathlib import Path
import shutil, time

logs = Path("/var/log/myapp")
cutoff = time.time() - 7 * 86400
for p in logs.glob("*.log*"):
    if p.is_file() and p.stat().st_mtime < cutoff:
        p.unlink()
shutil.copy2("a.conf", "/etc/app/a.conf")
total, used, free = shutil.disk_usage("/")
```

**`pathlib` gives object-oriented paths, `shutil` handles copy/move/disk usage, and `Path.glob`/`rglob` matches files.**

> **Follow-up trap:** "`os.path` vs pathlib?" — Both work. pathlib is the modern, cross-platform, readable choice.

---

## Advanced / Tricky

### Q53. What's wrong with this?  `for f in $(ls *.txt); do rm $f; done`
**Level:** Advanced

**It parses `ls` output (breaks on spaces, newlines and special chars), leaves variables unquoted, and fails oddly when nothing matches (the literal `*.txt` is passed).**

```bash
shopt -s nullglob
for f in *.txt; do rm -- "$f"; done
```

`--` protects against filenames starting with `-`.

> **Follow-up trap:** "What does `nullglob` change?" — An unmatched glob expands to nothing instead of the literal pattern.

### Q54. Why might `cmd | grep x` with `pipefail` fail unexpectedly?
**Level:** Advanced

**`grep` returns 1 when it finds no match. Under `pipefail` and `set -e`, that kills the script. Also, `cmd | head -1` can make `cmd` die of SIGPIPE (exit 141), which pipefail then reports.**

```bash
count=$(grep -c ERROR app.log || true)
```

> **Follow-up trap:** Know which commands use non-zero for "nothing found" (grep, diff returning 1 on differences) and handle that explicitly.

### Q55. How do you prevent two instances of a script running at once?
**Level:** Advanced

```bash
exec 200>/var/lock/backup.lock
flock -n 200 || { echo "already running" >&2; exit 1; }
# ... critical section; lock auto-released when the script exits
```

**Use `flock` on a lock file descriptor. It's atomic and auto-released if the process dies, unlike PID files, which go stale.**

> **Follow-up trap:** "Across multiple servers?" — Local flock doesn't help. Use a distributed lock (DynamoDB conditional write, Redis `SET NX PX`, a K8s Lease, or a CronJob with `concurrencyPolicy: Forbid`).

### Q56. Bash vs Python: how do you handle a 10 GB log file efficiently?
**Level:** Advanced

**Stream it, don't load it into memory. In bash, `awk`/`grep` streams (`LC_ALL=C grep` is much faster). In Python, iterate the file object line by line (it's buffered), or use generators. For gzip, use `zcat`/`gzip.open`.**

```python
import gzip, collections
counts = collections.Counter()
with gzip.open("access.log.gz", "rt", errors="replace") as f:
    for line in f:
        parts = line.split()
        if len(parts) > 8: counts[parts[8]] += 1
print(counts.most_common())
```

> **Follow-up trap:** "`f.read().splitlines()` on 10 GB?" — It loads everything into memory, so expect a MemoryError or OOM kill.

### Q57. What's the danger in `rm -rf "$DIR/"*` and how do you guard it?
**Level:** Advanced

**If `$DIR` is empty or unset, it becomes `rm -rf /*`. Guard with `set -u` and `${DIR:?}`, and validate the path.**

```bash
rm -rf -- "${DIR:?DIR is not set}/"*
[[ $DIR == /opt/app/releases/* ]] || { echo "refusing to delete $DIR"; exit 1; }
```

> **Follow-up trap:** That's why `${var:?}` is the standard guard in destructive commands.

### Q58. How do you test shell scripts?
**Level:** Advanced

**Run ShellCheck for static analysis, use `bats-core` for unit tests, run scripts in CI in a container matching the target environment, and use dry-run flags for destructive operations.**

```bash
# test/deploy.bats
@test "fails without ENV" {
  run ./deploy.sh
  [ "$status" -eq 2 ]
  [[ "$output" == *"Usage"* ]]
}
```

> **Follow-up trap:** "Where should non-trivial logic live?" — If it needs extensive tests, rewrite it in Python or Go.

---

## Write-a-Script Questions (with full solutions)

### Q59. Write a script that alerts when any filesystem crosses a usage threshold.
**Level:** Intermediate

**Parse `df` in POSIX format, compare the use% per mount against a threshold, and alert (log, mail or webhook) with a non-zero exit code so monitoring/cron notices.**

```bash
#!/usr/bin/env bash
# disk_alert.sh - usage: disk_alert.sh [threshold_percent] ; env SLACK_WEBHOOK optional
set -euo pipefail

THRESHOLD="${1:-80}"
HOST="$(hostname -f 2>/dev/null || hostname)"
alerts=()

# -P: POSIX output (one line per fs), -x: exclude pseudo filesystems
while read -r fs size used avail pct mount; do
  usage="${pct%\%}"
  if (( usage >= THRESHOLD )); then
    alerts+=("${mount} (${fs}) at ${usage}%")
  fi
done < <(df -P -x tmpfs -x devtmpfs -x overlay -x squashfs | tail -n +2)

if (( ${#alerts[@]} > 0 )); then
  msg="[DISK ALERT] ${HOST}: $(IFS=', '; echo "${alerts[*]}")"
  echo "$msg" >&2
  logger -t disk_alert "$msg" || true
  if [[ -n "${SLACK_WEBHOOK:-}" ]]; then
    curl -sS -m 10 -X POST -H 'Content-Type: application/json' \
      --data "$(jq -nc --arg t "$msg" '{text:$t}')" "$SLACK_WEBHOOK" >/dev/null || true
  fi
  exit 1
fi
echo "All filesystems below ${THRESHOLD}%"
```

> **Follow-up trap:** "What about inodes?" — Add a second pass with `df -Pi`. And in production, prefer Prometheus `node_filesystem_avail_bytes` with `predict_linear` alerts over cron scripts.

### Q60. Write a script that parses an nginx access log: top 10 IPs, status code counts, and 5xx rate.
**Level:** Intermediate

**Use awk in a single streaming pass to aggregate counters, then sort the results.**

```bash
#!/usr/bin/env bash
# log_report.sh <access.log>   (combined log format)
set -euo pipefail
LOG="${1:?usage: $0 access.log}"
[[ -r $LOG ]] || { echo "cannot read $LOG" >&2; exit 2; }

echo "== Top 10 client IPs =="
awk '{print $1}' "$LOG" | sort | uniq -c | sort -rn | head -10

echo "== Status codes =="
awk '{print $9}' "$LOG" | grep -E '^[0-9]{3}$' | sort | uniq -c | sort -rn

echo "== 5xx rate =="
awk '$9 ~ /^[0-9]{3}$/ {total++; if ($9 >= 500) err++}
     END {if (total) printf "%d/%d requests = %.2f%%\n", err, total, 100*err/total; else print "no requests"}' "$LOG"

echo "== Top 5 paths returning 5xx =="
awk '$9 >= 500 && $9 < 600 {print $7}' "$LOG" | sort | uniq -c | sort -rn | head -5
```

> **Follow-up trap:** "The file is 20 GB and rotated/gzipped." — Use `zcat -f access.log*` piped into a single awk that does all the aggregation in one pass, and `LC_ALL=C` for speed. Long-term, ship logs to Loki/ELK/CloudWatch Insights instead.

### Q61. Write a script that rotates/cleans application files: compress logs older than 1 day, delete archives older than 30 days.
**Level:** Intermediate

```bash
#!/usr/bin/env bash
# rotate_logs.sh <dir> [keep_days]
set -euo pipefail
DIR="${1:?usage: $0 <log_dir> [keep_days]}"
KEEP_DAYS="${2:-30}"
[[ -d $DIR ]] || { echo "not a directory: $DIR" >&2; exit 2; }

exec 9>"/tmp/rotate_logs.$(echo "$DIR" | md5sum | cut -c1-8).lock"
flock -n 9 || { echo "already running for $DIR" >&2; exit 0; }

# 1) compress *.log not modified in >1 day and not currently open by a process
find "$DIR" -type f -name '*.log' -mtime +0 -print0 |
while IFS= read -r -d '' f; do
  if command -v fuser >/dev/null && fuser -s "$f" 2>/dev/null; then
    echo "skip (open): $f"; continue
  fi
  gzip -9 -- "$f" && echo "compressed: $f"
done

# 2) delete compressed archives older than KEEP_DAYS
find "$DIR" -type f -name '*.log.gz' -mtime +"$KEEP_DAYS" -print -delete

# 3) report
du -sh -- "$DIR"
```

**Compress old logs with `find -mtime`, skip files still open, delete expired archives, and lock so runs don't overlap.**

> **Follow-up trap:** "Why not just use logrotate?" — In most cases you should. This is for apps or directories logrotate doesn't manage, or containers without it.

### Q62. Write a script that checks a list of URLs and reports status and latency.
**Level:** Intermediate

```bash
#!/usr/bin/env bash
# url_check.sh urls.txt   (one URL per line; # comments allowed)
set -uo pipefail
FILE="${1:?usage: $0 urls.txt}"
fail=0
printf '%-50s %-6s %s\n' URL CODE TIME_S
while IFS= read -r url || [[ -n $url ]]; do
  [[ -z $url || $url == \#* ]] && continue
  out=$(curl -sS -o /dev/null -m 10 --retry 2 -w '%{http_code} %{time_total}' "$url" 2>/dev/null) || out="000 -"
  read -r code t <<<"$out"
  printf '%-50s %-6s %s\n' "$url" "$code" "$t"
  [[ $code =~ ^(2|3) ]] || fail=1
done < "$FILE"
exit $fail
```

**Use curl's `-w` for code and timing, a timeout so one dead endpoint can't hang the run, and a non-zero exit if any URL fails.**

> **Follow-up trap:** "Make it parallel?" — Use `xargs -P 10` with a per-URL function, or the Python ThreadPoolExecutor version (Q50).

### Q63. Write a script that finds and restarts a service if its health check fails (self-healing).
**Level:** Intermediate

```bash
#!/usr/bin/env bash
# heal.sh <systemd-unit> <health-url>
set -euo pipefail
UNIT="${1:?unit}"; URL="${2:?url}"
MAX_RESTARTS=3
STATE="/var/tmp/heal-${UNIT}.count"

if curl -sf -m 5 "$URL" >/dev/null; then
  rm -f "$STATE"; exit 0
fi

n=$(( $(cat "$STATE" 2>/dev/null || echo 0) + 1 ))
echo "$n" > "$STATE"
if (( n > MAX_RESTARTS )); then
  logger -t heal "$UNIT unhealthy, restart limit reached - paging"
  exit 2      # let alerting take over instead of restart-looping
fi
logger -t heal "$UNIT unhealthy (attempt $n), restarting"
systemctl restart "$UNIT"
sleep 10
curl -sf -m 5 "$URL" >/dev/null && { logger -t heal "$UNIT recovered"; rm -f "$STATE"; }
```

**Check health. On failure, restart with a cap on attempts, then escalate. Never restart-loop forever and hide a real problem.**

> **Follow-up trap:** "Isn't this what systemd/K8s already do?" — Yes: systemd `Restart=on-failure` with `StartLimitBurst`, K8s liveness probes. Scripts like this are for legacy hosts. And restarts treat symptoms, so the root cause still needs investigation.

### Q64. Write a Python script that finds unattached EBS volumes and old snapshots (cost cleanup), with dry-run.
**Level:** Advanced

```python
#!/usr/bin/env python3
"""Report (and optionally delete) unattached EBS volumes and snapshots older than N days."""
import argparse
import datetime as dt
import sys

import boto3
from botocore.exceptions import ClientError


def unattached_volumes(ec2):
    pages = ec2.get_paginator("describe_volumes").paginate(
        Filters=[{"Name": "status", "Values": ["available"]}])
    for page in pages:
        yield from page["Volumes"]


def old_snapshots(ec2, days):
    cutoff = dt.datetime.now(dt.timezone.utc) - dt.timedelta(days=days)
    for page in ec2.get_paginator("describe_snapshots").paginate(OwnerIds=["self"]):
        for s in page["Snapshots"]:
            if s["StartTime"] < cutoff:
                yield s


def main() -> int:
    p = argparse.ArgumentParser()
    p.add_argument("--region", required=True)
    p.add_argument("--days", type=int, default=90)
    p.add_argument("--delete", action="store_true", help="actually delete (default: dry run)")
    a = p.parse_args()

    ec2 = boto3.client("ec2", region_name=a.region)
    print("Caller:", boto3.client("sts").get_caller_identity()["Arn"])

    total_gb = 0
    for v in unattached_volumes(ec2):
        total_gb += v["Size"]
        tags = {t["Key"]: t["Value"] for t in v.get("Tags", [])}
        if tags.get("keep") == "true":
            continue
        print(f"VOLUME {v['VolumeId']} {v['Size']}GiB {v['VolumeType']} created {v['CreateTime']:%Y-%m-%d}")
        if a.delete:
            try:
                ec2.delete_volume(VolumeId=v["VolumeId"])
            except ClientError as e:
                print("  delete failed:", e.response["Error"]["Code"], file=sys.stderr)

    for s in old_snapshots(ec2, a.days):
        print(f"SNAPSHOT {s['SnapshotId']} {s['VolumeSize']}GiB {s['StartTime']:%Y-%m-%d} {s.get('Description','')[:50]}")
        if a.delete:
            try:
                ec2.delete_snapshot(SnapshotId=s["SnapshotId"])
            except ClientError as e:   # e.g. InvalidSnapshot.InUse by an AMI
                print("  delete failed:", e.response["Error"]["Code"], file=sys.stderr)

    print(f"Unattached volume capacity: {total_gb} GiB ({'DELETED' if a.delete else 'dry run'})")
    return 0


if __name__ == "__main__":
    sys.exit(main())
```

**Paginate, default to dry-run, respect a `keep` tag, handle per-item errors without aborting, and print the identity so you know which account you're touching.**

> **Follow-up trap:** "What could go wrong deleting snapshots?" — Snapshots backing registered AMIs (`InUse` error), snapshots required by AWS Backup retention or compliance, and cross-account shared ones. Prefer lifecycle policies (DLM / AWS Backup) over ad-hoc scripts.

### Q65. Write a Python script that checks TLS certificate expiry for a list of hosts.
**Level:** Intermediate

```python
#!/usr/bin/env python3
import datetime as dt
import socket
import ssl
import sys

HOSTS = sys.argv[1:] or ["example.com"]
WARN_DAYS = 21


def days_left(host: str, port: int = 443) -> int:
    ctx = ssl.create_default_context()
    with socket.create_connection((host, port), timeout=5) as sock:
        with ctx.wrap_socket(sock, server_hostname=host) as tls:   # SNI + hostname verification
            cert = tls.getpeercert()
    expires = dt.datetime.fromtimestamp(ssl.cert_time_to_seconds(cert["notAfter"]), dt.timezone.utc)
    return (expires - dt.datetime.now(dt.timezone.utc)).days


rc = 0
for h in HOSTS:
    try:
        d = days_left(h)
        status = "OK" if d > WARN_DAYS else "WARN"
        if d <= WARN_DAYS:
            rc = 1
        print(f"{status:5} {h:40} {d} days")
    except (ssl.SSLError, ssl.CertificateError, OSError) as e:
        rc = 2
        print(f"ERROR {h:40} {e}")
sys.exit(rc)
```

**Open a verified TLS connection with SNI, read `notAfter`, compute the days remaining, and exit non-zero on warnings or errors.**

> **Follow-up trap:** "A verification error — but you still want the expiry?" — Use an unverified context to read the cert, but report the verification failure separately. Never disable verification silently.

### Q66. Write a script that backs up a PostgreSQL database to S3 with retention.
**Level:** Advanced

```bash
#!/usr/bin/env bash
# pg_backup.sh  - env: PGHOST PGUSER PGDATABASE (password via ~/.pgpass or PGPASSWORD from secret store), S3_BUCKET
set -Eeuo pipefail
: "${PGDATABASE:?}" "${S3_BUCKET:?}"
RETENTION_DAYS="${RETENTION_DAYS:-14}"
ts=$(date -u +%Y%m%dT%H%M%SZ)
key="postgres/${PGDATABASE}/${PGDATABASE}-${ts}.dump"
tmp=$(mktemp -d); trap 'rm -rf "$tmp"' EXIT

log() { echo "$(date -u +%FT%TZ) $*" >&2; }

log "dumping $PGDATABASE"
pg_dump --format=custom --compress=9 --no-owner -f "$tmp/db.dump"
pg_restore --list "$tmp/db.dump" >/dev/null      # sanity check the archive is readable

log "uploading s3://$S3_BUCKET/$key"
aws s3 cp "$tmp/db.dump" "s3://$S3_BUCKET/$key" --sse aws:kms --only-show-errors

log "pruning backups older than $RETENTION_DAYS days"
cutoff=$(date -u -d "-${RETENTION_DAYS} days" +%Y-%m-%dT%H:%M:%S)
aws s3api list-objects-v2 --bucket "$S3_BUCKET" --prefix "postgres/${PGDATABASE}/" \
  --query "Contents[?LastModified<'${cutoff}'].Key" --output text |
tr '\t' '\n' | grep -v -e '^None$' -e '^$' |
while read -r old; do log "delete $old"; aws s3 rm "s3://$S3_BUCKET/$old" --only-show-errors; done

log "done"
```

**Dump in custom format, verify the archive, upload encrypted, prune by age, and clean up temp files on any exit.**

> **Follow-up trap:** "Is a backup you never restored a backup?" — No. Schedule restore tests. Also, retention is better done with an **S3 lifecycle rule** than script deletes, and managed DBs (RDS/Azure Flexible Server) already provide PITR. Use this for self-hosted Postgres or logical exports.

### Q67. Write a script that waits for a Kubernetes deployment rollout and rolls back on failure.
**Level:** Advanced

```bash
#!/usr/bin/env bash
# deploy.sh <namespace> <deployment> <container> <image>
set -Eeuo pipefail
NS="${1:?ns}"; DEP="${2:?deployment}"; CTR="${3:?container}"; IMG="${4:?image}"
TIMEOUT="${TIMEOUT:-300s}"

prev=$(kubectl -n "$NS" get deploy "$DEP" -o jsonpath="{.spec.template.spec.containers[?(@.name=='$CTR')].image}")
echo "Current: $prev -> New: $IMG"

kubectl -n "$NS" set image "deploy/$DEP" "$CTR=$IMG"
kubectl -n "$NS" annotate "deploy/$DEP" kubernetes.io/change-cause="deploy $IMG" --overwrite

if ! kubectl -n "$NS" rollout status "deploy/$DEP" --timeout="$TIMEOUT"; then
  echo "Rollout failed. Diagnostics:" >&2
  kubectl -n "$NS" get pods -l "app=$DEP" -o wide >&2 || true
  kubectl -n "$NS" get events --sort-by=.lastTimestamp | tail -20 >&2 || true
  echo "Rolling back to previous revision" >&2
  kubectl -n "$NS" rollout undo "deploy/$DEP"
  kubectl -n "$NS" rollout status "deploy/$DEP" --timeout="$TIMEOUT"
  exit 1
fi
echo "Rollout of $IMG succeeded"
```

**Record the previous image, update, wait on `rollout status` with a timeout, and on failure dump diagnostics and `rollout undo`.**

> **Follow-up trap:** "With ArgoCD/GitOps, would you do this?" — No. The imperative change would be reverted by sync (drift). In GitOps, roll back by reverting the Git commit, or use Argo Rollouts with analysis-based automatic abort.

### Q68. Write a Python script that summarises pods not in Running/Succeeded state across all namespaces.
**Level:** Intermediate

```python
#!/usr/bin/env python3
import json
import subprocess
import sys
from collections import Counter

out = subprocess.run(["kubectl", "get", "pods", "-A", "-o", "json"],
                     capture_output=True, text=True, check=True, timeout=60).stdout
pods = json.loads(out)["items"]

reasons = Counter()
bad = []
for p in pods:
    phase = p["status"].get("phase", "Unknown")
    ns, name = p["metadata"]["namespace"], p["metadata"]["name"]
    reason = phase
    for cs in p["status"].get("containerStatuses", []) or []:
        waiting = cs.get("state", {}).get("waiting")
        if waiting:
            reason = waiting.get("reason", phase)      # e.g. CrashLoopBackOff, ImagePullBackOff
        last = cs.get("lastState", {}).get("terminated")
        if last and last.get("reason") == "OOMKilled":
            reason = f"{reason} (last: OOMKilled)"
    ready = all(cs.get("ready") for cs in p["status"].get("containerStatuses", []) or [{}])
    if phase not in ("Running", "Succeeded") or (phase == "Running" and not ready):
        bad.append((ns, name, reason))
        reasons[reason] += 1

for ns, name, reason in sorted(bad):
    print(f"{ns:20} {name:50} {reason}")
print("\nSummary:", dict(reasons) or "all healthy")
sys.exit(1 if bad else 0)
```

**Get JSON from kubectl, look at container `waiting` reasons and `lastState` (not just phase, since a CrashLoopBackOff pod's phase is "Running"), aggregate, and exit non-zero if anything is unhealthy.**

> **Follow-up trap:** "Why not rely on `phase`?" — A CrashLoopBackOff pod shows phase `Running`. The real reason is in the container statuses.

### Q69. Write a script that finds the top 10 largest files and directories on a full disk, quickly.
**Level:** Intermediate

```bash
#!/usr/bin/env bash
# bigfiles.sh [path]  - stays on one filesystem, safe for /
set -euo pipefail
P="${1:-/}"
echo "== Filesystem =="; df -h "$P"; df -i "$P" | tail -1
echo "== Top dirs =="
du -xh --max-depth=2 "$P" 2>/dev/null | sort -rh | head -10
echo "== Top files (>100M) =="
find "$P" -xdev -type f -size +100M -printf '%s\t%p\n' 2>/dev/null | sort -rn | head -10 |
  awk -F'\t' '{printf "%8.1f MB  %s\n", $1/1048576, $2}'
echo "== Deleted but still open =="
lsof -nP +L1 2>/dev/null | awk 'NR==1 || /deleted/' | head -15 || true
```

**Stay on one filesystem (`-x`/`-xdev`), report dirs and files separately, and include deleted-but-open files, since they're a frequent cause of "df full but du doesn't add up".**

> **Follow-up trap:** "Space is held by a deleted file in a running process." — Truncate via `/proc/PID/fd/N` or restart that process (see the Linux file, Q46).

### Q70. Write a script that syncs secrets from AWS Secrets Manager into a Kubernetes Secret (idempotently).
**Level:** Advanced

```bash
#!/usr/bin/env bash
# sync_secret.sh <aws-secret-id> <k8s-namespace> <k8s-secret-name>
set -Eeuo pipefail
SID="${1:?secret id}"; NS="${2:?namespace}"; NAME="${3:?secret name}"
command -v jq >/dev/null && command -v kubectl >/dev/null || { echo "need jq and kubectl" >&2; exit 127; }

json=$(aws secretsmanager get-secret-value --secret-id "$SID" --query SecretString --output text)
echo "$json" | jq -e 'type=="object"' >/dev/null || { echo "secret is not a JSON object" >&2; exit 2; }

args=()
while IFS= read -r k; do
  args+=("--from-literal=${k}=$(jq -r --arg k "$k" '.[$k]' <<<"$json")")
done < <(jq -r 'keys[]' <<<"$json")

# create-or-update without ever writing the secret to disk or logs
kubectl create secret generic "$NAME" -n "$NS" "${args[@]}" --dry-run=client -o yaml \
  | kubectl apply -f - >/dev/null
echo "synced $SID -> $NS/$NAME ($(jq -r 'keys|length' <<<"$json") keys)"
```

**Fetch, validate, render with `--dry-run=client -o yaml | kubectl apply -f -` (the idempotent create-or-update pattern), and never echo values.**

> **Follow-up trap:** "Production approach?" — Don't run a script. Use **External Secrets Operator** (or the Secrets Store CSI driver) with IRSA / EKS Pod Identity / Azure Workload Identity, so syncing and rotation are continuous and auditable. Also note `--from-literal` values appear in the local process args briefly. ESO avoids that entirely.
