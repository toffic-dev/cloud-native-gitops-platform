#!/usr/bin/env bash
# Rebuild the whole platform from this Git repository.
#
#   ./disaster-recovery/bootstrap.sh
#
# Everything except two things is restored by GitOps (Argo CD app-of-apps):
#   1. Vault's Kubernetes auth config must be re-applied with Terraform,
#      because the new cluster has a new CA and token-reviewer token.
#      (infrastructure/terraform/vault — needs a Vault admin token.)
#   2. Metrics/logs history is not restored (Prometheus/Loki are caches).
#
# Requires: docker, k3d, kubectl, helm. Works in Git Bash on Windows.
set -euo pipefail

REPO_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
CLUSTER_NAME="gitops-platform"
CLUSTER_CONFIG="${REPO_ROOT}/infrastructure/kubernetes/k3d-cluster.yaml"
VAULT_NETWORK="vault-ha-lab_vault-net"
ARGOCD_CHART_VERSION="10.20.0"
ARGOCD_VALUES="${REPO_ROOT}/gitops/argocd/values.yaml"
ROOT_APP="${REPO_ROOT}/gitops/argocd/bootstrap/root.yaml"
WAIT_SECONDS="${WAIT_SECONDS:-900}"

# winget installs k3d/helm here on Windows.
if [[ -n "${LOCALAPPDATA:-}" ]]; then
  PATH="${PATH}:$(cygpath -u "${LOCALAPPDATA}")/Microsoft/WinGet/Links"
fi

START=$SECONDS
log() { printf '[%4ss] %s\n' "$((SECONDS - START))" "$*"; }
die() { log "ERROR: $*"; exit 1; }

# --- 0. Preflight -----------------------------------------------------------
for tool in docker k3d kubectl helm; do
  command -v "$tool" >/dev/null || die "$tool not found in PATH"
done
docker info >/dev/null 2>&1 || die "Docker is not running"
if k3d cluster list "$CLUSTER_NAME" >/dev/null 2>&1; then
  die "cluster '$CLUSTER_NAME' already exists (delete it first: k3d cluster delete $CLUSTER_NAME)"
fi
log "preflight ok"

# --- 1. Cluster -------------------------------------------------------------
log "creating k3d cluster from ${CLUSTER_CONFIG#"$REPO_ROOT"/}"
k3d cluster create --config "$CLUSTER_CONFIG" >/dev/null
kubectl config use-context "k3d-${CLUSTER_NAME}" >/dev/null
kubectl wait --for=condition=Ready node --all --timeout=180s >/dev/null
log "cluster ready"

# --- 2. Network path to the external Vault cluster --------------------------
if docker network inspect "$VAULT_NETWORK" >/dev/null 2>&1; then
  docker network connect "$VAULT_NETWORK" "k3d-${CLUSTER_NAME}-server-0"
  log "k3d node attached to $VAULT_NETWORK"
else
  log "WARNING: $VAULT_NETWORK not found - is vault-ha-lab running? Secrets will not sync."
fi

# --- 3. Argo CD -------------------------------------------------------------
log "installing Argo CD (chart $ARGOCD_CHART_VERSION)"
helm repo add argo https://argoproj.github.io/argo-helm >/dev/null 2>&1 || true
helm repo update argo >/dev/null
helm upgrade --install argocd argo/argo-cd --version "$ARGOCD_CHART_VERSION" \
  -n argocd --create-namespace -f "$ARGOCD_VALUES" --wait --timeout 6m >/dev/null
log "Argo CD ready"

# --- 4. Hand over to GitOps -------------------------------------------------
kubectl apply -f "$ROOT_APP" >/dev/null
log "root app applied - Argo CD now restores everything from Git"

# --- 5. Wait for convergence ------------------------------------------------
# Apps that depend on Vault secrets cannot become Healthy until Terraform
# re-configures Vault for the new cluster, so they are reported, not awaited.
NEEDS_VAULT="gitops-demo-api-dev kube-prometheus-stack"
deadline=$((SECONDS + WAIT_SECONDS))
while (( SECONDS < deadline )); do
  mapfile -t apps < <(kubectl -n argocd get applications \
    -o jsonpath='{range .items[*]}{.metadata.name}={.status.sync.status}/{.status.health.status}{"\n"}{end}' 2>/dev/null)
  pending=0
  for a in "${apps[@]}"; do
    name=${a%%=*}; state=${a#*=}
    [[ " $NEEDS_VAULT " == *" $name "* ]] && continue
    [[ "$state" == "Synced/Healthy" ]] || pending=$((pending + 1))
  done
  (( ${#apps[@]} >= 11 && pending == 0 )) && break
  sleep 10
done

log "application status:"
kubectl -n argocd get applications \
  -o custom-columns=APP:.metadata.name,SYNC:.status.sync.status,HEALTH:.status.health.status

cat <<EOF

[$((SECONDS - START))s] GitOps restore finished. Remaining manual step:

  Re-apply Vault's Kubernetes auth config for the new cluster
  (new CA + token-reviewer JWT):

    cd infrastructure/terraform/vault
    export VAULT_ADDR=https://localhost:18200
    export VAULT_CACERT="\$(cygpath -w ~/Desktop/vault-ha-lab/certs/ca.crt)"
    read -rsp "Vault admin token: " VAULT_TOKEN && export VAULT_TOKEN && echo
    terraform plan -out=vault.tfplan    # expect: 0 to add, 1 to change
    terraform apply vault.tfplan
    unset VAULT_TOKEN

  VSO then syncs the app and Grafana secrets within ~1 minute.
EOF
