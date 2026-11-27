# Docker — Interview Concepts

**How to use:** Read the **bold one-liner** for each question out loud first. That is your opening answer. Use the explanation to go deeper if the interviewer pushes. The **Follow-up trap** line is the question that usually comes next, so have an answer ready.

## Table of Contents

1. [Basics](#basics): Q1 to Q36 (containers vs VMs, images, layers, every Dockerfile instruction, volumes, networking, compose, exit codes)
2. [Intermediate](#intermediate): Q37 to Q69 (tags and digests, PID 1 and signals, namespaces and cgroups, OCI/containerd/runc, BuildKit and buildx, scanning, logging, rootless, Podman)
3. [Advanced / Tricky](#advanced--tricky): Q70 to Q87 (cache in CI, layer pitfalls, networking gotchas, socket mounting, DinD vs Kaniko, permissions, memory-aware runtimes, CLI cheat sheet)

---

## Basics

### Q1. What is a container, and how is it different from a virtual machine?
**Level:** Basic

**A container is an ordinary Linux process that the kernel isolates with namespaces and limits with cgroups, and it shares the host kernel. A VM runs a full guest OS, with its own kernel, on top of a hypervisor.**

| | Container | Virtual Machine |
|---|---|---|
| Isolation boundary | Kernel namespaces + cgroups + seccomp/AppArmor/SELinux | Hypervisor (hardware virtualization) |
| Kernel | Shared with the host | Own guest kernel |
| Startup | Milliseconds | Seconds to minutes |
| Size | MBs (app + userland libs) | GBs (full OS) |
| Density | Hundreds per host | Tens per host |
| Security isolation | Weaker (one kernel bug can mean escape) | Stronger |
| Runs a different OS kernel? | No. Linux containers need a Linux kernel (Docker Desktop runs a hidden Linux VM on Mac/Windows) | Yes |

Hybrids exist where isolation matters: **gVisor** (a user-space kernel), and **Kata Containers** and **Firecracker** microVMs (the OCI container interface on top of a lightweight VM). AWS Fargate and Lambda run on Firecracker.

> **Follow-up trap:** "Can you run a Windows container on a Linux host?" No. The container shares the host kernel, so Windows containers need a Windows kernel. Docker Desktop only seems to manage it by switching to a Windows container backend or by using a VM.

### Q2. What is the difference between an image and a container?
**Level:** Basic

**An image is a read-only, layered template: a filesystem plus metadata such as the CMD, ENV and exposed ports. A container is a running (or stopped) instance of that image, with a thin writable layer on top.**

- One image can back many containers at once. They all share the read-only layers.
- Think of it like class vs object, or program vs process.
- `docker ps -s` shows each container's writable layer size. "virtual" is the image plus the writable layer.

```bash
docker image ls              # images
docker ps -a                 # containers (running + stopped)
docker run --name web nginx  # creates a container from the nginx image
```

> **Follow-up trap:** "If I delete a container, do I lose data?" Yes, anything in its writable layer is gone. Data that must survive belongs in a volume. Removing a container does not remove its named volumes. Anonymous volumes are removed only with `docker rm -v` or when the container was started with `--rm`.

### Q3. Explain Docker's architecture. What happens when you run `docker run nginx`?
**Level:** Basic

**The `docker` CLI calls the Docker daemon (`dockerd`) over a REST API. dockerd hands the work to containerd, which manages images and the container lifecycle. containerd starts a shim, and the shim calls runc, which creates the namespaces and cgroups and then execs your process.**

The flow for `docker run nginx`:
1. The CLI sends `POST /containers/create` to dockerd through `/var/run/docker.sock`.
2. If the image is not local, dockerd/containerd pulls it from the registry (Docker Hub by default): manifest, then config, then layers (compressed tarballs, checked by digest).
3. The layers are unpacked into the snapshotter or storage driver (overlay2), and a writable layer is added on top.
4. Networking is set up: a veth pair, the `docker0` bridge, an IP from IPAM, and iptables/nftables rules for any `-p` ports.
5. containerd starts `containerd-shim-runc-v2`, which calls `runc create/start` with an OCI runtime bundle (`config.json` + rootfs).
6. runc sets up namespaces, cgroups, mounts, capabilities and seccomp, `exec`s the entrypoint, then exits. The shim stays as the parent so containerd or dockerd can restart without killing containers.

> **Follow-up trap:** "If dockerd crashes, do containers die?" Not when `"live-restore": true` is set in `daemon.json`. The shim keeps containers running independently of the daemon.

### Q4. What are image layers, and how does the union filesystem work?
**Level:** Basic

**Each filesystem-changing Dockerfile instruction (RUN, COPY, ADD) creates a read-only layer, a diff of files added, changed or deleted. A union filesystem (overlay2 on modern Linux) stacks those layers into a single merged view, and every container gets its own writable upper layer.**

overlay2 terms:
- `lowerdir`: the read-only image layers
- `upperdir`: the container's writable layer
- `merged`: what the process sees
- `workdir`: overlayfs internal scratch space

Layers are content-addressed by SHA256, so two images built `FROM node:22-slim` store the base layers only once on disk and pull them only once.

```bash
docker history --no-trunc myapp:1.0     # layer per instruction + size
docker image inspect myapp:1.0 --format '{{json .RootFS.Layers}}'
```

> **Follow-up trap:** "Do ENV, LABEL and EXPOSE create layers?" They create history entries and change the image config, but they add no filesystem layer (0 B). Only RUN, COPY and ADD add filesystem content.

### Q5. What is copy-on-write in containers?
**Level:** Basic

**When a container modifies a file that lives in a read-only image layer, the storage driver first copies the whole file up into the container's writable layer and then modifies the copy. The image is never changed.**

Implications:
- The first write to a large file (a 1 GB database file in the image, for example) copies the entire file up, which is slow and duplicates space.
- Deleting a lower-layer file creates a **whiteout** marker. The bytes still exist in the lower layer.
- Write-heavy workloads such as databases, logs and caches should use volumes, which bypass the storage driver.

> **Follow-up trap:** "Why is database performance bad inside a container?" Usually because the data directory is in the overlay writable layer instead of a volume.

### Q6. What is a Dockerfile, and what is the build context?
**Level:** Basic

**A Dockerfile is a text file of instructions that BuildKit executes to produce an image. The build context is the set of files (usually the directory passed to `docker build`) sent to the builder. COPY and ADD can only see files inside it.**

```bash
docker build -t myapp:1.0 .                # "." is the context
docker build -f docker/Dockerfile.prod .   # Dockerfile elsewhere, context still "."
docker build https://github.com/org/repo.git#main   # remote git context
```

- `COPY ../secrets.txt .` fails because you cannot reach outside the context.
- A huge context (node_modules, .git, datasets) slows builds, so use `.dockerignore`.
- BuildKit sends only the files that are actually referenced, and it does so incrementally. The legacy builder sent the whole context as a tarball up front.

> **Follow-up trap:** "Can I use multiple contexts?" Yes. With BuildKit: `docker buildx build --build-context shared=../shared .` and then `COPY --from=shared . /app/shared`.

### Q7. What does `FROM` do? What is `FROM scratch`?
**Level:** Basic

**`FROM` sets the base image for a build stage. Every stage starts with one. `FROM scratch` is an empty image with no shell, no libc and no files, used for fully static binaries (Go with `CGO_ENABLED=0`, Rust with musl).**

```dockerfile
# syntax=docker/dockerfile:1
FROM golang:1.25 AS build
WORKDIR /src
COPY . .
RUN CGO_ENABLED=0 go build -o /app ./cmd/server

FROM scratch
COPY --from=build /etc/ssl/certs/ca-certificates.crt /etc/ssl/certs/
COPY --from=build /app /app
USER 65532:65532
ENTRYPOINT ["/app"]
```

- `ARG` before `FROM` can parameterize the base: `ARG BASE=node:22-slim` then `FROM ${BASE}`.
- Pin by digest for reproducibility: `FROM node:22-slim@sha256:...`.
- `--platform=$BUILDPLATFORM` on FROM is used for cross-compiling in multi-arch builds.

> **Follow-up trap:** "Your scratch-based Go app fails on HTTPS calls. Why?" There are no CA certificates in scratch (copy them in as above). Also check for missing `/etc/passwd` if the code looks up users, and missing tzdata if it loads time zones.

### Q8. What does `RUN` do, and what is the difference between shell form and exec form?
**Level:** Basic

**`RUN` executes a command at build time and commits the result as a new layer. Shell form (`RUN apt-get install x`) runs through `/bin/sh -c`. Exec form (`RUN ["executable","arg"]`) runs the binary directly with no shell, so there is no variable expansion, no pipes and no `&&`.**

```dockerfile
RUN apt-get update && apt-get install -y --no-install-recommends curl \
    && rm -rf /var/lib/apt/lists/*         # same layer → cleanup actually saves space

RUN --mount=type=cache,target=/root/.cache/pip pip install -r requirements.txt   # BuildKit cache mount
```

Shell form vs exec form matters most for CMD and ENTRYPOINT (see Q9 and Q39), because of PID 1 and signal handling.

> **Follow-up trap:** "Why chain `apt-get update && apt-get install` in one RUN?" If `update` sits in its own cached layer, a later change to the install line reuses a stale package index, which leads to 404s or old packages.

### Q9. What is the difference between CMD, ENTRYPOINT and RUN?
**Level:** Basic

**RUN executes at build time and creates layers. ENTRYPOINT defines the executable that always runs when the container starts. CMD supplies default arguments (or a default command) that the user can easily override with `docker run image <args>`.**

| | When | Overridable with | Purpose |
|---|---|---|---|
| `RUN` | Build time | n/a | Install packages, compile |
| `ENTRYPOINT` | Container start | `docker run --entrypoint` only | The fixed executable |
| `CMD` | Container start | Any args after the image name | Default args / default command |

How they combine (exec form):

| | No ENTRYPOINT | `ENTRYPOINT ["python","app.py"]` |
|---|---|---|
| No CMD | error / inherits base CMD | `python app.py` |
| `CMD ["--port","8080"]` | `--port 8080` (tries to exec `--port`) | `python app.py --port 8080` |
| `docker run img --debug` | runs `--debug` | `python app.py --debug` |

Common pattern: `ENTRYPOINT` holds the binary or a wrapper script, and `CMD` holds the default flags.

```dockerfile
ENTRYPOINT ["/docker-entrypoint.sh"]
CMD ["nginx", "-g", "daemon off;"]
# entrypoint script ends with:  exec "$@"
```

> **Follow-up trap:** "What happens if ENTRYPOINT is in shell form?" `ENTRYPOINT python app.py` becomes `/bin/sh -c "python app.py"`. CMD and runtime args are **ignored**, sh becomes PID 1, and SIGTERM never reaches python. Docker sends SIGKILL after the 10-second grace period.

### Q10. How do you override ENTRYPOINT and CMD at runtime, and how does Kubernetes map them?
**Level:** Basic

**`docker run image args…` replaces CMD. `docker run --entrypoint /bin/sh image` replaces ENTRYPOINT (and clears CMD). In Kubernetes, `command:` overrides ENTRYPOINT and `args:` overrides CMD.**

```bash
docker run --rm --entrypoint sh -it myapp:1.0     # get a shell to debug
docker run --rm myapp:1.0 --log-level debug       # new CMD args
```

```yaml
containers:
- name: app
  image: myapp:1.0
  command: ["python", "app.py"]   # = ENTRYPOINT
  args: ["--port", "8080"]        # = CMD
```

> **Follow-up trap:** "If you set only `command:` in Kubernetes, is the image's CMD still used?" No. Setting `command` makes the image's CMD ignored too, unless you also give `args`.

### Q11. What is the difference between COPY and ADD?
**Level:** Basic

**COPY copies files and directories from the build context (or another stage). ADD does the same, and it also auto-extracts local tar archives and can fetch remote URLs and git repos. Best practice is to use COPY unless you specifically need one of ADD's extra features.**

```dockerfile
COPY --chown=app:app --chmod=0755 src/ /app/src/
COPY --from=build /out/app /usr/local/bin/app
ADD rootfs.tar.gz /                      # auto-extracts the archive
ADD --checksum=sha256:abc... https://example.com/tool.tgz /tmp/   # verified remote download
ADD https://github.com/org/repo.git#v1.2.0 /src                 # git source (BuildKit)
```

Why COPY is preferred: it is explicit. With ADD, you can extract an archive by surprise, or download a URL with no checksum and no cache control (remote URL layers do not cache like local files).

> **Follow-up trap:** "Does ADD extract a remote `.tar.gz` URL?" No. Remote URLs are downloaded as-is. Only *local* archives from the context are auto-extracted.

### Q12. What is the difference between ARG and ENV?
**Level:** Basic

**ARG is a build-time variable. It is available only during the build and is set with `--build-arg`. ENV is set in the image and persists into every running container. ENV is also visible during the build after it is declared.**

```dockerfile
ARG NODE_VERSION=22
FROM node:${NODE_VERSION}-slim
ARG APP_VERSION                 # must re-declare after FROM to use in this stage
ENV APP_VERSION=${APP_VERSION} \
    NODE_ENV=production
```

```bash
docker build --build-arg APP_VERSION=1.4.2 -t app:1.4.2 .
docker run -e NODE_ENV=staging app:1.4.2   # ENV overridable at runtime
```

Scope rules:
- An ARG declared before `FROM` can only be used in `FROM` lines. Re-declare it (`ARG NAME` with no value) inside the stage to use it there.
- An ARG is scoped to its stage.

> **Follow-up trap:** "Can I pass a secret as a build ARG?" No. ARG values are recorded in the image history and the build provenance metadata (`docker history` shows them). Use BuildKit secret mounts instead: `RUN --mount=type=secret,id=npmrc ...` (see Q48).

### Q13. Does `EXPOSE` publish a port?
**Level:** Basic

**No. EXPOSE is documentation and metadata only. It records which port the app listens on. Traffic reaches the container from the host only when you publish with `-p host:container`, or with `-P`, which maps all EXPOSEd ports to random high host ports.**

```dockerfile
EXPOSE 8080/tcp
```
```bash
docker run -p 8080:8080 app        # publish explicitly
docker run -p 127.0.0.1:8080:8080 app   # bind only to localhost on host
docker run -P app                  # random host ports for EXPOSEd ports
docker port <container>
```

Containers on the same user-defined network can reach each other on any port, whether or not it is EXPOSEd. Kubernetes ignores EXPOSE completely. The pod's `containerPort` is also informational.

> **Follow-up trap:** "`-p 8080:8080` works locally but the port is open to the internet even though UFW blocks it. Why?" Docker writes its own iptables rules (the DOCKER chain) ahead of UFW's. Bind to `127.0.0.1:` or use the `DOCKER-USER` chain (Q79).

### Q14. What does WORKDIR do, and why not use `RUN cd`?
**Level:** Basic

**WORKDIR sets the working directory for every later RUN, CMD, ENTRYPOINT, COPY and ADD, and it creates the directory if it is missing. `RUN cd /app` has no lasting effect, because every RUN is a fresh shell.**

```dockerfile
WORKDIR /app
COPY package*.json ./        # → /app/
RUN npm ci
WORKDIR src                  # relative → /app/src
```

Use absolute paths. Directories created by WORKDIR are owned by root, so `chown` them (or create them with `COPY --chown`) if a non-root user needs to write there.

> **Follow-up trap:** "Container runs as `USER app` and fails writing to `/app`." WORKDIR created `/app` as root. Fix it with `RUN mkdir -p /app && chown app:app /app` before USER, or write to a dedicated writable path or volume.

### Q15. What does USER do, and how do you create a non-root user?
**Level:** Basic

**USER sets the UID and GID for every later RUN instruction and for the container's main process. Running as non-root limits the blast radius if the app is compromised or a container escape happens.**

```dockerfile
# Debian/Ubuntu
RUN groupadd -r -g 10001 app && useradd -r -u 10001 -g app -s /usr/sbin/nologin app
# Alpine
RUN addgroup -S -g 10001 app && adduser -S -u 10001 -G app app

COPY --chown=app:app . /app
USER 10001:10001     # numeric is best: K8s runAsNonRoot can verify it
```

- Distroless images ship a `nonroot` user (UID 65532) and `:nonroot` tags.
- Official Node images include a `node` user (UID 1000).
- Use a numeric UID so Kubernetes `runAsNonRoot: true` can verify the image without needing `/etc/passwd`.

> **Follow-up trap:** "A non-root process can't bind port 80. Fix?" Listen on a port above 1024 (8080) and map it. Or grant `CAP_NET_BIND_SERVICE`. Newer Docker versions also set `net.ipv4.ip_unprivileged_port_start=0` inside the container's network namespace by default, so the bind often just works. Don't rely on that in Kubernetes.

### Q16. What is HEALTHCHECK and how does it work?
**Level:** Basic

**HEALTHCHECK defines a command that Docker runs periodically inside the container. Exit 0 means healthy and exit 1 means unhealthy. The container status becomes `starting`, then `healthy` or `unhealthy`.**

```dockerfile
HEALTHCHECK --interval=30s --timeout=3s --start-period=20s --start-interval=2s --retries=3 \
  CMD wget -qO- http://localhost:8080/healthz || exit 1
```

- Docker itself only *reports* `unhealthy`. It does **not** restart the container (Swarm does replace unhealthy tasks).
- Compose uses health status for `depends_on: condition: service_healthy`.
- **Kubernetes ignores HEALTHCHECK.** Use liveness, readiness and startup probes there.
- Distroless images have no curl or wget, so ship a tiny health binary or skip HEALTHCHECK and rely on orchestrator probes.

> **Follow-up trap:** "Container is unhealthy but still running and getting traffic. Why?" Plain Docker does not act on health status. You need an orchestrator, or a restart mechanism such as autoheal or Compose with Swarm.

### Q17. Explain the less common Dockerfile instructions: LABEL, VOLUME, STOPSIGNAL, SHELL, ONBUILD and MAINTAINER.
**Level:** Basic

**These set image metadata or behavior: LABEL adds key/value metadata, VOLUME declares a mount point, STOPSIGNAL changes the stop signal, SHELL changes the default shell for shell-form commands, and ONBUILD sets triggers that run in child builds. MAINTAINER is deprecated (use a LABEL).**

```dockerfile
LABEL org.opencontainers.image.source="https://github.com/org/repo" \
      org.opencontainers.image.version="1.4.2"
VOLUME ["/var/lib/data"]       # creates anonymous volume at runtime if none mounted
STOPSIGNAL SIGQUIT             # e.g. nginx graceful quit
SHELL ["/bin/bash", "-o", "pipefail", "-c"]   # make pipes fail properly
ONBUILD COPY . /app            # runs when another Dockerfile does FROM this image
```

- **VOLUME gotcha:** any change to that path in a *later* RUN step is discarded on the legacy builder, and an anonymous volume gets created on every `docker run`, which leaks disk. Many teams avoid VOLUME in Dockerfiles.
- **SHELL with pipefail:** without it, `RUN curl ... | tar x` succeeds even when curl fails. Hadolint rule DL4006 flags this.

> **Follow-up trap:** "Where does Kubernetes get the stop signal?" The kubelet sends the image's STOPSIGNAL (default SIGTERM). Recent K8s versions also add a `lifecycle.stopSignal` field to the container spec.

### Q18. What is `.dockerignore` and why does it matter?
**Level:** Basic

**`.dockerignore` excludes files from the build context. It makes builds faster, prevents spurious cache busts, and stops secrets (.env, .git, keys) from being copied into images by `COPY . .`.**

```gitignore
.git
node_modules
**/*.log
.env*
*.pem
dist
coverage
Dockerfile*
docker-compose*.yml
!.env.example
```

- `node_modules` from the host can also break the build (wrong-platform native binaries) and makes `COPY . .` slow.
- `.git` changes on every commit, so any `COPY . .` cache key would bust.
- A per-Dockerfile ignore file is supported: `Dockerfile.prod.dockerignore` next to `Dockerfile.prod`.

> **Follow-up trap:** "I removed `.env` with `RUN rm .env` after `COPY . .`. Is it safe now?" No. It still exists in the earlier layer and can be extracted with `docker save`. Exclude it in `.dockerignore` instead.

### Q19. How does Docker build cache work, and what invalidates it?
**Level:** Basic

**BuildKit reuses a cached layer when the instruction and its inputs are unchanged and every previous step was also a cache hit. Once one step misses, every step after it in that stage rebuilds.**

What forms the cache key:
- **RUN:** the command string (plus its build args and environment). The cache key is the text of the command, not what it downloads. `RUN apt-get update` stays cached forever even as upstream packages change.
- **COPY/ADD:** a checksum of the file contents and metadata. Modification time is ignored.
- **ARG/ENV values** used by later steps.
- **Base image:** a new digest for the same tag invalidates everything once it is pulled (`--pull`).

```bash
docker build --no-cache .                 # ignore cache
docker build --no-cache-filter test .     # bust only one stage
docker build --pull .                     # check for newer base image
```

> **Follow-up trap:** "Cache works on my laptop but never in CI." CI runners are ephemeral, so the local cache is empty on every job. Use `--cache-from/--cache-to` with `type=registry` or `type=gha` (Q70).

### Q20. How should you order a Dockerfile for the best caching?
**Level:** Basic

**Put the things that change least at the top and the things that change most at the bottom. Copy dependency manifests and install dependencies *before* copying source code, so code edits don't trigger a full reinstall.**

```dockerfile
FROM node:22-slim
WORKDIR /app
COPY package.json package-lock.json ./     # changes rarely
RUN --mount=type=cache,target=/root/.npm npm ci --omit=dev
COPY . .                                   # changes every commit
CMD ["node", "server.js"]
```

The same pattern applies to every ecosystem:
- Python: `requirements.txt` / `poetry.lock` / `uv.lock`
- Go: `go.mod` / `go.sum` + `go mod download`
- Java: `pom.xml` + `mvn dependency:go-offline`

> **Follow-up trap:** "Why `npm ci` instead of `npm install`?" `ci` installs exactly what the lockfile says, fails if the lockfile and package.json disagree, and is reproducible. `install` can update the lockfile.

### Q21. What is a multi-stage build and why use it?
**Level:** Basic

**A multi-stage build uses several `FROM` stages in one Dockerfile: heavy build stages with compilers and dev dependencies, and a minimal final stage that copies in only the artifacts. The result is small, secure production images built from a single Dockerfile.**

```dockerfile
# syntax=docker/dockerfile:1
FROM node:22 AS deps
WORKDIR /app
COPY package*.json ./
RUN npm ci

FROM deps AS build
COPY . .
RUN npm run build && npm prune --omit=dev

FROM deps AS test
COPY . .
RUN npm test

FROM gcr.io/distroless/nodejs22-debian12:nonroot AS runtime
WORKDIR /app
COPY --from=build /app/node_modules ./node_modules
COPY --from=build /app/dist ./dist
CMD ["dist/server.js"]
```

```bash
docker build --target test .      # run only up to test stage
docker build -t app:1.0 .         # final stage (runtime)
```

BuildKit builds only the stages the target depends on, and it runs independent stages in parallel.

> **Follow-up trap:** "Does the final image contain the build stage's layers?" No. Only the final stage's layers are in the image. A secret that was used in an earlier stage still sits in the builder cache, though, so use secret mounts anyway.

### Q22. How do you reduce Docker image size?
**Level:** Basic

**Use a minimal base (slim, distroless, alpine or scratch) with a multi-stage build. Install only runtime dependencies, without recommends. Clean package caches in the *same* RUN. Use `.dockerignore`. Don't ship compilers, tests or dev dependencies.**

Checklist:
1. Use a multi-stage build and copy only the artifacts.
2. Pick a smaller base: `python:3.13-slim` instead of `python:3.13` (roughly 130 MB vs 1 GB).
3. `apt-get install --no-install-recommends ... && rm -rf /var/lib/apt/lists/*` in a single RUN.
4. `pip install --no-cache-dir`, `npm ci --omit=dev`, `apk add --no-cache`.
5. Use cache mounts (`--mount=type=cache`) so caches never land in layers.
6. Strip binaries: `go build -ldflags="-s -w"`.
7. Use `.dockerignore`.
8. Analyze the result with `docker history`, `dive`, or `docker scout`.

> **Follow-up trap:** "Why didn't `RUN rm -rf /tmp/big` in a separate step shrink the image?" Layers are additive. The file is still stored in the earlier layer, and deletion only adds a whiteout (Q72).

### Q23. What are the trade-offs between Alpine, slim, distroless and scratch base images?
**Level:** Basic

**Alpine is tiny (about 7 MB) and uses musl libc and BusyBox. Slim is trimmed Debian with glibc, the safest default. Distroless has no shell or package manager, so its attack surface is minimal but debugging is harder. Scratch is empty and only fits static binaries.**

| Base | Size | libc | Shell / pkg mgr | Pros | Cons |
|---|---|---|---|---|---|
| `debian`/`ubuntu` | 75 to 120 MB | glibc | yes / apt | Compatibility, debug tools | Larger, more CVEs |
| `*-slim` | ~30 to 80 MB | glibc | yes / apt | Compatible, smaller | Still has shell and apt |
| `alpine` | ~7 MB | **musl** | yes / apk | Tiny | musl quirks: DNS behavior, slower Python wheels (must compile), subtle locale/threading differences |
| distroless (`gcr.io/distroless/*`), Chainguard/Wolfi images | ~2 to 50 MB | glibc | **no** | Minimal CVEs, no shell for attackers | Can't `exec sh`, so debug with ephemeral containers or `:debug` tags |
| `scratch` | 0 | none | no | Smallest | Static binaries only. No certs, tzdata or passwd unless you copy them in |

Docker also publishes **Docker Hardened Images (DHI)**, minimal images with a low CVE count. Chainguard images serve the same market.

> **Follow-up trap:** "Is Alpine always the best choice for Python?" No. Many wheels are built for glibc (manylinux), so on musl pip has to compile from source. Builds get slow and the image can end up larger. musllinux wheels help, but `python:*-slim` is often the better choice.

### Q24. Why should containers run as non-root, and is root in a container really root?
**Level:** Basic

**By default, UID 0 in a container *is* UID 0 on the host kernel, only with fewer capabilities and some confinement. If an attacker escapes through a kernel or runtime bug, or through a dangerous mount like the Docker socket, they are root on the host. Non-root shrinks that blast radius.**

Defense in depth:
- `USER 10001` in the Dockerfile
- `docker run --user 10001:10001 --cap-drop ALL --security-opt no-new-privileges --read-only`
- Rootless Docker or user-namespace remapping (`userns-remap`), so container root maps to an unprivileged host UID (Q60)
- In K8s: `runAsNonRoot: true`, `allowPrivilegeEscalation: false`, `capabilities.drop: ["ALL"]`, and Pod Security Admission `restricted`

> **Follow-up trap:** "If the container is non-root, can a file mounted from the host still be modified?" Yes, if the file's ownership or mode allows that UID. UIDs are just numbers shared with the host (unless user namespaces are in use).

### Q25. Explain port publishing: `-p` vs `-P`, and how it works under the hood.
**Level:** Basic

**`-p HOST:CONTAINER` maps a specific host port to a container port. `-P` maps every EXPOSEd port to random ephemeral host ports. Under the hood, Docker adds DNAT rules in iptables or nftables (and may also run `docker-proxy` for userland and hairpin cases).**

```bash
docker run -p 8080:80 nginx                 # all host IPs, TCP
docker run -p 127.0.0.1:8080:80 nginx       # localhost only
docker run -p 5353:53/udp dns
docker run -p 8000-8010:8000-8010 app
docker port web
sudo iptables -t nat -L DOCKER -n
```

> **Follow-up trap:** "Two containers both want host port 80." Only one can bind it. Put a reverse proxy (Traefik, nginx) on 80 and route to the containers over a user-defined network.

### Q26. What are the differences between volumes, bind mounts and tmpfs mounts?
**Level:** Basic

**Volumes are managed by Docker (under `/var/lib/docker/volumes`), portable, and the recommended way to persist data. Bind mounts map an arbitrary host path into the container, which suits dev hot-reload and config. tmpfs mounts are in-memory only and never touch disk, which suits secrets and scratch data.**

| | Volume | Bind mount | tmpfs |
|---|---|---|---|
| Location | Docker-managed | Any host path | RAM |
| Survives container removal | Yes | Yes (it's host files) | No |
| Pre-populated from image | **Yes** (empty named volume copies the image content at that path on first mount) | **No** (hides image content) | No |
| Drivers (NFS, cloud) | Yes | No | No |
| Use case | DB data, persistent state | Dev source code, host config | Secrets, temp files |

```bash
docker run -v pgdata:/var/lib/postgresql/data postgres:17            # named volume
docker run --mount type=bind,src="$(pwd)",dst=/app,readonly node:22  # bind
docker run --mount type=tmpfs,dst=/tmp,tmpfs-size=64m app             # tmpfs
```

Prefer `--mount` (explicit and errors on a missing host path). `-v` silently creates a missing host directory as root.

> **Follow-up trap:** "Bind-mounting my code into `/app` made `node_modules` disappear." The bind mount hides the image's `/app` content. Add an anonymous or named volume for `/app/node_modules` (`-v /app/node_modules`) so it is not shadowed.

### Q27. What is the difference between named and anonymous volumes, and how do you back up a volume?
**Level:** Basic

**A named volume has a stable name you can reuse (`-v data:/x`). An anonymous volume gets a random hash name (created by `-v /x` or a Dockerfile VOLUME) and is easy to orphan. Back up by mounting the volume into a throwaway container and tarring it.**

```bash
docker volume ls -f dangling=true      # orphaned volumes
docker volume prune                    # removes unused anonymous volumes (add -a for named too)

# backup
docker run --rm -v pgdata:/data -v "$(pwd)":/backup alpine \
  tar czf /backup/pgdata.tgz -C /data .
# restore
docker run --rm -v pgdata:/data -v "$(pwd)":/backup alpine \
  tar xzf /backup/pgdata.tgz -C /data
```

For databases, a filesystem copy of a running DB may be inconsistent. Prefer `pg_dump` or stop the DB first.

> **Follow-up trap:** "`docker volume prune` didn't remove my named volumes." Since Engine 23, prune removes only *anonymous* unused volumes by default. Use `--all`/`-a` for named ones.

### Q28. What are Docker's network drivers (modes)?
**Level:** Basic

**bridge is the default: a private network on one host, with NAT to the outside. host shares the host's network stack, with no isolation and no port mapping. none gives only loopback. overlay is a multi-host network (Swarm) using VXLAN. macvlan/ipvlan give containers their own IP on the physical LAN.**

| Driver | Scope | Use case |
|---|---|---|
| `bridge` (default `docker0`) | Single host | Default for standalone containers |
| User-defined bridge | Single host | **Recommended**: built-in DNS by container name, better isolation |
| `host` | Single host | Max network performance, no NAT (Linux only; Docker Desktop has limited support) |
| `none` | n/a | Fully isolated batch jobs |
| `overlay` | Multi-host | Swarm services, VXLAN encapsulated |
| `macvlan` / `ipvlan` | LAN | Legacy apps needing a LAN IP |
| `container:<id>` | Shares another container's netns | Sidecar-style, how K8s pods work (pause container) |

```bash
docker network create appnet
docker run -d --network appnet --name db postgres:17
docker run -d --network appnet --name api myapi   # api reaches "db:5432"
docker run --network host nginx                  # -p is ignored
```

> **Follow-up trap:** "How do containers in one K8s pod share localhost?" Every app container joins the network namespace of the pod's `pause` (sandbox) container. That is the same mechanism as `--network container:<id>`.

### Q29. What is the difference between the default bridge and a user-defined bridge network?
**Level:** Basic

**On the default `bridge`, containers can reach each other only by IP. There is no DNS by name (the legacy `--link` is deprecated). On a user-defined bridge, Docker's embedded DNS server (127.0.0.11) resolves container names and network aliases, and the network is isolated from other networks.**

```bash
docker network create --driver bridge --subnet 172.30.0.0/16 appnet
docker network connect appnet existing-container   # attach live
docker network inspect appnet
```

Compose automatically creates a user-defined network per project, which is why service names resolve there.

> **Follow-up trap:** "Container A on `net1` can't reach B on `net2`." Separate bridges are isolated by design. Connect one container to both networks, or put both on a shared network.

### Q30. Why does my container exit immediately after `docker run`?
**Level:** Basic

**A container lives exactly as long as its PID 1 process. It exits when the main process ends, whether that is because the process finished, crashed, backgrounded itself (daemonized), or had nothing to run (such as `bash` with no TTY).**

Common causes:
1. **The process daemonizes.** `service nginx start` or `nginx` (default daemon mode) forks to the background and PID 1 exits. Run the process in the foreground: `nginx -g 'daemon off;'`.
2. **The CMD is a short command.** `CMD ["echo","hi"]` runs and exits with code 0. Correct behavior.
3. **A shell with no stdin.** `docker run ubuntu` runs `bash`, sees no TTY, and exits. Use `-it`.
4. **App crash.** Missing env var, bad config, missing file, cannot connect to a DB. The exit code is non-zero.
5. **Wrong arch or binary not found.** `exec format error` (amd64 image on arm64) or exit 127.
6. **Entrypoint script without `exec "$@"`**, or one with an error and `set -e`.

```bash
docker ps -a                                   # STATUS: Exited (1) 3 seconds ago
docker logs <id>
docker inspect <id> --format '{{.State.ExitCode}} {{.State.Error}} {{.State.OOMKilled}}'
docker run -it --entrypoint sh myimage         # poke around
```

> **Follow-up trap:** "Should I use `tail -f /dev/null` to keep it alive?" Only for debugging. In production it hides crashes, and the real app is not PID 1, so its signals and health are not tracked.

### Q31. What do common container exit codes mean?
**Level:** Basic

**0 means success. 1 means an application error. 125 means Docker itself failed (a bad flag, for example). 126 means the command is not executable. 127 means the command was not found. 128+N means the process was killed by signal N: 137 is SIGKILL (often OOM), 139 is SIGSEGV, and 143 is SIGTERM.**

| Code | Meaning | Typical cause |
|---|---|---|
| 0 | Clean exit | Job finished, or the process daemonized |
| 1 | Generic app error | Exception, bad config |
| 2 | Shell misuse / CLI usage error | Bad args |
| 125 | Docker daemon / run error | Invalid option, can't create the container |
| 126 | Cannot invoke | Permission denied, script not `chmod +x` |
| 127 | Command not found | Typo, missing binary, wrong PATH, CRLF in shebang |
| 130 | SIGINT (128+2) | Ctrl+C |
| 137 | SIGKILL (128+9) | **OOMKilled**, `docker kill`, or stop grace period exceeded |
| 139 | SIGSEGV (128+11) | Segfault, musl/glibc binary mismatch |
| 143 | SIGTERM (128+15) | Graceful stop, app handled SIGTERM by exiting |

```bash
docker inspect app --format '{{.State.OOMKilled}}'
```

> **Follow-up trap:** "Exit 137 but OOMKilled=false?" Something sent SIGKILL that was not the OOM killer: `docker kill`, or `docker stop` after the grace period because the app ignored SIGTERM (a PID 1 problem, Q39). Also check the kernel log (`dmesg`) for OOM kills of child processes.

### Q32. What is the difference between `docker stop` and `docker kill`?
**Level:** Basic

**`docker stop` sends the STOPSIGNAL (default SIGTERM), waits for the grace period (default 10s, set with `-t`), then sends SIGKILL. `docker kill` sends SIGKILL immediately, or any signal you choose with `-s`.**

```bash
docker stop -t 30 api           # 30s grace
docker kill -s HUP nginx        # reload config
docker kill api                 # immediate SIGKILL
```

Kubernetes is equivalent: SIGTERM, then `terminationGracePeriodSeconds` (default 30), then SIGKILL.

> **Follow-up trap:** "`docker stop` always takes exactly 10 seconds." PID 1 isn't handling SIGTERM. Usually a shell-form CMD or an entrypoint script without `exec` (Q39, Q40).

### Q33. What are Docker restart policies?
**Level:** Basic

**`no` (default), `on-failure[:max]` (restart only on a non-zero exit), `always` (always restart, and start again when the daemon starts, even after a manual stop once the daemon restarts), and `unless-stopped` (like always, but stays stopped if you stopped it manually).**

```bash
docker run -d --restart unless-stopped --name api myapi
docker update --restart on-failure:5 api
```

Restarts use exponential backoff (starting at 100ms and doubling). This is the same idea as Kubernetes CrashLoopBackOff.

> **Follow-up trap:** "Does a restart policy restart an *unhealthy* container?" No. Restart policies react to process exit, not to HEALTHCHECK status.

### Q34. What is Docker Compose and when do you use it?
**Level:** Basic

**Compose defines and runs multi-container apps declaratively in a `compose.yaml` file: services, networks, volumes, env, healthchecks and dependencies. It is used for local development, CI integration tests and small single-host deployments, not as a production orchestrator for HA.**

```yaml
# compose.yaml  (top-level "version:" is obsolete and ignored)
services:
  api:
    build: ./api
    image: registry.example.com/api:${TAG:-dev}
    ports: ["8080:8080"]
    environment:
      DATABASE_URL: postgres://app:${DB_PASSWORD}@db:5432/app
    depends_on:
      db:
        condition: service_healthy
    restart: unless-stopped
    deploy:
      resources:
        limits: { cpus: "1.0", memory: 512M }
  db:
    image: postgres:17
    environment:
      POSTGRES_PASSWORD: ${DB_PASSWORD}
    volumes: [pgdata:/var/lib/postgresql/data]
    healthcheck:
      test: ["CMD-SHELL", "pg_isready -U postgres"]
      interval: 5s
      retries: 10
volumes:
  pgdata:
```

```bash
docker compose up -d --build
docker compose ps / logs -f api / exec api sh
docker compose down          # keeps volumes
docker compose down -v       # also deletes volumes
docker compose watch         # file sync / rebuild on change (dev)
```

`docker-compose` (v1, Python) is end-of-life. Use the `docker compose` v2 plugin (Go).

> **Follow-up trap:** "Compose vs Kubernetes?" Compose runs on one host and has no self-healing across nodes, no rolling updates, no autoscaling and no service mesh. Kubernetes is a multi-node control loop. Compose files can be translated (Kompose), but the mapping is lossy.

### Q35. Does `depends_on` wait for the database to be ready?
**Level:** Basic

**Not by default. Plain `depends_on` only controls *start order*: the container has started, but the database may not be accepting connections yet. Use `condition: service_healthy` together with a healthcheck on the dependency, and make the app retry connections anyway.**

```yaml
depends_on:
  db:
    condition: service_healthy     # or service_started / service_completed_successfully
    restart: true                  # restart api if db is restarted
```

`service_completed_successfully` is for one-shot jobs such as migrations that must finish before the app starts.

> **Follow-up trap:** "Is there an equivalent in Kubernetes?" No built-in startup ordering between pods. Use init containers that wait for the dependency, readiness probes, and app-level retry with backoff.

### Q36. What are a registry, a repository and a tag?
**Level:** Basic

**A registry is the server that stores images (Docker Hub, ECR, ACR, GHCR, Harbor). A repository is a named collection of related images inside it (`org/api`). A tag is a mutable, human-friendly pointer to one image manifest (`:1.4.2`).**

Full reference format: `[registry[:port]/][namespace/]repository[:tag][@digest]`

```
docker.io/library/nginx:1.27            # official image (implicit docker.io/library)
123456789012.dkr.ecr.us-east-1.amazonaws.com/api:1.4.2
myacr.azurecr.io/payments/api@sha256:9f86d08...
ghcr.io/org/tool:v2
```

```bash
docker tag api:build 1234.dkr.ecr.us-east-1.amazonaws.com/api:1.4.2
docker push 1234.dkr.ecr.us-east-1.amazonaws.com/api:1.4.2
```

> **Follow-up trap:** "What registry does `docker pull nginx` use?" `docker.io/library/nginx:latest`. Docker Hub applies pull rate limits to anonymous and free users, a common cause of CI failures. Fix it by authenticating, using a pull-through cache (ECR pull-through cache, ACR cache rules, Harbor proxy), or mirroring images.

---

## Intermediate

### Q37. What is the difference between a tag and a digest? Why are immutable tags and digests important?
**Level:** Intermediate

**A tag is a mutable label: anyone with push rights can repoint `:1.4` at a different image. A digest (`@sha256:...`) is the content hash of the manifest, so it is immutable and cryptographically identifies exactly one image. Production deployments should reference digests or immutable tags.**

Why `:latest` is an anti-pattern:
- It is just a default tag name and does not mean "newest".
- It is not reproducible, and rollbacks become ambiguous.
- Nodes cache different versions of it.
- In Kubernetes, `:latest` implies `imagePullPolicy: Always`.

Good practice:
- Tag with the git SHA or semver (`api:1.4.2`, `api:sha-3f2c1ab`).
- Enable tag immutability: **ECR** `imageTagMutability: IMMUTABLE` (newer ECR versions also allow exclusion filters), **ACR** repository/tag lock (`az acr repository update --write-enabled false`), **Harbor** immutable tag rules.
- Pin by digest in GitOps manifests or let tools write it (Argo CD Image Updater, Flux image automation).

```bash
docker buildx imagetools inspect nginx:1.27      # shows the index digest + per-arch digests
docker pull nginx@sha256:<digest>
crane digest nginx:1.27
```

> **Follow-up trap:** "Is the digest from `docker images --digests` the same across architectures?" A multi-arch tag points to an **image index** (manifest list) digest, and each platform has its own manifest digest. Pin the index digest if you want the right arch resolved on each node.

### Q38. How do you authenticate to ECR and ACR from CI without static keys?
**Level:** Intermediate

**Use the cloud's short-lived token exchange. ECR: `aws ecr get-login-password | docker login --password-stdin` after assuming a role via OIDC. ACR: `az acr login` after `azure/login` with workload identity federation. No long-lived passwords are stored in CI.**

```yaml
# GitHub Actions → ECR via OIDC
permissions: { id-token: write, contents: read }
steps:
  - uses: aws-actions/configure-aws-credentials@v4
    with:
      role-to-assume: arn:aws:iam::123456789012:role/gha-ecr-push
      aws-region: us-east-1
  - uses: aws-actions/amazon-ecr-login@v2
  - run: docker buildx build --push -t $ECR/api:${{ github.sha }} .
```

```bash
# Azure
az login --federated-token ...   # done by azure/login with client-id/tenant-id/subscription-id
az acr login --name myacr
```

The ECR token lasts 12 hours. On AKS, attach ACR with `az aks update --attach-acr` (AcrPull role for the kubelet identity). On EKS, the node role or Pod Identity needs `ecr:GetAuthorizationToken` plus pull permissions.

> **Follow-up trap:** "Where does `docker login` store creds?" In `~/.docker/config.json`, base64 encoded (not encrypted) unless you configure a credential helper (`credsStore` / `credHelpers`, such as `ecr-login` or the OS keychain).

### Q39. What is the PID 1 problem in containers?
**Level:** Intermediate

**The kernel treats PID 1 in a PID namespace specially. It gets no default signal handlers, so SIGTERM and SIGINT are ignored unless the process installs a handler explicitly. It must also reap orphaned zombie children. Most apps are not written to be an init system, so they ignore stop signals or leak zombies.**

Symptoms:
- `docker stop` always takes the full grace period, ending in exit 137 instead of a graceful shutdown.
- In-flight requests are dropped during deploys, because the app was SIGKILLed instead of draining.
- Zombie (`<defunct>`) processes accumulate.

Common causes:

```dockerfile
CMD npm start                 # shell form → /bin/sh -c → sh is PID 1, doesn't forward SIGTERM
CMD ["npm", "start"]          # npm is PID 1; historically npm didn't forward signals reliably to node
CMD ["sh", "-c", "node app.js"]   # sh is PID 1
```

Fixes:

```dockerfile
CMD ["node", "server.js"]     # exec form, app is PID 1 and handles SIGTERM itself
# or entrypoint script that ends with:
exec "$@"                     # replaces the shell with the app
```

> **Follow-up trap:** "My app is PID 1 in exec form but still ignores SIGTERM." Because PID 1 has no default action for SIGTERM, the app must register a handler (`process.on('SIGTERM', ...)` in Node, `signal.signal` in Python). Or run under an init (Q40).

### Q40. What are tini, dumb-init and `docker run --init`?
**Level:** Intermediate

**They are tiny init processes that run as PID 1, forward signals to your app (the child process), and reap zombies. `docker run --init` injects Docker's bundled tini without changing the image.**

```dockerfile
RUN apt-get update && apt-get install -y --no-install-recommends tini && rm -rf /var/lib/apt/lists/*
ENTRYPOINT ["/usr/bin/tini", "--"]
CMD ["node", "server.js"]
```

```bash
docker run --init myapp
```

Compose uses `init: true`. Kubernetes has no `--init` flag. Bake tini into the image, or use `shareProcessNamespace: true`, which makes the pause container PID 1 and the reaper.

> **Follow-up trap:** "When do you NOT need tini?" When the app properly handles signals and never spawns children (a typical Go static binary that handles SIGTERM, for example). The JVM handles SIGTERM via shutdown hooks but can still leave zombies if it spawns subprocesses.

### Q41. What is a zombie process and why does it matter in containers?
**Level:** Intermediate

**A zombie is a process that has exited but whose parent has not called `wait()`, so its entry stays in the process table. Orphans get reparented to PID 1. If PID 1 never reaps them, zombies pile up and can exhaust the PID limit (`--pids-limit` / the `pids.max` cgroup), so the container can no longer fork.**

You see them as `Z` / `<defunct>` in `ps aux`. Common sources: apps that shell out (healthcheck scripts, `exec` in Java or Python), headless Chrome, and CI runners.

> **Follow-up trap:** "Can you kill a zombie?" No. It is already dead. You must make its parent reap it, or kill the parent so the zombie gets reparented to a proper init.

### Q42. Which Linux namespaces do containers use?
**Level:** Intermediate

**Namespaces give a process its own isolated *view* of a system resource. Containers use PID, NET, MNT, UTS, IPC, USER and CGROUP namespaces (plus TIME on newer kernels).**

| Namespace | Isolates |
|---|---|
| `pid` | Process IDs (the container sees itself as PID 1) |
| `net` | Interfaces, IPs, routes, iptables, ports |
| `mnt` | Mount points / filesystem view |
| `uts` | Hostname and domain name |
| `ipc` | SysV IPC, POSIX message queues, shared memory |
| `user` | UID/GID mapping (root inside maps to unprivileged outside) |
| `cgroup` | The cgroup hierarchy view |
| `time` | Boot/monotonic clock offsets (rarely used) |

```bash
lsns                                   # list namespaces on host
sudo nsenter -t $(docker inspect -f '{{.State.Pid}}' web) -n ip addr   # enter container's net ns
unshare --pid --fork --mount-proc bash # DIY container-ish
```

> **Follow-up trap:** "What is NOT namespaced?" The kernel itself, the system clock (without a time namespace), kernel modules, most of `/proc/sys`, and devices. That is why a container cannot load its own kernel module or set the host time without privileges.

### Q43. What are cgroups and how do they relate to Docker resource limits?
**Level:** Intermediate

**Control groups (cgroups) *limit and account* for resource usage (CPU, memory, I/O, PIDs) for a group of processes. Namespaces control what a process can see, and cgroups control how much it can use. Modern distributions use cgroup v2 (a unified hierarchy).**

| Docker flag | cgroup v2 file |
|---|---|
| `--memory 512m` | `memory.max` |
| `--memory-reservation` | `memory.low` (soft) |
| `--cpus 1.5` | `cpu.max` = `150000 100000` (quota/period, CFS) |
| `--cpu-shares` | `cpu.weight` (relative, only under contention) |
| `--pids-limit 200` | `pids.max` |
| `--device-read-bps` | `io.max` |

cgroup v2 brought PSI (pressure stall information), a better memory controller, and the base that Kubernetes MemoryQoS builds on. Kubernetes has deprecated cgroup v1 support in the kubelet.

> **Follow-up trap:** "`free -m` inside the container shows the host's total memory. Why?" `/proc/meminfo` is not namespaced. Read `/sys/fs/cgroup/memory.max` instead (LXCFS can fake `/proc` if needed). This is exactly why older JVMs sized heaps wrongly (Q83).

### Q44. How do you set CPU and memory limits, and what happens when they are exceeded?
**Level:** Intermediate

**Memory is incompressible: when a container exceeds `--memory`, the kernel OOM killer kills a process in it (usually the main one, exit 137, OOMKilled=true). CPU is compressible: when a container exceeds `--cpus`, it is *throttled*, which makes it slower but never kills it.**

```bash
docker run -d --memory 512m --memory-swap 512m --cpus 1.5 --pids-limit 256 api
docker stats                        # live usage
docker update --memory 1g api       # change on the fly
```

- Setting `--memory-swap` equal to `--memory` disables swap for the container.
- Without limits, a container can consume all host memory, and the host OOM killer may then kill something important.

> **Follow-up trap:** "App is slow but CPU usage shows only 60% of the limit." CFS throttling works in 100ms periods. A multi-threaded app can burn its whole quota early in a period and then get throttled for the rest. Check `cpu.stat` (`nr_throttled`, `throttled_usec`). This is why many teams set no CPU limit in K8s but always set a CPU request.

### Q45. What is the OCI and what are its specs?
**Level:** Intermediate

**The Open Container Initiative (Linux Foundation) defines vendor-neutral standards. The Image Spec defines the image format (manifest, config, layers, index). The Runtime Spec defines how to run a container from a filesystem bundle plus `config.json`. The Distribution Spec defines the registry HTTP API. That is why images built by Docker run on containerd, CRI-O and Podman.**

- Image index (manifest list) → manifests per platform → config + layer blobs (by digest).
- OCI artifacts and the **referrers API** (image-spec 1.1) let registries store signatures, SBOMs and attestations, and even Helm charts, attached to an image.

> **Follow-up trap:** "Is a Docker image different from an OCI image?" The Docker v2 schema 2 format and OCI are nearly identical and interconvertible. Modern Docker/BuildKit can emit OCI media types directly (`--output type=image,oci-mediatypes=true`).

### Q46. Explain containerd, runc, shims and CRI. Why did Kubernetes remove dockershim?
**Level:** Intermediate

**runc is the low-level OCI runtime that actually creates the container (namespaces, cgroups) and exits. containerd is a high-level runtime that manages images, snapshots and the container lifecycle, and it uses a shim per container. CRI is the gRPC interface the kubelet uses to talk to runtimes. Kubernetes removed dockershim in v1.24 because Docker Engine doesn't implement CRI, so the kubelet now talks to containerd or CRI-O directly.**

```
Docker:      docker CLI → dockerd → containerd → containerd-shim-runc-v2 → runc → process
Kubernetes:  kubelet --CRI gRPC--> containerd (CRI plugin) → shim → runc → process
             kubelet --CRI gRPC--> CRI-O → conmon → runc/crun → process
```

- Other low-level runtimes: `crun` (C, faster, lower memory), `runsc` (gVisor), `kata-runtime`. In Kubernetes they are selected via `RuntimeClass`.
- Images built with Docker run fine on containerd because both use OCI.
- Debugging on nodes: use `crictl ps`, `crictl logs`, `crictl images` (and `nerdctl` for a docker-like UX). `docker` is not installed on EKS/AKS nodes.

> **Follow-up trap:** "Does removing dockershim mean Docker images stopped working on K8s?" No. Only the *runtime* changed. What broke was anything relying on the node's Docker socket, such as DinD builds via `/var/run/docker.sock` and log agents that read Docker's paths.

### Q47. What is BuildKit and what features does it add?
**Level:** Intermediate

**BuildKit has been Docker's default build engine since Engine 23.0. It builds a dependency graph from the Dockerfile and runs independent stages in parallel. It skips unused stages, and it adds cache mounts, secret and SSH mounts, external cache import/export, multi-platform builds and attestations (SBOM and provenance).**

```dockerfile
# syntax=docker/dockerfile:1
RUN --mount=type=cache,target=/var/cache/apt,sharing=locked \
    --mount=type=cache,target=/var/lib/apt,sharing=locked \
    apt-get update && apt-get install -y --no-install-recommends gcc
RUN --mount=type=cache,target=/root/.cache/go-build go build ./...
RUN --mount=type=bind,source=go.sum,target=go.sum go mod download   # use a file without COPYing it
RUN --mount=type=ssh git clone git@github.com:org/private.git
COPY --link --from=build /app /app       # layer independent of previous layers → better rebase/cache
```

The `# syntax=` line pins the Dockerfile frontend version. Heredocs are also supported (`RUN <<EOF ... EOF`).

> **Follow-up trap:** "Does a cache mount's content end up in the image?" No. Cache mounts persist across builds on the builder but are never committed to layers. That is the point: no cleanup step needed.

### Q48. How do you use secrets safely during a Docker build?
**Level:** Intermediate

**Use BuildKit secret mounts (`RUN --mount=type=secret`). The secret is mounted as a tmpfs file only for that single RUN step and is never written to a layer, the image history or the cache. Never use ARG or ENV for secrets, and never COPY and then delete them.**

```dockerfile
# syntax=docker/dockerfile:1
RUN --mount=type=secret,id=npmrc,target=/root/.npmrc npm ci
RUN --mount=type=secret,id=aws,env=AWS_SECRET_ACCESS_KEY ./fetch-artifacts.sh   # expose as env var
```
```bash
docker buildx build --secret id=npmrc,src=$HOME/.npmrc .
docker buildx build --secret id=aws,env=AWS_SECRET_ACCESS_KEY .
docker buildx build --ssh default .      # forward ssh-agent for private git
```

> **Follow-up trap:** "How would you check whether an existing image leaks secrets?" Run `docker history --no-trunc`, save the image with `docker save` and inspect each layer tar, or use scanners: `trivy image --scanners secret`, TruffleHog/gitleaks on extracted layers. If a secret is found, **rotate it**. Rebuilding is not enough, since it was already distributed.

### Q49. How do you build multi-architecture images with buildx?
**Level:** Intermediate

**`docker buildx build --platform linux/amd64,linux/arm64 --push` builds an image per architecture (via QEMU emulation, native nodes, or cross-compilation) and pushes a single tag pointing to an image index (manifest list). Each node automatically pulls its matching architecture.**

```bash
docker buildx create --name multi --driver docker-container --use
docker run --privileged --rm tonistiigi/binfmt --install all   # QEMU emulators
docker buildx build --platform linux/amd64,linux/arm64 \
  -t ghcr.io/org/api:1.4.2 --push .
docker buildx imagetools inspect ghcr.io/org/api:1.4.2
```

Fast cross-compile pattern (no emulation for the compile step):

```dockerfile
FROM --platform=$BUILDPLATFORM golang:1.25 AS build
ARG TARGETOS TARGETARCH
RUN GOOS=$TARGETOS GOARCH=$TARGETARCH CGO_ENABLED=0 go build -o /app .
FROM gcr.io/distroless/static:nonroot
COPY --from=build /app /app
ENTRYPOINT ["/app"]
```

Why it matters: Graviton (EKS) and Ampere/Cobalt (AKS) arm64 nodes are cheaper, and Apple Silicon laptops are arm64.

> **Follow-up trap:** "Pod fails with `exec format error`." The image architecture doesn't match the node, for example an amd64-only image built on an M-series Mac scheduled on Graviton, or the reverse. Build multi-arch, or use a nodeSelector on `kubernetes.io/arch`.

### Q50. How do you scan images for vulnerabilities (Trivy), and where in the pipeline?
**Level:** Intermediate

**Scan in CI after the build and before the push or deploy, and fail on HIGH/CRITICAL findings that have a fix. Also scan continuously in the registry (ECR enhanced scanning via Inspector, Defender for Containers on ACR), because new CVEs appear for images you already shipped.**

```bash
trivy image --severity HIGH,CRITICAL --ignore-unfixed --exit-code 1 api:1.4.2
trivy image --scanners vuln,secret,misconfig api:1.4.2
trivy fs --scanners vuln,secret,misconfig .         # repo: deps, Dockerfile, IaC
trivy config Dockerfile                              # Dockerfile misconfig (root user, etc.)
trivy image --format cyclonedx -o sbom.json api:1.4.2
```

```yaml
- uses: aquasecurity/trivy-action@<pinned-SHA>
  with:
    image-ref: ${{ env.IMAGE }}
    severity: CRITICAL,HIGH
    ignore-unfixed: true
    exit-code: '1'
```

- Manage accepted risk with `.trivyignore` (with expiry dates and justifications) or VEX documents.
- Alternatives: Grype, Docker Scout, Snyk, Prisma, Inspector, Defender.
- Pin third-party CI actions by full commit SHA. Supply-chain compromises of popular scanner and CI actions have happened, so a mutable tag can be hijacked.

> **Follow-up trap:** "Scanner says 0 vulns on distroless/scratch. Is it safe?" Not necessarily. Scanners rely on package metadata, so statically linked binaries or vendored libs may be invisible. Go binaries are scanned via embedded build info. Pair scanning with an SBOM, SCA on source, and minimal images.

### Q51. What are SBOMs, provenance and image signing (cosign)?
**Level:** Intermediate

**An SBOM is the list of every package in the image. Provenance (SLSA) records how and where the image was built. Signing (Sigstore cosign) proves who built it and that it wasn't tampered with. Admission controllers (Kyverno, Sigstore policy-controller, Ratify) can verify the signature before a pod runs.**

```bash
docker buildx build --sbom=true --provenance=mode=max -t $IMG --push .
cosign sign --yes $IMG@sha256:<digest>                  # keyless via OIDC (Fulcio + Rekor)
cosign verify $IMG@sha256:<digest> \
  --certificate-identity-regexp 'https://github.com/org/.*' \
  --certificate-oidc-issuer https://token.actions.githubusercontent.com
cosign attest --predicate sbom.json --type cyclonedx $IMG@sha256:<digest>
```

Always sign the **digest**, not the tag. Signatures are stored in the registry as OCI artifacts.

> **Follow-up trap:** "Why keyless?" There are no long-lived signing keys to leak or rotate. The CI's OIDC identity gets a short-lived certificate, and the signature is recorded in the Rekor transparency log.

### Q52. How does container logging work? What are logging drivers?
**Level:** Intermediate

**Docker captures the container's stdout and stderr and sends them to a logging driver. The default is `json-file`, which writes to `/var/lib/docker/containers/<id>/<id>-json.log`. Other drivers ship logs directly: `local`, `journald`, `syslog`, `fluentd`, `awslogs`, `gelf`, `splunk`. Apps should log to stdout/stderr, not to files.**

```json
// /etc/docker/daemon.json — set rotation or disks fill up
{
  "log-driver": "local",
  "log-opts": { "max-size": "10m", "max-file": "5" }
}
```
```bash
docker run --log-driver awslogs --log-opt awslogs-group=/app/api --log-opt awslogs-region=us-east-1 api
docker logs -f --since 10m --tail 200 api
```

- `json-file` has **no rotation by default**, a classic cause of a full disk.
- `docker logs` works with `json-file`, `local` and `journald`, and with remote drivers via "dual logging" (a local cache).
- In Kubernetes, the runtime writes logs to `/var/log/pods/...`, the kubelet rotates them (`containerLogMaxSize`), and a DaemonSet agent (Fluent Bit, OTel Collector) ships them.

> **Follow-up trap:** "App writes logs to `/var/log/app.log` inside the container. Problem?" `docker logs` and the K8s log pipeline won't see them, and the writable layer grows. Symlink the file to `/dev/stdout`, as the official nginx image does, or reconfigure the app.

### Q53. What does `docker system prune` do, and how do you reclaim disk space?
**Level:** Intermediate

**`docker system prune` removes stopped containers, unused networks, dangling images (untagged) and dangling build cache. Add `-a` to remove *all* images not used by a container, and `--volumes` to remove unused anonymous volumes too.**

```bash
docker system df -v                  # what's using space
docker system prune                  # safe-ish cleanup
docker system prune -a --volumes     # aggressive (re-pulls needed later)
docker image prune -a --filter "until=168h"
docker builder prune --keep-storage 20GB      # build cache (often the biggest!)
docker container prune
truncate -s 0 $(docker inspect --format='{{.LogPath}}' api)   # emergency log shrink
```

> **Follow-up trap:** "Disk is still full after prune." Common culprits: unrotated json logs, BuildKit cache of a `docker-container` builder (prune it with `docker buildx prune`), named volumes (not pruned without `-a`), or files written inside a running container's writable layer.

### Q54. What is the difference between `docker exec` and `docker attach`?
**Level:** Intermediate

**`docker exec` starts a *new* process inside a running container's namespaces, which is the normal way to debug. `docker attach` connects your terminal to the *main process's* stdin/stdout/stderr. Pressing Ctrl+C there can stop the container. Detach with Ctrl+P, Ctrl+Q.**

```bash
docker exec -it api sh
docker exec -u 0 api id            # as root
docker exec api env
docker attach api                  # careful
```

> **Follow-up trap:** "`docker exec -it api bash` says executable not found." The image has no bash, or no shell at all (distroless/scratch). Try `sh`, or use `docker debug` / a sidecar or ephemeral debug container (Q56).

### Q55. What can you find with `docker inspect`?
**Level:** Intermediate

**`docker inspect` returns the full JSON configuration and state for containers, images, networks or volumes: IPs, mounts, env vars, exit code, OOMKilled, health log, restart count, labels and the PID on the host. Use `--format` with Go templates to extract fields.**

```bash
docker inspect -f '{{.State.Status}} {{.State.ExitCode}} {{.State.OOMKilled}} {{.RestartCount}}' api
docker inspect -f '{{range .NetworkSettings.Networks}}{{.IPAddress}}{{end}}' api
docker inspect -f '{{json .Mounts}}' api | jq
docker inspect -f '{{json .State.Health}}' api | jq
docker inspect -f '{{.Config.Entrypoint}} {{.Config.Cmd}}' myimage:1.0
docker inspect -f '{{.State.Pid}}' api       # for nsenter
```

> **Follow-up trap:** "`docker inspect` shows secrets in env vars." Yes. Env vars are visible to anyone with Docker API access and in `/proc/<pid>/environ`. Prefer mounted secret files (Compose/Swarm secrets, K8s Secret volumes, CSI secret store).

### Q56. How do you debug a distroless or scratch container that has no shell?
**Level:** Intermediate

**Attach a debug container that shares the target's namespaces and brings its own tools. Use `docker debug` (Docker Desktop/Pro), `docker run --pid=container:X --network=container:X` with a toolbox image, or `kubectl debug` ephemeral containers in Kubernetes. You can also temporarily use the image's `:debug` tag, which includes busybox.**

```bash
docker run -it --rm --pid=container:api --network=container:api nicolaka/netshoot
# inside: ps aux, curl localhost:8080, tcpdump -i eth0, ls /proc/1/root/app
kubectl debug -it pod/api-xyz --image=busybox:1.37 --target=app
```

`/proc/1/root` from a PID-sharing debug container gives you access to the target's filesystem (with the right permissions).

> **Follow-up trap:** "`--target` in kubectl debug, why?" It joins the target *container's* process namespace, so you can see its processes. Without it, you only share the pod's network namespace (unless the pod sets `shareProcessNamespace`).

### Q57. What is an overlay network, and what is Docker Swarm's status in 2026?
**Level:** Intermediate

**An overlay network spans multiple Docker hosts. It encapsulates container traffic in VXLAN (UDP 4789) so containers on different hosts appear to share a L2 network, with an optional encrypted mode using IPsec. It is used by Swarm services. Swarm still ships and is maintained, but the industry standard for orchestration is Kubernetes.**

```bash
docker swarm init
docker network create -d overlay --attachable --opt encrypted appnet
docker service create --name api --replicas 3 --network appnet -p 8080:8080 api:1.4
```

Swarm's routing mesh publishes a port on every node and uses IPVS to load-balance to the tasks.

> **Follow-up trap:** "Which ports does Swarm need open?" TCP 2377 (cluster management), TCP/UDP 7946 (node gossip), UDP 4789 (VXLAN data), and IP protocol 50 (ESP) if encryption is on.

### Q58. When would you use `--network host`, and what are the caveats?
**Level:** Intermediate

**Use it for max network performance (no NAT, no veth hop) or for apps that need many dynamic ports or access to host interfaces, such as network monitoring agents. You lose network isolation, port mapping (`-p` is ignored) and the ability to run two containers on the same port.**

Kubernetes equivalent: `hostNetwork: true`, used by CNI agents, kube-proxy and node exporters. Don't use it for normal apps.

> **Follow-up trap:** "Does host networking work on Docker Desktop for Mac?" Historically no, because "host" was the hidden Linux VM. Newer Docker Desktop versions add host networking support as an opt-in feature, with limitations. On Linux it works natively.

### Q59. What is the difference between Docker and Podman?
**Level:** Intermediate

**Podman is daemonless (fork/exec per command, using conmon as a lightweight monitor) and rootless by default. It has a docker-compatible CLI (`alias docker=podman`) and native pod support (it can generate and play Kubernetes YAML), and it integrates with systemd via Quadlet. Docker uses a long-running root daemon (rootless mode is optional).**

| | Docker | Podman |
|---|---|---|
| Daemon | dockerd (+ containerd) | None (conmon per container) |
| Default privilege | Root daemon | Rootless |
| Pods | No | Yes (`podman pod`) |
| K8s YAML | No | `podman kube generate/play` |
| Systemd | Restart policies | Quadlet `.container` units |
| Build | BuildKit | Buildah |
| Compose | `docker compose` | `podman compose` / docker-compose against Podman socket |
| Runtime | runc | crun (default on many distros) |

> **Follow-up trap:** "Can Podman run Docker images?" Yes. Both use OCI images and registries.

### Q60. What is rootless Docker, and how does it differ from userns-remap and running as a non-root user?
**Level:** Intermediate

**Rootless Docker runs the *daemon and containers* as an unprivileged host user via user namespaces, so even container "root" is a normal user on the host. `userns-remap` keeps a root daemon but maps container UIDs to a subordinate range. `USER app` in the Dockerfile only changes the in-container UID while the daemon stays root.**

| | Daemon | Container root = host root? |
|---|---|---|
| Default Docker | root | Yes (with capabilities dropped) |
| `USER 10001` | root | Process not root, but a root daemon/API |
| `userns-remap` | root | No (mapped to e.g. 100000+) |
| Rootless Docker/Podman | user | No |

Rootless limitations:
- No binding to privileged ports without sysctl.
- Slower networking (slirp4netns/pasta), though newer versions improve it.
- No AppArmor.
- Some storage drivers limited.

Kubernetes also supports **user namespaces for pods** (`hostUsers: false`), on by default in recent versions with supported runtimes and kernels.

> **Follow-up trap:** "Does adding a user to the `docker` group make things safe?" No. Access to the docker group or socket is equivalent to root on the host: `docker run -v /:/host --privileged ...`.

### Q61. What are `--privileged` and Linux capabilities?
**Level:** Intermediate

**`--privileged` gives the container *all* capabilities, access to all devices, and disables seccomp/AppArmor confinement, which is roughly root on the host. Capabilities split root's power into units (NET_ADMIN, SYS_ADMIN, NET_BIND_SERVICE and so on). Best practice: drop ALL, then add back only what's needed.**

```bash
docker run --cap-drop ALL --cap-add NET_BIND_SERVICE --security-opt no-new-privileges:true app
```
```yaml
securityContext:
  allowPrivilegeEscalation: false
  capabilities: { drop: ["ALL"], add: ["NET_BIND_SERVICE"] }
  seccompProfile: { type: RuntimeDefault }
```

Docker's default capability set includes CHOWN, DAC_OVERRIDE, FOWNER, FSETID, KILL, SETGID, SETUID, SETPCAP, NET_BIND_SERVICE, NET_RAW, SYS_CHROOT, MKNOD, AUDIT_WRITE and SETFCAP. **`CAP_SYS_ADMIN` is "the new root"**: avoid it.

> **Follow-up trap:** "`ping` fails in my hardened container." It needs `NET_RAW`, or the unprivileged ICMP sysctl `net.ipv4.ping_group_range`. That is expected after `--cap-drop ALL`.

### Q62. Why run containers with a read-only root filesystem?
**Level:** Intermediate

**`--read-only` prevents an attacker (or a bug) from modifying binaries or dropping tools in the container, and it enforces immutability. Mount tmpfs or volumes only where the app really needs to write (`/tmp`, a cache directory).**

```bash
docker run --read-only --tmpfs /tmp:rw,size=64m -v cache:/app/cache api
```
```yaml
securityContext: { readOnlyRootFilesystem: true }
volumeMounts: [{ name: tmp, mountPath: /tmp }]
volumes: [{ name: tmp, emptyDir: { medium: Memory, sizeLimit: 64Mi } }]
```

> **Follow-up trap:** "App crashes with `EROFS: read-only file system`." Find the write paths (often /tmp, `~/.cache`, nginx `/var/cache/nginx`, `/var/run`) and mount writable emptyDir/tmpfs at exactly those paths.

### Q63. What are Dockerfile best practices and how do you enforce them?
**Level:** Intermediate

**Pin base images (and ideally digests), use multi-stage builds, run as a numeric non-root user, use exec-form CMD/ENTRYPOINT, order layers for caching, clean up in the same RUN, use .dockerignore, no secrets in ARG/ENV/layers, add a HEALTHCHECK or probes, and add OCI labels. Enforce them with hadolint plus `docker build --check` plus a scanner in CI.**

```bash
hadolint Dockerfile                       # DL3008 pin apt versions, DL3025 use JSON CMD, DL4006 pipefail...
docker build --check .                    # BuildKit build checks (e.g. SecretsUsedInArgOrEnv, JSONArgsRecommended)
trivy config Dockerfile
docker init                               # generates best-practice Dockerfile/compose for common stacks
```

> **Follow-up trap:** "Should you pin apt package versions?" Hadolint says yes (DL3008), for reproducibility. In practice, pinned versions vanish from Debian mirrors and break builds. Many teams pin the base image digest instead and rebuild regularly for patches. State the trade-off.

### Q64. How should apps get config and secrets at runtime in containers?
**Level:** Intermediate

**Non-secret config goes in env vars (12-factor) or mounted config files. Secrets are better delivered as mounted files from a secret manager (Docker/Compose secrets at `/run/secrets/<name>`, K8s Secrets, Secrets Store CSI driver, External Secrets Operator) than as env vars. Env vars leak via `inspect`, crash dumps, child processes and logs.**

```yaml
# compose
services:
  api:
    secrets: [db_password]
    environment:
      DB_PASSWORD_FILE: /run/secrets/db_password
secrets:
  db_password:
    file: ./secrets/db_password.txt
```

Build the image once and promote the *same digest* through dev, stage and prod. Inject environment-specific config at runtime, never at build time.

> **Follow-up trap:** "Why not bake prod config into the image?" Then you need a different image per environment, which breaks build-once-promote-everywhere. Secrets also end up in the registry.

### Q65. What is the difference between `docker save`/`load` and `docker export`/`import`?
**Level:** Intermediate

**`save`/`load` work on *images*: they preserve all layers, tags, history and metadata (CMD, ENV). `export`/`import` work on a *container's* flattened filesystem: one layer, with all metadata lost (CMD, ENV, EXPOSE gone unless re-specified).**

```bash
docker save api:1.4.2 | gzip > api.tgz      # air-gapped transfer
docker load < api.tgz
docker export mycontainer > fs.tar
docker import --change 'CMD ["/app"]' fs.tar flat:1
```

> **Follow-up trap:** "Can export flatten an image to remove leaked secrets from history?" It flattens away earlier layers, but treat the secret as compromised and rotate it regardless.

### Q66. Why is `docker commit` discouraged?
**Level:** Intermediate

**`docker commit` snapshots a container's current state into an image. Nothing records how that state was produced, it is not reproducible or reviewable, it bloats easily, and it can capture secrets and junk. Images should come from a version-controlled Dockerfile.**

The only acceptable uses: forensic snapshots of a compromised or broken container, or quick experiments.

> **Follow-up trap:** "How do you capture a running container's state for incident forensics?" `docker commit` (or `docker export`) plus `docker diff <ctr>`, which lists A/C/D (added/changed/deleted) files versus the image, before you kill the container.

### Q67. What do `COPY --link`, `--chown` and `--chmod` do?
**Level:** Intermediate

**`--chown`/`--chmod` set ownership and permissions at copy time, which avoids an extra `RUN chown -R` layer that duplicates every file. `--link` creates the layer independently of the layers below it, so changing the base image doesn't invalidate it and BuildKit can rebase it without re-copying.**

```dockerfile
COPY --chown=10001:10001 --chmod=0550 --link --from=build /out/app /app/app
```

> **Follow-up trap:** "Why is my image twice as big after `RUN chown -R app /app`?" chown changes metadata on every file, so copy-on-write copies all of them into a new layer. Use `COPY --chown` instead.

### Q68. Explain Compose override files, profiles and variable interpolation.
**Level:** Intermediate

**Compose merges multiple files (`compose.yaml` plus `compose.override.yaml` is automatic, or explicit `-f a -f b`). Profiles enable optional services. `${VAR:-default}` interpolates from the shell environment or a `.env` file.**

```yaml
services:
  api: { image: "api:${TAG:-dev}" }
  mailhog:
    image: mailhog/mailhog
    profiles: ["debug"]          # only with --profile debug
```
```bash
docker compose -f compose.yaml -f compose.prod.yaml up -d
docker compose --profile debug up
docker compose config            # render merged, interpolated result (great for debugging)
```

The newer `include:` key composes multiple projects.

> **Follow-up trap:** "`.env` vs `env_file:`?" `.env` is for *Compose-file interpolation*. `env_file:` injects variables into the *container*. They are different things that people often confuse.

### Q69. Does Kubernetes use the Dockerfile HEALTHCHECK, USER, EXPOSE or VOLUME?
**Level:** Intermediate

**It ignores HEALTHCHECK and EXPOSE. It honors USER (unless `runAsUser` overrides it). VOLUME is effectively ignored: there is no auto-created volume, so data lands in the container's writable layer unless you mount a K8s volume there. ENTRYPOINT/CMD map to `command`/`args`, and ENV vars are kept and merged with the pod's `env`.**

> **Follow-up trap:** "Image declares `USER 10001` and the pod sets `runAsNonRoot: true` but fails with 'image will run as root'." The image probably uses a *named* user (`USER app`). The kubelet can't verify a name is non-root. Use a numeric UID or set `runAsUser`.

---

## Advanced / Tricky

### Q70. Why does the Docker layer cache not work in CI, and how do you fix it?
**Level:** Advanced

**Each CI job runs on a fresh, ephemeral runner with an empty local cache. Export and import the cache to external storage with BuildKit: the registry (`type=registry`), GitHub Actions cache (`type=gha`), S3/Azure Blob (`type=s3`/`type=azblob`), or a persistent remote builder.**

```bash
docker buildx build \
  --cache-from type=registry,ref=$ECR/api:buildcache \
  --cache-to   type=registry,ref=$ECR/api:buildcache,mode=max,image-manifest=true \
  -t $ECR/api:$SHA --push .
```
```yaml
- uses: docker/build-push-action@v6
  with:
    push: true
    tags: ${{ env.IMG }}:${{ github.sha }}
    cache-from: type=gha
    cache-to: type=gha,mode=max
```

`mode=max` caches *all* intermediate stages. The default `min` caches only the final image's layers, so multi-stage builders miss.

> **Follow-up trap:** "Cache restores, but `npm ci` still reruns every time." Something above it busts the cache: `COPY . .` before the install, a changing ARG (like a build timestamp or SHA) declared early, or a non-pinned base pulled with `--pull`. Move volatile ARGs to the last stage.

### Q71. What is wrong with `RUN apt-get update` on its own line?
**Level:** Advanced

**The cache key is the command text. A separate `RUN apt-get update` stays cached indefinitely, so when you later change the next `RUN apt-get install` line, it installs against a stale package index. You get 404 errors or outdated packages. Always combine update, install and cleanup in one RUN.**

```dockerfile
RUN apt-get update \
 && apt-get install -y --no-install-recommends ca-certificates curl \
 && rm -rf /var/lib/apt/lists/*
```

> **Follow-up trap:** "How do you force a refresh of security patches weekly?" Scheduled rebuilds with `--pull --no-cache` (or `--no-cache-filter` for the OS stage), Renovate/Dependabot to bump base image digests, and rebuild on base image updates.

### Q72. You delete a large file in a later layer, but the image size doesn't shrink. Why?
**Level:** Advanced

**Layers are immutable and additive. Deleting a file in layer N+1 adds a *whiteout* entry that hides it in the merged view, but the bytes still exist in layer N and are pulled and stored. You must never create the file in a committed layer at all (same-RUN cleanup, multi-stage, cache or bind mounts).**

```dockerfile
# Bad: 500MB still in image
COPY big-installer.tar /tmp/
RUN tar xf /tmp/big-installer.tar -C /opt && rm /tmp/big-installer.tar

# Good: never committed
RUN --mount=type=bind,source=big-installer.tar,target=/tmp/i.tar tar xf /tmp/i.tar -C /opt
```

> **Follow-up trap:** "Same question for secrets." Same answer, and worse: anyone who can pull the image can extract layer N. The secret must be rotated.

### Q73. A container can't reach a service running on the host's localhost. Why?
**Level:** Advanced

**Inside the container, `localhost` is the *container's own* network namespace, not the host's. Reach the host via `host.docker.internal` (built into Docker Desktop, and on Linux add `--add-host=host.docker.internal:host-gateway`), via the bridge gateway IP (`172.17.0.1`), or by using `--network host`. The host service must also listen on an interface reachable from the bridge, not only 127.0.0.1.**

```bash
docker run --add-host=host.docker.internal:host-gateway api
```

> **Follow-up trap:** "Same issue for two containers: API tries `localhost:5432` for Postgres in another container." Use the service or container name on a shared user-defined network (`db:5432`). `localhost` is only shared inside a single K8s pod.

### Q74. The app runs inside the container but `-p 8080:8080` gives "connection reset" or "empty reply". Why?
**Level:** Advanced

**The app is bound to `127.0.0.1` inside the container, so it accepts only connections from inside the container. Docker's port forwarding arrives on the container's `eth0` IP. The app must bind to `0.0.0.0` (or `::`).**

Classic offenders:
- Flask (`app.run()` defaults to 127.0.0.1)
- Vite/webpack dev servers
- Rails (`-b 0.0.0.0`)
- Spring Boot `server.address`

Check from inside the container with `ss -lntp` (or `netstat`).

> **Follow-up trap:** "Same symptom in K8s." A Service to the pod times out or is refused, and the readiness probe also fails, because the kubelet probes the pod IP, not localhost.

### Q75. What problems does musl (Alpine) cause compared with glibc?
**Level:** Advanced

**musl differs from glibc in DNS resolution, threading defaults, locale support and binary compatibility. Common issues: glibc-compiled binaries fail (`not found` despite the file existing, exit 127, missing loader), Python wheels compile from source, small default thread stack size causes crashes, and DNS behavior around `search`/`ndots` and TCP fallback is different.**

- Older musl versions did not fall back to TCP for large DNS responses. That was fixed in musl 1.2.4 (Alpine 3.18+).
- `/lib/ld-linux-x86-64.so.2: not found` means a glibc binary is on Alpine. Use `gcompat`, build static, or switch to a slim/distroless glibc base.

> **Follow-up trap:** "Why does a binary 'not found' when `ls` shows it there?" The *dynamic loader* referenced in the ELF header doesn't exist in the image. Check with `file` or `ldd`. CRLF line endings in a script's shebang cause the same message (`/bin/sh^M`).

### Q76. Why is mounting `/var/run/docker.sock` into a container dangerous?
**Level:** Advanced

**Whoever can talk to the Docker socket controls the daemon, which runs as root. They can start a privileged container that mounts the host's `/`, which is full host takeover. Mounting the socket into a CI job, a monitoring agent or a web app hands out root on the node.**

```bash
# from inside a container that has the socket:
docker run -it --privileged -v /:/host alpine chroot /host sh   # now root on host
```

Mitigations:
- Avoid mounting the socket at all.
- Use a socket proxy that allowlists read-only API calls (tecnativa/docker-socket-proxy).
- Use rootless Docker.
- In CI, use rootless BuildKit or Kaniko-style builders instead (Q77).

> **Follow-up trap:** "Is a read-only bind mount (`:ro`) of the socket safe?" No. `:ro` only prevents changing the socket *file*. API calls over the socket still work fully.

### Q77. How do you build container images inside Kubernetes or CI? Compare DinD, DooD, Kaniko and BuildKit.
**Level:** Advanced

**DooD (mounting the host socket) is effectively root on the node. DinD (`docker:dind`) needs `--privileged`. Both are risky in shared clusters. Prefer daemonless or rootless builders: rootless BuildKit (`moby/buildkit:rootless`, or a buildx Kubernetes driver), Buildah/Podman, or managed builders. Kaniko was the classic option, but Google archived the original project in 2025. Forks exist, so check maintenance status before adopting it.**

| Approach | Privileged? | Notes |
|---|---|---|
| DooD (socket mount) | Host root equivalent | Shares host cache; containers leak onto the host |
| DinD | `--privileged` | Isolated daemon, cold cache, nested overlay issues |
| Rootless BuildKit | No (needs seccomp/AppArmor unconfined or user ns) | Modern default, full Dockerfile support, registry cache |
| Buildah | Can be rootless | Red Hat ecosystem |
| Kaniko | No | Archived upstream (2025); community forks |
| Cloud builders (CodeBuild, ACR Tasks `az acr build`, Cloud Build) | n/a | Offload builds entirely |

On EKS/AKS with containerd, the node has no Docker daemon to borrow anyway.

> **Follow-up trap:** "Why did Jenkins agents on K8s break after the dockershim removal?" They mounted `/var/run/docker.sock` from the node, and nodes now run containerd only. Switch to BuildKit, Buildah or a remote builder.

### Q78. A team's image is 2.1 GB. Walk through how you'd shrink it.
**Level:** Advanced

**Measure first, then attack the biggest layers: switch to a slim or distroless base, use a multi-stage build so only artifacts ship, remove dev dependencies and build tools, clean caches in the same RUN or use cache mounts, fix .dockerignore, and remove accidental large COPYs. A typical result is 100 to 300 MB.**

1. `docker history --no-trunc img` / `dive img` to find the large layers and wasted space.
2. Usual findings: full `node`/`python` base (about 1 GB), `COPY . .` including `.git`/`node_modules`/datasets, `apt` caches, build toolchains (gcc, JDK instead of JRE), test fixtures, `chown -R` duplicating layers.
3. Fixes: multi-stage (`npm ci` + build in builder, then `npm prune --omit=dev`), runtime base `node:22-slim` or distroless, `.dockerignore`, `--no-install-recommends`, `COPY --chown`.
4. For the JVM: `jlink` a custom runtime, or use a JRE base. Layered Spring Boot jars give better caching.
5. Verify with `trivy` (fewer CVEs) and a test run, and set a CI size budget.

> **Follow-up trap:** "Does a smaller image matter if nodes cache it?" Yes. It means faster cold starts and scale-out (new nodes pull every image), less registry egress, faster CI, and fewer CVEs. Lazy-loading (SOCI on AWS, artifact streaming on AKS, eStargz) is a complementary fix for big images.

### Q79. Docker-published ports bypass the host firewall (UFW/firewalld). Why, and how do you fix it?
**Level:** Advanced

**Docker inserts DNAT rules in the `nat` table and its own FORWARD-chain rules. Traffic to a published port is NATed before it hits UFW's INPUT rules, so the port is reachable from the internet even though UFW "denies" it.**

Fixes:
- Bind published ports to specific IPs: `-p 127.0.0.1:5432:5432`.
- Add filtering rules in the `DOCKER-USER` chain, which Docker evaluates first and never overwrites.
- Use cloud security groups / NSGs as the real perimeter.

```bash
iptables -I DOCKER-USER -i eth0 ! -s 10.0.0.0/8 -j DROP
```

> **Follow-up trap:** "Can you set `iptables: false` in daemon.json?" You can, but then container networking and NAT break unless you write all the rules yourself. This is rarely the right answer. Newer engines also support nftables backends; the DOCKER-USER concept still applies.

### Q80. You mount an empty volume over a directory that has files in the image. What happens?
**Level:** Advanced

**For a new, empty named volume, Docker *copies* the image's content at that path into the volume on first mount, then mounts it. A bind mount, an already-populated volume, or a Kubernetes volume (emptyDir, PVC) *hides* the image content entirely. Nothing is copied.**

This is why:
- Postgres initializes its data directory only once (`docker-entrypoint-initdb.d` scripts run only when the data directory is empty).
- Mounting a K8s ConfigMap at `/etc/nginx` wipes every other file in it. Use `subPath` for single files, or mount to a dedicated directory.

> **Follow-up trap:** "`subPath`-mounted ConfigMap doesn't update when the ConfigMap changes." Correct: subPath mounts are not refreshed. Restart the pods (or use a checksum annotation, or Reloader).

### Q81. A bind mount gives "Permission denied" in a non-root container. Why and how do you fix it?
**Level:** Advanced

**File access is checked by numeric UID/GID. The host directory is owned by, for example, UID 1000 while the container runs as 10001 (or the reverse), and there is no name translation. Fix it by matching UIDs, adjusting ownership or group, or using user namespaces/idmapped mounts.**

Options:
- Run with the host user: `docker run --user "$(id -u):$(id -g)" -v "$PWD":/app ...` (common in dev).
- `chown`/`chgrp` the host directory to the container UID, or use a shared group with setgid.
- On SELinux hosts (RHEL/Fedora), add `:z`/`:Z` to the volume to relabel it (`-v /data:/data:Z`). Without that, access is denied even with correct UIDs.
- In K8s, `securityContext.fsGroup` makes volumes group-owned by that GID (`fsGroupChangePolicy: OnRootMismatch` speeds it up for big volumes).

> **Follow-up trap:** "Pod with a large PVC takes minutes to start." The kubelet is recursively chowning the volume for `fsGroup`. Set `fsGroupChangePolicy: "OnRootMismatch"`.

### Q82. The app doesn't shut down gracefully during deploys. How do you diagnose it?
**Level:** Advanced

**Check who is PID 1 and whether SIGTERM reaches the app: `docker exec ctr ps -ef` or `cat /proc/1/cmdline`. If PID 1 is `sh`, `npm`, `yarn` or a wrapper script without `exec`, the signal is not forwarded. Fix with exec-form CMD, `exec "$@"` in scripts, `--init`/tini, and add SIGTERM handlers that drain connections.**

Test it:
```bash
docker run -d --name t myapp
time docker stop t          # ~10s => SIGTERM ignored; <1s => handled
docker inspect t -f '{{.State.ExitCode}}'   # 137 bad, 0/143 good
```

In K8s, also add a short `preStop` sleep so endpoints are removed from load balancers before the app stops accepting connections (see the Kubernetes file).

> **Follow-up trap:** "Using `CMD ["npm","start"]` in exec form, so I'm fine?" Not necessarily. npm is PID 1 and spawns `sh -c node ...`. Signal forwarding through npm/sh has historically been unreliable. Run `node` directly.

### Q83. Is the JVM, Node or Go runtime aware of container memory and CPU limits?
**Level:** Advanced

**Modern runtimes read cgroup limits, but defaults may still be wrong for you. The JVM (10+/8u191+) is container-aware, yet by default its heap is only 25% of the limit, so set `-XX:MaxRAMPercentage=75`. Node's V8 heap limit depends on version (newer Node versions consider cgroup memory), so set `--max-old-space-size` explicitly. Go 1.19+ honors `GOMEMLIMIT` (set it manually or via automemlimit), and Go 1.25 made `GOMAXPROCS` cgroup-CPU-aware.**

```dockerfile
ENV JAVA_TOOL_OPTIONS="-XX:MaxRAMPercentage=75 -XX:+ExitOnOutOfMemoryError"
ENV NODE_OPTIONS="--max-old-space-size=384"   # for a 512Mi limit
```

Leave headroom for non-heap memory: metaspace, thread stacks, direct buffers, native libs. Exit 137 OOMKill with a heap that "looks fine" usually means native or non-heap memory growth.

> **Follow-up trap:** "Java app throttled heavily with a 1-CPU limit." The JVM sizes GC and ForkJoin threads from available processors. It may run too many or too few. Set `-XX:ActiveProcessorCount` if needed, and check CFS throttling.

### Q84. How do you make Docker builds reproducible and supply-chain safe?
**Level:** Advanced

**Pin everything: base images by digest, lockfiles for dependencies, CI actions by SHA, the Dockerfile frontend via `# syntax=`. Build in clean, ephemeral CI from a trusted source, generate SBOM and provenance, sign the digest, and verify signatures at admission. Use `SOURCE_DATE_EPOCH` if you need bit-for-bit reproducibility.**

```dockerfile
# syntax=docker/dockerfile:1.12
FROM python:3.13-slim@sha256:<digest>
```
```bash
SOURCE_DATE_EPOCH=$(git log -1 --format=%ct) docker buildx build \
  --output type=image,rewrite-timestamp=true ...
```

Let Renovate or Dependabot bump digests via PRs, so pinning doesn't freeze security patches.

> **Follow-up trap:** "Pinning by digest means you never get patches?" Right, unless automation updates the digests. Pinning plus automated bump PRs plus rebuilds is the answer.

### Q85. Give a cheat sheet of common Docker CLI commands.
**Level:** Intermediate

**Know the lifecycle commands (run, ps, logs, exec, stop, rm), image commands (build, tag, push, pull, images, rmi), inspection (inspect, stats, top, diff, events), and cleanup (prune, system df).**

| Command | What it does |
|---|---|
| `docker run -d --name api -p 8080:8080 -e K=V img:tag` | Create + start a container (detached) |
| `docker run --rm -it img sh` | Throwaway interactive container |
| `docker create` / `docker start` | Create without starting / start existing |
| `docker ps` / `docker ps -a` | Running / all containers |
| `docker logs -f --tail 100 api` | Follow logs |
| `docker exec -it api sh` | Shell into running container |
| `docker stop api` / `docker kill api` | Graceful (SIGTERM then SIGKILL) / immediate |
| `docker restart api` | Stop + start |
| `docker rm -f api` | Remove (force-stop first) |
| `docker inspect api` | Full JSON config/state |
| `docker stats` | Live CPU/mem/net/io per container |
| `docker top api` | Processes in container |
| `docker diff api` | Files changed vs image |
| `docker cp api:/app/log.txt .` | Copy files in/out |
| `docker port api` | Show published ports |
| `docker update --memory 1g api` | Change limits live |
| `docker events` | Stream daemon events |
| `docker build -t img:tag .` | Build image |
| `docker buildx build --platform linux/amd64,linux/arm64 --push -t img:tag .` | Multi-arch build + push |
| `docker images` / `docker image ls` | List images |
| `docker history img` | Layers + sizes |
| `docker tag src dst` | Add a tag |
| `docker pull` / `docker push` | Download / upload |
| `docker rmi img` | Remove image |
| `docker login registry` | Authenticate |
| `docker save` / `docker load` | Image ↔ tarball |
| `docker export` / `docker import` | Container FS ↔ tarball (flattened) |
| `docker commit api img:debug` | Snapshot container (forensics only) |
| `docker volume create/ls/inspect/rm/prune` | Manage volumes |
| `docker network create/ls/inspect/connect/rm` | Manage networks |
| `docker system df` | Disk usage |
| `docker system prune -a --volumes` | Aggressive cleanup |
| `docker builder prune` | Clear build cache |
| `docker compose up -d / down / ps / logs / exec` | Compose lifecycle |
| `docker context ls/use` | Switch target daemon (remote host, Desktop) |
| `docker scout cves img` | Docker's CVE analysis |
| `docker init` | Scaffold Dockerfile + compose for a project |

> **Follow-up trap:** "Difference between `docker rm` and `docker rmi`?" `rm` removes containers and `rmi` removes images. An image used by any container (even a stopped one) can't be removed without `-f`.

### Q86. What has changed in the Docker ecosystem in recent years that interviewers expect you to know?
**Level:** Advanced

**BuildKit is the default builder (Engine 23+). Compose v2 (`docker compose`) replaced the Python v1, and the `version:` key is obsolete. cgroup v2 is the norm. Kubernetes dropped dockershim (1.24), so nodes run containerd or CRI-O. Supply-chain features are standard: SBOM and provenance attestations, cosign. The containerd image store is becoming the default in Docker Engine (enabling multi-platform images locally).**

Other points worth naming:
- `docker init`, `docker debug`, `docker scout`, `docker compose watch`, and `docker build --check`.
- Docker Hub pull rate limits push teams toward mirrors and pull-through caches.
- Hardened/minimal images (distroless, Chainguard, Docker Hardened Images).
- Docker Desktop requires a paid subscription for larger companies (per Docker's licensing terms), which led some teams to Podman Desktop, Rancher Desktop, Colima or OrbStack.

> **Follow-up trap:** "Is Docker still relevant if K8s doesn't use it?" Yes, as a developer and build tool: Dockerfiles, BuildKit, Compose. The *runtime* in production clusters is containerd or CRI-O.

### Q87. How would you explain the full path from a Dockerfile to a running pod in production?
**Level:** Advanced

**Dockerfile → BuildKit build in CI (cached, multi-stage, multi-arch) → scan (Trivy) → SBOM and provenance → sign (cosign) → push by digest to ECR/ACR → GitOps commit of the new digest → Argo CD syncs → API server admission verifies the signature and policy → scheduler places the pod → kubelet asks containerd via CRI to pull by digest → runc starts the container under cgroups and namespaces → probes gate traffic.**

This answer ties together build, supply chain, deployment and runtime. It is a good closing answer for a "walk me through your pipeline" question.

> **Follow-up trap:** "Where does the image *tag* still matter in that flow?" Only for humans and for tooling that resolves tag to digest. What actually runs is pinned by digest, which makes rollback exact: revert the Git commit, and Argo CD redeploys the previous digest.
