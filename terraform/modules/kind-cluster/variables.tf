variable "cluster_name" {
  description = "Name of the kind cluster. Must be DNS-1123 compatible (lowercase alphanumeric and hyphens, no leading/trailing hyphen, <= 32 chars)."
  type        = string

  validation {
    condition     = can(regex("^[a-z]([-a-z0-9]{0,30}[a-z0-9])?$", var.cluster_name))
    error_message = "cluster_name must be DNS-1123 compatible: 1-32 chars, start with a lowercase letter, contain only lowercase alphanumerics and hyphens, and not end with a hyphen."
  }
}

variable "node_count" {
  description = "Total number of cluster nodes (1 control-plane + N-1 workers). Must be between 1 and 5; the local kind cluster is bounded by laptop resources."
  type        = number
  default     = 1

  validation {
    condition     = var.node_count >= 1 && var.node_count <= 5
    error_message = "node_count must be between 1 and 5 inclusive."
  }
}

variable "node_image" {
  description = "kindest/node image to use. Pinned for reproducibility; bump when upgrading Kubernetes."
  type        = string
  default     = "kindest/node:v1.29.2"
}

variable "kubeconfig_path" {
  description = "Where to write the generated kubeconfig file. Defaults to a path inside the calling module's working directory so it is stable across plan/apply."
  type        = string
  default     = ""
}
