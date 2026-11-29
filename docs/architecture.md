# Architecture

## Components

```mermaid
flowchart TB
  subgraph github[GitHub]
    repo[(Repository)]
    actions[Actions: CI + chart validation]
    ghcr[(GHCR images)]
  end

  subgraph host[Laptop: Docker Desktop]
    subgraph k3d[k3d cluster: single K3s node]
      subgraph argocd[argocd]
        acd[Argo CD]
      end
      subgraph dev[dev]
        ro[Rollout: gitops-demo-api x5]
        at[AnalysisTemplate]
        sm[ServiceMonitor, PrometheusRule, dashboard]
      end
      subgraph sys[platform namespaces]
        kyv[Kyverno]
        vso[Vault Secrets Operator]
        arc[Argo Rollouts]
        mon[Prometheus, Alertmanager, Grafana,<br/>Loki, Alloy]
      end
      traefik[Traefik ingress<br/>127.0.0.1:18080]
    end
    subgraph vaultnet[vault-ha-lab network]
      v1[vault-1] --- v2[vault-2] --- v3[vault-3]
    end
  end

  actions -->|push image| ghcr
  actions -->|commit image tag| repo
  acd -->|poll every 60 s| repo
  acd --> dev & sys
  ro -->|pull| ghcr
  arc --> ro
  arc -->|analysis queries| mon
  vso -->|TLS, Kubernetes auth| v1
  v1 -->|TokenReview| k3d
  traefik --> ro
```

## Design decisions

**CI does not deploy.** GitHub Actions has no cluster credentials. It
publishes an image and commits the new tag to Git, and Argo CD applies it.
Git is the only path to the cluster, every deployment is a reviewable
commit, and rollback is `git revert`. A compromised CI pipeline cannot reach
the cluster directly.

**App of apps.** One manually applied root Application
(`gitops/argocd/bootstrap/root.yaml`) manages every other Application. Adding
a component is a commit, not a `kubectl apply`. Sync waves order the
install: projects, then operators, then the resources that depend on them.

**Two Argo CD projects with different trust levels.** `platform` (the
application) may deploy only from this repository into `dev`, and may not
create cluster-scoped resources except Namespaces. `infrastructure` (the
operators) needs CRDs and cluster roles, so it is broader, but limited to
named Helm repositories and namespaces.

**Vault stays outside the cluster.** Secrets survive cluster loss, which the
disaster-recovery test relied on. Pods authenticate with their own
ServiceAccount identity (Vault Kubernetes auth with TokenReview), so no
Vault token is stored in the cluster. The k3d node joins Vault's Docker
network; pods reach `vault-1` by name and verify its TLS certificate against
the lab CA.

**Fail closed.** A pod that needs a Vault secret will not start until the
Secret exists. A release with broken secret delivery stalls instead of
running without its credentials, and `maxUnavailable: 0` keeps the old pods
serving meanwhile.

**Replica-based canary.** With 5 replicas, a 20% canary step is 1 pod, and
the Service spreads traffic across all pods. This needs no ingress plugin.
Analysis queries Prometheus for the canary pods only (by
`rollouts_pod_template_hash`), so healthy stable pods cannot hide a bad
release.

**Single node, honestly labelled.** The platform runs on one K3s node on a
16 GB laptop. It demonstrates delivery, policy, secrets and recovery
mechanics, not high availability.

## Repository layout

| Path | Purpose |
|---|---|
| `application/` | FastAPI service: `/`, `/health/live`, `/health/ready`, `/metrics`; tests; multi-stage non-root Dockerfile |
| `helm/application/` | Chart rendering a Deployment or an Argo Rollout, plus AnalysisTemplate, ServiceMonitor, PrometheusRule, Grafana dashboard, VaultAuth/VaultStaticSecret, PDB, Ingress |
| `gitops/argocd/values.yaml` | Argo CD install values |
| `gitops/argocd/bootstrap/root.yaml` | The root Application, the only manifest applied by hand |
| `gitops/argocd/projects/` | `platform` and `infrastructure` AppProjects |
| `gitops/argocd/applications/` | One Application per component |
| `gitops/environments/dev/values.yaml` | Dev environment values; CI updates `image.tag` |
| `security/kyverno/policies/` | Admission policies and scoped exceptions |
| `security/trivy/trivy.yaml` | CI vulnerability gate |
| `security/vault/kubernetes/` | Token-reviewer ServiceAccount, lab CA |
| `observability/grafana/` | Grafana admin credentials from Vault |
| `infrastructure/kubernetes/k3d-cluster.yaml` | Declarative cluster definition |
| `infrastructure/terraform/vault/` | Vault auth method, policies, roles |
| `disaster-recovery/` | `bootstrap.sh` and the runbook |

## Platform footprint

Measured on the running platform:

| Namespace | Memory |
|---|---:|
| monitoring (Prometheus, Grafana, Loki, Alloy, …) | ~1.26 GiB |
| argocd | ~410 MiB |
| dev (5 app pods) | ~215 MiB |
| kyverno | ~165 MiB |
| kube-system | ~95 MiB |
| argo-rollouts, vault-secrets-operator | ~65 MiB |
| **Node total, including K3s itself** | **~4.6 GiB** |
