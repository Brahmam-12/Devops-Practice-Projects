# Monitoring & Observability — Interview Concepts

**How to use:** Read the bold one-liner first and say it out loud as your opening answer. Then use the explanation for depth, and learn the follow-up trap, because that is where interviewers try to catch you.

## Table of Contents

1. [Basics: Concepts and Prometheus Architecture](#1-basics-concepts-and-prometheus-architecture) (Q1–Q14)
2. [Intermediate: PromQL](#2-intermediate-promql) (Q15–Q30)
3. [Intermediate: Recording Rules, Alerting and Alertmanager](#3-intermediate-recording-rules-alerting-and-alertmanager) (Q31–Q42)
4. [Advanced: Cardinality, Scaling and Long-Term Storage](#4-advanced-cardinality-scaling-and-long-term-storage) (Q43–Q51)
5. [Kubernetes Monitoring and Grafana](#5-kubernetes-monitoring-and-grafana) (Q52–Q58)
6. [Logging](#6-logging) (Q59–Q65)
7. [Tracing and OpenTelemetry](#7-tracing-and-opentelemetry) (Q66–Q72)
8. [Methodologies, Cloud-Native Tools, SaaS and Design](#8-methodologies-cloud-native-tools-saas-and-design) (Q73–Q82)

---

## 1. Basics: Concepts and Prometheus Architecture

### Q1. What is the difference between monitoring and observability?
**Level:** Basic

**Monitoring tells you *whether* something you predicted might break is broken. Observability lets you ask *why* something broke when you did not predict it, using the telemetry the system already gives off.**

- **Monitoring** works with known-unknowns. You decide ahead of time what to watch (CPU > 90%, 5xx rate > 1%), build dashboards and alerts for it, and get a yes/no answer.
- **Observability** is a property of the system: how well you can work out its internal state from its outputs. It deals with unknown-unknowns, for example "why is p99 latency high only for tenant X on iOS app version 4.2 in eu-west-1?" To answer that you need high-cardinality, high-dimensional data (wide events, traces with attributes) that you can slice any way you like after the fact.
- Monitoring is a *subset* of what you do with an observable system. You still need alerts.

> **Follow-up trap:** "So is observability just metrics + logs + traces?" No. Having all three pillars does not make a system observable if they are not correlated (no shared trace_id, no common labels like `service`, `env`, `version`) and you cannot query them by arbitrary dimensions. Three silos with no shared context is just three monitoring tools.

### Q2. What are the pillars of observability, and what is the "fourth pillar"?
**Level:** Basic

**Metrics, logs and traces are the classic three. Continuous profiling is now widely treated as the fourth signal (OpenTelemetry added a profiles signal), and some people count events as well.**

| Signal | What it is | Strength | Weakness |
|---|---|---|---|
| Metrics | Numeric time series aggregated over time | Cheap, fast, good for alerting/trends | Low cardinality, no per-request detail |
| Logs | Discrete timestamped records | Rich context, debugging | Expensive at volume, hard to aggregate |
| Traces | Causal tree of spans for one request across services | Latency breakdown, dependency maps | Sampling needed, instrumentation effort |
| Profiles | CPU/memory/alloc stack samples over time (Pyroscope, Parca, eBPF) | Shows *which line of code* burns CPU/memory | Less mature tooling and correlation |

How they connect in practice: an alert fires on a **metric** → an **exemplar** links to a **trace** → the slow span links to **logs** by trace_id → **profiles** for that span show the hot function.

> **Follow-up trap:** "Which pillar would you alert on?" Mostly metrics (and SLO burn rates built on them). Alerting on log patterns works but costs more and is fragile. You never alert directly on individual traces.

### Q3. Explain Prometheus architecture end to end.
**Level:** Basic

**Prometheus is a pull-based monitoring system. A single server discovers targets, scrapes their `/metrics` HTTP endpoints on an interval, stores the samples in a local TSDB, evaluates recording and alerting rules, and sends firing alerts to Alertmanager. PromQL is used to query the data.**

Components:
- **Prometheus server**: retrieval (scraper) + TSDB + rule engine + HTTP API/PromQL.
- **Service discovery**: kubernetes_sd, ec2_sd, azure_sd, consul_sd, file_sd, http_sd.
- **Exporters**: translate third-party metrics into Prometheus format (node_exporter, blackbox_exporter, mysqld_exporter, kube-state-metrics).
- **Client libraries**: instrument your own code (Go, Java, Python, Node), or use the OpenTelemetry SDK with a Prometheus exporter or OTLP.
- **Pushgateway**: for short-lived batch jobs only.
- **Alertmanager**: dedup, grouping, routing, inhibition, silencing, notification.
- **Grafana**: visualisation (Prometheus has only a basic UI).
- **Remote write/read**: send data to long-term storage (Thanos, Mimir, Cortex, VictoriaMetrics, managed services such as Amazon Managed Prometheus and Azure Monitor managed Prometheus).

```
 targets (/metrics) <-- scrape -- Prometheus --(alerts)--> Alertmanager --> Slack/PagerDuty
        ^                         |   TSDB    \
   service discovery              |            remote_write --> Thanos/Mimir
                                  v
                               Grafana (PromQL)
```

> **Follow-up trap:** "Is Prometheus clustered?" No. Each server is standalone. For HA you run two identical replicas that scrape the same targets, and Alertmanager deduplicates their alerts. Global view and long retention come from Thanos/Mimir, not from Prometheus itself.

### Q4. Pull vs push model — why did Prometheus choose pull, and when is pull a problem?
**Level:** Basic

**Pull gives the monitoring system control. It knows which targets *should* exist, `up == 0` tells you a target is down for free, and you can curl `/metrics` by hand to debug. Pull is a problem for short-lived jobs, targets behind NAT or firewalls, and event-driven or serverless workloads.**

- Pull advantages: no back-pressure on apps, target health via the `up` metric, easy to run a second Prometheus against the same targets, central control of the scrape rate.
- Push advantages: works through NAT and for ephemeral jobs, and the app controls timing.
- Workarounds for pull limits: Pushgateway (batch jobs), Prometheus Agent / OTel Collector / Grafana Alloy pushing via `remote_write` or OTLP from inside the private network, and Prometheus 3.x accepting OTLP directly (`--web.enable-otlp-receiver`).

> **Follow-up trap:** "Isn't push more scalable?" Not inherently. Pull scales fine with sharding (`hashmod` relabeling) and many Prometheus servers. The real scaling limit is active series (cardinality), not the transport direction.

### Q5. How does the Prometheus TSDB store data?
**Level:** Intermediate

**Incoming samples go into an in-memory head block that is backed by a write-ahead log (WAL). Every 2 hours the head is compacted into immutable on-disk blocks (chunks + index + tombstones), and those blocks are later merged into larger blocks up to the retention period.**

- Each series is identified by its metric name plus sorted label set. Samples are (timestamp int64 ms, float64 value), and Gorilla-style delta-of-delta + XOR compression brings them down to about 1–2 bytes/sample.
- WAL: replayed on restart, which is why restarts with millions of series are slow and memory-heavy.
- Inverted index: label → postings list of series IDs, which makes label matchers fast.
- Retention: `--storage.tsdb.retention.time=15d` (default 15d) and/or `--storage.tsdb.retention.size`.
- Local storage is **not** replicated or clustered. Treat it as a cache for 2–4 weeks of data at most.
- Memory depends mostly on **active series** in the head (a rough rule of thumb is a few KB per series).

> **Follow-up trap:** "Can I put Prometheus TSDB on NFS/EFS?" Not supported, because of the risk of corruption from non-POSIX locking/fsync semantics. Use a local disk or block volume (EBS/Azure Disk).

### Q6. What are exporters? Name the ones you would deploy on a Kubernetes cluster.
**Level:** Basic

**An exporter is a process that collects metrics from a system that does not speak Prometheus format and exposes them on `/metrics`.**

| Exporter | What it gives you |
|---|---|
| node_exporter (DaemonSet) | Host CPU, memory, disk, filesystem, network |
| kube-state-metrics | State of K8s *objects*: desired vs available replicas, pod phase, restarts, job failures |
| cAdvisor (in kubelet) | Per-container CPU/memory/network usage |
| kubelet / apiserver / etcd / CoreDNS endpoints | Control-plane health |
| blackbox_exporter | Probing from outside: HTTP, TCP, ICMP, DNS, TLS expiry |
| postgres/mysqld/redis exporters | DB internals |
| cloudwatch_exporter / YACE / azure-metrics-exporter | Pull cloud provider metrics into Prometheus |

> **Follow-up trap:** "What is the difference between kube-state-metrics and metrics-server?" kube-state-metrics exposes *object state* for Prometheus. metrics-server is an in-memory, short-window CPU/memory source for the Metrics API (`kubectl top`, HPA). It is not for long-term monitoring, and Prometheus does not scrape it.

### Q7. How does service discovery and relabeling work in Prometheus?
**Level:** Intermediate

**Service discovery produces a list of targets with `__meta_*` labels. `relabel_configs` then rewrite, keep or drop those targets before scraping, and `metric_relabel_configs` act on the scraped samples before they are stored.**

```yaml
scrape_configs:
  - job_name: kubernetes-pods
    kubernetes_sd_configs:
      - role: pod
    relabel_configs:
      - source_labels: [__meta_kubernetes_pod_annotation_prometheus_io_scrape]
        action: keep
        regex: "true"
      - source_labels: [__meta_kubernetes_namespace]
        target_label: namespace
      - source_labels: [__meta_kubernetes_pod_name]
        target_label: pod
    metric_relabel_configs:
      - source_labels: [__name__]
        regex: "go_gc_.*"
        action: drop          # drop noisy series before storage
```

- Labels starting with `__` are dropped after relabeling. `__address__`, `__scheme__` and `__metrics_path__` control *where* the scrape goes.
- Actions: `replace`, `keep`, `drop`, `labelmap`, `labeldrop`, `labelkeep`, `hashmod` (sharding), `lowercase`, `keepequal`/`dropequal`.

> **Follow-up trap:** "Which one reduces cardinality, relabel_configs or metric_relabel_configs?" `metric_relabel_configs`, because it runs on every scraped sample. `relabel_configs` runs once per target, before the scrape, so it can drop whole targets but not individual series. Note also that the metric is still *scraped* (network/CPU cost) even if you drop it at metric_relabel time.

### Q8. What is a scrape config and what are the important parameters?
**Level:** Basic

**A scrape config defines a job: how to discover its targets and how often/how to scrape them (interval, timeout, path, scheme, auth, TLS, relabeling, limits).**

```yaml
global:
  scrape_interval: 30s
  evaluation_interval: 30s
scrape_configs:
  - job_name: api
    scrape_interval: 15s
    scrape_timeout: 10s          # must be <= scrape_interval
    metrics_path: /metrics
    scheme: https
    sample_limit: 50000          # fail the scrape if the target explodes in cardinality
    label_limit: 30
    static_configs:
      - targets: ["api-1:8080", "api-2:8080"]
        labels: { env: prod }
    honor_labels: false
```

- `honor_labels: true` keeps the target's own `job`/`instance` labels on conflict. This is needed for Pushgateway and federation.
- Every scrape automatically generates `up`, `scrape_duration_seconds`, `scrape_samples_scraped`, and `scrape_series_added`.

> **Follow-up trap:** "Why not scrape every 1s for better resolution?" Cost grows linearly with sample count. Also `rate()` needs at least 2 samples in its window, so the window must be ≥ 2–4× the scrape interval, and a short interval does not fix a too-short range. 15–60s is typical.

### Q9. When should you use the Pushgateway — and when not?
**Level:** Intermediate

**Use the Pushgateway only for service-level, short-lived batch jobs (a cron job or a CI job) that finish before Prometheus can scrape them, and push one result such as `last_success_timestamp`. Do not use it to turn Prometheus into a push system for long-running services.**

Problems with misuse:
- **Single point of failure** and bottleneck.
- **No `up` health signal** for the pushing job.
- **Metrics never expire.** A job that stopped running still shows its last value forever unless you delete it via the API.
- Instance labels get lost or confused, so `honor_labels: true` is needed.

```bash
cat <<EOF | curl --data-binary @- http://pushgateway:9091/metrics/job/db_backup/instance/nightly
backup_last_success_timestamp_seconds $(date +%s)
backup_duration_seconds 312
EOF
```
Alert: `time() - backup_last_success_timestamp_seconds > 26*3600`.

> **Follow-up trap:** "What about per-node batch jobs?" Use node_exporter's **textfile collector** (write a `.prom` file) instead of Pushgateway, so the metrics share the node's lifecycle. For serverless, use OTLP/remote_write via a collector instead.

### Q10. Explain the four Prometheus metric types.
**Level:** Basic

**Counter goes only up (or resets to 0). Gauge goes up and down. Histogram counts observations into configurable buckets and is aggregatable. Summary computes quantiles on the client and is not aggregatable.**

| Type | Examples | How you query |
|---|---|---|
| Counter | `http_requests_total`, `errors_total`, `bytes_sent_total` | Always wrap in `rate()`/`increase()`. The raw value is meaningless. |
| Gauge | `memory_bytes`, `queue_depth`, `temperature`, `in_flight_requests` | Use directly, `avg_over_time`, `deriv`, `predict_linear` |
| Histogram | `http_request_duration_seconds_bucket{le="0.5"}`, `_sum`, `_count` | `histogram_quantile(0.99, sum by (le)(rate(..._bucket[5m])))` |
| Summary | `rpc_duration_seconds{quantile="0.99"}`, `_sum`, `_count` | Read quantile directly. You **cannot** average or sum quantiles. |

Naming conventions: base units (`_seconds`, `_bytes`), `_total` suffix for counters, snake_case.

> **Follow-up trap:** "Is a counter of current connections OK?" No. Anything that can go down is a gauge. If you use a counter for it, `rate()` will treat each drop as a counter reset and give you nonsense spikes.

### Q11. Histogram vs summary — which do you choose and why?
**Level:** Intermediate

**Choose histograms in almost every case. They can be aggregated across instances and the quantile is computed at query time. Summaries give exact per-instance quantiles but cannot be combined across pods, and their quantiles are fixed at instrumentation time.**

| | Histogram | Summary |
|---|---|---|
| Quantile computed | Server-side (PromQL) | Client-side |
| Aggregate across pods | Yes (`sum by (le)`) | No (averaging p99s is mathematically wrong) |
| Accuracy | Depends on bucket layout (linear interpolation) | Exact within configured error |
| Client cost | Cheap (increment a bucket) | Higher (streaming quantile algorithm) |
| Change quantile later | Yes | No |
| Apdex / "% under 300ms" | Easy if a bucket boundary is at 300ms | Not possible |

**Native histograms** (stable in Prometheus 3.x) use exponential buckets with sparse representation in a single series. They give much better resolution at lower cost and need no manual bucket choice. Enable with `scrape_native_histograms` / feature flag depending on version, and the client must expose them via protobuf.

> **Follow-up trap:** "My p99 is exactly 0.5s every time — why?" Classic histogram interpolation: the true p99 fell into a bucket like `le=0.5` → `le=1`, and with few buckets the estimate clusters at the boundaries. Add buckets around your SLO threshold, or use native histograms.

### Q12. What happens when a counter resets (pod restart)?
**Level:** Intermediate

**`rate()`, `irate()` and `increase()` detect any decrease in a counter as a reset and compensate by treating the post-reset value as an increase from 0. Restarts therefore do not produce negative rates.**

- This is why you must **never** `sum()` counters *before* `rate()`: `rate(sum(http_requests_total)[5m])` (via subquery) breaks reset detection, because the sum drops when one pod restarts. The correct form is `sum(rate(http_requests_total[5m]))`. "rate then sum" is the rule.
- `resets(counter[1h])` counts resets, which gives you a crude restart detector.

> **Follow-up trap:** "Can increase() return non-integer values for an integer counter?" Yes. `increase()` is `rate() × range`, with extrapolation to the window boundaries, so `increase(errors_total[5m])` can return 2.97. That is expected, not a bug.

### Q13. What is the `up` metric and how do you alert on target health?
**Level:** Basic

**`up{job,instance}` is a synthetic metric Prometheus writes for every scrape: 1 if the scrape succeeded, 0 if it failed. It is the foundation of "target down" alerts.**

```yaml
- alert: TargetDown
  expr: up{job="api"} == 0
  for: 5m
- alert: JobAbsent          # the whole job disappeared from SD
  expr: absent(up{job="api"})
  for: 10m
```

> **Follow-up trap:** "If the target disappears from service discovery, does `up` become 0?" No. The series goes **stale** and disappears, so `up == 0` never fires. That is why you also need `absent()` or `absent_over_time()` for critical jobs.

### Q14. What are staleness markers and the 5-minute lookback delta?
**Level:** Advanced

**When a target disappears or a series stops being exposed, Prometheus writes a staleness marker so that queries stop returning it right away. If there is no marker, an instant query looks back up to 5 minutes (`--query.lookback-delta`) for the most recent sample.**

- This explains "ghost" values: for series pushed without staleness handling (federation, remote-write sources, Pushgateway), the last value is shown for up to 5 minutes after it stops.
- It also explains why a scrape interval > 2.5 minutes is a problem: instant queries can find no sample within the lookback window, and graphs show gaps.

> **Follow-up trap:** "Why does my graph show a flat line after the pod died?" Lookback delta, or the series coming through a path without staleness markers. Shortening lookback hides it but creates gaps for slow scrape intervals.

---

## 2. Intermediate: PromQL

### Q15. What are instant vectors, range vectors and scalars?
**Level:** Basic

**An instant vector is one sample per series at a single timestamp. A range vector is a set of samples per series over a time window (`[5m]`). A scalar is a single number. Functions like `rate()` take range vectors and return instant vectors.**

```promql
http_requests_total{job="api"}            # instant vector
http_requests_total{job="api"}[5m]        # range vector (cannot be graphed directly)
rate(http_requests_total{job="api"}[5m])  # instant vector again
scalar(sum(up))                           # scalar
```

> **Follow-up trap:** "Why does Grafana error 'expected type instant vector, got range vector'?" You tried to graph a range vector. Wrap it in a function such as `rate`, `avg_over_time` or `max_over_time`.

### Q16. rate vs irate vs increase — explain precisely.
**Level:** Intermediate

**`rate()` is the per-second average rate over the whole window, using the first and last samples with extrapolation. `irate()` uses only the last two samples in the window, so it is instantaneous and spiky. `increase()` is `rate × window seconds`, i.e. the total increase over the window.**

| Function | Uses | Good for | Bad for |
|---|---|---|---|
| `rate(x[5m])` | All samples (first/last + resets) | Alerts, recording rules, SLOs, dashboards | Seeing very short spikes |
| `irate(x[5m])` | Last 2 samples only | Zoomed-in, high-resolution volatile graphs | Alerts (flaps), long-range graphs (step skips samples) |
| `increase(x[1h])` | Same as rate × 3600 | "How many errors in the last hour" | Exact integer counts |

```promql
rate(http_requests_total[5m])        # req/s averaged over 5 minutes
irate(http_requests_total[5m])       # req/s between the last two scrapes
increase(http_requests_total[1h])    # approx. number of requests in the last hour
```

Rule of thumb: the range should be **≥ 4× the scrape interval** (e.g. 15s scrape → `[1m]` minimum, `[5m]` comfortable). In Grafana use `$__rate_interval`.

> **Follow-up trap:** "Can I use rate() on a gauge?" Syntactically yes, but it is wrong: any decrease is treated as a counter reset. For gauges use `deriv()` (per-second slope by linear regression) or `delta()`.

### Q17. Why is `$__rate_interval` recommended in Grafana?
**Level:** Intermediate

**`$__rate_interval` = max(`$__interval` + scrape interval, 4 × scrape interval). It guarantees the range always contains enough samples for `rate()`, whatever the zoom level, so graphs do not go blank or skip data when you zoom.**

With a fixed `[1m]` on a 30-day dashboard, the step might be 1h, and each point only sees 1m of every hour, so spikes in between are invisible. With `[$__interval]` alone, zooming in can make the range smaller than 2 scrapes, and you get empty results.

> **Follow-up trap:** You must set the Prometheus data source's "Scrape interval" in Grafana to match the real scrape interval, or `$__rate_interval` is computed incorrectly.

### Q18. Explain aggregation operators and `by` vs `without`.
**Level:** Basic

**Aggregations (`sum`, `avg`, `min`, `max`, `count`, `topk`, `bottomk`, `quantile`, `stddev`, `count_values`, `group`) collapse series. `by (labels)` keeps only the listed labels. `without (labels)` drops the listed labels and keeps everything else.**

```promql
sum by (service) (rate(http_requests_total[5m]))              # RPS per service
sum without (instance, pod) (rate(http_requests_total[5m]))   # keep all other labels
topk(5, sum by (pod) (rate(container_cpu_usage_seconds_total[5m])))
count by (version) (kube_pod_info)                             # pods per version
```

> **Follow-up trap:** "`topk` in a range graph shows more than 5 series — bug?" No. `topk` is evaluated per step, so different series can be top-5 at different times, and the graph shows the union. Use a recording rule or `topk` with `@ end()` to pin the set.

### Q19. Write PromQL for error rate percentage per service.
**Level:** Intermediate

**Divide the rate of 5xx requests by the rate of all requests, both aggregated by the same labels.**

```promql
sum by (service) (rate(http_requests_total{code=~"5.."}[5m]))
/
sum by (service) (rate(http_requests_total[5m]))
* 100
```

- Both sides must have **matching label sets** after aggregation, or the division returns nothing.
- If a service has zero errors, the numerator series is absent and the result is empty instead of 0. Fix it with `(... or on(service) (0 * sum by (service)(rate(http_requests_total[5m]))))`, or accept the gap.

> **Follow-up trap:** "Why did your query return no data although both parts work alone?" Vector matching. The left side had labels `{service, code}`, the right side only `{service}`. Aggregate both sides to the same labels, or use `on()`/`ignoring()`.

### Q20. Explain vector matching: `on`, `ignoring`, `group_left`, `group_right`.
**Level:** Advanced

**Binary operators match series with identical label sets by default. `on(labels)` matches only on the listed labels, `ignoring(labels)` matches on all except the listed ones, and `group_left`/`group_right` allow many-to-one joins, typically to enrich metrics with labels from an "info" metric.**

```promql
# Add the 'node' label of the pod to container CPU usage (many-to-one join)
sum by (namespace, pod) (rate(container_cpu_usage_seconds_total{container!=""}[5m]))
  * on (namespace, pod) group_left(node)
kube_pod_info

# Add app version label from an info metric
rate(http_requests_total[5m]) * on (instance) group_left(version) app_build_info
```

> **Follow-up trap:** "Error: many-to-many matching not allowed / found duplicate series for the match group." The "one" side has duplicates for the matching labels (e.g. `kube_pod_info` from two kube-state-metrics replicas, or a pod restarted with the same name). Deduplicate with `max by (namespace, pod, node) (kube_pod_info)` before the join.

### Q21. How do you compute p95/p99 latency from a histogram?
**Level:** Intermediate

**Use `histogram_quantile(φ, sum by (le) (rate(<metric>_bucket[5m])))`. Rate the buckets first, aggregate while keeping `le`, then compute the quantile.**

```promql
# Overall p99
histogram_quantile(0.99, sum by (le) (rate(http_request_duration_seconds_bucket[5m])))

# p95 per service — keep 'le' plus your grouping label
histogram_quantile(0.95,
  sum by (service, le) (rate(http_request_duration_seconds_bucket{job="api"}[5m])))

# Average latency (not a percentile)
sum(rate(http_request_duration_seconds_sum[5m])) / sum(rate(http_request_duration_seconds_count[5m]))

# % of requests faster than 300ms (needs a bucket at 0.3)
sum(rate(http_request_duration_seconds_bucket{le="0.3"}[5m]))
/ sum(rate(http_request_duration_seconds_count[5m]))

# Native histogram form
histogram_quantile(0.99, sum(rate(http_request_duration_seconds[5m])))
```

> **Follow-up trap:** "Can you average the p99 of each pod to get the service p99?" No. Percentiles are not additive. Aggregate the **buckets** and compute the quantile once. Also, if you drop `le` in the `sum by`, `histogram_quantile` returns nothing.

### Q22. What do `avg_over_time`, `max_over_time`, `quantile_over_time` and `absent_over_time` do?
**Level:** Intermediate

**`*_over_time` functions aggregate the samples of each series across time within a range (whereas `sum`/`avg` aggregate across series at one instant).**

```promql
max_over_time(container_memory_working_set_bytes{pod=~"api-.*"}[1h])   # peak memory per pod last hour
avg_over_time(up{job="api"}[1d])                                     # availability ratio per target
quantile_over_time(0.95, node_load1[1h])
absent_over_time(up{job="batch"}[15m])                               # alert if the job vanished
```

> **Follow-up trap:** "What is the difference between `max_over_time(x[1h])` and `max(x)`?" One is over time for each series, the other is across series at one instant. Interviewers check whether you know which axis you are aggregating on.

### Q23. How do you predict disk-full with PromQL?
**Level:** Intermediate

**Use `predict_linear()`, which fits a linear regression over a window of a gauge and extrapolates N seconds ahead.**

```promql
# Disk will be full within 4 hours, based on last 6h trend
predict_linear(node_filesystem_avail_bytes{fstype!~"tmpfs|overlay"}[6h], 4*3600) < 0
and
node_filesystem_avail_bytes / node_filesystem_size_bytes < 0.2
```

The second condition stops it firing on a large disk that is only briefly filling fast.

> **Follow-up trap:** "Why not just alert at 90% full?" A static threshold is too late for a fast-filling 10 GB disk and too noisy for a 10 TB disk that sits at 91% for a year. Trend-based alerts express the real symptom: "you will run out before someone can react".

### Q24. What are subqueries and when do you use them?
**Level:** Advanced

**A subquery `expr[range:resolution]` evaluates an instant-vector expression at each step over a range, producing a range vector. That lets you apply `*_over_time` to the result of something like `rate()`.**

```promql
# Maximum 5m request rate observed over the last day
max_over_time(rate(http_requests_total[5m])[1d:1m])
```

They are expensive (many evaluations), so for repeated use precompute the inner expression with a **recording rule** and then `max_over_time(job:http_requests:rate5m[1d])`.

> **Follow-up trap:** "Can I do `rate(sum(x)[5m:])`?" It runs, but it is wrong for counters: summing before rate breaks reset handling (see Q12).

### Q25. What is the `offset` modifier and the `@` modifier?
**Level:** Intermediate

**`offset` shifts the evaluation time back. `@` pins evaluation to an absolute timestamp (or `start()`/`end()`).**

```promql
# Week-over-week traffic comparison
sum(rate(http_requests_total[5m])) / sum(rate(http_requests_total[5m] offset 1w))

# Value at the end of the dashboard range regardless of step
topk(5, sum by (pod) (rate(container_cpu_usage_seconds_total[5m])) @ end())
```

> **Follow-up trap:** Offset goes on the selector, not the function: `rate(x[5m] offset 1h)` is correct. `rate(x[5m]) offset 1h` is a syntax error.

### Q26. Write PromQL for Kubernetes resource monitoring: CPU throttling, memory vs limit, restarts.
**Level:** Intermediate

**Use cAdvisor metrics for usage and kube-state-metrics for requests, limits and state.**

```promql
# CPU usage per pod (cores)
sum by (namespace, pod) (rate(container_cpu_usage_seconds_total{container!="", image!=""}[5m]))

# CPU throttling ratio (% of CFS periods throttled)
sum by (namespace, pod) (rate(container_cpu_cfs_throttled_periods_total[5m]))
/ sum by (namespace, pod) (rate(container_cpu_cfs_periods_total[5m]))

# Memory working set as % of limit (OOMKill risk)
sum by (namespace, pod, container) (container_memory_working_set_bytes{container!=""})
/ sum by (namespace, pod, container) (kube_pod_container_resource_limits{resource="memory"})

# Restarts in the last hour
increase(kube_pod_container_status_restarts_total[1h]) > 3

# Pods stuck not ready
sum by (namespace, pod) (kube_pod_status_ready{condition="false"}) == 1

# Deployment replicas mismatch
kube_deployment_spec_replicas != kube_deployment_status_replicas_available
```

> **Follow-up trap:** "Which memory metric does the OOM killer use?" Working set (`container_memory_working_set_bytes`), not `container_memory_usage_bytes`, which includes reclaimable page cache. Alerting on usage_bytes gives false alarms. Also: `container!=""` removes the pod-level cgroup aggregate series so you do not double count.

### Q27. What is `absent()` and why can alerts silently stop working?
**Level:** Intermediate

**`absent(v)` returns 1 if the selector matches no series. You use it because an alert expression over a series that no longer exists returns nothing, and "nothing" means "not firing", so broken instrumentation looks exactly like a healthy system.**

```yaml
- alert: PaymentMetricsMissing
  expr: absent(http_requests_total{job="payment"})
  for: 10m
```

Also consider a **dead man's switch / Watchdog** alert (`vector(1)`) that always fires and is routed to an external heartbeat service (PagerDuty/Opsgenie heartbeat, healthchecks.io, Grafana OnCall). If the heartbeat stops, the alerting pipeline itself is broken.

> **Follow-up trap:** "Does `absent(up{job=~"api.*"} == 0)` mean all targets are up?" Careful: it returns 1 both when all are up *and* when the job does not exist at all. Combine it with an explicit absent check.

### Q28. How do `and`, `or` and `unless` work in PromQL?
**Level:** Intermediate

**They are set operators on label sets: `and` keeps left series that have a match on the right, `or` is the union, and `unless` keeps left series with no match on the right.**

```promql
# High error rate, but only for services receiving real traffic
(job:errors:ratio5m > 0.05) and (job:requests:rate5m > 1)

# Nodes with high CPU unless they are being drained
(instance:cpu:util > 0.9) unless on(instance) (kube_node_spec_unschedulable == 1)
```

> **Follow-up trap:** `and` does not do arithmetic. The values come from the **left** side only.

### Q29. Comparison operators filter by default — what does `bool` do?
**Level:** Advanced

**`x > 5` returns only the series where the condition is true, with their original value. `x > bool 5` returns every series with value 1 or 0. That is useful for counting or computing ratios of time spent above a threshold.**

```promql
# % of time in the last day each node was above 80% CPU
avg_over_time((instance:cpu:util > bool 0.8)[1d:1m])
```

> **Follow-up trap:** Between two scalars, a comparison *requires* `bool`.

### Q30. What makes a PromQL query slow, and how do you fix it?
**Level:** Advanced

**Slow queries touch too many series or samples: high-cardinality selectors, regex matchers without a fixed prefix, long ranges, small steps, and subqueries. Fix them with recording rules, tighter matchers, aggregation early, and query limits.**

- Always include `job`/`namespace` matchers. Avoid `{__name__=~".+"}`.
- `=~"foo.*"` is OK, but `=~".*foo"` is costly. Prefer exact matches.
- Precompute dashboard queries with recording rules.
- Use `--query.max-samples` and query timeouts. In Thanos/Mimir use query-frontend splitting and caching.
- Check `prometheus_engine_query_duration_seconds` and the query log.

> **Follow-up trap:** "My dashboard loads slowly only on 30-day view." The step size is too small or there is no downsampling. Use recording rules plus downsampled long-term storage (Thanos 5m/1h downsampling) and set a sensible min interval in Grafana.

---

## 3. Intermediate: Recording Rules, Alerting and Alertmanager

### Q31. What are recording rules and why use them?
**Level:** Intermediate

**Recording rules precompute expensive or frequently used PromQL expressions on a schedule and store the result as a new time series. That makes dashboards and alerts fast, consistent, and cheaper on long ranges.**

```yaml
groups:
  - name: http.rules
    interval: 30s
    rules:
      - record: job:http_requests:rate5m
        expr: sum by (job) (rate(http_requests_total[5m]))
      - record: job:http_errors:ratio_rate5m
        expr: |
          sum by (job) (rate(http_requests_total{code=~"5.."}[5m]))
          / sum by (job) (rate(http_requests_total[5m]))
      - record: job:http_latency_seconds:p99_5m
        expr: histogram_quantile(0.99, sum by (job, le) (rate(http_request_duration_seconds_bucket[5m])))
```

Naming convention: `level:metric:operations` (aggregation level : metric name : operations applied).

Rules in the same group run **sequentially**, so a later rule can use an earlier one. Different groups run in parallel.

> **Follow-up trap:** "Can a recording rule fix a high-cardinality metric?" It reduces *query* cost, but the raw high-cardinality series are still ingested and stored. Fixing ingestion cost needs relabel drops or instrumentation changes. (Mimir/Grafana Cloud "adaptive metrics" aggregate at ingest. That is a different mechanism.)

### Q32. Write an alerting rule and explain `for`, `keep_firing_for`, labels and annotations.
**Level:** Basic

**An alerting rule is a PromQL expression. Every series it returns is a pending alert, and it becomes firing after the condition has held for the `for` duration.**

```yaml
groups:
  - name: api.alerts
    rules:
      - alert: HighErrorRate
        expr: job:http_errors:ratio_rate5m{job="checkout"} > 0.05
        for: 5m
        keep_firing_for: 10m        # avoid flapping resolve/fire
        labels:
          severity: page
          team: payments
        annotations:
          summary: "{{ $labels.job }} error rate {{ $value | humanizePercentage }}"
          description: "5xx ratio above 5% for 5m."
          runbook_url: "https://runbooks.internal/checkout/high-error-rate"
          dashboard: "https://grafana.internal/d/checkout"
```

- States: inactive → **pending** (condition true, `for` not yet met) → **firing**.
- **Labels** identify the alert and are used for routing. **Annotations** are human-readable info and must not change identity.

> **Follow-up trap:** "Why should you never put `{{ $value }}` in a label?" Labels define alert identity. A changing value creates a new alert every evaluation, which breaks grouping and dedup and spams notifications. Values belong in annotations.

### Q33. What does Alertmanager do? Explain grouping, inhibition, silencing and routing.
**Level:** Intermediate

**Prometheus decides *what* is firing. Alertmanager decides *who gets told, how, and how often*: it deduplicates alerts from HA Prometheus pairs, groups related alerts into one notification, routes by labels to receivers, suppresses dependent alerts (inhibition), and mutes planned or known alerts (silences).**

```yaml
route:
  receiver: default-slack
  group_by: [alertname, cluster, service]
  group_wait: 30s        # wait to batch the first notification for a new group
  group_interval: 5m     # wait before notifying about new alerts added to an existing group
  repeat_interval: 4h    # re-send if still firing
  routes:
    - matchers: [severity="page"]
      receiver: pagerduty-oncall
      continue: false
    - matchers: [team="payments"]
      receiver: payments-slack
    - matchers: [alertname="Watchdog"]
      receiver: heartbeat
      repeat_interval: 1m

inhibit_rules:
  - source_matchers: [alertname="ClusterUnreachable"]
    target_matchers: [severity=~"warning|page"]
    equal: [cluster]       # only inhibit alerts from the same cluster

receivers:
  - name: pagerduty-oncall
    pagerduty_configs: [{ routing_key: <secret> }]
  - name: payments-slack
    slack_configs: [{ channel: "#payments-alerts", send_resolved: true }]
```

- **Grouping**: 200 pods failing → one notification "200 alerts for service=X", not 200 pages.
- **Inhibition**: if the cluster/datacenter/node is down, suppress the per-pod alerts beneath it.
- **Silences**: time-bounded mutes created in UI/amtool with matchers (maintenance windows). There are also `mute_time_intervals`/`active_time_intervals` for recurring windows.
- **Routing**: a tree, first match wins unless `continue: true`.

> **Follow-up trap:** "Inhibition vs silence?" Inhibition is automatic and rule-based (one alert suppresses others while it fires). A silence is manual and time-based. Also note that an inhibition rule without `equal` can mute alerts across *all* clusters. That is a common production bug.

### Q34. How does Alertmanager HA work?
**Level:** Advanced

**You run multiple Alertmanager replicas in a gossip cluster (`--cluster.peer`). Every Prometheus sends every alert to *all* replicas, and the replicas share notification logs and silences through gossip so that only one notification goes out.**

- Do **not** load-balance Prometheus → Alertmanager through a single VIP. List every replica.
- Two Prometheus replicas send identical alerts (same labels). Alertmanager dedups them because the label sets are identical, which is why replica-specific external labels (`replica`) must be dropped (`alert_relabel_configs`) before sending.

> **Follow-up trap:** "Duplicate pages from an HA Prometheus pair — why?" Alerts differ by a `replica`/`prometheus_replica` label, so they are not identical. Drop that label in `alert_relabel_configs`.

### Q35. What makes a good alert? How do you fight alert fatigue?
**Level:** Intermediate

**Page only on symptoms that hurt users and need a human now. Every page must be urgent, actionable, and come with a runbook. Everything else goes to tickets or dashboards.**

Principles:
1. **Symptom-based, not cause-based.** Alert on "checkout error rate high" / "SLO burn rate", not "CPU 85%". High CPU with happy users is not a page.
2. **Actionable.** If the responder's answer is "wait and see", it should not page.
3. **Severity tiers**: `page` (wake someone), `ticket` (business hours), `info` (dashboard only).
4. **Use `for:` and burn-rate windows** to stop flapping.
5. **Group and inhibit** so one incident equals one page.
6. **Runbook + dashboard links** in annotations.
7. **Review regularly**: track pages per on-call shift (Google SRE suggests at most ~2 incidents per 12h shift), delete alerts nobody acted on, and tune noisy ones.
8. **Ownership**: every alert has a `team` label.

> **Follow-up trap:** "Should we never alert on causes?" Some cause alerts are valid as *tickets* or predictive alerts (disk full in 4h, cert expires in 14 days, quota near limit), because they need action before users notice. The point is that they should not page at 3am unless the impact is imminent.

### Q36. What is SLO-based multi-window, multi-burn-rate alerting?
**Level:** Advanced

**Instead of alerting on a raw threshold, you alert on how fast you are consuming the error budget. You pair a long window (sensitivity) with a short window (fast reset), using different burn rates for page and ticket severities.**

Burn rate = observed error ratio ÷ allowed error ratio (1 − SLO). With a 99.9% SLO, the allowed ratio is 0.1%, so a 1.44% error ratio is a 14.4× burn rate. That consumes 2% of a 30-day budget in 1 hour.

| Severity | Long window | Short window | Burn rate | Budget consumed |
|---|---|---|---|---|
| Page | 1h | 5m | 14.4 | 2% |
| Page | 6h | 30m | 6 | 5% |
| Ticket | 3d | 6h | 1 | 10% |

```yaml
- alert: CheckoutErrorBudgetBurnFast
  expr: |
    (job:slo_errors:ratio_rate1h{job="checkout"} > (14.4 * 0.001))
    and
    (job:slo_errors:ratio_rate5m{job="checkout"} > (14.4 * 0.001))
  labels: { severity: page }
```

The short window makes the alert resolve quickly once the problem is fixed. Tools: Sloth, Pyrra, OpenSLO, Grafana SLO, Datadog/Dynatrace SLOs.

> **Follow-up trap:** "Why not just alert when error rate > 0.1%?" With a 99.9% SLO that pages on every brief blip that does not threaten the budget (low precision). A 30-day average alert reacts too slowly (low detection time). Burn rate balances precision, recall, detection time and reset time.

### Q37. How do you test alerting and recording rules?
**Level:** Intermediate

**Lint with `promtool check rules` and unit test with `promtool test rules`, which feeds synthetic series and asserts which alerts fire at which time. Run both in CI.**

```yaml
# tests.yml
rule_files: [alerts.yml]
evaluation_interval: 1m
tests:
  - interval: 1m
    input_series:
      - series: 'up{job="api", instance="a"}'
        values: '1 1 0 0 0 0 0 0'
    alert_rule_test:
      - eval_time: 7m
        alertname: TargetDown
        exp_alerts:
          - exp_labels: { severity: page, job: api, instance: a }
```

Also: `amtool check-config`, `amtool config routes test --config.file=am.yml severity=page team=payments` to check routing, and fire a test alert end to end in staging.

> **Follow-up trap:** "How do you know the alert pipeline works in prod?" The Watchdog / dead man's switch alert (Q27), plus periodic game days.

### Q38. What is the difference between Prometheus alert rules and Grafana Alerting?
**Level:** Intermediate

**Prometheus rules are evaluated by Prometheus (or the Mimir/Thanos ruler) against its local data. Grafana Alerting is evaluated by Grafana and can query many data sources (Prometheus, Loki, CloudWatch, SQL) with multi-dimensional rules and its own notification policies (Alertmanager-compatible).**

Trade-offs: Prometheus rules are code-first, keep working if Grafana is down, and are tested with promtool. Grafana alerting is good for non-Prometheus sources and for teams that use the UI, and can be provisioned as code via Terraform/file provisioning. Pick one primary path to avoid duplicate alerts.

> **Follow-up trap:** "Grafana is down — do your alerts still work?" With Prometheus/ruler-based alerts, yes. With Grafana-managed alerts, no. That is why critical alerts often stay close to the data.

### Q39. How do you route alerts to the right team in a multi-team cluster?
**Level:** Intermediate

**Put ownership labels (`team`, `service`, `severity`) on alerts, either in the rule itself or from target labels such as namespace → team mapping. Then build an Alertmanager routing tree keyed on those labels, with a default catch-all receiver.**

With kube-prometheus-stack, teams own `PrometheusRule` CRDs in their namespace, and `AlertmanagerConfig` CRDs scoped to their namespace (the operator automatically adds a `namespace` matcher).

> **Follow-up trap:** "An alert went to nobody." There was no match in the routing tree, so it fell through to the root receiver, which was a null or unmonitored channel. Always make the default receiver someone real, and test routes with `amtool`.

### Q40. How do you alert on certificate expiry and endpoint availability from the outside?
**Level:** Basic

**Use blackbox_exporter (or synthetic monitoring) to probe endpoints over HTTP/TCP/TLS and alert on `probe_success` and `probe_ssl_earliest_cert_expiry`.**

```promql
probe_success{job="blackbox-http"} == 0
(probe_ssl_earliest_cert_expiry - time()) / 86400 < 14
```

cert-manager also exposes `certmanager_certificate_expiration_timestamp_seconds` and `certmanager_certificate_ready_status`.

> **Follow-up trap:** "Why probe from outside when you have internal metrics?" Internal metrics cannot see DNS, CDN, load balancer, WAF or TLS problems. Users experience the outside path.

### Q41. Alert flapping — causes and fixes?
**Level:** Intermediate

**Flapping comes from thresholds that sit right at the normal operating level, windows that are too short, `irate`-based expressions, or low-traffic ratios. Fix it with `for`, `keep_firing_for`, longer rate windows, hysteresis, and minimum-traffic guards.**

```promql
# Only evaluate error ratio when there is meaningful traffic
job:http_errors:ratio_rate5m > 0.05 and job:http_requests:rate5m > 0.5
```

> **Follow-up trap:** "Raising the threshold stopped the flapping — done?" Maybe you just made the alert useless. Check whether it would still catch real past incidents (backtest the expression against historical data).

### Q42. What is the difference between `group_wait`, `group_interval` and `repeat_interval`?
**Level:** Intermediate

**`group_wait` is how long to buffer before sending the *first* notification for a new group. `group_interval` is how long to wait before sending an update when new alerts join an already-notified group. `repeat_interval` is how long before re-sending an unchanged, still-firing group.**

Typical values: 30s / 5m / 4h for most alerts, shorter for critical pages.

> **Follow-up trap:** "Why did a new alert take 5 minutes to notify?" It joined an existing group, so it waited for `group_interval`, not `group_wait`.

---

## 4. Advanced: Cardinality, Scaling and Long-Term Storage

### Q43. What is cardinality, and why is high cardinality dangerous?
**Level:** Advanced

**Cardinality is the number of unique time series, meaning unique metric name + label value combinations. Every active series costs memory, index space and query time. One unbounded label (user_id, request_id, full URL path, email, timestamp) can multiply series by millions and OOM Prometheus.**

Example: `http_requests_total{method, status, path, pod}`. 5 methods × 10 statuses × 200 paths × 50 pods = **500,000 series** for *one* metric. Change `path` to raw URLs with IDs (`/users/8812`) and the number becomes unbounded.

Detect it:
```promql
topk(10, count by (__name__) ({__name__=~".+"}))       # heaviest metrics (expensive query!)
prometheus_tsdb_head_series                               # total active series
sum by (job) (scrape_series_added)                        # series churn per job
```
Also the TSDB status page (`/tsdb-status`), `promtool tsdb analyze`, Grafana Cloud/Mimir cardinality APIs.

Fix it:
- Instrument with **route templates** (`/users/:id`), not raw paths.
- Drop or rewrite labels with `metric_relabel_configs` (`labeldrop`).
- Use `sample_limit` per scrape as a circuit breaker.
- Put IDs into **logs/traces/exemplars**, not metric labels.

> **Follow-up trap:** "What is churn?" Series that appear and disappear quickly, e.g. a `pod` label on a deployment that rolls 50 times a day. Each rollout creates a whole new set of series. The head block keeps both old and new, so memory spikes even if the *current* cardinality looks fine.

### Q44. How do you run Prometheus at scale — federation vs sharding vs remote write?
**Level:** Advanced

**Scale out with functional sharding (one Prometheus per cluster/team) and hashmod sharding within huge jobs. Get the global view and long retention by remote-writing to, or sidecar-uploading into, a horizontally scalable backend (Thanos, Mimir, VictoriaMetrics, or a managed Prometheus). Hierarchical federation is now mostly legacy and only fits pulling a few aggregated series.**

```yaml
# hashmod sharding: this Prometheus keeps 1/3 of targets
relabel_configs:
  - source_labels: [__address__]
    modulus: 3
    target_label: __tmp_hash
    action: hashmod
  - source_labels: [__tmp_hash]
    regex: "0"
    action: keep
```

- **Prometheus Agent mode** (`--agent`): no local querying or rules, just scrape → WAL → remote_write. Very light. Good for edge or many small clusters.
- **External labels** (`cluster`, `region`, `replica`) must be set so global queries can tell sources apart.

> **Follow-up trap:** "Why not federate everything to a central Prometheus?" The central server becomes the cardinality bottleneck and single point of failure, it adds scrape latency, and federation timestamps/staleness add skew. Federate only pre-aggregated recording rules, if at all.

### Q45. Explain Thanos architecture.
**Level:** Advanced

**Thanos adds a global query view, unlimited retention in object storage, downsampling and HA dedup on top of existing Prometheus servers. It does this through a set of components that use the StoreAPI.**

| Component | Role |
|---|---|
| Sidecar | Runs next to Prometheus, serves its recent data via StoreAPI, and uploads 2h TSDB blocks to object storage (S3/GCS/Azure Blob) |
| Receive | Alternative to the sidecar: accepts `remote_write` (push model, multi-tenant) |
| Store Gateway | Serves historical blocks from object storage |
| Querier | Fans out PromQL to sidecars/stores/receivers and **deduplicates** HA replicas via the `replica` label |
| Query Frontend | Splits, caches and retries queries |
| Compactor | Compacts and **downsamples** (5m, 1h) blocks and applies retention. Must be a singleton per bucket. |
| Ruler | Evaluates rules against the global view |

> **Follow-up trap:** "What happens if you run two Compactors on the same bucket?" Overlapping compaction can corrupt or duplicate blocks. The Compactor must be a singleton per bucket (or sharded with explicit relabel config).

### Q46. Thanos vs Grafana Mimir vs VictoriaMetrics — how do you choose?
**Level:** Advanced

**Thanos fits incrementally onto existing Prometheus servers (sidecar model, object storage). Mimir is a push-first, horizontally scalable, multi-tenant TSDB (remote_write in, object storage underneath) built for very large scale and SaaS-like operation. VictoriaMetrics is a simpler, very resource-efficient single binary or cluster with its own storage format and MetricsQL.**

| | Thanos | Mimir | VictoriaMetrics |
|---|---|---|---|
| Ingest | Sidecar upload or Receive | remote_write / OTLP | remote_write, many protocols |
| Multi-tenancy | Receive supports it | First-class (X-Scope-OrgID) | Cluster version |
| Ops complexity | Medium | High (many microservices; simpler monolithic mode exists) | Low–medium |
| Storage | Object storage | Object storage | Local disks (own format) |

Managed options: Amazon Managed Service for Prometheus (AMP, built on Cortex/Mimir-lineage), Azure Monitor managed service for Prometheus, Grafana Cloud, Google Managed Prometheus.

> **Follow-up trap:** "Does long-term storage fix cardinality?" No. It moves the cost to a bill and to ingesters. Cardinality discipline still applies, and Mimir enforces per-tenant series limits.

### Q47. What is `remote_write` and what can go wrong with it?
**Level:** Advanced

**`remote_write` streams samples from the Prometheus WAL to a remote endpoint through sharded queues. If the remote end is slow or down, the queues back up, data lags, and once the WAL segments are truncated (~2h) data is lost.**

Watch these:
```promql
prometheus_remote_storage_samples_pending
prometheus_remote_storage_samples_failed_total
prometheus_remote_storage_highest_timestamp_in_seconds - ignoring(remote_name, url) group_right prometheus_remote_storage_queue_highest_sent_timestamp_seconds  # lag
```
Tune `queue_config` (`max_shards`, `capacity`, `max_samples_per_send`) and use `write_relabel_configs` to send only what is needed. Remote Write 2.0 (metadata, native histograms, string interning) cuts bandwidth.

> **Follow-up trap:** "Remote write increases Prometheus memory — why?" Each shard buffers samples, and the WAL watcher keeps series references. Many endpoints × many shards = significant memory.

### Q48. How do you run Prometheus in HA, and how do you avoid gaps and double counting?
**Level:** Advanced

**Run two identical replicas scraping the same targets, with a unique `replica` external label. Deduplicate at query time (Thanos Querier `--query.replica-label`, Mimir HA tracker on `cluster`/`__replica__`) and in Alertmanager (drop the replica label from alerts).**

Without dedup, `sum()` over both replicas doubles every value.

> **Follow-up trap:** "Are both replicas' data identical?" No. They scrape at slightly different times, so values differ a little. Dedup picks one replica per time range and switches only when there is a gap.

### Q49. What are exemplars?
**Level:** Advanced

**Exemplars attach a sample trace_id (and value/timestamp) to a histogram bucket or counter observation, so you can jump from a latency spike on a metric graph directly to a trace that was in that bucket.**

They need OpenMetrics/protobuf exposition, `--enable-feature=exemplar-storage` (older versions; exemplar storage is configurable in 3.x), and a client library that sets them from the active span. Grafana shows them as dots on the panel, linked to Tempo/Jaeger.

> **Follow-up trap:** "Why not put trace_id as a label?" It is unbounded cardinality: one series per request. Exemplars are stored separately in a small circular buffer.

### Q50. What changed in Prometheus 3.x that you should know about?
**Level:** Intermediate

**Prometheus 3.0 (late 2024) brought a new UI, native OTLP ingestion, UTF-8 metric and label names (for OTel semantic conventions like `http.server.request.duration`), Remote Write 2.0, native histograms moving toward stable, and some breaking changes (range selector boundary semantics, `holt_winters` renamed to `double_exponential_smoothing` behind a flag, scrape protocol negotiation).**

> **Follow-up trap:** "Can Prometheus now replace an OTel Collector?" It can receive OTLP *metrics*, but not logs or traces, and you still want a collector for batching, filtering, enrichment, tail sampling and fan-out.

### Q51. How do you size and capacity-plan Prometheus?
**Level:** Advanced

**Memory is driven by active series and churn. Disk ≈ ingestion rate × bytes per sample × retention. CPU is driven by scraping, rule evaluation and queries.**

Worked example: 1M active series, 30s interval → ~33k samples/s. At ~1.5 bytes/sample × 86,400 s × 15 days → 33,333 × 1.5 × 86,400 × 15 ≈ **65 GB** of disk (add ~20–30% for the WAL and compaction headroom). Memory: on the order of several GB for 1M series. Measure `process_resident_memory_bytes` against `prometheus_tsdb_head_series` in your environment instead of trusting a formula.

> **Follow-up trap:** "Halving the scrape interval halves disk — does it halve memory?" Not really. Memory is dominated by the number of series (index, head chunks), not the sample rate.

---

## 5. Kubernetes Monitoring and Grafana

### Q52. What is kube-prometheus-stack and what does it install?
**Level:** Basic

**It is a Helm chart that deploys the Prometheus Operator plus a ready-made Kubernetes monitoring stack: Prometheus, Alertmanager, Grafana, node_exporter, kube-state-metrics, default ServiceMonitors for control-plane components, and a large set of recording/alerting rules and dashboards (from kubernetes-mixin).**

```bash
helm repo add prometheus-community https://prometheus-community.github.io/helm-charts
helm upgrade --install kps prometheus-community/kube-prometheus-stack \
  -n monitoring --create-namespace -f values.yaml
```

The operator manages CRDs: `Prometheus`, `Alertmanager`, `ServiceMonitor`, `PodMonitor`, `Probe`, `PrometheusRule`, `AlertmanagerConfig`, `ScrapeConfig`, `PrometheusAgent`.

> **Follow-up trap:** "On EKS/AKS, why are the etcd/scheduler/controller-manager targets down?" On managed control planes those endpoints are not exposed. Disable those ServiceMonitors in values to remove false "target down" alerts.

### Q53. What are ServiceMonitor and PodMonitor? Why is my ServiceMonitor not picked up?
**Level:** Intermediate

**A ServiceMonitor tells the Prometheus Operator to scrape endpoints behind a Kubernetes Service that matches a label selector, on a named port. A PodMonitor selects pods directly, with no Service needed. The operator turns them into scrape configs.**

```yaml
apiVersion: monitoring.coreos.com/v1
kind: ServiceMonitor
metadata:
  name: checkout
  namespace: payments
  labels:
    release: kps            # must match Prometheus.spec.serviceMonitorSelector
spec:
  selector:
    matchLabels: { app: checkout }   # matches the Service's labels, not the pod's
  namespaceSelector:
    matchNames: [payments]
  endpoints:
    - port: http-metrics    # the *name* of the Service port, not the number
      path: /metrics
      interval: 30s
```

Debug checklist when the target is missing:
1. The ServiceMonitor `metadata.labels` match `serviceMonitorSelector` (Helm default requires `release: <release-name>` unless `serviceMonitorSelectorNilUsesHelmValues: false`).
2. The ServiceMonitor's namespace is allowed by `serviceMonitorNamespaceSelector`.
3. `spec.selector` matches the **Service** labels.
4. `endpoints.port` is the **port name** in the Service.
5. Service endpoints exist (pods ready).
6. RBAC: Prometheus's ServiceAccount can list/watch endpoints/endpointslices in that namespace.
7. Check `/targets` and `/service-discovery` in the Prometheus UI, and the operator logs.

> **Follow-up trap:** "Target shows but is DOWN with 'connection refused'." The app is listening on 127.0.0.1, wrong port, or a NetworkPolicy blocks the monitoring namespace. If it is down with "server returned HTTP status 401/403", the endpoint needs auth or TLS config in `endpoints`.

### Q54. How do you monitor Kubernetes at each layer?
**Level:** Intermediate

**Cover cluster/control plane, nodes, workloads, and applications, each with its own source.**

| Layer | Source | Key signals |
|---|---|---|
| Control plane | apiserver, etcd, scheduler, CoreDNS metrics | apiserver request latency/5xx, etcd fsync/leader changes, DNS errors |
| Nodes | node_exporter, kubelet | NotReady, disk/memory pressure, PID pressure, filesystem |
| Workloads | kube-state-metrics, cAdvisor | restarts, OOMKilled, pending pods, replica mismatch, throttling, HPA at max |
| Apps | app /metrics, OTel | RED metrics, SLOs |
| Network/mesh | Istio/Cilium Hubble, ingress controller | L7 golden signals per edge |
| Cost | OpenCost/Kubecost | spend per namespace |

> **Follow-up trap:** "How do you detect OOMKills?" `kube_pod_container_status_last_terminated_reason{reason="OOMKilled"}` combined with an increase in restarts. Node-level OOM (outside the cgroup) shows in `node_vmstat_oom_kill` and kernel logs.

### Q55. How do HPA custom metrics work with Prometheus?
**Level:** Advanced

**HPA can only read the Kubernetes metrics APIs (`metrics.k8s.io`, `custom.metrics.k8s.io`, `external.metrics.k8s.io`). To scale on a Prometheus metric, you need an adapter (prometheus-adapter) that exposes PromQL results on those APIs, or KEDA, which has a Prometheus scaler and manages the HPA for you.**

```yaml
# KEDA ScaledObject scaling on RPS
triggers:
  - type: prometheus
    metadata:
      serverAddress: http://kps-prometheus.monitoring:9090
      query: sum(rate(http_requests_total{service="checkout"}[2m]))
      threshold: "100"
```

> **Follow-up trap:** "Can KEDA and a separate HPA target the same deployment?" No. They will fight over the replica count. KEDA creates and owns its own HPA.

### Q56. What makes a good dashboard? How do you design dashboards?
**Level:** Intermediate

**A good dashboard answers a specific question for a specific audience at a glance. Put service health (SLO/RED) at the top, drill-downs below, use consistent units and colours, provide template variables, and keep it as code.**

Guidelines:
- **Hierarchy**: overview (all services, SLO status) → service (RED + saturation) → component (pods, DB, queue) → debug.
- Top row: SLO / error budget remaining, request rate, error %, p95/p99 latency.
- Show **deploy annotations** so you can correlate changes with impact.
- Use variables (`cluster`, `namespace`, `service`) instead of copy-paste dashboards.
- Correct units (seconds, bytes, req/s), and thresholds coloured to match alert thresholds.
- Avoid averages for latency. Show percentiles, and heatmaps for distributions.
- Limit panels to roughly 15–20, because every panel is a query.
- Dashboards as code: Grafana provisioning, JSON in git, Grafonnet/Jsonnet, the Terraform Grafana provider, or the Grafana Operator. kubernetes-mixin for standards.

> **Follow-up trap:** "Wall of 80 graphs is fine as long as it has everything?" No. In an incident nobody can find the signal. Dashboards are for *navigation*, and ad-hoc exploration (Explore, traces, logs) handles the long tail.

### Q57. How does Grafana correlate metrics, logs and traces?
**Level:** Intermediate

**Through shared labels and IDs and the data source links between them: exemplars (metric → trace), trace-to-logs (Tempo/Jaeger → Loki using trace_id and service labels), logs-to-trace (derived fields extracting trace_id from log lines), trace-to-metrics, and trace-to-profiles (Pyroscope).**

This only works if every signal carries the same `service.name`, `namespace` and `cluster` and logs include `trace_id`. OpenTelemetry resource attributes are how you enforce that.

> **Follow-up trap:** "Labels differ: metrics use `app`, logs use `service`." Correlation breaks. Standardise label names at the collector (OTel `k8sattributes` + `resource` processors, or Alloy relabel).

### Q58. How do you monitor the monitoring system itself?
**Level:** Intermediate

**Use a meta-monitoring setup: a separate small Prometheus (or a managed service) that scrapes the main one, plus a dead man's switch heartbeat to an external service, plus alerts on rule evaluation failures, remote-write lag, TSDB compaction failures, and series growth.**

```promql
rate(prometheus_rule_evaluation_failures_total[5m]) > 0
rate(prometheus_tsdb_compactions_failed_total[1h]) > 0
prometheus_config_last_reload_successful == 0
rate(alertmanager_notifications_failed_total[5m]) > 0
```

> **Follow-up trap:** "Prometheus is down, who alerts?" Not Prometheus. That is why the heartbeat is external.

---

## 6. Logging

### Q59. Compare ELK/EFK, Loki and cloud-native logging.
**Level:** Intermediate

**ELK/EFK (Elasticsearch/OpenSearch + Logstash/Fluentd/Fluent Bit + Kibana) indexes the full text of every log, so it is powerful for search and expensive to run. Loki indexes only labels and stores compressed log chunks in object storage, so it is much cheaper but needs label-based narrowing first. Cloud services (CloudWatch Logs, Azure Log Analytics) are managed but billed per GB ingested.**

| | Elasticsearch/OpenSearch | Loki | CloudWatch / Log Analytics |
|---|---|---|---|
| Index | Full-text inverted index | Labels only | Managed |
| Query | KQL/Lucene/ES DSL | LogQL | Logs Insights / KQL |
| Cost driver | Indexing + hot storage (big) | Object storage (small) + query compute | Ingest per GB + retention |
| Best for | Ad-hoc full-text search, security analytics | Kubernetes logs correlated with Prometheus | AWS/Azure-native, low ops |

> **Follow-up trap:** "In Loki, should I add `user_id` as a label to filter faster?" No. Labels define streams, so high-cardinality labels create millions of tiny streams and kill Loki. Keep labels low-cardinality (namespace, app, level) and filter content with line filters (`|= "user_id=42"`), or use **structured metadata** for high-cardinality fields.

### Q60. Explain Fluent Bit vs Fluentd vs Logstash vs OTel Collector / Alloy as log agents.
**Level:** Intermediate

**Fluent Bit is a lightweight C agent, ideal as a node DaemonSet. Fluentd is a Ruby aggregator with many plugins. Logstash is a heavy JVM pipeline. The OTel Collector and Grafana Alloy are vendor-neutral, multi-signal agents that are increasingly the default.**

Typical Kubernetes pattern: **DaemonSet agent** tails `/var/log/containers/*.log` → enriches with Kubernetes metadata (pod, namespace, labels) → parses (CRI format, JSON) → buffers → ships to Loki/OpenSearch/CloudWatch/Log Analytics, optionally through an aggregator tier.

```ini
[INPUT]
    Name   tail
    Path   /var/log/containers/*.log
    multiline.parser  cri
    Tag    kube.*
    Mem_Buf_Limit 50MB
[FILTER]
    Name   kubernetes
    Match  kube.*
    Merge_Log On
[OUTPUT]
    Name   loki
    Match  kube.*
    Host   loki-gateway.logging
    labels job=fluent-bit, namespace=$kubernetes['namespace_name']
```

> **Follow-up trap:** "Logs are missing after a pod crash." The agent may not have tailed the file before kubelet rotated or removed it, the buffer overflowed (`Mem_Buf_Limit` reached, input paused), or the backend throttled. Use filesystem buffering, and monitor the agent's dropped/retry metrics.

### Q61. What are structured logs and why do they matter?
**Level:** Basic

**Structured logs are machine-parseable key/value events (usually JSON) with consistent field names, instead of free-text lines. You can filter, aggregate and correlate them reliably, for example by trace_id.**

```json
{"ts":"2026-11-27T10:15:03.412Z","level":"error","service":"checkout","env":"prod",
 "trace_id":"4bf92f3577b34da6a3ce929d0e0e4736","span_id":"00f067aa0ba902b7",
 "msg":"payment declined","order_id":"o-123","provider":"stripe","latency_ms":812}
```

Rules: log to **stdout/stderr** (12-factor), ISO-8601 UTC timestamps, consistent level names, include trace context, **never log secrets or PII** (mask at the source), and log events, not chatty debug output, in production.

> **Follow-up trap:** "Can we just grep plaintext?" At scale you cannot aggregate "error count by provider" from free text without fragile regex parsing, and every format change breaks parsers.

### Q62. Write a few LogQL queries.
**Level:** Intermediate

**LogQL first selects streams by labels, then filters, parses and (optionally) turns log lines into metrics.**

```logql
{namespace="payments", app="checkout"} |= "error" != "healthcheck"

{app="checkout"} | json | level="error" and latency_ms > 500

# Error log rate per pod (metric query)
sum by (pod) (rate({app="checkout"} |= "error" [5m]))

# p95 of a latency field parsed from logs
quantile_over_time(0.95, {app="checkout"} | json | unwrap latency_ms [5m]) by (pod)
```

> **Follow-up trap:** "Query is slow across 7 days." No narrow stream selector, so Loki scans all chunks. Always start with specific labels and a short time range, and use recording rules for log-derived metrics.

### Q63. How do you control logging costs?
**Level:** Intermediate

**Reduce volume at the source, filter and sample in the pipeline, tier your storage, and set retention by value.**

- Drop debug logs in prod, sample repetitive INFO lines, and drop health-check/probe noise in the agent.
- Turn high-volume logs into **metrics** (e.g. request counts) and keep only a sample of the raw lines.
- Tiered retention: hot 7 days, warm/cold 30–90 days, archive to S3/Blob (Glacier/Archive tier) for compliance.
- CloudWatch: Infrequent Access log class, subscription filters to S3. Azure: Basic/Auxiliary logs tables, data collection rules (DCR) transformations to drop columns.
- Per-team quotas and show-back.

> **Follow-up trap:** "We need all logs for audit." Audit logs (who did what) are a separate, low-volume, immutable stream (CloudTrail, Azure Activity Log, K8s audit). Do not keep 100% of application debug logs for "audit".

### Q64. How do you handle multiline logs (Java stack traces)?
**Level:** Intermediate

**Either log structured JSON (the stack trace becomes one escaped field, which is best), or configure multiline parsing in the agent (Fluent Bit `multiline.parser java`, Alloy `stage.multiline`) so continuation lines join the first line.**

> **Follow-up trap:** CRI-O/containerd splits long lines over 16KB into partial lines (the `P` flag). The agent must re-assemble them using the `cri` parser.

### Q65. How do Kubernetes audit logs differ from application logs?
**Level:** Advanced

**Audit logs record every API server request (who, what verb, which resource, when, from where, and the outcome) according to an audit policy. They are used for security and forensics, not debugging. On EKS/AKS you enable them through control-plane logging (CloudWatch / Diagnostic settings).**

> **Follow-up trap:** "Log everything at RequestResponse level." That is huge volume and can capture Secret contents. Use a policy: `Metadata` level for secrets/configmaps, `None` for noisy read-only endpoints.

---

## 7. Tracing and OpenTelemetry

### Q66. What is distributed tracing? Explain traces, spans and context propagation.
**Level:** Basic

**A trace is the end-to-end journey of one request across services. It is a tree of spans, where each span is a timed operation with attributes, events and status. Context propagation passes the trace_id and parent span_id across process boundaries (HTTP headers, message metadata) so that the spans link together.**

- W3C Trace Context header: `traceparent: 00-<32-hex trace_id>-<16-hex parent span_id>-<flags>` (flags `01` = sampled). `tracestate` holds vendor data. **Baggage** carries user key/values across services.
- Older formats: B3 (Zipkin, `X-B3-TraceId`), Jaeger `uber-trace-id`, AWS X-Ray `X-Amzn-Trace-Id`.
- Span kinds: SERVER, CLIENT, PRODUCER, CONSUMER, INTERNAL.
- For async messaging, links (span links) connect consumer spans to producer spans.

> **Follow-up trap:** "Istio gives me tracing for free, right?" Only partly. Envoy creates spans, but **the application must forward the trace headers** from the inbound request to its outbound calls. Otherwise every hop starts a new trace. The mesh cannot correlate an inbound request with an outbound one inside your process.

### Q67. What is OpenTelemetry and what are its components?
**Level:** Basic

**OpenTelemetry (OTel) is the CNCF vendor-neutral standard for generating, collecting and exporting telemetry: APIs and SDKs per language, auto-instrumentation, semantic conventions, the OTLP protocol, and the Collector. Traces, metrics and logs are stable, and profiles are emerging.**

Collector pipeline: **receivers → processors → exporters**, wired in `service.pipelines`.

```yaml
receivers:
  otlp:
    protocols: { grpc: {}, http: {} }
processors:
  memory_limiter: { check_interval: 1s, limit_percentage: 80 }
  k8sattributes: {}
  batch: {}
  tail_sampling:
    policies:
      - { name: errors, type: status_code, status_code: { status_codes: [ERROR] } }
      - { name: slow, type: latency, latency: { threshold_ms: 1000 } }
      - { name: base, type: probabilistic, probabilistic: { sampling_percentage: 5 } }
exporters:
  otlp/tempo: { endpoint: tempo-distributor:4317, tls: { insecure: true } }
  prometheusremotewrite: { endpoint: http://mimir/api/v1/push }
service:
  pipelines:
    traces:  { receivers: [otlp], processors: [memory_limiter, k8sattributes, tail_sampling, batch], exporters: [otlp/tempo] }
    metrics: { receivers: [otlp], processors: [memory_limiter, k8sattributes, batch], exporters: [prometheusremotewrite] }
```

Deployment modes: agent (DaemonSet/sidecar) + gateway (Deployment). The **OpenTelemetry Operator** can inject auto-instrumentation via an `Instrumentation` CR and pod annotation (`instrumentation.opentelemetry.io/inject-java: "true"`).

> **Follow-up trap:** "Processor order matters?" Yes. `memory_limiter` goes first (backpressure before buffering), `batch` goes last. Tail sampling needs all spans of a trace on the **same collector instance**, so use the `loadbalancing` exporter keyed by trace_id in front of the sampling tier.

### Q68. Head-based vs tail-based sampling?
**Level:** Advanced

**Head sampling decides at the root span (e.g. keep 10%) and propagates the decision. It is cheap but blind to the outcome. Tail sampling buffers complete traces in the collector and decides afterwards, so you can keep all errors and slow traces. It is smarter but costs memory and needs trace-aware load balancing.**

> **Follow-up trap:** "With 1% head sampling, your rare 0.1% error traces?" Mostly lost. That is why you combine low-rate head sampling (or none) with tail sampling for errors/latency, and why RED metrics should come from 100% of requests (span metrics computed *before* sampling), not from sampled traces.

### Q69. Jaeger vs Tempo vs Zipkin vs X-Ray / Application Insights?
**Level:** Intermediate

**Jaeger (CNCF, v2 built on the OTel Collector) uses Elasticsearch/OpenSearch/Cassandra/Badger storage with tag search. Grafana Tempo stores traces only in object storage, indexed by trace ID, with TraceQL search, so it is cheap at high volume. Zipkin is the older original. AWS X-Ray and Azure Application Insights are managed and accept OTel data (ADOT, Azure Monitor OpenTelemetry distro).**

```traceql
{ resource.service.name = "checkout" && span.http.response.status_code >= 500 && duration > 2s }
```

> **Follow-up trap:** "Jaeger agent?" It is deprecated. Send OTLP directly from the SDK or through the OTel Collector.

### Q70. What are span metrics / service graphs?
**Level:** Advanced

**Span metrics are RED metrics (calls, errors, duration histogram) derived from spans by a collector connector (`spanmetrics`) or by Tempo's metrics-generator. Service graphs derive service-to-service edges with request rate and latency from client/server span pairs.**

Compute them **before** sampling so the counts are accurate.

> **Follow-up trap:** Span metrics with a `http.route` that contains raw IDs cause the same cardinality explosion as in Q43.

### Q71. How do you instrument an app with OpenTelemetry — auto vs manual?
**Level:** Intermediate

**Auto-instrumentation (Java agent, Python/Node/.NET auto packages, eBPF-based like Grafana Beyla/OBI) covers frameworks, HTTP, DB and messaging calls with no code change. Manual instrumentation adds business spans and attributes (order_id, tenant) where auto cannot see.**

```python
from opentelemetry import trace
tracer = trace.get_tracer("checkout")
with tracer.start_as_current_span("charge_card") as span:
    span.set_attribute("payment.provider", "stripe")
    try:
        charge()
    except Exception as e:
        span.record_exception(e)
        span.set_status(trace.Status(trace.StatusCode.ERROR))
        raise
```
Set `OTEL_SERVICE_NAME`, `OTEL_RESOURCE_ATTRIBUTES=deployment.environment=prod,service.version=1.4.2`, `OTEL_EXPORTER_OTLP_ENDPOINT`.

> **Follow-up trap:** "Put the full SQL with parameters / card number into attributes?" No, that is PII/PCI exposure. Use sanitized `db.query.text`, and redact in the collector (`attributes`/`redaction` processors).

### Q72. What is eBPF-based observability?
**Level:** Advanced

**eBPF runs sandboxed programs in the Linux kernel. It can capture network flows, L7 protocol metrics, syscalls and CPU profiles without changing application code (Cilium Hubble, Pixie, Grafana Beyla/OpenTelemetry eBPF Instrumentation, Parca, Pyroscope eBPF, Falco/Tetragon for security).**

> **Follow-up trap:** "Does eBPF replace SDK instrumentation?" No. It sees the wire and the kernel, but not business context, and it often cannot propagate trace context through encrypted or async paths. It is a complement for zero-code coverage.

---

## 8. Methodologies, Cloud-Native Tools, SaaS and Design

### Q73. Explain RED, USE and the Four Golden Signals.
**Level:** Basic

**RED (Rate, Errors, Duration) is for request-driven services. USE (Utilization, Saturation, Errors) is for resources such as CPU, disk, network and queues. The Golden Signals (Latency, Traffic, Errors, Saturation, from Google SRE) are a superset suited to user-facing services.**

| Method | Signals | Apply to | Example PromQL |
|---|---|---|---|
| RED | Rate, Errors, Duration | Microservices, APIs | `sum(rate(http_requests_total[5m]))`, error ratio, p99 |
| USE | Utilization, Saturation, Errors | CPU, memory, disk, NIC, connection pools | CPU %, run-queue / load, `node_disk_io_time_weighted`, NIC errors |
| Golden | Latency, Traffic, Errors, Saturation | User-facing systems | RED + "how full" (queue depth, thread pool, memory) |

> **Follow-up trap:** "Latency — include failed requests?" Track them separately. Fast failures (an instant 500) pull the average down and make latency look *better* during an outage.

### Q74. Utilization vs saturation — what is the difference?
**Level:** Intermediate

**Utilization is how busy a resource is (CPU 70% busy). Saturation is how much work is queued waiting for it (run-queue length, pending I/O, connection pool waiters, consumer lag). Saturation usually predicts latency problems better.**

> **Follow-up trap:** "CPU is 60%, so we have headroom?" Not if the containers are CFS-throttled at their limit, or a single-threaded process is pegging one core. Look at throttling and per-core numbers.

### Q75. CloudWatch essentials for a DevOps interview?
**Level:** Intermediate

**CloudWatch provides metrics (namespaces, dimensions, standard 1-minute and high-resolution 1-second custom metrics), Logs with Logs Insights, alarms (static, anomaly detection, composite), dashboards, Container Insights for EKS/ECS, Application Signals (APM on OTel), Synthetics canaries, RUM, and cross-account observability.**

Key facts:
- EC2 default metrics have **no memory or disk-used metrics**. You need the CloudWatch agent.
- Metric math, and alarms with `M out of N` datapoints to reduce flapping. Missing-data treatment (`notBreaching`, `breaching`, `ignore`, `missing`) matters for sparse metrics.
- **Composite alarms** combine alarms with AND/OR, which reduces noise.
- **Embedded Metric Format (EMF)**: write structured logs that CloudWatch turns into metrics (common for Lambda).
- Custom metrics cost per metric; every unique dimension combination is a separate metric (the same cardinality problem as Prometheus).
- Prometheus on AWS: Amazon Managed Service for Prometheus + Amazon Managed Grafana, with scraping by ADOT/managed collector.

```
fields @timestamp, @message
| filter @message like /ERROR/
| stats count(*) as errors by bin(5m)
```

> **Follow-up trap:** "Alarm stuck in INSUFFICIENT_DATA." The metric is not emitted (no traffic, wrong dimensions, agent not running) or the period is shorter than the publish interval. Set missing-data handling deliberately.

### Q76. Azure Monitor essentials?
**Level:** Intermediate

**Azure Monitor is the umbrella: platform metrics, Log Analytics workspaces queried with KQL, Application Insights (APM, now OpenTelemetry-based), Container Insights for AKS, managed Prometheus + Azure Managed Grafana, alert rules with action groups, data collection rules (DCR) via the Azure Monitor Agent, and diagnostic settings that route resource logs.**

```kusto
ContainerLogV2
| where PodNamespace == "payments" and LogLevel == "error"
| summarize count() by bin(TimeGenerated, 5m), PodName

requests
| where timestamp > ago(1h)
| summarize p95 = percentile(duration, 95), failures = countif(success == false) by name
```

- **Diagnostic settings** must be configured per resource to get resource logs (they are not on by default).
- Alert types: metric alerts, log search alerts, activity log alerts, Prometheus rule groups. **Action groups** define who and how (email, SMS, webhook, Logic App, ITSM).
- The Log Analytics agent (MMA) is retired, so use the **Azure Monitor Agent (AMA)** + DCRs.

> **Follow-up trap:** "Log Analytics bill exploded." Usually ContainerLog ingestion at Analytics tier. Use Basic/Auxiliary log tables, DCR transformations to filter, and a commitment tier.

### Q77. Datadog and Dynatrace — what should you know briefly?
**Level:** Basic

**Both are full-stack SaaS observability platforms (infrastructure, APM, logs, RUM, synthetics, security, SLOs). Datadog is agent + integrations driven, with tag-based correlation and a modular price per host / per GB / per custom metric. Dynatrace uses OneAgent auto-instrumentation, the Smartscape topology model, Davis AI causal root-cause analysis, and the Grail data lakehouse with DQL.**

Things to mention: Datadog's Kubernetes setup is via the Datadog Operator/Helm with the Cluster Agent. Its custom metric billing (tag cardinality) and log indexing costs need governance. Dynatrace on Kubernetes uses the Dynatrace Operator with a `DynaKube` CR (cloudNativeFullStack / applicationMonitoring modes). Both ingest OTLP and Prometheus metrics.

> **Follow-up trap:** "SaaS or self-hosted Prometheus/Grafana?" Trade engineering time, data residency, lock-in, and cost at scale. SaaS is fast to value but expensive with high cardinality or high log volume. OSS gives control but needs a team to run it. Many organisations go hybrid (OTel for instrumentation, so the backend is swappable).

### Q78. What is synthetic monitoring vs real user monitoring (RUM)?
**Level:** Basic

**Synthetic monitoring runs scripted probes on a schedule from chosen locations (an HTTP check, a multi-step browser journey such as login → checkout) to catch outages before users do, even when there is no traffic. RUM measures what real users experience in their browsers/apps (Core Web Vitals, JS errors, by geo/device).**

Tools: blackbox_exporter, Grafana Synthetic Monitoring/k6 browser, CloudWatch Synthetics canaries, Azure App Insights availability tests (standard tests), Datadog Synthetics, Checkly.

> **Follow-up trap:** "Synthetics are green but users complain." The synthetic paths are not representative (a single region, cached pages, a test account bypassing a slow feature flag). Combine synthetics with RUM and server-side SLOs.

### Q79. How do you define SLIs from monitoring data?
**Level:** Intermediate

**An SLI is a ratio of good events to valid events, measured as close to the user as possible (load balancer/ingress or client), expressed in PromQL or CloudWatch metric math.**

```promql
# Availability SLI (exclude 4xx as client errors, 429 is debatable)
sum(rate(http_requests_total{job="checkout", code!~"5.."}[30d]))
/ sum(rate(http_requests_total{job="checkout"}[30d]))

# Latency SLI: % of requests under 300ms
sum(rate(http_request_duration_seconds_bucket{job="checkout", le="0.3"}[30d]))
/ sum(rate(http_request_duration_seconds_count{job="checkout"}[30d]))
```

In practice use recording rules (`[5m]` ratios) and compute 30d windows from those, or use Sloth/Pyrra to generate the rules.

> **Follow-up trap:** "Measure availability from the pod's metrics?" If the pod is dead it emits nothing, so the SLI looks perfect during a full outage. Measure at the ingress/LB, or with synthetics.

### Q80. How would you design observability for a new microservices platform?
**Level:** Advanced

**Standardise on OpenTelemetry for instrumentation, collectors as agent+gateway, Prometheus-compatible metrics into a scalable backend, cheap label-indexed logs, tail-sampled traces, SLO-based alerting, and everything as code with enforced conventions.**

Blueprint:
1. **Conventions**: required resource attributes (`service.name`, `service.version`, `deployment.environment`, `team`), log JSON schema, metric naming, a label-cardinality budget.
2. **Collection**: OTel Collector/Alloy DaemonSet (logs, node metrics, OTLP) + gateway (tail sampling, redaction, routing). Prometheus Agent or Collector scrapes `/metrics`.
3. **Backends**: Mimir/AMP/Azure managed Prometheus (metrics), Loki/OpenSearch/CloudWatch (logs), Tempo/X-Ray/App Insights (traces), Pyroscope (profiles), Grafana on top.
4. **Golden paths**: a service template ships with RED metrics, a dashboard, SLO definitions and alert rules auto-generated from a `slo.yaml`.
5. **Alerting**: burn-rate pages, cause-based tickets, routing by `team`, runbooks required, Watchdog.
6. **Governance**: per-team quotas, cost show-back, retention tiers, PII redaction, RBAC/multi-tenancy.
7. **Feedback**: deploy annotations, postmortem reviews of alert quality, and DORA/MTTR tracking.

> **Follow-up trap:** "How do you stop one team blowing up cardinality for everyone?" Per-tenant limits in Mimir/Loki (series, ingestion rate), `sample_limit` per scrape, CI lint of metrics (promtool `check metrics`), and cost show-back.

### Q81. How do you troubleshoot "the app is slow" using observability?
**Level:** Intermediate

**Start from the user-facing symptom and narrow down: confirm the scope with RED metrics (which endpoints, regions, versions), check recent changes (deploy annotations), use traces to find which span or dependency adds the latency, use USE metrics on that dependency, then logs/profiles for the exact cause.**

1. Is it real and how wide? p99 by route/region/version. Did errors also rise?
2. What changed? Deploys, config, traffic shape, a dependency.
3. Exemplar → trace: is the time in the app, the DB, a downstream call, or queueing?
4. Saturation: CPU throttling, connection pool waiters, GC pauses, DB locks, consumer lag.
5. Profiles for a CPU-bound hot path. Logs for timeouts and retries.
6. Mitigate first (rollback, scale, shed load), then find the root cause.

> **Follow-up trap:** "Average latency is fine, users complain." Averages hide tails. Look at p99/p99.9 and per-tenant/per-route breakdowns. One heavy endpoint or tenant can be invisible in the global average.

### Q82. What anti-patterns do you see in monitoring setups?
**Level:** Intermediate

**The common ones are alerting on causes instead of symptoms, unbounded labels, averages for latency, dashboards no one owns, no runbooks, no monitoring of the monitoring, and logs used as metrics.**

Others: `rate()` windows shorter than 2× scrape; summing counters before `rate`; CPU limits causing throttling that nobody graphs; health checks that only return 200 without checking dependencies (or check too many and cascade); missing `absent()` checks; copy-pasted dashboards per environment; alerts routed to a Slack channel no one reads.

> **Follow-up trap:** "Should the readiness probe check the database?" Usually not deeply. If the DB blips, every pod becomes unready at once and the whole service disappears from the load balancer. That turns degradation into a full outage. Readiness should reflect whether *this instance* can serve.
