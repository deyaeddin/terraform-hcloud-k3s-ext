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
