variable "kubeconfig_path" {
  description = "Path to the kubeconfig used to read the token-reviewer secret."
  type        = string
  default     = "~/.kube/config"
}

variable "kubeconfig_context" {
  description = "kubeconfig context of the k3d cluster."
  type        = string
  default     = "k3d-gitops-platform"
}

variable "kubernetes_host" {
  description = <<-EOT
    Kubernetes API address as seen *from the Vault containers*. The k3d node
    is attached to the vault-ha-lab Docker network, so Vault reaches it by
    container name; this name is in the k3s API certificate's SANs.
  EOT
  type        = string
  default     = "https://k3d-gitops-platform-server-0:6443"
}

variable "auth_mount_path" {
  description = "Mount path of the Kubernetes auth method for this cluster."
  type        = string
  default     = "kubernetes-gitops"
}

variable "kv_mount" {
  description = "Existing KV v2 mount (created in vault-ha-lab)."
  type        = string
  default     = "secret"
}

variable "applications" {
  description = <<-EOT
    Workloads allowed to read secrets. Each gets a read-only policy on
    <kv_mount>/data/gitops-platform/<environment>/<secret_name> and a
    Kubernetes auth role bound to exactly one ServiceAccount in one namespace.
    secret_name defaults to the ServiceAccount name.
  EOT
  type = map(object({
    environment     = string
    namespace       = string
    service_account = string
    secret_name     = optional(string)
  }))
  default = {
    "gitops-demo-api-dev" = {
      environment     = "dev"
      namespace       = "dev"
      service_account = "gitops-demo-api"
    }
    "grafana-admin" = {
      environment     = "platform"
      namespace       = "monitoring"
      service_account = "grafana-vault"
      secret_name     = "grafana-admin"
    }
  }
}

variable "token_ttl_seconds" {
  description = "TTL of Vault tokens issued to workloads."
  type        = number
  default     = 3600
}
