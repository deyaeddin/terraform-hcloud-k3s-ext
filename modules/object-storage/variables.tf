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
  description = "Private buckets for apps: name => origins allowed to upload from browsers, and days after which unfinished multipart uploads are deleted"
  type = map(object({
    cors_origins       = list(string)
    abort_uploads_days = number
  }))
  default = {}
}

variable "app_principal" {
  description = "Bucket policy principal of the app key, arn:aws:iam:::user/p<project_id>:<access_key>. Required with app_buckets"
  type        = string
  default     = null
}

variable "force_destroy" {
  description = "Let terraform destroy delete buckets that still hold files"
  type        = bool
  default     = false
}
