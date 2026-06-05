output "application_name" {
  description = "Name of the created ArgoCD Application."
  value       = var.app_name
}

output "project_name" {
  description = "Name of the AppProject the Application references."
  value       = var.project_name
}

output "destination_namespace" {
  description = "Kubernetes namespace the Application deploys into."
  value       = var.destination_namespace
}
