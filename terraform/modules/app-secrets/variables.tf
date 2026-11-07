variable "namespace" {
  description = "Namespace for the app"
  type        = string
}

variable "db_user" {
  description = "Postgres user"
  type        = string
}

variable "db_password" {
  description = "Postgres password"
  type        = string
  sensitive   = true
}

variable "db_name" {
  description = "Postgres database name"
  type        = string
}
