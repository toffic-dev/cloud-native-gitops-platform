# Terraform — Vault integration

Configures the external Vault HA cluster ([vault-ha-lab](../../../../vault-ha-lab))
so workloads in the k3d cluster can read their secrets with their own
Kubernetes identity. No static Vault tokens exist anywhere in the cluster.

## What it creates

| Resource | Purpose |
|---|---|
| `auth/kubernetes-gitops` | Kubernetes auth method for this cluster |
| auth config | API address `https://k3d-gitops-platform-server-0:6443`, cluster CA, token-reviewer JWT (read from the cluster) |
| policy `gitops-platform-gitops-demo-api-dev-read` | `read` on `secret/data/gitops-platform/dev/gitops-demo-api` only |
| role `gitops-demo-api-dev` | bound to ServiceAccount `dev/gitops-demo-api`, audience `vault`, 1h tokens |

Terraform manages **access only**. Secret **values** are written with the
`vault` CLI so they never land in the Terraform state.

## Login flow

```text
VSO ──TokenRequest──▶ k8s API      (short-lived SA token, audience "vault")
VSO ──login(JWT)────▶ Vault        auth/kubernetes-gitops/login, role gitops-demo-api-dev
Vault ─TokenReview──▶ k8s API      (as vault-auth SA, system:auth-delegator)
Vault ──token───────▶ VSO          policy: read gitops-platform/dev/gitops-demo-api
VSO ──read──────────▶ Vault        secret/data/gitops-platform/dev/gitops-demo-api
VSO ──sync──────────▶ Secret dev/gitops-demo-api-vault ──▶ env API_KEY in pods
```

## Prerequisites

- vault-ha-lab cluster running and **unsealed**
- k3d node attached to the Vault network (survives restarts, not cluster re-creation):
  `docker network connect vault-ha-lab_vault-net k3d-gitops-platform-server-0`
- Argo CD has synced `vault-config` (creates the `vault-auth-token` Secret)

## Apply (Git Bash)

```bash
cd ~/Desktop/cloud-native-gitops-platform/infrastructure/terraform/vault

export VAULT_ADDR=https://localhost:18200
export VAULT_CACERT="$(cygpath -w ~/Desktop/vault-ha-lab/certs/ca.crt)"
read -rsp "Vault admin token: " VAULT_TOKEN && export VAULT_TOKEN && echo

terraform init
terraform plan -out=vault.tfplan     # review: 4 to add, 0 to change, 0 to destroy
terraform apply vault.tfplan

# Write the secret value (random, never echoed, not in Terraform state)
vault kv put secret/gitops-platform/dev/gitops-demo-api api_key="$(openssl rand -hex 24)"

unset VAULT_TOKEN
```

## Rotate the secret

```bash
vault kv put secret/gitops-platform/dev/gitops-demo-api api_key="$(openssl rand -hex 24)"
```

VSO detects the change within `refreshAfter` (30s), updates the Kubernetes
Secret and restarts the Deployment; `GET /` then shows a new
`api_key_fingerprint`.

## State

State is local (`terraform.tfstate`, gitignored) and contains the
token-reviewer JWT. Treat it as sensitive. A shared backend (e.g. S3 with
encryption, or HCP Terraform) would be used beyond a single-machine lab.
