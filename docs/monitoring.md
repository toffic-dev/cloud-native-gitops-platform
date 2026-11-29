# Monitoring and Logging

## Stack

| Component | Role | Notes |
|---|---|---|
| Prometheus 3.16 (Operator 0.95) | Metrics and alert evaluation | 30 s scrape, 2 d / 1.5 GB retention, 2 Gi PVC |
| Alertmanager 0.35 | Alert routing | No receiver configured yet (UI only) |
| Grafana 13.3 | Dashboards | Admin password from Vault; dashboards provisioned from Git |
| Loki 3.6 | Log storage | Single binary, filesystem, 72 h retention |
| Grafana Alloy 1.22 | Log collection | Reads pod logs through the Kubernetes API, so no hostPath mounts and no root |
| kube-state-metrics, node-exporter | Cluster and node metrics | |

All of it is installed and configured by Argo CD from
`gitops/argocd/applications/` (`kube-prometheus-stack`, `loki`, `alloy`,
`monitoring-config`). K3s runs the controller manager, scheduler and etcd
inside one process and does not expose them for scraping, so their scrape
configs and alert rules are disabled.

## Application metrics

The app exposes Prometheus metrics at `/metrics`:

| Metric | Labels |
|---|---|
| `http_requests_total` | `method`, `path`, `status` |
| `http_request_duration_seconds` (histogram) | `method`, `path` |

`path` is the route template (for example `/items/{id}`), and unknown URLs
are recorded as `unmatched`, so random URLs cannot create unbounded label
values.

The Helm chart adds, when `monitoring.enabled` is set:

- a **ServiceMonitor**, which also copies each pod's
  `rollouts-pod-template-hash` onto its series so canary analysis can
  isolate the new version
- a **PrometheusRule** with the four alerts below
- a **Grafana dashboard** ConfigMap, loaded by Grafana's sidecar

## Alerts

| Alert | Condition | Severity |
|---|---|---|
| `GitopsDemoApiDown` | no successfully scraped instance for 2 min | critical |
| `GitopsDemoApiHighErrorRate` | 5xx ratio > 5% for 5 min | warning |
| `GitopsDemoApiHighLatency` | p95 > 0.5 s for 10 min | warning |
| `GitopsDemoApiRestarting` | > 2 container restarts in 15 min | warning |

Rules are validated with `promtool check rules` and rendered from Helm, so
thresholds are configurable per environment.

### Alert test

A NetworkPolicy blocked only the `monitoring` namespace from reaching the
app, while ingress traffic and kubelet probes stayed allowed. Users could
reach the app; Prometheus could not.

| Time | Event |
|---|---|
| +0 s | NetworkPolicy applied; scrapes fail |
| +92 s | `GitopsDemoApiDown` **pending** (the `for: 2m` timer starts) |
| +202 s | **firing**, received by Alertmanager as critical |
| fix +52 s | **resolved** after the policy was removed |

User traffic during the test: 0 of 110 requests failed.

## Dashboard

**gitops-demo-api (dev)**, provisioned from
`helm/application/dashboards/app.json`:

- ready pods, requests/s, 5xx rate, p95 latency, restarts (1 h)
- request rate by path and status
- p50 / p95 / p99 latency
- memory and CPU per pod
- **logs from Loki** for the same app, in the same view

## Logs

Alloy discovers every pod and labels its logs with `namespace`, `pod`,
`container` and `app`:

```logql
{namespace="dev", app="gitops-demo-api"}
{namespace="dev"} |= "FAULT INJECTION"
```

Logs from every namespace were confirmed in Loki, including after the
disaster-recovery rebuild.

## Verification after setup

| Check | Result |
|---|---|
| Scrape targets | all up (19 after Argo Rollouts was added) |
| Rules loaded | 220 (kube-prometheus-stack defaults + app rules) |
| Firing at rest | only `Watchdog`, which fires constantly to prove alerting works |
| Grafana datasources | Prometheus and Loki both report healthy |

## Gaps

- Alertmanager sends no notifications yet. A Slack or email receiver, with
  its webhook URL stored in Vault, would complete the alerting path.
- No distributed tracing (Tempo is not deployed).
- Metrics and logs do not survive cluster loss; they are treated as caches.
