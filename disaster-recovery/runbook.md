# Disaster Recovery Runbook

How to rebuild the whole platform after total loss of the Kubernetes
cluster, and what was measured when this was tested for real.

## Scope and recovery model

| Data | Where it lives | Recovery |
|---|---|---|
| Platform and app configuration | Git (this repository) | Re-applied by Argo CD; **no loss** |
| Container images | GHCR (`ghcr.io/toffic-dev/gitops-demo-api`) | Pulled again; **no loss** |
| Secrets (app API key, Grafana admin) | External Vault HA cluster (`vault-ha-lab`) | Re-synced by VSO; **no loss** |
| Vault ↔ cluster trust (CA, token reviewer) | Generated per cluster | **Manual**: one `terraform apply` |
| Metrics (Prometheus, 2 d) and logs (Loki, 72 h) | In-cluster PVCs | **Lost**; treated as caches |
| Argo CD admin password | In-cluster Secret | Regenerated |

The Vault cluster runs outside k3d and is out of scope for this runbook;
its own backup and restore (Raft snapshots) is covered in `vault-ha-lab`.

## Prerequisites

- Docker Desktop running; `k3d`, `kubectl`, `helm`, `terraform` installed
- `vault-ha-lab` running and **unsealed** (secrets cannot sync otherwise)
- A Vault admin token (for step 2 only)

## Procedure

### 1. Rebuild the cluster and restore everything from Git

```bash
cd ~/Desktop/cloud-native-gitops-platform
k3d cluster delete gitops-platform        # only if a broken cluster remains
./disaster-recovery/bootstrap.sh
```

The script creates the k3d cluster, attaches it to the Vault Docker
network, installs Argo CD and applies the root app. Argo CD then
restores every component from Git.

### 2. Re-trust the new cluster in Vault (manual)

Wait until `vault-config` is synced (about a minute after the root app is
applied), because Terraform reads the token it creates:

```bash
kubectl -n argocd get application vault-config     # Synced / Healthy
```

Then:

```bash
cd infrastructure/terraform/vault
export VAULT_ADDR=https://localhost:18200
export VAULT_CACERT="$(cygpath -w ~/Desktop/vault-ha-lab/certs/ca.crt)"
read -rsp "Vault admin token: " VAULT_TOKEN && export VAULT_TOKEN && echo
terraform plan -out=vault.tfplan    # expect: 0 to add, 1 to change, 0 to destroy
terraform apply vault.tfplan
unset VAULT_TOKEN
```

Only `vault_kubernetes_auth_backend_config.this` should change (new CA and
token-reviewer JWT). This step stays manual on purpose: automating it would
mean storing a Vault admin token somewhere.

### 3. Verify

```bash
kubectl -n argocd get applications                 # all Synced / Healthy
curl -s http://127.0.0.1:18080/                    # api_key_loaded: true
```

Compare with the checklist in `docs/evidence/disaster-recovery/02-after.txt`.

## Test results (2026-11-29)

The whole cluster was deleted while the platform was healthy, then rebuilt
using only this procedure.

| Time (UTC) | Elapsed | Event |
|---|---:|---|
| 15:28:09 | 0:00 | **Disaster**: `k3d cluster delete gitops-platform` |
| 15:28:33 | 0:24 | `bootstrap.sh` started |
| 15:28:57 | 0:48 | Cluster ready |
| 15:30:34 | 2:25 | Argo CD ready, root app applied |
| ~15:30:55 | ~2:46 | `vault-config` synced (token-reviewer Secret available) |
| 15:33:13 | 5:04 | Terraform re-applied (manual step) |
| **15:36:43** | **8:34** | **App serving again, with its Vault secret** |
| **15:43:33** | **15:24** | **All 11 Argo CD applications Synced / Healthy** |

- **RTO for the application: about 8.5 minutes.**
- **RTO for the full platform, including monitoring: about 15.5 minutes.**
- **RPO:** zero for configuration, images and secrets. Metrics and logs
  from before the disaster are lost, by design.
- Restored state matched the pre-test inventory: same image
  (`sha-6492be6`), same secret fingerprint (`1da30bea`), all 5 Kyverno
  policies and 2 exceptions enforcing, 19/19 Prometheus targets up,
  4 app alert rules loaded, logs flowing to Loki.

Evidence: `docs/evidence/disaster-recovery/01-before.txt`,
`02-after.txt`.

## Issues found during the test

1. **Terraform failed confusingly when run too early.** It ran before
   Argo CD had created the token-reviewer Secret. The `kubernetes_secret_v1`
   data source returns empty data rather than an error for a missing
   Secret, which surfaced as `Attempt to index null value`. **Fixed:** a
   precondition now fails with "wait until vault-config is Synced", and
   step 2 above says to check first.
2. **kube-prometheus-stack's first sync attempt failed; Argo CD's automatic
   retry succeeded**, but Prometheus only started about 14 minutes into the
   recovery. The cause of the first failure was not captured. Monitoring
   was the slowest part of recovery, not the application.
3. **The app stayed down for about 3.5 minutes after Terraform** (15:33 →
   15:36). VSO was most likely still backing off from login attempts that
   failed before Vault trusted the new cluster. Forcing a resync
   (`kubectl annotate vaultstaticsecret ... force-sync=$(date +%s)`) would
   likely shorten this.

## Possible improvements

- Pre-pull images into the k3d node, or use a local registry mirror, to cut
  image download time.
- Use Vault's JWT/OIDC auth with the cluster's public keys instead of
  TokenReview. The trust step could then be automated without an admin
  token, at the cost of not detecting revoked tokens.
- Snapshot Prometheus and Loki volumes if history matters (`k3d` does not
  preserve PVCs across cluster deletion).
