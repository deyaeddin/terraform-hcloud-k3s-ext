variable "location" {
  description = "Object Storage location: fsn1, nbg1 or hel1"
  type        = string
}

variable "website_bucket" {
  description = "Public bucket whose files the default backend serves, or null"
  type        = string
  default     = null
}

variable "app_buckets" {
  description = "Private buckets for apps: name => origins allowed to upload from browsers, days after which unfinished multipart uploads are deleted, and the policy principal of the bucket's own key (null: app_principal)"
  type = map(object({
    cors_origins       = list(string)
    abort_uploads_days = number
    principal          = optional(string)
  }))
  default = {}
}

variable "app_principal" {
  description = "Bucket policy principal of the shared app key, arn:aws:iam:::user/p<project_id>:<access_key>. Required while an app bucket has no principal of its own"
  type        = string
  default     = null
}

variable "force_destroy" {
  description = "Let terraform destroy delete buckets that still hold files"
  type        = bool
  default     = false
}
