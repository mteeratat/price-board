variable "namespace" {
  description = "Namespace to run Postgres in (must hold the DB Secret)"
  type        = string
}

variable "secret_name" {
  description = "Secret with POSTGRES_USER, POSTGRES_PASSWORD, POSTGRES_DB"
  type        = string
}

variable "image" {
  description = "Postgres container image"
  type        = string
  default     = "postgres:18"
}

variable "storage_size" {
  description = "Size of the data volume (PVC)"
  type        = string
  default     = "1Gi"
}
x="bad"
