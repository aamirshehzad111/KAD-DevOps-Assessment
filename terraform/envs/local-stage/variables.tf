variable "cluster_name" {
  description = "Name of the local-stage kind cluster (separate cluster from envs/local)."
  type        = string
  default     = "devops-local-stage"
}

variable "node_count" {
  description = "Number of cluster nodes."
  type        = number
  default     = 1
}

variable "repo_url" {
  description = "Public HTTPS URL of the Git repo ArgoCD pulls from."
  type        = string
  default     = "https://github.com/aamirshehzad111/KAD-DevOps-Assessment.git"
}

variable "target_revision" {
  description = "Git revision ArgoCD tracks."
  type        = string
  default     = "HEAD"
}

variable "cert_manager_chart_version" {
  description = "cert-manager Helm chart version (exact pin)."
  type        = string
  default     = "v1.14.5"
}

variable "argocd_chart_version" {
  description = "argo-cd Helm chart version (exact pin)."
  type        = string
  default     = "7.3.11"
}

variable "external_secrets_chart_version" {
  description = "external-secrets Helm chart version (exact pin)."
  type        = string
  default     = "0.9.20"
}

variable "kyverno_chart_version" {
  description = "kyverno Helm chart version (exact pin)."
  type        = string
  default     = "3.2.6"
}
