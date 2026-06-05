variable "cluster_name" {
  description = "Name of the local kind cluster."
  type        = string
  default     = "devops-local"
}

variable "node_count" {
  description = "Number of cluster nodes (1 control-plane + N-1 workers)."
  type        = number
  default     = 1
}

variable "repo_url" {
  description = <<-EOT
    Public HTTPS URL of the Git repo ArgoCD pulls from. Use the literal
    `https://github.com/aamirshehzad111/KAD-DevOps-Assessment.git` placeholder while iterating; the verify harness
    fast-fails check 6 if the placeholder remains anywhere under argocd/
    after you push, but Terraform itself happily plans with the placeholder
    so you can run `make plan` before pushing.
  EOT
  type        = string
  default     = "https://github.com/aamirshehzad111/KAD-DevOps-Assessment.git"
}

variable "target_revision" {
  description = "Git revision ArgoCD tracks (branch / tag / commit)."
  type        = string
  default     = "HEAD"
}

variable "cert_manager_chart_version" {
  description = "cert-manager Helm chart version (exact pin)."
  type        = string
  default     = "v1.14.5"
}

variable "argocd_chart_version" {
  description = "argo-cd Helm chart version (exact pin). 7.x is the v2.11 ArgoCD line."
  type        = string
  default     = "7.3.11"
}

variable "external_secrets_chart_version" {
  description = "external-secrets Helm chart version (exact pin)."
  type        = string
  default     = "0.9.20"
}

variable "kyverno_chart_version" {
  description = "kyverno Helm chart version (exact pin). 3.2.x is the v1.12 Kyverno line."
  type        = string
  default     = "3.2.6"
}
