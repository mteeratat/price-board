module "app_secrets" {
  source = "../../../modules/app-secrets"

  namespace   = "price-board"
  db_user     = var.db_user
  db_password = var.db_password
  db_name     = var.db_name
}

module "postgres" {
  source = "../../../modules/postgres"

  namespace   = module.app_secrets.namespace
  secret_name = module.app_secrets.secret_name
}

resource "helm_release" "traefik" {
  name             = "traefik"
  repository       = "https://traefik.github.io/charts"
  chart            = "traefik"
  version          = "43.3.0"
  namespace        = "traefik"
  create_namespace = true

  values = [yamlencode({
    service = {
      spec = {
        type = "NodePort"
      }
    }
    ports = {
      web = {
        nodePort = 30080
      }
    }
    # kind has no load balancer: publish a fixed address so Argo CD sees Ingresses as Healthy
    providers = {
      kubernetesIngress = {
        publishedService = {
          enabled = false
        }
        ingressEndpoint = {
          ip = "127.0.0.1"
        }
      }
    }
  })]
}

resource "helm_release" "argocd" {
  name             = "argocd"
  repository       = "https://argoproj.github.io/argo-helm"
  chart            = "argo-cd"
  version          = "10.21.2"
  namespace        = "argocd"
  create_namespace = true

  values = [yamlencode({
    dex = {
      enabled = false
    }
    notifications = {
      enabled = false
    }
    configs = {
      params = {
        "server.insecure" = true
      }
    }
    server = {
      ingress = {
        enabled          = true
        ingressClassName = "traefik"
        hostname         = "argocd.localhost"
      }
    }
  })]
}

resource "helm_release" "argocd_apps" {
  name       = "argocd-apps"
  repository = "https://argoproj.github.io/argo-helm"
  chart      = "argocd-apps"
  version    = "2.0.10"
  namespace  = "argocd"

  values = [yamlencode({
    applications = {
      price-board-dev = {
        project = "default"
        source = {
          repoURL        = "https://github.com/mteeratat/price-board"
          targetRevision = "main"
          path           = "k8s/overlays/dev"
        }
        destination = {
          server    = "https://kubernetes.default.svc"
          namespace = module.app_secrets.namespace
        }
        syncPolicy = {
          automated = {
            prune    = true
            selfHeal = true
          }
        }
      }
    }
  })]

  depends_on = [helm_release.argocd]
}
