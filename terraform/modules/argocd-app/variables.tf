variable "app_name" {
  description = "ArgoCD Application name (also the metadata.name of the AppProject when create_project = true)."
  type        = string

  validation {
    condition     = can(regex("^[a-z0-9]([-a-z0-9]{0,61}[a-z0-9])?$", var.app_name))
    error_message = "app_name must be DNS-1123 compatible: 1-63 lowercase alphanumerics and hyphens."
  }
}

variable "argocd_namespace" {
  description = "Namespace where ArgoCD is installed and where the Application + AppProject resources live."
  type        = string
  default     = "argocd"
}

variable "project_name" {
  description = "AppProject this Application references. If create_project = true, the module also creates an AppProject with this name."
  type        = string
}

variable "repo_url" {
  description = "Source Git repository URL (HTTPS). ArgoCD pulls manifests from here."
  type        = string
}

variable "target_revision" {
  description = "Git revision (branch / tag / commit) ArgoCD tracks."
  type        = string
  default     = "HEAD"
}

variable "source_path" {
  description = "Path within the repo that ArgoCD watches."
  type        = string
}

variable "destination_namespace" {
  description = "Namespace the Application deploys into. Must not be `default` — every app needs a scoped namespace for policy + multi-tenancy."
  type        = string

  validation {
    condition     = var.destination_namespace != "default" && var.destination_namespace != ""
    error_message = "destination_namespace must be non-empty and must not be `default`."
  }
}

variable "destination_server" {
  description = "ArgoCD destination cluster URL. https://kubernetes.default.svc for in-cluster."
  type        = string
  default     = "https://kubernetes.default.svc"
}

variable "automated_prune" {
  description = "Whether ArgoCD prunes resources removed from Git. Default true per spec §4.2."
  type        = bool
  default     = true
}

variable "automated_self_heal" {
  description = "Whether ArgoCD reverts manual drift back to Git state. Default true per spec §4.2."
  type        = bool
  default     = true
}

variable "sync_options" {
  description = "Extra syncOptions on the Application (e.g. CreateNamespace=true, ServerSideApply=true)."
  type        = list(string)
  default     = []
}

variable "directory_recurse" {
  description = "If true, ArgoCD walks the source path recursively. The module always emits a directory source — per-app YAML manifests under argocd/apps/ are the authoritative source for application Applications (spec §5.2), so the module's only consumer is the root bootstrap which always wants a recursive directory source."
  type        = bool
  default     = true
}

variable "directory_exclude" {
  description = "Optional ArgoCD source.directory.exclude glob. Used by the root bootstrap to scope which apps under argocd/ a given env picks up — e.g. envs/local excludes the stage-only YAMLs and envs/local-stage excludes the local-only ones. Supports brace expansion (`{a,b}.yaml`)."
  type        = string
  default     = ""
}

variable "create_project" {
  description = "If true, the module also creates an AppProject scoping this Application. If false, the caller has already created the AppProject elsewhere (e.g. via raw YAML)."
  type        = bool
  default     = true
}

variable "project_source_repos" {
  description = "Source repository URLs allowed by the AppProject. Defaults to [repo_url]."
  type        = list(string)
  default     = []
}

variable "project_destinations" {
  description = "Allowed (server, namespace) destinations for the AppProject."
  type = list(object({
    server    = string
    namespace = string
  }))
  default = []
}
