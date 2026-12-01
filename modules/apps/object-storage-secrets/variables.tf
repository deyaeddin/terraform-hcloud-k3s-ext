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
  description = "Access key of the shared app key, for buckets without a key of their own. Null when every bucket has its own"
  type        = string
  default     = null
}

variable "secret_key" {
  description = "Secret key of the shared app key"
  type        = string
  sensitive   = true
  default     = null
}

variable "bucket_access_keys" {
  description = "Access key of each bucket that has a key of its own, keyed by bucket name. Other buckets get the shared access_key"
  type        = map(string)
  default     = {}
  nullable    = false
}

variable "bucket_secret_keys" {
  description = "Secret key of each bucket in bucket_access_keys, keyed by bucket name"
  type        = map(string)
  sensitive   = true
  default     = {}
  nullable    = false
}
