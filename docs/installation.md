# Installation

How to build the platform from scratch on Windows with Git Bash. The same
steps work on Linux or macOS without the `cygpath` and `winget` parts.

## 1. Prerequisites

| Tool | Tested version | Windows install |
|---|---|---|
| Docker Desktop | 29.7 (8 GB memory for the Docker VM) | docker.com |
| Git | 2.55 | git-scm.com |
| k3d | 5.9.0 | `winget install k3d.k3d` |
| kubectl | 1.36 | included with Docker Desktop |
| Helm | 4.3 | `winget install Helm.Helm` |
| Terraform | 1.17 | `winget install Hashicorp.Terraform` |
| Vault CLI | 2.1 | `winget install Hashicorp.Vault` |
| Python | 3.12+ | only for running the app locally |

The platform needs about 4.6 GB of the Docker VM's memory. Stop other
container stacks if less is free.

### External Vault cluster

The platform reads secrets from a separate Vault HA cluster (3 nodes, Raft,
TLS) running in Docker on the network `vault-ha-lab_vault-net`, with:

- KV v2 mounted at `secret/`
- API on `https://localhost:18200`, certificates issued by the lab CA
  (`vault-ha-lab/certs/ca.crt`)

If you use a different Vault, update the address in
`gitops/argocd/applications/vault-secrets-operator.yaml`, the CA in
`security/vault/kubernetes/vault-ca.yaml` and the network name in
`disaster-recovery/bootstrap.sh`.

## 2. Fork and point at your fork

Argo CD pulls from GitHub, so it needs a repository it can read. After
forking, replace `toffic-dev/cloud-native-gitops-platform` with your fork in:

- `gitops/argocd/bootstrap/root.yaml`
- `gitops/argocd/projects/*.yaml`
- `gitops/argocd/applications/*.yaml`
- `helm/application/values.yaml` (`image.repository`) and `Chart.yaml`

The first CI run on `main` publishes the image to your GHCR. If the package
is private, make it public or add an `imagePullSecret`.

## 3. Build the cluster and restore everything from Git

```bash
cd ~/Desktop/cloud-native-gitops-platform
./disaster-recovery/bootstrap.sh
```

The script:

1. creates the k3d cluster from `infrastructure/kubernetes/k3d-cluster.yaml`
   (API on `127.0.0.1:6550`, ingress on `127.0.0.1:18080`)
2. attaches the node to the Vault Docker network
3. installs Argo CD with `gitops/argocd/values.yaml`
4. applies the root Application, after which Argo CD installs everything else

## 4. Configure Vault (once per cluster)

Wait until the `vault-config` app is synced, because Terraform reads the
token-reviewer Secret it creates:

```bash
kubectl -n argocd get application vault-config      # Synced / Healthy
```

Then, with a Vault admin token:

```bash
cd infrastructure/terraform/vault
export VAULT_ADDR=https://localhost:18200
export VAULT_CACERT="$(cygpath -w ~/Desktop/vault-ha-lab/certs/ca.crt)"
read -rsp "Vault admin token: " VAULT_TOKEN && export VAULT_TOKEN && echo

terraform init
terraform plan -out=vault.tfplan
terraform apply vault.tfplan
```

On a first install, also write the secret values. Terraform manages access
only, so the values never reach its state file:

```bash
vault kv put secret/gitops-platform/dev/gitops-demo-api \
  api_key="$(openssl rand -hex 24)"

vault kv put secret/gitops-platform/platform/grafana-admin \
  admin-user=admin admin-password="$(openssl rand -base64 24)"

unset VAULT_TOKEN
```

## 5. Verify

```bash
kubectl -n argocd get applications          # 11 apps, all Synced / Healthy
curl -s http://127.0.0.1:18080/             # "api_key_loaded": true
```

## Access

| UI | URL | Credentials |
|---|---|---|
| Application | <http://127.0.0.1:18080/> | none |
| Argo CD | <http://argocd.localhost:18080> | `admin`, password below |
| Grafana | <http://grafana.localhost:18080> | `admin`, password below |

```bash
# Argo CD initial admin password (change it, then delete the secret)
kubectl -n argocd get secret argocd-initial-admin-secret \
  -o jsonpath='{.data.password}' | base64 -d; echo

# Grafana admin password (from Vault)
kubectl -n monitoring get secret grafana-admin \
  -o jsonpath='{.data.admin-password}' | base64 -d; echo
```

Prometheus, Alertmanager and the Rollout status have no ingress:

```bash
kubectl -n monitoring port-forward svc/kps-prometheus 9090:9090
kubectl -n monitoring port-forward svc/kps-alertmanager 9093:9093
kubectl -n dev get rollout gitops-demo-api -w
```

## Running the application locally

See [application/README.md](../application/README.md).

## Removing everything

```bash
k3d cluster delete gitops-platform
```

Vault keeps its configuration. Run `terraform destroy` in
`infrastructure/terraform/vault` to remove the auth method, roles and
policies as well.
