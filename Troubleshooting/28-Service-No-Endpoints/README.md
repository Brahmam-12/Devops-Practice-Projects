# Scenario 28: Service Has No Endpoints

## Symptom
- Calls to `http://api.production.svc.cluster.local` fail: `connection refused`, timeout, or Ingress/ALB returns `503`
- `kubectl get endpointslices` shows no addresses, or `kubectl describe svc` shows `Endpoints: <none>`
- Ingress-NGINX logs: `Service "production/api" does not have any active Endpoint`
- AWS ALB target group is empty, or Azure Application Gateway backend health is unhealthy
- Pods are `Running` and look healthy

---

## 1. Understand the Architecture

```
Service (selector: app=api, port 80 → targetPort 8080)
   │
   │ EndpointSlice controller watches pods matching the selector
   ▼
EndpointSlice: one entry per matching pod
   addresses: 10.0.3.14   conditions: ready=true  serving=true  terminating=false
   port: 8080 (resolved from targetPort, per pod)
   │
   │ kube-proxy (iptables / IPVS / nftables) or eBPF dataplane (Cilium) on EVERY node
   ▼
ClusterIP:80 → DNAT → podIP:8080 (only READY endpoints)

A pod becomes an endpoint only if:
  1. Labels match the Service selector (same namespace)
  2. Pod has an IP (scheduled and network set up)
  3. Readiness: ready=true unless Service has publishNotReadyAddresses: true
```

**API note:** `v1 Endpoints` is deprecated as of Kubernetes 1.33 in favour of `discovery.k8s.io/v1 EndpointSlice`. Use EndpointSlices when debugging; `kubectl get endpoints` still works but prints a deprecation warning.

**Headless Service** (`clusterIP: None`): no ClusterIP and no kube-proxy rules. DNS returns the pod IPs directly (A records per ready pod, plus per-pod records for StatefulSets).

---

## 2. Identify the Symptom

```bash
kubectl get svc api -n production -o wide
# NAME  TYPE       CLUSTER-IP     PORT(S)  SELECTOR
# api   ClusterIP  172.20.41.10   80/TCP   app=api,tier=backend

kubectl get endpointslices -n production -l kubernetes.io/service-name=api -o wide
# NAME        ADDRESSTYPE   PORTS   ENDPOINTS   AGE
# api-7xk2q   IPv4          <unset> <unset>     3d      ← nothing matched

kubectl describe svc api -n production | grep -i endpoints
```

Two different situations — keep them separate:

| Situation | Meaning |
|-----------|---------|
| **No endpoints at all** | Selector matches no pods, or no matching pod is Ready |
| **Endpoints exist but connection fails** | targetPort wrong, app bound to localhost, NetworkPolicy, kube-proxy/CNI issue |

---

## 3. Troubleshooting Strategy

### Step 1: Does the selector match any pod?
**What:** Run the Service selector as a label query.
**Why:** Label/selector mismatch is the #1 cause (Helm chart rename, `app` vs `app.kubernetes.io/name`, extra selector label).

```bash
kubectl get svc api -n production -o jsonpath='{.spec.selector}{"\n"}'
# {"app":"api","tier":"backend"}

kubectl get pods -n production -l app=api,tier=backend
# No resources found  ← mismatch

kubectl get pods -n production --show-labels | grep api
# api-6f9-abc  Running  app=api,component=backend   ← "tier" label missing
```

**What output means:** ALL selector labels must match (AND). Pods in a different namespace never match — a Service only selects pods in its own namespace.

---

### Step 2: Are the matching pods Ready?
**What:** Check readiness of matching pods and EndpointSlice conditions.
**Why:** Not-ready pods are kept out of the load-balancing set — a failing readiness probe produces "Running but no endpoints".

```bash
kubectl get pods -n production -l app=api,tier=backend
# NAME          READY   STATUS    RESTARTS
# api-6f9-abc   0/1     Running   0         ← Running but not Ready

kubectl describe pod api-6f9-abc -n production | grep -A3 -i readiness
# Warning Unhealthy  Readiness probe failed: HTTP probe failed with statuscode: 503

kubectl get endpointslice -n production -l kubernetes.io/service-name=api -o yaml \
  | yq '.endpoints[] | {addr: .addresses, cond: .conditions}'
# cond: {ready: false, serving: false, terminating: false}
```

Readiness often fails because a **dependency** check is in the probe (DB down → every pod unready → total outage). Readiness should check "can this pod serve", not "is the whole world healthy".

---

### Step 3: Is targetPort correct (and do named ports resolve)?
**What:** Compare `targetPort` with the port the container actually listens on.
**Why:** Endpoints exist, but traffic goes to the wrong port → `connection refused`.

```bash
kubectl get svc api -n production -o jsonpath='{.spec.ports}{"\n"}'
# [{"port":80,"protocol":"TCP","targetPort":"http"}]

kubectl get pod api-6f9-abc -n production -o jsonpath='{.spec.containers[*].ports}{"\n"}'
# [{"containerPort":8080,"name":"web"}]    ← named "web", Service expects "http"

# What is the process really listening on?
kubectl debug -it api-6f9-abc -n production --image=nicolaka/netshoot --target=api -- ss -lntp
# LISTEN 0 4096 127.0.0.1:8080   ← bound to localhost only, unreachable via pod IP
```

Named `targetPort` is resolved **per pod**. If no container port has that name, the pod is omitted from the EndpointSlice port mapping. Benefit: during a migration, old and new pods can expose different numbers under the same name.

`containerPort` itself is informational — the app can listen on any port; only the Service `targetPort` must match the real listening port.

---

### Step 4: Bypass the Service — test the pod directly
**What:** Hit the pod IP and port from inside the cluster.
**Why:** Isolates "app problem" from "Service/kube-proxy problem".

```bash
POD_IP=$(kubectl get pod api-6f9-abc -n production -o jsonpath='{.status.podIP}')
kubectl run tmp --rm -it -n production --image=nicolaka/netshoot -- bash
curl -sv http://$POD_IP:8080/healthz          # pod directly
curl -sv http://api.production.svc.cluster.local/healthz   # via Service
nslookup api.production.svc.cluster.local     # DNS → ClusterIP (or pod IPs if headless)
```

| Pod IP works | Service works | Conclusion |
|--------------|---------------|------------|
| No | No | App / port / bind address problem |
| Yes | No | Service ports, kube-proxy, NetworkPolicy, DNS |
| Yes | Yes | Problem is outside: Ingress, LB, client namespace/DNS |

**Port-forward caveat:** `kubectl port-forward svc/api 8080:80` resolves the Service to **one pod** and tunnels through the API server and kubelet. It does **not** go through the ClusterIP, kube-proxy, or NetworkPolicy. It is useful to prove the app works, but useless to prove the Service path works.

---

### Step 5: Check kube-proxy / dataplane and NetworkPolicy
**What:** Verify Service rules exist on the node and no policy blocks traffic.
**Why:** Endpoints exist, pod IP works, Service IP doesn't → the dataplane.

```bash
kubectl -n kube-system get pods -l k8s-app=kube-proxy -o wide
kubectl -n kube-system logs -l k8s-app=kube-proxy --tail=50
kubectl -n kube-system get cm kube-proxy-config -o yaml | grep -i mode   # EKS; AKS: kube-proxy cm

# On a node (kubectl debug node/<node> -it --image=nicolaka/netshoot; chroot /host)
iptables-save | grep -i "production/api"        # iptables mode
ipvsadm -Ln | grep -A3 172.20.41.10             # IPVS mode
nft list ruleset | grep -i 172.20.41.10         # nftables mode
# Cilium kube-proxy replacement:
kubectl -n kube-system exec ds/cilium -- cilium-dbg service list | grep 172.20.41.10

kubectl get networkpolicy -n production
```

A default-deny ingress NetworkPolicy blocks the Service path **and** the pod-IP path equally — if pod-IP curl from another namespace fails but from the same pod works, suspect NetworkPolicy.

---

## 4. Root Cause Analysis + Fix

| Root Cause | Evidence | Fix |
|-----------|----------|-----|
| Selector/label mismatch | `get pods -l <selector>` returns nothing | Align labels (selector is immutable on Deployments — fix the Service or the template labels) |
| Pods in a different namespace | Pods exist, but elsewhere | Deploy Service in same namespace, or use ExternalName / cross-namespace DNS |
| Readiness probe failing | READY 0/1, `Unhealthy` events, EndpointSlice `ready:false` | Fix probe path/port, remove dependency checks from readiness |
| Wrong targetPort | Endpoints present, `connection refused` | Set targetPort to real listening port |
| Named port mismatch | targetPort name not in container ports | Match port names |
| App bound to 127.0.0.1 | `ss -lntp` shows localhost | Bind to `0.0.0.0` |
| Service without selector | No selector, no manual EndpointSlice | Add selector, or manage EndpointSlices explicitly |
| kube-proxy / CNI broken | Pod IP works, ClusterIP doesn't, no rules on node | Restart kube-proxy / CNI, fix add-on version |
| NetworkPolicy blocking | Works within namespace, fails across | Add allow rule for source namespace/pods |
| Endpoint not removed during shutdown | 502s during deploys | `preStop` sleep, graceful shutdown handling |

---

## 5. Fix Commands

```bash
# Fix Service selector
kubectl patch svc api -n production -p '{"spec":{"selector":{"app":"api","tier":"backend"}}}'

# Fix targetPort
kubectl patch svc api -n production --type=json \
  -p='[{"op":"replace","path":"/spec/ports/0/targetPort","value":8080}]'

# Quickly label pods to test (the Deployment template is the real fix)
kubectl label pod api-6f9-abc -n production tier=backend

# Restart kube-proxy
kubectl -n kube-system rollout restart daemonset kube-proxy

# Watch endpoints change live during a fix
kubectl get endpointslices -n production -l kubernetes.io/service-name=api -w
```

---

## 6. Prevention

| Measure | What it prevents |
|---------|-----------------|
| Use the same Helm helper for Service selector and pod labels | Selector drift after chart changes |
| Use named ports (`targetPort: http`) consistently | Port number changes breaking Services |
| Readiness probes check only local health | One dependency outage removing every endpoint |
| Alert on `kube_endpoint_address{ready="true"} == 0` / EndpointSlice ready count | Silent zero-endpoint Services |
| `preStop` hook + graceful shutdown | 502/503 during rolling updates |
| Policy (Kyverno) requiring Services to match at least one workload | Orphaned Services |
| CI test: `kubectl wait` + in-cluster curl smoke test after deploy | Broken wiring reaching users |

---

## Interview Answer

**Q: "Pods are Running but the Service returns nothing. How do you debug it?"**

> "First I check whether the Service has endpoints, using `kubectl get endpointslices -l kubernetes.io/service-name=<svc>`. If there are none, it's either a selector mismatch — I run the Service selector as a label query with `kubectl get pods -l` — or the pods aren't Ready, because only ready pods are added. If endpoints exist but the connection fails, I compare targetPort with what the process actually listens on using `ss -lntp` in a debug container — and check it isn't bound to localhost. Then I curl the pod IP directly and the Service name from a netshoot pod: pod IP working but ClusterIP not points to kube-proxy or NetworkPolicy, so I check the iptables, IPVS or nftables rules on the node."

**Q: "kubectl port-forward to the Service works, but other pods can't reach it. How?"**

> "Port-forward doesn't use the Service dataplane at all. It picks one backing pod and tunnels through the API server to the kubelet. So it bypasses ClusterIP, kube-proxy, readiness filtering and NetworkPolicy. It proves the app works on that pod, nothing more. The real path problem is likely a NetworkPolicy, kube-proxy rules, or the client resolving the wrong name — for example using a short name from another namespace."

**Q (hard follow-up): "During every rolling deploy you see a short burst of 502s from the Ingress even though readiness is fine. Why, and how do you fix it?"**

> "It's a race on termination. When a pod is deleted, the kubelet sends SIGTERM and, at the same time, the EndpointSlice controller marks it terminating, and every kube-proxy and the ingress controller then have to update their rules. Those are asynchronous, so for a moment traffic still goes to a pod that's already shutting down. The fix is a `preStop` hook that sleeps a few seconds — Kubernetes now has a native `sleep` lifecycle action — so the pod keeps serving while endpoints drain, plus the app handling SIGTERM by finishing in-flight requests, with `terminationGracePeriodSeconds` longer than the sleep plus drain time. With AWS Load Balancer Controller in IP mode, the target group deregistration delay and pod readiness gates matter too."
