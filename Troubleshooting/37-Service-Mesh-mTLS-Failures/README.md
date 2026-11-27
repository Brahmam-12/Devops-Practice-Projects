# Scenario 37: Service Mesh mTLS Failures (Istio)

## Symptom
- Service-to-service calls return `503 Service Unavailable` with body `upstream connect error or disconnect/reset before headers. reset reason: connection termination`
- Envoy access logs show response flags `UF`, `UC`, `URX`, `NR`, `UH`, or `UAEX`
- `403 RBAC: access denied` after enabling an AuthorizationPolicy
- Calls from a non-mesh workload (legacy VM, job, namespace without sidecars) fail after turning on STRICT mTLS
- Everything broke around the same time on a specific date → certificate/root CA expiry

---

## 1. Understand the Architecture

```
Sidecar mode:
  [App A] → localhost → [Envoy A] ══ mTLS (SPIFFE certs from istiod) ══ [Envoy B] → [App B]
                            │                                                │
                       client side:                                    server side:
                       DestinationRule.trafficPolicy.tls             PeerAuthentication
                       (ISTIO_MUTUAL / DISABLE / auto mTLS)          (STRICT / PERMISSIVE / DISABLE)
                                                                    AuthorizationPolicy (L4/L7 authz)

  istiod = CA (issues workload certs, default 24h TTL, auto-rotated) + xDS config push
  Identity = spiffe://cluster.local/ns/<ns>/sa/<serviceaccount>

Ambient mode (GA since Istio 1.24):
  No sidecars. ztunnel (per-node DaemonSet) does L4 mTLS (HBONE),
  optional waypoint proxy per namespace/service for L7 policy.
  L7 AuthorizationPolicy only enforced if a waypoint exists.
```

| PeerAuthentication | Accepts plaintext? | Accepts mTLS? |
|---|---|---|
| PERMISSIVE (default) | Yes | Yes |
| STRICT | No — non-mesh clients fail | Yes |
| DISABLE | Yes | No |

**Envoy response flags to memorize:**

| Flag | Meaning | Typical cause |
|---|---|---|
| `UF` | Upstream connection failure | TLS handshake failed (mTLS mismatch), port closed |
| `UC` | Upstream connection termination | Server closed connection — app keep-alive timeout < Envoy's, or plaintext hitting STRICT |
| `URX` | Upstream retry limit exceeded | Retries exhausted |
| `UH` | No healthy upstream | All endpoints ejected / not ready |
| `NR` | No route configured | VirtualService/Gateway host or port mismatch |
| `UO` | Upstream overflow | Circuit breaker (connectionPool) tripped |
| `DC` | Downstream connection termination | Client gave up |
| `UAEX` | Unauthorized external service | ext_authz denied |

---

## 2. Identify the Failure

```bash
# Enable/inspect access logs of the CLIENT sidecar
kubectl logs deploy/frontend -c istio-proxy -n shop --tail=50
# [..] "GET /api HTTP/1.1" 503 UF upstream_reset_before_response_started{connection_failure,TLS_error:...}

# Is the sidecar even there?
kubectl get pod -n shop -o jsonpath='{range .items[*]}{.metadata.name}{"\t"}{.spec.containers[*].name}{"\n"}{end}'
kubectl get ns shop --show-labels   # istio-injection=enabled or istio.io/rev=<rev>

# Static analysis — catches most misconfigurations
istioctl analyze -n shop
```

---

## 3. Troubleshooting Strategy

### Step 1: Are both pods in the mesh and in sync?

**Why:** A missing sidecar or stale config explains a large share of mTLS errors.

```bash
istioctl proxy-status
# SYNCED vs STALE / NOT SENT per proxy; missing pod = no sidecar
```
**Output meaning:** Pod not listed → not injected (namespace label missing, pod created before labeling, `sidecar.istio.io/inject: "false"`, or hostNetwork). STALE → istiod can't push (istiod overloaded, network policy blocking 15012).

---

### Step 2: What mTLS mode does the server enforce and the client send?

```bash
kubectl get peerauthentication -A
kubectl get destinationrule -A -o yaml | grep -B3 -A3 'tls:'

# Server-side check of what a specific pod's inbound expects
istioctl x describe pod <server-pod> -n shop
```
**Output meaning:**
- Server STRICT + client without sidecar → `connection reset` / `UC` on client. Fix: inject the client or use PERMISSIVE during migration.
- Client DestinationRule `tls.mode: DISABLE` (or `SIMPLE`) toward a STRICT server → `UF`/handshake error. A DestinationRule with a `trafficPolicy` but no `tls` block for ISTIO_MUTUAL can override auto-mTLS in older setups — explicitly set `ISTIO_MUTUAL` or remove the override.
- Mesh-wide STRICT in `istio-system` but namespace PERMISSIVE → most specific wins (workload > namespace > mesh).

---

### Step 3: Inspect the Envoy config directly

```bash
# Clusters (upstreams) the client knows about and their TLS context
istioctl proxy-config cluster deploy/frontend -n shop --fqdn backend.shop.svc.cluster.local -o json | grep -i -A5 transport_socket

# Endpoints health
istioctl proxy-config endpoint deploy/frontend -n shop --cluster "outbound|8080||backend.shop.svc.cluster.local"

# Routes — for NR flags
istioctl proxy-config route deploy/frontend -n shop --name 8080

# Listeners on the server
istioctl proxy-config listener deploy/backend -n shop --port 15006
```
**Output meaning:** Endpoint `UNHEALTHY` → readiness/outlier detection ejected it. No route for host → VirtualService `hosts` mismatch or port name/`appProtocol` wrong (Istio needs `http-`/`grpc-` port names or `appProtocol` for protocol detection).

---

### Step 4: Is it authorization rather than TLS?

```bash
kubectl get authorizationpolicy -A
# 403 "RBAC: access denied" = AuthorizationPolicy, not mTLS
istioctl x authz check <server-pod> -n shop

# Turn on RBAC debug logs on the server proxy
istioctl proxy-config log <server-pod> -n shop --level rbac:debug
kubectl logs <server-pod> -c istio-proxy -n shop | grep rbac
```
**Output meaning:** An `ALLOW` policy on a workload implicitly denies everything not matched. `principals` match requires mTLS (no identity on plaintext). `DENY` is evaluated before `ALLOW`. An empty-spec `allow-nothing` policy blocks all.

---

### Step 5: Check certificates

```bash
istioctl proxy-config secret deploy/backend -n shop
# Shows default cert + ROOTCA, VALID CERT, NOT AFTER, SERIAL
istioctl proxy-config secret deploy/backend -n shop -o json | \
  jq -r '.dynamicActiveSecrets[0].secret.tlsCertificate.certificateChain.inlineBytes' | \
  base64 -d | openssl x509 -noout -dates -subject -ext subjectAltName

kubectl get secret istio-ca-secret -n istio-system -o jsonpath='{.data.ca-cert\.pem}' | base64 -d | openssl x509 -noout -enddate
kubectl get secret cacerts -n istio-system 2>/dev/null   # plugged-in CA
```
**Output meaning:** Self-signed root from older installs had a 1-year (later 10-year) lifetime; a plugged-in intermediate CA can expire silently. Expired root → all handshakes fail cluster-wide at once. Multi-cluster: different roots → cross-cluster `UF`.

---

### Step 6: Port / protocol and app-level causes

- App binding to `127.0.0.1` only → inbound sidecar can't reach it (Istio ≥1.10 forwards to pod IP). Bind to `0.0.0.0`.
- Server-first protocols (MySQL, some SMTP) on a port without explicit `tcp-` name → protocol sniffing timeouts.
- App readiness probe rewritten by Istio; probe returning 503 → endpoint removed (`UH`).
- `UC` with intermittent 503s → app's idle/keep-alive timeout shorter than Envoy's; set DestinationRule `connectionPool.http.idleTimeout` lower than the app's.
- Init container needs network before sidecar is ready → use native sidecar (`ENABLE_NATIVE_SIDECARS`) or `holdApplicationUntilProxyStarts: true`.

---

## 4. Root Cause Analysis

| Root Cause | Evidence | Fix |
|-----------|----------|-----|
| Client not injected, server STRICT | client has no `istio-proxy`, server STRICT | Label namespace + restart, or PERMISSIVE for migration |
| DestinationRule TLS DISABLE/SIMPLE | `UF`, TLS_error in client log | Set `tls.mode: ISTIO_MUTUAL` or remove override |
| AuthorizationPolicy deny | 403 `RBAC: access denied` | Add ALLOW rule for source principal/namespace |
| Stale proxy config | `proxy-status` STALE | Check istiod health, restart pod |
| Expired root/intermediate CA | all calls fail at once, NOT AFTER passed | Rotate CA (plug-in certs), restart workloads |
| Port naming / protocol | `NR` or TCP hangs | Name ports `http-*`/`tcp-*` or set `appProtocol` |
| Keep-alive mismatch | intermittent `UC` 503s | Lower Envoy idleTimeout, add retries |
| Ambient: L7 policy without waypoint | policy has no effect / denies | Deploy waypoint, `istio.io/use-waypoint` label |

---

## 5. Fix Commands

```bash
# Inject sidecars into namespace and restart
kubectl label ns shop istio-injection=enabled --overwrite
kubectl rollout restart deploy -n shop

# Migration-safe mTLS: PERMISSIVE first, watch traffic, then STRICT
kubectl apply -f - <<'EOF'
apiVersion: security.istio.io/v1
kind: PeerAuthentication
metadata: { name: default, namespace: shop }
spec:
  mtls: { mode: PERMISSIVE }
EOF

# Correct client-side TLS
kubectl apply -f - <<'EOF'
apiVersion: networking.istio.io/v1
kind: DestinationRule
metadata: { name: backend, namespace: shop }
spec:
  host: backend.shop.svc.cluster.local
  trafficPolicy:
    tls: { mode: ISTIO_MUTUAL }
EOF

# Allow frontend SA to call backend
kubectl apply -f - <<'EOF'
apiVersion: security.istio.io/v1
kind: AuthorizationPolicy
metadata: { name: backend-allow-frontend, namespace: shop }
spec:
  selector: { matchLabels: { app: backend } }
  action: ALLOW
  rules:
  - from: [{ source: { principals: ["cluster.local/ns/shop/sa/frontend"] } }]
EOF
```

---

## Prevention
- Roll out mTLS as PERMISSIVE → observe (Kiali / `istio_requests_total{connection_security_policy="mutual_tls"}`) → STRICT.
- Run `istioctl analyze` in CI against manifests before ArgoCD syncs.
- Alert on CA/root expiry (`citadel_server_root_cert_expiry_timestamp`) and use a managed CA (cert-manager istio-csr / Vault) with rotation runbooks.
- Name all Service ports / set `appProtocol`.
- Start with a deny-all AuthorizationPolicy only after explicit allows exist and are tested in a lower env.

---

## Interview Answer

**Q: "After enabling STRICT mTLS, some services return 503. How do you debug?"**

> "I check the Envoy response flag in the client proxy's access log first — `UF` with a TLS error or `UC` connection reset points to an mTLS mismatch, `NR` to routing, 403 RBAC to authorization. Then `istioctl proxy-status` to confirm both sides have sidecars and synced config; a client without a sidecar sends plaintext and STRICT rejects it. Then `istioctl analyze` and `istioctl x describe pod` to see the effective PeerAuthentication and whether a DestinationRule overrides TLS to DISABLE. If config is right, I inspect certs with `proxy-config secret` for expiry. The safe rollout is PERMISSIVE, verify all traffic is mutual_tls in metrics, then STRICT."

**Q: "You get intermittent 503 UC errors, about 0.1% of requests, no config changes. What's happening?"** (hard follow-up)

> "That pattern is usually a keep-alive race: the upstream app closes idle connections — say a Node server with a 5s keepAliveTimeout — while Envoy still thinks the pooled connection is usable and sends a request on it, getting a reset. Fix by setting the DestinationRule `connectionPool.http.idleTimeout` below the app's timeout, or raising the app timeout, and adding a retry policy with `retryOn: reset,connect-failure` for idempotent calls. It's not mTLS at all, which is why reading the flag before touching security config matters."

**Q: "How is this different in ambient mode?"**

> "No sidecars: ztunnel on each node handles L4 mTLS over HBONE on port 15008, so I debug with `istioctl ztunnel-config workloads` and ztunnel logs rather than per-pod proxy-config. L7 features — HTTP AuthorizationPolicy, retries, routing — only apply if a waypoint proxy is deployed and the namespace or service is labeled to use it; an L7 policy without a waypoint is a common reason rules 'don't work'."
