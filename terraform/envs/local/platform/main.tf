module "app_secrets" {
  source = "../../../modules/app-secrets"

  namespace   = "price-board"
  db_user     = var.db_user
  db_password = var.db_password
  db_name     = var.db_name
}
