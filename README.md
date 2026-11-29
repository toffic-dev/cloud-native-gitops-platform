# Cloud Native GitOps Platform

A Kubernetes delivery platform built and tested end to end on a single
machine: a `git push` is tested, scanned, deployed by GitOps as a canary,
checked against live metrics and rolled back automatically if it misbehaves.
Secrets come from an external HashiCorp Vault cluster, admission policies
block insecure workloads, and the whole platform can be rebuilt from this
repository in about 15 minutes.

Every claim below was tested on the running platform. Measurements and
evidence are linked from each section.

## What happens on a `git push`

```mermaid
flowchart LR
  dev[Developer push] --> ci[GitHub Actions<br/>lint · test · build<br/>smoke test · Trivy gate]
  ci -->|image sha-xxxxxxx| ghcr[(GHCR)]
  ci -->|commit new image tag| git[(Git: gitops/environments/dev)]
  git --> argo[Argo CD]
  argo --> ro[Argo Rollouts<br/>canary 20% → 50% → 100%]
  ro <-->|5xx rate, p95 latency| prom[Prometheus]
  ro -->|analysis fails| rb[Automatic abort<br/>back to stable]
  kyv[Kyverno admission] -.->|rejects insecure pods| ro
  vault[(Vault HA<br/>external)] -->|VSO| ro
```

1. **CI** lints and tests the code, builds the image, runs it once, and scans
   it with Trivy. It fails on fixable HIGH or CRITICAL CVEs and pushes only
   images that pass.
2. **CI never touches the cluster.** It commits the new image tag to
   `gitops/environments/dev/values.yaml`.
3. **Argo CD** sees the commit and applies it. Manual changes in the cluster
   are reverted to match Git.
4. **Argo Rollouts** releases the new version to 1 of 5 pods. Prometheus
   measures the canary's error rate and latency; a failing release is
   aborted and the stable version keeps serving.

## Results

| Test | Result |
|---|---|
| Commit → deployed, under constant traffic | 0 of 2040 requests failed |
| Rolling restart / pod deletion under traffic | 0 of 660 / 0 of 267 failed |
| Manual drift (scaling, deleting a Service) | reverted by Argo CD in 1–2 s |
| 7 deliberately insecure workloads | all 7 rejected by Kyverno; compliant control admitted |
| Pod identity reading another app's secret | denied by Vault (403) |
| Secret rotated in Vault | in pods 24 s later via a zero-downtime restart |
| Prometheus cut off from the app | alert **firing after 202 s**, resolved 52 s after the fix; users unaffected |
| Good canary release | promoted automatically, analysis 8/8 on both metrics |
| Bad release (30% errors, health checks green) | **aborted automatically at the 20% step**; 3.8% of requests affected instead of 30% |
| Whole cluster deleted | **app back in 8.5 min, full platform in 15.5 min**, no config or secret loss |

Not everything went cleanly, and the failures are documented:
[lessons learned](docs/lessons-learned.md).

## Stack

| Area | Technology | Version |
|---|---|---|
| Application | Python, FastAPI | 3.14, 0.165 |
| Cluster | K3s via k3d (single node) | 1.35.5 / 5.9.0 |
| Packaging | Helm | 4.3 |
| CI | GitHub Actions, GHCR | actions pinned to SHAs |
| Image scanning | Trivy | 0.76 |
| GitOps | Argo CD (app of apps) | 3.6.3 |
| Progressive delivery | Argo Rollouts | 1.10.2 |
| Admission policy | Kyverno (CEL `ValidatingPolicy`) | 1.20.0 |
| Secrets | HashiCorp Vault HA (3-node Raft, TLS) + Vault Secrets Operator | 1.21.4 / 2.0.0 |
| Infrastructure as code | Terraform (Vault + Kubernetes providers) | 1.17 |
| Metrics, alerts | Prometheus, Alertmanager, kube-prometheus-stack | 3.16 / 0.35 / 94.2.1 |
| Dashboards | Grafana | 13.3 |
| Logs | Loki, Grafana Alloy | 3.6 / 1.22 |

The Vault cluster comes from a separate lab project (a 3-node Raft cluster
with TLS, audit logging and tested leader failover) and runs outside
Kubernetes, like a shared company secrets service would.

## Documentation

| Document | Contents |
|---|---|
| [Architecture](docs/architecture.md) | Components, repository layout, design decisions |
| [Installation](docs/installation.md) | Building the platform from scratch |
| [Security](docs/security.md) | Supply chain, admission policies, secrets, access boundaries |
| [Monitoring](docs/monitoring.md) | Metrics, alerts, dashboards, logs, alert test |
| [Progressive delivery](docs/progressive-delivery.md) | Canary design and both release tests |
| [Disaster recovery](disaster-recovery/runbook.md) | Rebuild procedure and measured RTO/RPO |
| [Lessons learned](docs/lessons-learned.md) | Incidents found during testing and their fixes |

## Repository layout

```text
application/            FastAPI service, tests, Dockerfile
helm/application/       Chart: Deployment or Rollout, analysis, monitoring, Vault
gitops/argocd/          Argo CD install values, projects, applications, root app
gitops/environments/    Per-environment values (CI updates the image tag here)
security/               Kyverno policies, Trivy policy, Vault integration
observability/          Grafana admin credentials from Vault
infrastructure/         k3d cluster config, Terraform for Vault
disaster-recovery/      bootstrap.sh and runbook
.github/workflows/      CI and Helm chart validation
docs/                   Documentation and test evidence
```

## Scope and limitations

This is a single-node lab on a 16 GB laptop (the platform uses about
4.6 GB). It demonstrates the delivery, security and recovery mechanics, not
high availability:

- One Kubernetes node and one environment (`dev`). There is no staging or
  production promotion.
- Canary traffic is split by pod count (1 of 5 pods), not by exact
  percentage at the ingress.
- Alertmanager has no notification receiver: alerts appear in the UI only.
- Distributed tracing (Tempo) is not implemented.
- Vault uses manual Shamir unsealing. After a restart, secrets stop syncing
  until it is unsealed, while running pods keep their last values.

## Author

Toffic Mohammed ([@toffic-dev](https://github.com/toffic-dev))

## License

MIT. See [LICENSE](LICENSE).
