output "kubeconfig_path" {
  description = "Absolute path to the local-stage kind cluster's kubeconfig file."
  value       = module.cluster.kubeconfig_path
}

output "cluster_name" {
  description = "Name of the local-stage kind cluster."
  value       = module.cluster.cluster_name
}

output "cluster_endpoint" {
  description = "Kubernetes API server endpoint."
  value       = module.cluster.endpoint
}

output "argocd_namespace" {
  description = "Namespace where ArgoCD is installed."
  value       = local.argocd_namespace
}
