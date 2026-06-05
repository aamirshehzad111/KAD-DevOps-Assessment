output "kubeconfig_path" {
  description = "Absolute path to the generated kubeconfig file. The verification harness reads this via `terraform output -raw kubeconfig_path` to locate the cluster (spec §4.5)."
  value       = kind_cluster.this.kubeconfig_path
}

output "endpoint" {
  description = "Cluster API server endpoint (https://...)."
  value       = kind_cluster.this.endpoint
}

output "cluster_ca_certificate" {
  description = "PEM-encoded cluster CA certificate."
  value       = kind_cluster.this.cluster_ca_certificate
  sensitive   = true
}

output "client_certificate" {
  description = "PEM-encoded client certificate for the cluster admin user."
  value       = kind_cluster.this.client_certificate
  sensitive   = true
}

output "client_key" {
  description = "PEM-encoded client private key for the cluster admin user."
  value       = kind_cluster.this.client_key
  sensitive   = true
}

output "cluster_name" {
  description = "Name of the provisioned kind cluster."
  value       = kind_cluster.this.name
}
