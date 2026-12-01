variable "buckets" {
  description = "App buckets: bucket name => namespace of its Secret"
  type        = map(string)
}

variable "existing_namespace" {
  description = "Namespace that already exists (the default backend's). Every other namespace in buckets is created here"
  type        = string
}

variable "endpoint" {
  description = "S3 endpoint, e.g. https://hel1.your-objectstorage.com"
  type        = string
}

variable "region" {
  description = "S3 region: the Object Storage location"
  type        = string
}

variable "access_key" {
  description = "Access key of the app key"
  type        = string
}

variable "secret_key" {
  description = "Secret key of the app key"
  type        = string
  sensitive   = true
}
