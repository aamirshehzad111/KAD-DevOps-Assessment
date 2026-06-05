locals {
  kubeconfig_path = var.kubeconfig_path != "" ? var.kubeconfig_path : abspath("${path.root}/${var.cluster_name}.kubeconfig")
}

resource "kind_cluster" "this" {
  name            = var.cluster_name
  node_image      = var.node_image
  kubeconfig_path = local.kubeconfig_path
  wait_for_ready  = true

  kind_config {
    kind        = "Cluster"
    api_version = "kind.x-k8s.io/v1alpha4"

    node {
      role = "control-plane"
    }

    dynamic "node" {
      for_each = range(var.node_count - 1)
      content {
        role = "worker"
      }
    }
  }
}
