locals {
  argocd_namespace           = "argocd"
  cert_manager_namespace     = "cert-manager"
  external_secrets_namespace = join("-", ["external", "secrets"])
  kyverno_namespace          = "kyverno"
  eso_source_namespace       = "eso-source"

  root_project_name = "root"
  root_app_name     = "root"

  kyverno_kubectl_image = {
    repository = "bitnamilegacy/kubectl"
    tag        = "1.28.5"
  }
}

module "cluster" {
  source = "../../modules/kind-cluster"

  cluster_name = var.cluster_name
  node_count   = var.node_count
}

provider "helm" {
  kubernetes {
    host                   = module.cluster.endpoint
    cluster_ca_certificate = module.cluster.cluster_ca_certificate
    client_certificate     = module.cluster.client_certificate
    client_key             = module.cluster.client_key
  }
}

provider "kubernetes" {
  host                   = module.cluster.endpoint
  cluster_ca_certificate = module.cluster.cluster_ca_certificate
  client_certificate     = module.cluster.client_certificate
  client_key             = module.cluster.client_key
}

provider "kubectl" {
  host                   = module.cluster.endpoint
  cluster_ca_certificate = module.cluster.cluster_ca_certificate
  client_certificate     = module.cluster.client_certificate
  client_key             = module.cluster.client_key
  load_config_file       = false
}

resource "helm_release" "cert_manager" {
  name             = "cert-manager"
  namespace        = local.cert_manager_namespace
  repository       = "https://charts.jetstack.io"
  chart            = "cert-manager"
  version          = var.cert_manager_chart_version
  create_namespace = true
  wait             = true
  timeout          = 600

  set {
    name  = "installCRDs"
    value = "true"
  }

  set {
    name  = "global.leaderElection.namespace"
    value = local.cert_manager_namespace
  }
}

resource "helm_release" "argocd" {
  name             = "argocd"
  namespace        = local.argocd_namespace
  repository       = "https://argoproj.github.io/argo-helm"
  chart            = "argo-cd"
  version          = var.argocd_chart_version
  create_namespace = true
  wait             = true
  timeout          = 600

  values = [
    yamlencode({
      dex           = { enabled = false }
      notifications = { enabled = false }
      server = {
        service   = { type = "ClusterIP" }
        extraArgs = ["--insecure"]
      }
      configs = {
        params = {
          "server.insecure" = true
        }
      }
    })
  ]

  depends_on = [helm_release.cert_manager]
}

resource "helm_release" "external_secrets" {
  name             = "external-secrets"
  namespace        = local.external_secrets_namespace
  repository       = "https://charts.external-secrets.io"
  chart            = "external-secrets"
  version          = var.external_secrets_chart_version
  create_namespace = true
  wait             = true
  timeout          = 600

  set {
    name  = "installCRDs"
    value = "true"
  }

  set {
    name  = "webhook.port"
    value = "9443"
  }

  depends_on = [helm_release.argocd]
}

resource "helm_release" "kyverno" {
  name             = "kyverno"
  namespace        = local.kyverno_namespace
  repository       = "https://kyverno.github.io/kyverno/"
  chart            = "kyverno"
  version          = var.kyverno_chart_version
  create_namespace = true
  wait             = true
  timeout          = 600

  values = [
    yamlencode({
      admissionController = {
        replicas = 1
      }
      backgroundController = {
        replicas = 1
      }
      cleanupController = {
        replicas = 1
      }
      reportsController = {
        replicas = 1
      }
      webhooksCleanup = {
        image = local.kyverno_kubectl_image
      }
      policyReportsCleanup = {
        image = local.kyverno_kubectl_image
      }
      cleanupJobs = {
        admissionReports = {
          image = local.kyverno_kubectl_image
        }
        clusterAdmissionReports = {
          image = local.kyverno_kubectl_image
        }
        updateRequests = {
          image = local.kyverno_kubectl_image
        }
        ephemeralReports = {
          image = local.kyverno_kubectl_image
        }
        clusterEphemeralReports = {
          image = local.kyverno_kubectl_image
        }
      }
    })
  ]

  depends_on = [helm_release.external_secrets]
}

resource "kubernetes_namespace" "eso_source" {
  metadata {
    name = local.eso_source_namespace
    labels = {
      "app.kubernetes.io/managed-by" = "terraform"
      "app.kubernetes.io/part-of"    = "external-secrets"
    }
  }

  depends_on = [module.cluster]
}

resource "random_password" "demo_api_key" {
  length  = 32
  special = false
}

resource "kubernetes_secret" "eso_demo_credentials" {
  metadata {
    name      = "demo-credentials"
    namespace = kubernetes_namespace.eso_source.metadata[0].name
  }

  data = {
    api_key = random_password.demo_api_key.result
  }

  type = "Opaque"
}

resource "kubernetes_service_account" "eso_reader" {
  metadata {
    name      = "eso-source-reader"
    namespace = kubernetes_namespace.eso_source.metadata[0].name
  }
}

resource "kubernetes_secret" "eso_reader_token" {
  metadata {
    name      = "eso-source-reader-token"
    namespace = kubernetes_namespace.eso_source.metadata[0].name
    annotations = {
      "kubernetes.io/service-account.name" = kubernetes_service_account.eso_reader.metadata[0].name
    }
  }
  type = "kubernetes.io/service-account-token"
}

resource "kubernetes_role" "eso_reader" {
  metadata {
    name      = "eso-source-reader"
    namespace = kubernetes_namespace.eso_source.metadata[0].name
  }

  rule {
    api_groups = [""]
    resources  = ["secrets"]
    verbs      = ["get", "list", "watch"]
  }
}

resource "kubernetes_role_binding" "eso_reader" {
  metadata {
    name      = "eso-source-reader"
    namespace = kubernetes_namespace.eso_source.metadata[0].name
  }

  role_ref {
    api_group = "rbac.authorization.k8s.io"
    kind      = "Role"
    name      = kubernetes_role.eso_reader.metadata[0].name
  }

  subject {
    kind      = "ServiceAccount"
    name      = kubernetes_service_account.eso_reader.metadata[0].name
    namespace = kubernetes_namespace.eso_source.metadata[0].name
  }
}

resource "kubectl_manifest" "cluster_secret_store" {
  yaml_body = yamlencode({
    apiVersion = "external-secrets.io/v1beta1"
    kind       = "ClusterSecretStore"
    metadata = {
      name = "local-kubernetes-store"
    }
    spec = {
      provider = {
        kubernetes = {
          remoteNamespace = local.eso_source_namespace
          server = {
            caProvider = {
              type      = "ConfigMap"
              name      = "kube-root-ca.crt"
              namespace = local.eso_source_namespace
              key       = "ca.crt"
            }
          }
          auth = {
            serviceAccount = {
              name      = kubernetes_service_account.eso_reader.metadata[0].name
              namespace = kubernetes_namespace.eso_source.metadata[0].name
            }
          }
        }
      }
    }
  })

  server_side_apply = true
  force_conflicts   = true

  depends_on = [
    helm_release.external_secrets,
    kubernetes_role_binding.eso_reader,
    kubernetes_secret.eso_demo_credentials,
  ]
}

module "root_application" {
  source = "../../modules/argocd-app"

  app_name              = local.root_app_name
  project_name          = local.root_project_name
  argocd_namespace      = local.argocd_namespace
  repo_url              = var.repo_url
  target_revision       = var.target_revision
  source_path           = "argocd"
  destination_namespace = local.argocd_namespace
  create_project        = true
  sync_options          = ["CreateNamespace=false"]

  directory_exclude = "apps/{sample-app-stage,sample-app-secrets-stage}.yaml"

  project_destinations = [
    {
      server    = "https://kubernetes.default.svc"
      namespace = "*"
    },
  ]

  depends_on = [helm_release.argocd]
}
