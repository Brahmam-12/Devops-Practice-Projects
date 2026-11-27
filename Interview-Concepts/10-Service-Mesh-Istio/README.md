# Service Mesh & Istio — Interview Concepts

**How to use:** Give the bold one-liner first, then go deeper with the YAML/commands, and have the follow-up trap ready. Reflects Istio in late 2026: sidecar and ambient (GA since 1.24) data planes, Gateway API as the preferred ingress/waypoint API, and the Istio vs Linkerd vs Cilium landscape.

## Table of Contents

1. [Fundamentals](#1-fundamentals) — Q1–Q6
2. [Ambient Mode](#2-ambient-mode) — Q7–Q10
3. [Traffic Management](#3-traffic-management) — Q11–Q22
4. [Security (mTLS, AuthN, AuthZ)](#4-security-mtls-authn-authz) — Q23–Q29
5. [Observability](#5-observability) — Q30–Q32
6. [Operations, Debugging & Trade-offs](#6-operations-debugging--trade-offs) — Q33–Q40

---

## 1. Fundamentals

### Q1. What is a service mesh and what problems does it solve?
**Level:** Basic

**A service mesh is an infrastructure layer that handles service-to-service communication transparently to the application, providing mutual TLS and identity, traffic control (routing, retries, timeouts, circuit breaking), and uniform telemetry, without changing application code.**

Without a mesh, each team implements TLS, retries, and metrics in each language's libraries, inconsistently. A mesh moves that into proxies managed centrally by a control plane.

Typical drivers: zero-trust/mTLS compliance, canary and traffic shifting, consistent golden-signal metrics across polyglot services, and fine-grained service-to-service authorization.

> **Follow-up trap:** "Do we need a mesh for 5 services?" Probably not. A mesh adds latency, resource cost, upgrade burden, and a new failure domain. If the requirement is only "encrypt pod traffic", CNI-level encryption (WireGuard in Cilium/Calico) or ambient-mode L4 may be enough. Adopt a mesh for a concrete requirement, not by default.

### Q2. Explain data plane vs control plane in Istio.
**Level:** Basic

**The data plane is the set of proxies that carry traffic: Envoy sidecars in each pod (sidecar mode), or per-node ztunnels plus optional waypoint Envoys (ambient mode). The control plane is `istiod`, which watches Kubernetes and Istio config, computes proxy configuration, pushes it via xDS, and issues workload certificates.**

```
          istiod (Pilot: xDS config | CA: certs | webhook: injection/validation)
             | xDS (gRPC)            | SDS certs
   +---------v---------+     +-------v-----------+
   | Pod A [app|envoy] | <=> | Pod B [app|envoy] |    mTLS between proxies
   +-------------------+     +-------------------+
```

> **Follow-up trap:** "If istiod goes down, does traffic stop?" No. Proxies keep their last known config and certificates, so existing traffic keeps flowing. But new pods can't get config or certs (sidecar injection also fails if the webhook is unavailable), config changes don't propagate, and certificates (default 24h lifetime) eventually expire if istiod stays down long enough.

### Q3. What does istiod do?
**Level:** Intermediate

**istiod is the single control-plane binary that merged the old Pilot, Citadel, and Galley: it does service discovery and translates VirtualService/DestinationRule/etc. into Envoy config (xDS), acts as the certificate authority issuing SPIFFE identities to workloads, runs the sidecar-injection mutating webhook, and validates Istio config.**

```bash
istioctl proxy-status          # which proxies are connected and in sync (SYNCED/STALE)
kubectl -n istio-system logs deploy/istiod | grep -i error
```

> **Follow-up trap:** "istiod CPU spikes whenever we deploy." Every endpoint or config change triggers pushes to every proxy that might need it. In big meshes, scope config with the `Sidecar` resource (or `exportTo`) and discovery selectors (`meshConfig.discoverySelectors`), so each proxy only receives the services it actually calls.

### Q4. How does sidecar injection and traffic interception work?
**Level:** Intermediate

**A mutating webhook adds the `istio-proxy` container (and an init container or relies on the Istio CNI plugin) to pods in labeled namespaces. iptables rules in the pod's network namespace redirect all inbound and outbound TCP traffic to Envoy (ports 15006 inbound and 15001 outbound), so the app is unaware of the proxy.**

```bash
kubectl label namespace payments istio-injection=enabled         # default revision
kubectl label namespace payments istio.io/rev=1-28 --overwrite    # revision-based (canary upgrades)
kubectl rollout restart deployment -n payments                    # injection only happens at pod creation
```

The `istio-init` container needs `NET_ADMIN`/`NET_RAW`. The **Istio CNI node agent** sets up the redirection from the node instead, so app pods don't need elevated capabilities (important under PSA `restricted`).

> **Follow-up trap:** "I labeled the namespace but pods have no sidecar." Injection happens only at pod creation, so existing pods need a restart. Also check for a `sidecar.istio.io/inject: "false"` label on the pod, a conflicting `istio.io/rev` label, `hostNetwork: true` pods (never injected), or the webhook's namespaceSelector not matching the revision you installed.

### Q5. What problems does the sidecar model cause with app startup, shutdown, and Jobs?
**Level:** Advanced

**Ordering. The app can start before Envoy is ready (outbound calls fail at startup), Envoy can exit before the app finishes draining (in-flight calls fail at shutdown), and a Job never completes because the sidecar keeps running after the main container exits.**

Fixes:
- **Native sidecar containers** (Kubernetes sidecars: init containers with `restartPolicy: Always`, GA in 1.33). Istio injects the proxy this way on supporting clusters: it starts before the app containers and terminates after them, and Jobs complete normally.
- On older setups: `holdApplicationUntilProxyStarts: true` (start ordering) and `EXIT_ON_ZERO_ACTIVE_CONNECTIONS` / `terminationDrainDuration` (shutdown), and for Jobs, calling `curl -X POST localhost:15020/quitquitquit` at the end.
- Or use ambient mode, which has no sidecar at all.

```yaml
metadata:
  annotations:
    proxy.istio.io/config: |
      holdApplicationUntilProxyStarts: true
```

> **Follow-up trap:** "Our init container can't reach the database." Classic init containers run before the sidecar starts, so their traffic is redirected to a proxy that doesn't exist yet. Run them as the Istio proxy UID (1337) to bypass redirection, exclude the port (`traffic.sidecar.istio.io/excludeOutboundPorts`), or rely on native sidecar ordering.

### Q6. How does Istio decide which protocol a port carries, and why does it matter?
**Level:** Intermediate

**Istio needs to know if traffic is HTTP, HTTP/2, gRPC, or opaque TCP to apply L7 features. It uses the Service port's `appProtocol` field or the port name prefix (`http-`, `grpc-`, `tcp-`), and otherwise falls back to protocol sniffing.**

```yaml
apiVersion: v1
kind: Service
metadata: { name: api }
spec:
  ports:
  - name: http-web
    port: 80
    targetPort: 8080
    appProtocol: http      # explicit beats sniffing
  - name: tcp-postgres
    port: 5432
    appProtocol: tcp
```

> **Follow-up trap:** "Retries and header routing don't work for one service." The port is treated as TCP (wrong name or failed sniffing), so only L4 features apply. Also, server-first protocols (MySQL, some databases) break with sniffing because the client waits for the server; name them `tcp-` or `mysql`.

---

## 2. Ambient Mode

### Q7. What is Istio ambient mode?
**Level:** Intermediate

**Ambient mode (GA since Istio 1.24) is a sidecarless data plane split into two layers: a per-node `ztunnel` (written in Rust) handles L4 (mTLS, identity, L4 authorization, TCP telemetry) for all ambient pods on that node, and optional `waypoint` proxies (Envoy, deployed per namespace or service account) handle L7 (HTTP routing, retries, L7 authorization) only where you need it.**

```bash
istioctl install --set profile=ambient
kubectl label namespace payments istio.io/dataplane-mode=ambient   # no pod restart needed
istioctl waypoint apply -n payments --enroll-namespace              # add L7 for the namespace
```

Traffic between ztunnels is tunnelled over **HBONE** (HTTP CONNECT over mTLS, port 15008).

> **Follow-up trap:** "We enabled ambient and VirtualService retries and header-based AuthorizationPolicies stopped working." Without a waypoint, there is no L7 proxy in the path. ztunnel only enforces L4 policy. L7 features need a waypoint for the destination service/namespace.

### Q8. How do ztunnel and waypoints differ, and how are waypoints declared?
**Level:** Advanced

**ztunnel is a node-level, shared, L4-only proxy that every ambient pod's traffic goes through (redirected by the Istio CNI agent). A waypoint is a regular Envoy Deployment, declared as a Gateway API `Gateway` with class `istio-waypoint`, that handles L7 for the workloads that opt into it, and it's applied on the destination side.**

```yaml
apiVersion: gateway.networking.k8s.io/v1
kind: Gateway
metadata:
  name: waypoint
  namespace: payments
  labels:
    istio.io/waypoint-for: service      # service | workload | all | none
spec:
  gatewayClassName: istio-waypoint
  listeners:
  - name: mesh
    port: 15008
    protocol: HBONE
---
# enroll a namespace or a single service to use it
# kubectl label ns payments istio.io/use-waypoint=waypoint
```

> **Follow-up trap:** "A ztunnel crash takes out every pod on the node?" Yes, ztunnel is a per-node shared component, so its availability and resource sizing matter (it's a DaemonSet with node-level blast radius). With sidecars, a proxy failure affects one pod. That's a real trade-off to name.

### Q9. Sidecar vs ambient — what are the trade-offs?
**Level:** Advanced

**Ambient cuts resource overhead and operational friction (no injection, no pod restarts to join or upgrade the mesh, no startup/Job issues) and lets you pay for L7 only where needed. Sidecar gives per-pod isolation, the most mature feature set, and L7 everywhere by default.**

| | Sidecar | Ambient |
|---|---|---|
| Proxy per | Pod | Node (ztunnel) + optional waypoint per namespace/SA |
| Resource cost | Envoy per pod (CPU/memory reservations add up) | Much lower, especially L4-only |
| Joining / upgrading | Pod restart required | Label namespace; ztunnel upgrade is node-level |
| L7 features | Everywhere | Only through waypoints |
| Blast radius | One pod | Node (ztunnel) / namespace (waypoint) |
| Latency | Two Envoy hops per request | L4: lightweight; L7: one Envoy hop (waypoint) |
| Maturity | Longest track record | GA since 1.24; multicluster and some features newer |

> **Follow-up trap:** "Can both modes run in the same mesh?" Yes. Sidecar and ambient workloads interoperate in one mesh, which allows gradual migration namespace by namespace.

### Q10. How does traffic get into ztunnel without iptables in each pod?
**Level:** Advanced

**The Istio CNI node agent configures redirection inside each ambient pod's network namespace when the pod starts (or when its namespace is enrolled), sending traffic to a ztunnel socket listening inside that pod's netns. The application pod spec is unchanged and needs no extra containers or capabilities.**

> **Follow-up trap:** "Ambient doesn't work with our CNI." Ambient requires compatibility between the Istio CNI agent and the primary CNI (Cilium needs specific settings, such as not using socket-level LB in a way that bypasses redirection). Check the platform prerequisites for your CNI (EKS VPC CNI, Azure CNI, Cilium, Calico) before rollout.

---

## 3. Traffic Management

### Q11. VirtualService vs DestinationRule — what does each do?
**Level:** Basic

**A VirtualService defines *how requests are routed* to a destination (match on host, path, headers; split by weight; retries, timeouts, fault injection, rewrites). A DestinationRule defines *what happens to traffic once routed to a destination* (subsets by labels, load-balancing algorithm, connection pools, outlier detection, client TLS).**

```yaml
apiVersion: networking.istio.io/v1
kind: DestinationRule
metadata: { name: reviews }
spec:
  host: reviews.default.svc.cluster.local
  trafficPolicy:
    loadBalancer: { simple: LEAST_REQUEST }
  subsets:
  - { name: v1, labels: { version: v1 } }
  - { name: v2, labels: { version: v2 } }
---
apiVersion: networking.istio.io/v1
kind: VirtualService
metadata: { name: reviews }
spec:
  hosts: [reviews]
  http:
  - match:
    - headers: { x-beta-user: { exact: "true" } }
    route:
    - destination: { host: reviews, subset: v2 }
  - route:
    - destination: { host: reviews, subset: v1 }
```

> **Follow-up trap:** "VirtualService references subset v2 and every request returns 503 with `NR`/no healthy upstream." The DestinationRule defining the subset is missing, applied later, or in a namespace not visible (`exportTo`). Apply DestinationRules before (or with) the VirtualService that uses their subsets, and remove VS references before deleting subsets.

### Q12. How do you do a canary (90/10) traffic split with Istio?
**Level:** Intermediate

**Deploy both versions behind the same Service with a `version` label, define subsets in a DestinationRule, and set weights in the VirtualService. Shift the weights progressively, ideally automated by Argo Rollouts or Flagger with metric analysis.**

```yaml
apiVersion: networking.istio.io/v1
kind: VirtualService
metadata: { name: payments-api }
spec:
  hosts: [payments-api]
  http:
  - route:
    - destination: { host: payments-api, subset: stable }
      weight: 90
    - destination: { host: payments-api, subset: canary }
      weight: 10
```

Or with Gateway API (preferred in new setups, and the only routing API for ambient waypoints):
```yaml
apiVersion: gateway.networking.k8s.io/v1
kind: HTTPRoute
metadata: { name: payments-api }
spec:
  parentRefs: [{ group: "", kind: Service, name: payments-api, port: 80 }]   # GAMMA mesh routing
  rules:
  - backendRefs:
    - { name: payments-api-stable, port: 80, weight: 90 }
    - { name: payments-api-canary, port: 80, weight: 10 }
```

> **Follow-up trap:** "Weight is 90/10 but the canary gets almost no traffic from one client." Weights are applied per request by the *client-side* proxy. Clients without a proxy (outside the mesh, or hitting pod IPs directly) bypass the split. Also, long-lived HTTP/2 or gRPC connections are fine (per-request), but raw TCP splitting is per connection.

### Q13. What's the difference between the Istio `Gateway` resource and the Kubernetes Gateway API?
**Level:** Intermediate

**The Istio `networking.istio.io` `Gateway` configures listeners (ports, hosts, TLS) on a separately deployed ingress gateway Envoy, and VirtualServices bind to it. The Kubernetes Gateway API (`gateway.networking.k8s.io`) is the upstream standard: Istio implements it and auto-deploys a gateway Deployment and Service per `Gateway`. Istio now recommends Gateway API for new configurations.**

```yaml
# Istio API
apiVersion: networking.istio.io/v1
kind: Gateway
metadata: { name: public, namespace: istio-ingress }
spec:
  selector: { istio: ingressgateway }
  servers:
  - port: { number: 443, name: https, protocol: HTTPS }
    hosts: ["api.example.com"]
    tls: { mode: SIMPLE, credentialName: api-tls }
---
apiVersion: networking.istio.io/v1
kind: VirtualService
metadata: { name: api, namespace: payments }
spec:
  hosts: ["api.example.com"]
  gateways: ["istio-ingress/public"]
  http:
  - route: [{ destination: { host: payments-api.payments.svc.cluster.local, port: { number: 80 } } }]
```

> **Follow-up trap:** "`credentialName` secret exists but the gateway serves no cert." The TLS Secret must be in the **same namespace as the gateway deployment** (not the app namespace), since the gateway reads it via SDS.

### Q14. What is a ServiceEntry and what does `outboundTrafficPolicy` do?
**Level:** Intermediate

**A ServiceEntry adds external services (SaaS APIs, databases outside the cluster, VMs) to Istio's service registry, so mesh features (metrics, retries, TLS origination, routing through egress gateways) apply to them. `outboundTrafficPolicy: REGISTRY_ONLY` blocks any egress to hosts not in the registry, making ServiceEntries an egress allow-list.**

```yaml
apiVersion: networking.istio.io/v1
kind: ServiceEntry
metadata: { name: stripe }
spec:
  hosts: ["api.stripe.com"]
  location: MESH_EXTERNAL
  ports:
  - { number: 443, name: tls, protocol: TLS }
  resolution: DNS
```
```yaml
# IstioOperator / Helm values
meshConfig:
  outboundTrafficPolicy:
    mode: REGISTRY_ONLY     # default ALLOW_ANY
```

> **Follow-up trap:** "Is REGISTRY_ONLY a security control?" Only weakly. A compromised app could bypass the sidecar (e.g. a pod without injection, or traffic from UID 1337). Pair it with NetworkPolicy/CNI egress controls and an egress gateway on dedicated nodes for real egress enforcement.

### Q15. Why and how would you use an egress gateway?
**Level:** Advanced

**To force all traffic to certain external hosts through dedicated proxies: for a stable set of source IPs (the egress nodes) that partners can allow-list, for central auditing and policy, and for TLS origination in one place.**

It takes a ServiceEntry, a Gateway on the egress gateway, a VirtualService routing mesh → egress gateway → external, and a NetworkPolicy blocking direct egress from app pods so it can't be bypassed.

> **Follow-up trap:** "Traffic goes out the egress gateway in Kiali, but the partner still sees random node IPs." The egress gateway pods run on arbitrary nodes and traffic leaves via each node's NAT. Pin egress gateways to a dedicated node pool whose outbound path has a fixed IP (NAT gateway / static public IP).

### Q16. How do timeouts and retries work, and what are the defaults?
**Level:** Intermediate

**Configured per route in the VirtualService. By default Istio applies no HTTP request timeout and retries twice on connection failures and some retriable errors (connect-failure, refused-stream, unavailable, cancelled, retriable-status-codes). Set explicit timeouts and retry policies per route.**

```yaml
http:
- route: [{ destination: { host: payments-api } }]
  timeout: 3s                     # overall budget, including retries
  retries:
    attempts: 3
    perTryTimeout: 1s
    retryOn: "5xx,reset,connect-failure,retriable-4xx"
```

> **Follow-up trap:** "Retries made the outage worse." Retries multiply load (3 retries at every one of 4 hops = up to 4^4 requests) — a retry storm. Retry only idempotent calls, retry at one layer (usually the edge or caller), keep `attempts × perTryTimeout` inside the overall timeout, and pair with circuit breaking. Retrying non-idempotent POSTs can double-charge payments.

### Q17. How does circuit breaking work in Istio?
**Level:** Advanced

**Circuit breaking in Istio is connection-pool limiting in the DestinationRule: caps on TCP connections, pending HTTP requests, requests per connection, and concurrent requests. When exceeded, Envoy fails fast with 503 (response flag `UO`, upstream overflow) instead of queuing and cascading the latency.**

```yaml
apiVersion: networking.istio.io/v1
kind: DestinationRule
metadata: { name: inventory }
spec:
  host: inventory
  trafficPolicy:
    connectionPool:
      tcp:
        maxConnections: 100
        connectTimeout: 2s
      http:
        http1MaxPendingRequests: 50
        http2MaxRequests: 200
        maxRequestsPerConnection: 0
    outlierDetection:
      consecutive5xxErrors: 5
      interval: 10s
      baseEjectionTime: 30s
      maxEjectionPercent: 50
```

> **Follow-up trap:** "Limits are per what?" Per client proxy (per Envoy), not global. 50 client pods × `maxConnections: 100` = up to 5,000 connections to the service. Size limits per caller instance.

### Q18. What is outlier detection, and how is it different from health checks?
**Level:** Advanced

**Outlier detection is passive health checking: each client proxy watches real responses and temporarily ejects individual endpoints that return consecutive errors (5xx/gateway errors/connect failures) from its load-balancing pool, with exponentially growing ejection time. Kubernetes readiness probes are active checks by the kubelet that remove a pod from the Service for everyone.**

Use it for "one bad pod" scenarios (bad node, stuck JVM, broken local cache) where the readiness probe still passes.

> **Follow-up trap:** "`maxEjectionPercent: 100` with a 3-replica service — risk?" A downstream dependency failure makes all pods return 5xx, so every endpoint gets ejected and the service is completely unavailable (Envoy then enters panic mode and routes to all hosts anyway). Keep `maxEjectionPercent` moderate, and make sure the errors come from the pod itself, not from its dependencies.

### Q19. How do you do fault injection, and why?
**Level:** Intermediate

**Use VirtualService `fault` to inject delays or HTTP aborts for a percentage of (optionally matched) requests. It tests resilience — timeouts, retries, fallbacks, circuit breakers — in a controlled way (chaos engineering at L7) without changing code.**

```yaml
http:
- match:
  - headers: { x-chaos: { exact: "on" } }       # only test traffic
  fault:
    delay: { percentage: { value: 50 }, fixedDelay: 5s }
    abort: { percentage: { value: 10 }, httpStatus: 503 }
  route: [{ destination: { host: ratings } }]
- route: [{ destination: { host: ratings } }]
```

> **Follow-up trap:** "We injected faults and set retries/timeouts on the same route, but they had no effect." Per the Istio docs, timeouts and retries configured on a route are not applied to faults injected on that same route. Inject the fault on the callee's route and put the timeout/retry policy on the caller's route, then test end-to-end from the actual calling service.

### Q20. What does the `Sidecar` resource do and why does it matter at scale?
**Level:** Advanced

**By default every sidecar receives configuration for every service in the mesh, so memory and istiod push cost grow with mesh size. The `Sidecar` resource limits which hosts a workload's proxy knows about (egress) and can configure its inbound listeners, cutting proxy memory and push time dramatically.**

```yaml
apiVersion: networking.istio.io/v1
kind: Sidecar
metadata: { name: default, namespace: payments }
spec:
  egress:
  - hosts:
    - "./*"                    # own namespace
    - "istio-system/*"
    - "shared-services/redis.shared-services.svc.cluster.local"
```

> **Follow-up trap:** "After applying a Sidecar resource, calls to another namespace return 502/`NR`." That host isn't in the egress list, so the proxy has no route (with `REGISTRY_ONLY` it's blocked; with `ALLOW_ANY` it goes through as passthrough with no mesh features). Keep the dependency list in sync with reality, or scope with `exportTo` instead.

### Q21. How does Istio do locality-aware load balancing and failover?
**Level:** Advanced

**Istio prefers endpoints in the same region/zone as the caller (using node topology labels) and fails over to other zones or regions when local endpoints are unhealthy. Failover requires outlier detection to be configured, so Envoy can tell which endpoints are unhealthy.**

```yaml
trafficPolicy:
  loadBalancer:
    simple: ROUND_ROBIN
    localityLbSetting:
      enabled: true
      failover:
      - { from: eu-west-1, to: eu-central-1 }
  outlierDetection:
    consecutive5xxErrors: 3
    interval: 10s
    baseEjectionTime: 1m
```

This also reduces cross-AZ data transfer costs on AWS/Azure.

> **Follow-up trap:** "Locality LB is enabled, but traffic is still spread across zones." Without `outlierDetection` in the DestinationRule, locality failover/priority doesn't kick in. And if one zone has far fewer replicas, keeping traffic local overloads it; use `distribute` weights or balanced topology spread.

### Q22. What do Envoy response flags like `UH`, `UF`, `UO`, `NR`, `URX`, `UC` mean?
**Level:** Advanced

**They appear in Envoy access logs and explain *why* a request failed at the proxy layer, which is the fastest way to triage 503s in a mesh.**

| Flag | Meaning | Typical cause |
|---|---|---|
| `NR` | No route configured | Missing VS/DR subset, wrong host, Sidecar scope, port protocol |
| `UH` | No healthy upstream | All endpoints ejected or not ready; subset label matches no pods |
| `UF` | Upstream connection failure | mTLS mismatch, app not listening, NetworkPolicy |
| `UO` | Upstream overflow | Circuit breaker (connectionPool) limit hit |
| `URX` | Retry/connect limit exceeded | Retries exhausted |
| `UC` | Upstream connection termination | Keep-alive race: app closed idle connection Envoy reused |
| `UT` | Upstream request timeout | VS timeout hit |
| `DC` | Downstream connection termination | Client gave up |

```bash
kubectl logs deploy/payments-api -c istio-proxy | grep ' 503 '
istioctl proxy-config log deploy/payments-api --level connection:debug
```

> **Follow-up trap:** "Random 503 `UC` after idle periods." The app's HTTP keep-alive timeout is shorter than Envoy's idle timeout, so Envoy reuses a connection the app just closed. Make the app's idle timeout longer than the proxy's, or set `idleTimeout` in DestinationRule `connectionPool.http` lower than the app's; a retry on `reset` also masks it.

---

## 4. Security (mTLS, AuthN, AuthZ)

### Q23. How does Istio implement mTLS and workload identity?
**Level:** Intermediate

**istiod acts as a CA and issues each workload a short-lived X.509 certificate (default 24h, rotated automatically) with a SPIFFE identity derived from its ServiceAccount: `spiffe://<trust-domain>/ns/<namespace>/sa/<serviceaccount>`. Proxies get certs via SDS (keys never touch disk) and do mutual TLS transparently. Policies then authorize on that identity rather than on IPs.**

```bash
istioctl proxy-config secret deploy/payments-api -n payments
# spiffe://cluster.local/ns/payments/sa/payments-api
```

For production, plug in an external/intermediate CA (cert-manager with istio-csr, AWS Private CA, Vault) so the root isn't a self-signed key living in a Kubernetes Secret.

> **Follow-up trap:** "All our pods use the `default` ServiceAccount." Then they all share the same identity, and identity-based AuthorizationPolicy can't tell them apart. One ServiceAccount per workload is a prerequisite for meaningful zero-trust policy.

### Q24. Explain PeerAuthentication STRICT vs PERMISSIVE, and how to migrate safely.
**Level:** Intermediate

**PeerAuthentication controls what the *server side* accepts. PERMISSIVE (the default) accepts both mTLS and plaintext, so non-mesh clients still work during migration. STRICT accepts only mTLS. DISABLE turns it off. It can be set mesh-wide (in the root namespace), per namespace, per workload, or per port.**

```yaml
apiVersion: security.istio.io/v1
kind: PeerAuthentication
metadata: { name: default, namespace: istio-system }   # mesh-wide
spec:
  mtls: { mode: STRICT }
---
apiVersion: security.istio.io/v1
kind: PeerAuthentication
metadata: { name: legacy-metrics-port, namespace: payments }
spec:
  selector: { matchLabels: { app: payments-api } }
  mtls: { mode: STRICT }
  portLevelMtls:
    9090: { mode: PERMISSIVE }      # non-mesh Prometheus scraping
```

Migration path: mesh everything with PERMISSIVE → verify in Kiali/metrics that all traffic is mTLS (`connection_security_policy="mutual_tls"`) → STRICT per namespace → STRICT mesh-wide.

> **Follow-up trap:** "We switched to STRICT and health checks/monitoring broke." Clients outside the mesh (Prometheus without a sidecar, cloud LB health checks hitting pods directly, non-injected namespaces, CronJobs with injection disabled) can't do mTLS. Find them first. Kubelet probes are handled because Istio rewrites HTTP probes to go through the agent.

### Q25. Do clients need a DestinationRule with `ISTIO_MUTUAL` for mTLS?
**Level:** Advanced

**Not normally. Auto mTLS (enabled by default) makes client proxies use mTLS automatically when the destination has a proxy. A DestinationRule with an explicit `tls` setting overrides auto mTLS, and a DestinationRule that sets `trafficPolicy` without `tls` used to be a common source of plaintext surprises.**

```yaml
trafficPolicy:
  tls:
    mode: SIMPLE                # TLS origination to an EXTERNAL host (not for in-mesh services)
    sni: api.partner.com
```

> **Follow-up trap:** "After adding a DestinationRule with `tls: { mode: DISABLE }` for some reason, the server in STRICT mode rejects calls with 503 `UF`." The explicit client setting disabled mTLS, so the STRICT server refuses plaintext. Don't set `tls` on DestinationRules for in-mesh hosts unless you mean it.

### Q26. How does AuthorizationPolicy work and in what order are policies evaluated?
**Level:** Advanced

**AuthorizationPolicy enforces access control at the proxy based on source identity (principals, namespaces), request attributes (methods, paths, headers, JWT claims), and destination. Evaluation order: CUSTOM (external authz) first, then DENY, then ALLOW. If any DENY matches, the request is denied. If ALLOW policies exist for a workload, the request must match at least one. If no ALLOW policies exist, the request is allowed.**

```yaml
# Namespace default-deny: an ALLOW policy with no rules matches nothing
apiVersion: security.istio.io/v1
kind: AuthorizationPolicy
metadata: { name: allow-nothing, namespace: payments }
spec: {}
---
apiVersion: security.istio.io/v1
kind: AuthorizationPolicy
metadata: { name: api-allow-frontend, namespace: payments }
spec:
  selector: { matchLabels: { app: payments-api } }
  action: ALLOW
  rules:
  - from:
    - source:
        principals: ["cluster.local/ns/web/sa/frontend"]
    to:
    - operation:
        methods: ["GET", "POST"]
        paths: ["/v1/payments*"]
```

> **Follow-up trap:** "Our ALLOW policy uses `principals`, but every request is denied." Principals come from mTLS peer certificates, so the client must be in the mesh and the connection must be mTLS. With PERMISSIVE and a plaintext client, there's no principal and the rule never matches. Also, `spec: {}` is deny-all, while a policy with `rules: [{}]` is allow-all — one pair of braces apart.

### Q27. How do you validate end-user JWTs with Istio?
**Level:** Intermediate

**`RequestAuthentication` defines trusted issuers and JWKS. It *rejects invalid tokens* but lets requests *without* a token through. To require a valid token, add an AuthorizationPolicy requiring `requestPrincipals`.**

```yaml
apiVersion: security.istio.io/v1
kind: RequestAuthentication
metadata: { name: jwt, namespace: payments }
spec:
  selector: { matchLabels: { app: payments-api } }
  jwtRules:
  - issuer: https://login.microsoftonline.com/<tenant>/v2.0
    jwksUri: https://login.microsoftonline.com/<tenant>/discovery/v2.0/keys
    audiences: ["api://payments"]
    forwardOriginalToken: true
---
apiVersion: security.istio.io/v1
kind: AuthorizationPolicy
metadata: { name: require-jwt, namespace: payments }
spec:
  selector: { matchLabels: { app: payments-api } }
  action: ALLOW
  rules:
  - from: [{ source: { requestPrincipals: ["*"] } }]
    when:
    - key: request.auth.claims[roles]
      values: ["payments.write"]
```

> **Follow-up trap:** "We added RequestAuthentication and anonymous requests still succeed." Exactly the documented behavior. Missing tokens pass; only invalid ones are rejected. The AuthorizationPolicy is what makes the token mandatory.

### Q28. How does authorization work differently in ambient mode?
**Level:** Advanced

**ztunnel enforces L4 policy only (source identity, namespace, ports). Any AuthorizationPolicy using L7 attributes (paths, methods, headers, JWT claims) must be attached to a waypoint via `targetRefs`. Otherwise it can't be enforced, and ztunnel treats an L7 ALLOW rule it can't evaluate conservatively.**

```yaml
apiVersion: security.istio.io/v1
kind: AuthorizationPolicy
metadata: { name: api-l7, namespace: payments }
spec:
  targetRefs:
  - { kind: Service, group: "", name: payments-api }   # enforced by the waypoint for this service
  action: ALLOW
  rules:
  - from: [{ source: { principals: ["cluster.local/ns/web/sa/frontend"] } }]
    to: [{ operation: { methods: ["GET"] } }]
```

> **Follow-up trap:** "Is it safe to keep a `selector`-based L7 policy after migrating to ambient?" No. Selector-based policies apply to ztunnel (L4), so L7 rules there won't do what you expect. Move L7 rules to waypoint-targeted policies and test deny paths explicitly.

### Q29. NetworkPolicy vs Istio AuthorizationPolicy — do you need both?
**Level:** Intermediate

**Yes, they're complementary. NetworkPolicy is L3/L4, enforced by the CNI in the kernel, and applies even to non-mesh pods or a bypassed proxy. AuthorizationPolicy is identity- and L7-aware, enforced by the proxy, and only applies to mesh traffic. Defense in depth uses both.**

> **Follow-up trap:** "With STRICT mTLS + AuthorizationPolicy, why still use NetworkPolicy?" A compromised container with `NET_ADMIN`, or a process running as UID 1337, can bypass the sidecar's iptables redirection. Pods outside the mesh can still reach ports. The kernel-level NetworkPolicy is the backstop.

---

## 5. Observability

### Q30. What telemetry does Istio provide out of the box?
**Level:** Basic

**Proxies emit standard golden-signal metrics for every request (`istio_requests_total`, `istio_request_duration_milliseconds`, request/response sizes, TCP bytes and connections) labeled by source/destination workload, response code, and security policy. They also produce access logs and distributed trace spans, configured centrally via the Telemetry API.**

```yaml
apiVersion: telemetry.istio.io/v1
kind: Telemetry
metadata: { name: mesh-default, namespace: istio-system }
spec:
  accessLogging:
  - providers: [{ name: envoy }]
    filter: { expression: "response.code >= 400" }
  tracing:
  - providers: [{ name: otel }]
    randomSamplingPercentage: 5
```
```promql
# p99 latency per destination service
histogram_quantile(0.99, sum by (le, destination_service) (rate(istio_request_duration_milliseconds_bucket[5m])))
```

> **Follow-up trap:** "Prometheus memory exploded after installing Istio." Istio metrics have high-cardinality labels (source × destination × response code × ...). Drop unneeded labels with the Telemetry API's metric overrides, aggregate with recording rules, and don't scrape every Envoy stat (`/stats/prometheus`) unfiltered.

### Q31. We installed Istio and tracing is enabled, but traces show disconnected single spans. Why?
**Level:** Intermediate

**The proxies create spans, but they can't link an incoming request to the outgoing calls the app makes. The application must propagate trace headers (W3C `traceparent`/`tracestate`, or B3 `x-b3-*`, plus `x-request-id`) from inbound requests to outbound requests. Without that, each hop starts a new trace.**

Fix: use OpenTelemetry SDK/auto-instrumentation in the app, or at minimum copy those headers through.

> **Follow-up trap:** "So the mesh gives zero-code tracing?" It gives zero-code *spans*, not zero-code *traces*. Header propagation always needs the app's cooperation.

### Q32. What is Kiali and what is it good for?
**Level:** Basic

**Kiali is the Istio observability console: it draws a live service graph from Prometheus metrics (traffic rates, error rates, mTLS status per edge), validates Istio configuration (misconfigured VS/DR, missing subsets), and links to traces and dashboards.**

Common uses: confirming all edges are mTLS before switching to STRICT, finding which service introduces errors, and spotting traffic that bypasses the mesh.

> **Follow-up trap:** "Kiali shows no traffic for a service that's definitely being called." Kiali depends on Prometheus metrics from proxies. If the caller isn't in the mesh, if Prometheus isn't scraping proxies, or if the time window/namespace filter is wrong, edges won't appear. Kiali is a view over metrics, not a packet capture.

---

## 6. Operations, Debugging & Trade-offs

### Q33. How do you upgrade Istio safely?
**Level:** Advanced

**Use revision-based canary upgrades: install the new control plane as a separate revision alongside the old one, move namespaces to it (with revision tags such as `prod-stable`/`prod-canary`), restart workloads to pick up the new sidecar, verify, then remove the old revision. Respect the supported skew (data plane up to a couple of minor versions behind the control plane) and upgrade one minor at a time.**

```bash
istioctl install --set revision=1-28 --set profile=default -y
istioctl tag set prod-canary --revision 1-28
kubectl label ns payments istio.io/rev=prod-canary --overwrite
kubectl rollout restart deploy -n payments
istioctl proxy-status                         # check versions per proxy
istioctl tag set prod-stable --revision 1-28 --overwrite   # move everything when confident
istioctl uninstall --revision 1-27
```

In ambient mode, ztunnel upgrades are node-level (DaemonSet rollout) without restarting app pods, and waypoints are upgraded like any Deployment.

> **Follow-up trap:** "We upgraded istiod in place and all new pods failed to start." In-place upgrades change the injection webhook and control plane for everything at once. Revisions give a rollback path: relabel namespaces back and restart.

### Q34. A request between two meshed services fails. Walk through your debugging.
**Level:** Advanced

**Check config validity and sync (`istioctl analyze`, `proxy-status`), then the client proxy's view (routes, clusters, endpoints, response flags in access logs), then security (mTLS mode mismatch, AuthorizationPolicy denies — HTTP 403 `RBAC: access denied`), then the server proxy and app.**

```bash
istioctl analyze -n payments                                  # misconfig warnings
istioctl proxy-status                                         # is config SYNCED?
istioctl x describe pod payments-api-7d9 -n payments          # what applies to this pod
istioctl proxy-config routes   deploy/frontend -n web --name 80 -o json
istioctl proxy-config clusters deploy/frontend -n web | grep payments
istioctl proxy-config endpoints deploy/frontend -n web --cluster "outbound|80||payments-api.payments.svc.cluster.local"
kubectl logs deploy/frontend -n web -c istio-proxy --tail=50   # response flags
kubectl logs deploy/payments-api -n payments -c istio-proxy --tail=50
istioctl x authz check deploy/payments-api -n payments        # effective authz policies
```

Decision points:
- 503 `NR` → routing/subset/Sidecar scope; `UH` → no ready endpoints (subset labels); `UF` + TLS error → mTLS mismatch; 403 `RBAC: access denied` → AuthorizationPolicy.
- Works without the mesh but not with it → port naming/protocol, app binding to `localhost` (Istio forwards to the pod IP), or server-first protocols.

> **Follow-up trap:** "App listens on 127.0.0.1 and works in sidecar mode but not after an upgrade/ambient." Istio historically redirected inbound to localhost, then changed to forward to the pod IP. Apps must bind to `0.0.0.0` (or the pod IP). This is a common migration breakage.

### Q35. What is the performance overhead of a mesh, and how do you reduce it?
**Level:** Intermediate

**Sidecars add per-request latency (typically low single-digit milliseconds at p50 for two proxy hops, more at p99 and with L7 features) and CPU/memory per pod (each Envoy reserves resources, multiplied by pod count). Ambient L4 (ztunnel) is substantially cheaper. Overhead grows with config size, telemetry volume, and L7 processing.**

Reduction: use ambient (and waypoints only where L7 is needed), scope config with `Sidecar`/discovery selectors, tune proxy requests (`sidecar.istio.io/proxyCPU`, `proxyMemory`), lower trace sampling and access-log volume, drop unused metric labels, and use protocol-aware ports (HTTP/2 multiplexing).

> **Follow-up trap:** "Sidecar requests are 100m CPU / 128Mi each — what's the cluster impact with 2,000 pods?" 200 CPU and 250 GiB reserved just for proxies, paid in node capacity. That's often the strongest financial argument for ambient.

### Q36. Compare Istio, Linkerd, and Cilium service mesh.
**Level:** Advanced

**Istio is the most feature-rich (sidecar or ambient, Envoy, extensive traffic and security policy, multicluster, VM support). Linkerd prioritizes simplicity and low overhead with its own Rust micro-proxy (sidecar), automatic mTLS, and fewer knobs. Cilium provides mesh features from its eBPF CNI with a per-node Envoy for L7, which is attractive if you already run Cilium, but its mTLS model and L7 feature depth differ from Istio's.**

| | Istio | Linkerd | Cilium Service Mesh |
|---|---|---|---|
| Data plane | Envoy sidecar or ztunnel + waypoint (ambient) | linkerd2-proxy (Rust) sidecar | eBPF in kernel + shared per-node Envoy for L7 |
| mTLS | SPIFFE certs, STRICT/PERMISSIVE | On by default, automatic | Transparent encryption (WireGuard/IPsec), plus SPIFFE-based mutual auth (newer/beta) |
| L7 traffic mgmt | Richest (VS/DR, Gateway API, fault injection, outlier detection) | Gateway API routes, retries, timeouts, circuit breaking basics | Gateway API, CiliumEnvoyConfig; fewer resilience features |
| Ops complexity | Highest (improving with ambient) | Lowest | Moderate; tied to CNI choice |
| Multicluster | Mature | Supported | ClusterMesh |
| Licensing/distribution | Open source (CNCF graduated) | Open source; stable release artifacts are distributed by Buoyant (enterprise subscription for production use at larger orgs), open-source edge releases | Open source (CNCF graduated) |

> **Follow-up trap:** "Is WireGuard node-to-node encryption the same as mTLS?" No. It encrypts traffic between nodes but doesn't give per-workload cryptographic identity, so you can't write identity-based authorization on it, and same-node traffic isn't necessarily encrypted. It satisfies "encryption in transit" but not "zero-trust service identity".

### Q37. How does Istio integrate with Argo Rollouts / Flagger for progressive delivery?
**Level:** Intermediate

**The rollout controller owns the VirtualService (or HTTPRoute) weights: it shifts traffic between stable and canary subsets or services step by step, and queries Istio metrics in Prometheus (success rate, latency) to decide whether to promote or abort.**

Key design point: in GitOps, Argo CD must ignore the weights the rollout controller changes, or the two fight.

```yaml
# Argo CD Application
ignoreDifferences:
- group: networking.istio.io
  kind: VirtualService
  jqPathExpressions: ['.spec.http[].route[].weight']
```

> **Follow-up trap:** "Canary analysis passed with 0 errors at 5% — but there was almost no traffic." A low-traffic service at 5% may produce too few requests to be statistically meaningful. Require a minimum request count in the analysis query, or use header-based routing with synthetic traffic.

### Q38. How do you expose a mesh service to the internet with TLS and keep mTLS inside?
**Level:** Intermediate

**Terminate public TLS at the ingress gateway (Istio Gateway or Gateway API `Gateway`), with certs from cert-manager stored in the gateway's namespace. The gateway is itself a mesh proxy, so the hop from gateway to service uses mesh mTLS automatically. Put a cloud LB (NLB/Azure LB) in front of the gateway Service.**

```yaml
apiVersion: gateway.networking.k8s.io/v1
kind: Gateway
metadata:
  name: public
  namespace: istio-ingress
  annotations:
    service.beta.kubernetes.io/aws-load-balancer-type: external
    service.beta.kubernetes.io/aws-load-balancer-nlb-target-type: ip
spec:
  gatewayClassName: istio
  listeners:
  - name: https
    port: 443
    protocol: HTTPS
    hostname: api.example.com
    tls: { certificateRefs: [{ name: api-example-tls }] }
    allowedRoutes: { namespaces: { from: All } }
```

> **Follow-up trap:** "We need the real client IP in the app and in AuthorizationPolicy `remoteIpBlocks`." Behind an L4 LB, set `externalTrafficPolicy: Local` (or use NLB IP targets with proxy protocol), and configure `numTrustedProxies`/`gatewayTopology` so Envoy trusts `X-Forwarded-For` from the right number of hops. Otherwise you see LB or node IPs.

### Q39. How does multicluster Istio work at a high level?
**Level:** Advanced

**Multiple clusters share a trust domain/root CA so identities verify across clusters. istiod in each cluster (multi-primary) or one central istiod (primary-remote) discovers services in all clusters via remote secrets. Services with the same name and namespace are treated as one global service, so traffic can fail over across clusters with locality LB. Cross-network traffic goes through east-west gateways.**

```bash
istioctl create-remote-secret --context=cluster2 --name=cluster2 | kubectl apply -f - --context=cluster1
```

> **Follow-up trap:** "Clusters were installed with separate self-signed CAs and cross-cluster calls fail TLS." Each cluster's root differs, so certs don't verify. Use a common root with per-cluster intermediates, planned **before** install; changing the CA later means a careful rotation.

### Q40. When would you *not* recommend a service mesh?
**Level:** Intermediate

**When the requirements can be met more simply: few services, a single language with good libraries, no compliance need for per-workload mTLS identity, no team capacity to operate it, or latency-critical paths that can't absorb the proxy hop. CNI encryption, NetworkPolicies, Gateway API at the edge, and OpenTelemetry SDKs cover many needs without a mesh.**

Decision factors to state in an interview: concrete requirement (zero-trust identity, L7 policy, progressive delivery), number of services and languages, operational maturity (upgrades, debugging Envoy), cost (sidecar resource tax vs ambient), and the failure domain the mesh adds.

> **Follow-up trap:** "So the mesh is just overhead?" No. For dozens of polyglot services with zero-trust requirements, a mesh is cheaper than re-implementing mTLS, retries, and telemetry in every service. The point is to adopt it for a reason, start with the smallest mode that meets it (ambient L4 first), and add L7 where needed.
