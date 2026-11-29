# Argo CD

Argo CD watches this repository and keeps the cluster matching Git.

| File | Purpose |
|---|---|
| `values.yaml` | Argo CD install values (chart 10.20.0 / Argo CD v3.6.3), trimmed for a laptop |
| `projects/platform.yaml` | AppProject guardrails: only this repo, only the `dev` namespace, no cluster-scoped resources except Namespaces |
| `applications/gitops-demo-api-dev.yaml` | Deploys `helm/application` with `gitops/environments/dev/values.yaml` — auto-sync, prune, self-heal |

## Delivery flow

1. Push to `main` touching `application/` → CI tests, builds, scans and pushes `ghcr.io/toffic-dev/gitops-demo-api:sha-<commit>`.
2. CI commits the new tag to `gitops/environments/dev/values.yaml` (CI never talks to the cluster).
3. Argo CD notices the commit (polls every 60s) and rolls out the new version with zero downtime.

Rollback = `git revert` the promotion commit.

## Bootstrap (on the k3d cluster)

```bash
helm repo add argo https://argoproj.github.io/argo-helm
helm upgrade --install argocd argo/argo-cd --version 10.20.0 \
  -n argocd --create-namespace -f gitops/argocd/values.yaml --wait

kubectl apply -f gitops/argocd/projects/ -f gitops/argocd/applications/
```

## UI access

- URL: <http://argocd.localhost:18080>
- User: `admin`
- Password:

  ```bash
  kubectl -n argocd get secret argocd-initial-admin-secret \
    -o jsonpath='{.data.password}' | base64 -d; echo
  ```

  Change it after first login (User Info → Update Password), then delete
  the `argocd-initial-admin-secret` secret.
