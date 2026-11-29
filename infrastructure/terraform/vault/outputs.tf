output "auth_mount_path" {
  description = "Kubernetes auth mount; matches vault.authMount in the Helm chart."
  value       = vault_auth_backend.kubernetes.path
}

output "roles" {
  description = "Kubernetes auth roles and the secret path each may read."
  value = {
    for key, role in vault_kubernetes_auth_backend_role.app :
    key => {
      service_account = "${var.applications[key].namespace}/${var.applications[key].service_account}"
      policy          = vault_policy.app_read[key].name
      secret_path     = "${var.kv_mount}/${local.app_secret_paths[key]}"
    }
  }
}
