# Vault connection comes from the environment, so no credentials live in code:
#   VAULT_ADDR   e.g. https://localhost:18200
#   VAULT_CACERT path to vault-ha-lab/certs/ca.crt
#   VAULT_TOKEN  an admin token (set in your own shell, never committed)
provider "vault" {}

# Reads the token-reviewer ServiceAccount token that Argo CD created in the
# cluster (security/vault/kubernetes/vault-auth.yaml).
provider "kubernetes" {
  config_path    = var.kubeconfig_path
  config_context = var.kubeconfig_context
}
