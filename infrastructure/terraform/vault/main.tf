# Vault configuration for the k3d GitOps platform.
#
# Terraform manages *access* (auth method, roles, policies). It deliberately
# does not manage secret *values*: those would be stored in plaintext in the
# Terraform state. Secret values are written with the vault CLI instead.

locals {
  # Secret path per application, e.g.
  # "gitops-demo-api-dev" -> gitops-platform/dev/gitops-demo-api
  app_secret_paths = {
    for key, app in var.applications :
    key => "gitops-platform/${app.environment}/${coalesce(app.secret_name, app.service_account)}"
  }
}

# --- Token reviewer credentials, created in the cluster by Argo CD ----------

data "kubernetes_secret_v1" "vault_auth" {
  metadata {
    name      = "vault-auth-token"
    namespace = "vault-secrets-operator"
  }
}

# --- Kubernetes auth method -------------------------------------------------

resource "vault_auth_backend" "kubernetes" {
  type        = "kubernetes"
  path        = var.auth_mount_path
  description = "k3d gitops-platform cluster (cloud-native-gitops-platform)"
}

resource "vault_kubernetes_auth_backend_config" "this" {
  backend            = vault_auth_backend.kubernetes.path
  kubernetes_host    = var.kubernetes_host
  kubernetes_ca_cert = try(data.kubernetes_secret_v1.vault_auth.data["ca.crt"], null)
  token_reviewer_jwt = try(data.kubernetes_secret_v1.vault_auth.data["token"], null)
  # Vault validates tokens via TokenReview, which also checks revocation.
  disable_local_ca_jwt = true

  lifecycle {
    # The kubernetes_secret_v1 data source returns empty data (not an error)
    # when the Secret does not exist yet, e.g. right after a cluster rebuild
    # before Argo CD has synced the vault-config app. Fail with a clear message.
    precondition {
      condition = (
        can(data.kubernetes_secret_v1.vault_auth.data["token"]) &&
        can(data.kubernetes_secret_v1.vault_auth.data["ca.crt"])
      )
      error_message = <<-EOT
        Secret vault-secrets-operator/vault-auth-token is missing or not yet
        populated. Wait until Argo CD shows the vault-config app as
        Synced/Healthy, then re-run terraform plan:
          kubectl -n argocd get application vault-config
      EOT
    }
  }
}

# --- Least-privilege policy + role per application ---------------------------

resource "vault_policy" "app_read" {
  for_each = var.applications

  name   = "gitops-platform-${each.key}-read"
  policy = <<-EOT
    # Read-only access to this application's own secret, nothing else.
    path "${var.kv_mount}/data/${local.app_secret_paths[each.key]}" {
      capabilities = ["read"]
    }
    path "${var.kv_mount}/metadata/${local.app_secret_paths[each.key]}" {
      capabilities = ["read"]
    }
  EOT
}

resource "vault_kubernetes_auth_backend_role" "app" {
  for_each = var.applications

  backend                          = vault_auth_backend.kubernetes.path
  role_name                        = each.key
  bound_service_account_names      = [each.value.service_account]
  bound_service_account_namespaces = [each.value.namespace]
  audience                         = "vault"
  token_policies                   = [vault_policy.app_read[each.key].name]
  token_ttl                        = var.token_ttl_seconds
  token_max_ttl                    = var.token_ttl_seconds * 4
}
