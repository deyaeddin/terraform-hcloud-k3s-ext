variable "cluster_name" {
  description = "Cluster name, used as the external-dns TXT owner ID (must not change for the cluster's lifetime)"
  type        = string
}

variable "domain" {
  description = "DNS zone that external-dns manages, e.g. example.com"
  type        = string
}

variable "external_dns_chart_version" {
  description = "external-dns Helm chart version (kubernetes-sigs)"
  type        = string
}

variable "cloud_flare_api_token" {
  description = "Cloudflare API token with Zone:Read and DNS:Edit"
  type        = string
  sensitive   = true
}

variable "cloud_flare_api_proxied" {
  description = "Create the records as proxied (orange cloud) in Cloudflare"
  type        = bool
}

variable "cloud_flare_zone_id" {
  description = "Optional Cloudflare zone ID; restricts external-dns to that zone (needed when the token is scoped to one zone)"
  type        = string
  default     = null
}
