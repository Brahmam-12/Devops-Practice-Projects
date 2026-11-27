# Scenario 31: High Latency / Slow Application

## Symptom
- Alert: p99 latency for `checkout-api` went from 180ms to 2.5s; p50 barely moved
- Users report "the site is slow" but there are no errors and no pod restarts
- CPU usage on the dashboard looks "fine" (40-60%), memory is stable
- Latency spikes come and go in bursts, often at the top of the minute or during traffic peaks

---

## 1. Understand the Architecture

```
User → CDN/WAF → ALB/App Gateway → Ingress (NGINX/Istio) → Service → Pod
                                                              │
                                     ┌────────────────────────┼─────────────────────┐
                                     ▼                        ▼                     ▼
                              PostgreSQL/RDS            Redis cache        downstream API (payments)

Total latency = sum of every hop + queueing at every hop.
p99 latency is dominated by the SLOWEST path, not the average one.

Two methods to structure the hunt:
  RED (for services):   Rate, Errors, Duration           → "which service is slow?"
  USE (for resources):  Utilization, Saturation, Errors  → "which resource is the bottleneck?"

Key insight: averages hide tail latency.
  p50 fine + p99 bad  → something intermittent: GC pauses, CPU throttling, lock contention,
                        one slow pod/node, connection pool waits, a slow shard/query
  p50 AND p99 bad     → something systemic: DB saturated, downstream slow, under-provisioned
```

### CPU throttling (the #1 hidden cause in Kubernetes)
```
limits.cpu: 1  → CFS quota = 100ms of CPU time per 100ms period (cpu.cfs_period_us=100000)

A multi-threaded app (JVM, Go, Node w/ libuv pool) with 8 threads can burn the whole
100ms quota in ~12.5ms of wall-clock time → throttled for the remaining ~87ms.
Average CPU on the dashboard: 40%. Real experience: every request waits up to 87ms.

Throttling shows in: container_cpu_cfs_throttled_periods_total / container_cpu_cfs_periods_total
NOT in: kubectl top (that shows average usage, which looks healthy)
```

---

## 2. Identify Where the Time Goes

```bash
# 1. Is it every endpoint or one? Every pod or one? (RED per route, per pod)
# Prometheus — p99 by route
histogram_quantile(0.99,
  sum by (le, route) (rate(http_server_request_duration_seconds_bucket{service="checkout-api"}[5m])))

# p99 by pod — one bad pod/node points to noisy neighbor or bad node
histogram_quantile(0.99,
  sum by (le, pod) (rate(http_server_request_duration_seconds_bucket{service="checkout-api"}[5m])))

# 2. Compare latency at the edge vs inside the app
# ALB: TargetResponseTime (CloudWatch) | Istio: istio_request_duration_milliseconds_bucket
# If ingress latency >> app latency → problem is between (queueing, network, sidecar, LB)
# If app latency ≈ ingress latency → problem is inside the app or its dependencies

# 3. Pull one slow trace — traces answer "which span is slow" in seconds
# Jaeger/Tempo: search service=checkout-api, minDuration=2s
# AWS X-Ray: filter expression  service("checkout-api") AND responsetime > 2
```

---

## 3. Troubleshooting Strategy

### Step 1: Check CPU throttling (do this first in K8s)

**Why:** throttling causes tail latency while average CPU looks healthy.

```bash
# Throttle ratio per container — > 0.1–0.2 (10–20%) on a latency-sensitive service is a problem
sum by (pod, container) (rate(container_cpu_cfs_throttled_periods_total{namespace="prod", container="checkout-api"}[5m]))
/
sum by (pod, container) (rate(container_cpu_cfs_periods_total{namespace="prod", container="checkout-api"}[5m]))

# Inside the container (cgroup v2)
kubectl exec -n prod <pod> -- cat /sys/fs/cgroup/cpu.stat
# nr_periods 120000
# nr_throttled 38000       ← ~32% of periods throttled
# throttled_usec 912345678

kubectl exec -n prod <pod> -- cat /sys/fs/cgroup/cpu.max
# 100000 100000            ← quota 100ms per 100ms period = 1 CPU limit
```

**What output means:** high `nr_throttled` with moderate usage = limit too tight for the thread count or bursty. Fix: raise/remove CPU limit (keep requests), or right-size thread pools (`GOMAXPROCS` via `automaxprocs`, JVM `-XX:ActiveProcessorCount`).

---

### Step 2: Check the database (most common root cause overall)

**Why:** a single missing index or exhausted connection pool shows up as latency in every service that touches the DB.

```sql
-- PostgreSQL: top queries by total time (requires pg_stat_statements)
SELECT query, calls, mean_exec_time, total_exec_time, rows
FROM pg_stat_statements ORDER BY total_exec_time DESC LIMIT 10;

-- What is running/waiting right now
SELECT pid, state, wait_event_type, wait_event, now()-query_start AS age, left(query,80)
FROM pg_stat_activity WHERE state <> 'idle' ORDER BY age DESC;

-- Lock waits (one long transaction blocking many)
SELECT pid, pg_blocking_pids(pid) AS blocked_by, left(query,60) FROM pg_stat_activity
WHERE cardinality(pg_blocking_pids(pid)) > 0;

EXPLAIN (ANALYZE, BUFFERS) <slow query>;   -- Seq Scan on a large table = missing index
```

```bash
# Connection pool saturation (app side) — threads waiting for a connection
# HikariCP:  hikaricp_connections_pending > 0, hikaricp_connections_acquire_seconds
# pgbouncer: SHOW POOLS;  → cl_waiting > 0
# RDS: DatabaseConnections near max_connections, CPUUtilization, ReadLatency, DiskQueueDepth
# RDS Performance Insights / Azure Query Performance Insight → top SQL by wait
```

**What output means:** trace shows a 2s DB span but `mean_exec_time` is 5ms → the time is spent **waiting for a pool connection**, not executing. Pool size × replicas must also stay under `max_connections` — scaling pods out can make it worse.

---

### Step 3: Check downstream dependencies

```bash
# Outbound call latency per destination (Istio)
histogram_quantile(0.99, sum by (le, destination_service)
  (rate(istio_request_duration_milliseconds_bucket{source_workload="checkout-api", reporter="source"}[5m])))

# Common traps:
# - No timeout on HTTP client → one slow dependency ties up all worker threads
# - Retries without backoff → retry storm amplifies load on an already slow service
# - DNS: ndots:5 causing 4-5 lookups per external call (see scenario on DNS)
# - New TLS handshake per request (no keep-alive / connection reuse)
```

---

### Step 4: Check GC pauses / runtime

```bash
# JVM
jvm_gc_pause_seconds_max / rate(jvm_gc_pause_seconds_sum[5m])
kubectl exec -n prod <pod> -- jcmd 1 GC.heap_info
# Long stop-the-world pauses + heap near max → heap too small or leak; consider G1/ZGC tuning

# Node.js — event loop lag (blocked by sync work / large JSON.parse)
nodejs_eventloop_lag_p99_seconds

# Go
go_gc_duration_seconds{quantile="1"}
```

---

### Step 5: Noisy neighbor / node-level saturation (USE method)

```bash
kubectl get pods -n prod -o wide | grep checkout-api      # are slow pods on the same node?
kubectl top node
kubectl describe node <node> | grep -A8 "Allocated resources"

# Node-level saturation
node_pressure_cpu_waiting_seconds_total     # PSI: CPU contention
node_pressure_io_waiting_seconds_total      # PSI: IO contention (EBS burst credits exhausted?)
rate(node_disk_io_time_seconds_total[5m])   # disk ~1.0 = saturated
# AWS: gp2 BurstBalance / t3 CPUCreditBalance near 0 = performance cliff
# Network: conntrack table full → dropped SYNs → 1s/3s retransmit delays
node_nf_conntrack_entries / node_nf_conntrack_entries_limit
```

---

## 4. Root Cause Analysis + Fix

| Root Cause | Evidence | Fix |
|-----------|----------|-----|
| CPU throttling (CFS quota) | throttled ratio > 20%, avg CPU looks fine | Raise/remove CPU limit, keep requests; match thread pools to quota |
| Missing index / slow query | `pg_stat_statements` top query, Seq Scan in EXPLAIN | Add index (`CREATE INDEX CONCURRENTLY`), rewrite query |
| Connection pool exhausted | pool pending > 0, DB exec time small, trace DB span large | Size pool correctly, add PgBouncer/RDS Proxy, shorten transactions |
| Lock contention | `pg_blocking_pids` non-empty, long-running txn | Kill blocker, shorten txns, avoid long migrations at peak |
| Slow downstream | trace shows outbound span dominating | Timeouts, circuit breaker, cache, async |
| GC pauses | gc pause max spikes align with p99 spikes | Right-size heap, tune GC, fix allocation hot path |
| Noisy neighbor / node saturation | slow pods share one node; PSI/IO high | Proper requests, anti-affinity, dedicated node pool, move off burstable instances |
| Cold cache / cache eviction | Redis hit ratio dropped, evictions rising | Increase memory, fix TTLs, warm cache |
| Too few replicas | latency rises with RPS, all pods busy | HPA on RPS/latency (KEDA/custom metrics), not only CPU |

---

## 5. Fix Commands

```bash
# Remove CPU limit, keep a realistic request (common for latency-critical services)
kubectl patch deployment checkout-api -n prod --type=json -p='[
  {"op":"remove","path":"/spec/template/spec/containers/0/resources/limits/cpu"},
  {"op":"replace","path":"/spec/template/spec/containers/0/resources/requests/cpu","value":"1"}]'

# Go: respect the cgroup quota (Go 1.25+ does this natively; older: go.uber.org/automaxprocs)
# JVM: -XX:ActiveProcessorCount=2 -XX:MaxRAMPercentage=75

# Add the index without locking writes
psql -c "CREATE INDEX CONCURRENTLY idx_orders_customer_id ON orders(customer_id);"

# Kill a blocking session
psql -c "SELECT pg_terminate_backend(<pid>);"

# Istio timeout + retries on a slow dependency
kubectl apply -f - <<'EOF'
apiVersion: networking.istio.io/v1
kind: VirtualService
metadata: { name: payments, namespace: prod }
spec:
  hosts: [payments]
  http:
  - route: [{ destination: { host: payments } }]
    timeout: 2s
    retries: { attempts: 2, perTryTimeout: 800ms, retryOn: "5xx,reset,connect-failure" }
EOF
```

---

## Prevention
- SLO on p99 latency with multi-window burn-rate alerts, not static thresholds on averages
- Dashboard per service: RED + throttle ratio + pool pending + GC pause on one screen
- Distributed tracing (OpenTelemetry → Tempo/Jaeger/X-Ray) with exemplars linking metrics → traces
- Load test (k6/Gatling) in the pipeline before release; compare p99 against baseline
- Timeouts and circuit breakers on every outbound call; retry budgets
- `pg_stat_statements` and slow-query log (`log_min_duration_statement`) enabled in every env

---

## Interview Answer

**Q: "Users say the app is slow. No errors, CPU looks fine. How do you debug it?"**

> "First I quantify it: which percentile, which endpoint, since when, and does it correlate with a deploy or traffic change. I use RED on the service — if p50 is fine but p99 is bad, it's intermittent: throttling, GC, pool waits, or one bad pod. I break p99 down by route and by pod; if one node's pods are slow, it's a noisy neighbor. Then I open a slow trace in Tempo or X-Ray to see which span owns the time. If it's the DB span, I check pg_stat_statements and pool pending metrics. If no span stands out but the request is slow, I check CFS throttling — `container_cpu_cfs_throttled_periods_total` — because average CPU hides throttling completely. I fix the specific bottleneck and confirm the p99 returns to baseline."

**Q: "CPU usage is 40% of the limit but you say the pod is CPU-throttled. How?"**

> "CPU limits are enforced per 100ms CFS period, not as an average. With a 1-core limit the container gets 100ms of CPU time per 100ms period. A process with 8 busy threads uses that up in about 12ms of wall-clock, then all threads are frozen for the remaining 88ms. Averaged over a minute it looks like 40%, but individual requests stall. The fix is to raise or remove the CPU limit for latency-sensitive services while keeping a correct request, or to cap the runtime's thread count to the quota."

**Q (hard follow-up): "You scaled the deployment from 10 to 30 pods and latency got worse. Why?"**

> "Usually because the bottleneck is shared and downstream of the pods. Each pod has its own DB connection pool — 30 pods × 20 connections is 600 connections against a Postgres with max_connections of 500, so connections are refused or queued and Postgres spends more time context-switching between backends. Same pattern with a rate-limited downstream API or a hot Redis key. The fix is a connection pooler like PgBouncer or RDS Proxy, smaller per-pod pools, and scaling the actual bottleneck. Horizontal scaling only helps when the pods themselves are the saturated resource — the USE method on the DB tells you that before you scale."
