# Argo CD

Argo CD keeps the cluster matching this repository. One root Application
manages all the others.

| Path | Purpose |
|---|---|
| `values.yaml` | Argo CD install values (chart 10.20.0, Argo CD v3.6.3), trimmed for a laptop |
| `bootstrap/root.yaml` | Root Application, the only manifest applied by hand. Manages `projects/` and `applications/` |
| `projects/platform.yaml` | AppProject for the application: this repo only, `dev` only, no cluster-scoped resources except Namespaces |
| `projects/infrastructure.yaml` | AppProject for operators: named Helm repos and namespaces, cluster-scoped resources allowed |
| `applications/` | One Application per component (see below) |

## Applications

| Application | Source | Sync wave |
|---|---|---:|
| `kyverno` | Kyverno Helm chart 3.10.0 | 0 |
| `vault-secrets-operator` | VSO Helm chart 2.0.0 | 0 |
| `vault-config` | `security/vault/kubernetes` | 0 |
| `kyverno-policies` | `security/kyverno/policies` | 1 |
| `monitoring-config` | `observability/grafana` | 1 |
| `kube-prometheus-stack` | Helm chart 94.2.1 | 2 |
| `loki` | Helm chart 7.7.0 | 2 |
| `argo-rollouts` | Helm chart 2.43.12 | 2 |
| `alloy` | Helm chart 1.16.0 | 3 |
| `gitops-demo-api-dev` | `helm/application` + `gitops/environments/dev/values.yaml` | 0 (default) |

All of them sync automatically, prune resources removed from Git and revert
manual changes.

## Bootstrap

`disaster-recovery/bootstrap.sh` does all of this. Manually:

```bash
helm repo add argo https://argoproj.github.io/argo-helm
helm upgrade --install argocd argo/argo-cd --version 10.20.0 \
  -n argocd --create-namespace -f gitops/argocd/values.yaml --wait

kubectl apply -f gitops/argocd/bootstrap/root.yaml
```

Adding a component means adding a file to `applications/` and committing
it. No `kubectl apply` is needed.

## UI

- URL: <http://argocd.localhost:18080>
- User: `admin`
- Password:

  ```bash
  kubectl -n argocd get secret argocd-initial-admin-secret \
    -o jsonpath='{.data.password}' | base64 -d; echo
  ```

  Change it after the first login, then delete the
  `argocd-initial-admin-secret` Secret.

Argo CD polls Git every 60 s. A GitHub webhook would make syncs immediate,
but GitHub cannot reach a cluster on `localhost`.
