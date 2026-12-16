module "app_secrets" {
  source = "../../../modules/app-secrets"

  namespace   = "price-board"
  db_user     = var.db_user
  db_password = var.db_password
  db_name     = var.db_name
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
  })]
}
