variable "domain" {
  description = "Root domain; the default backend answers on it and on healthy.<domain>"
  type        = string
}

variable "namespace" {
  description = "Namespace for the default backend (created)"
  type        = string
}

variable "image" {
  description = "Container image serving HTTP on port 8080 as a non-root user"
  type        = string
}

variable "cluster_issuer" {
  description = "Name of the cert-manager ClusterIssuer for the TLS certificate"
  type        = string
}

variable "website" {
  description = "Website bucket to serve through a caching proxy: its host name (<bucket>.<location>.your-objectstorage.com) and whether missing paths serve /index.html (single-page apps). null serves the image's plain page"
  type = object({
    bucket_host = string
    spa         = bool
  })
  default = null
}
