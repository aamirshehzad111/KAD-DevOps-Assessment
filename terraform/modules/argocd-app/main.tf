locals {
  effective_project_source_repos = length(var.project_source_repos) > 0 ? var.project_source_repos : [var.repo_url]

  effective_project_destinations = length(var.project_destinations) > 0 ? var.project_destinations : [
    {
      server    = var.destination_server
      namespace = var.destination_namespace
    },
    {
      server    = var.destination_server
      namespace = var.argocd_namespace
    },
  ]

  app_project_manifest = {
    apiVersion = "argoproj.io/v1alpha1"
    kind       = "AppProject"
    metadata = {
      name      = var.project_name
      namespace = var.argocd_namespace
      # Finalizer ensures cascading cleanup on delete.
      finalizers = ["resources-finalizer.argocd.argoproj.io"]
    }
    spec = {
      description = "Scoped project for ${var.app_name}"
      sourceRepos = local.effective_project_source_repos
      destinations = [
        for d in local.effective_project_destinations : {
          server    = d.server
          namespace = d.namespace
        }
      ]
      clusterResourceWhitelist = [
        {
          group = "*"
          kind  = "*"
        }
      ]
      namespaceResourceWhitelist = [
        {
          group = "*"
          kind  = "*"
        }
      ]
    }
  }

  application_source = {
    repoURL        = var.repo_url
    targetRevision = var.target_revision
    path           = var.source_path
    directory = merge(
      { recurse = var.directory_recurse },
      var.directory_exclude != "" ? { exclude = var.directory_exclude } : {},
    )
  }

  application_manifest = {
    apiVersion = "argoproj.io/v1alpha1"
    kind       = "Application"
    metadata = {
      name       = var.app_name
      namespace  = var.argocd_namespace
      finalizers = ["resources-finalizer.argocd.argoproj.io"]
    }
    spec = {
      project = var.project_name
      source  = local.application_source
      destination = {
        server    = var.destination_server
        namespace = var.destination_namespace
      }
      syncPolicy = {
        automated = {
          prune    = var.automated_prune
          selfHeal = var.automated_self_heal
        }
        syncOptions = var.sync_options
      }
    }
  }
}

resource "kubectl_manifest" "project" {
  count = var.create_project ? 1 : 0

  yaml_body         = yamlencode(local.app_project_manifest)
  server_side_apply = true
  wait_for_rollout  = false
  force_conflicts   = true
}

resource "kubectl_manifest" "application" {
  yaml_body         = yamlencode(local.application_manifest)
  server_side_apply = true
  wait_for_rollout  = false
  force_conflicts   = true

  depends_on = [kubectl_manifest.project]
}
