variable "cluster_name" {
  description = "Cluster name (external-dns TXT owner ID)"
  type        = string
}

variable "k3s_config_file" {
  description = "Path to the kubeconfig file written for this cluster"
  type        = string
}

variable "kube_context" {
  description = "Context of this cluster in the kubeconfig file"
  type        = string
}

variable "default_domain" {
  description = "Root domain (Cloudflare zone) for the default backend and external-dns"
  type        = string
  validation {
    condition     = var.default_domain != null && var.default_domain != ""
    error_message = "default_domain must be set when enable_apps = true."
  }
}

variable "default_namespace" {
  description = "Namespace for the default backend"
  type        = string
}

variable "default_backend_image" {
  description = "Image of the default backend (serves HTTP on port 8080, non-root)"
  type        = string
}

variable "cert_manager_version" {
  description = "cert-manager Helm chart version"
  type        = string
}

variable "external_dns_chart_version" {
  description = "external-dns Helm chart version (kubernetes-sigs)"
  type        = string
}

variable "cluster_issuer_name" {
  description = "Name prefix of the cert-manager ClusterIssuer"
  type        = string
}

variable "letsencrypt_is_prod" {
  description = "Use the Let's Encrypt production directory instead of staging"
  type        = bool
}

variable "issuer_email" {
  description = "Email for the Let's Encrypt account"
  type        = string
  validation {
    condition     = var.issuer_email != null && var.issuer_email != ""
    error_message = "issuer_email must be set when enable_apps = true."
  }
}

variable "cert_manager_solver_type" {
  description = "ACME challenge type: HTTP01 or DNS01_CLOUDFLARE"
  type        = string
}

variable "cloud_flare_api_token" {
  description = "Cloudflare API token with Zone:Read and DNS:Edit"
  type        = string
  sensitive   = true
  validation {
    condition     = var.cloud_flare_api_token != null && var.cloud_flare_api_token != ""
    error_message = "cloud_flare_api_token must be set when enable_apps = true (used by external-dns, and by cert-manager with DNS01_CLOUDFLARE)."
  }
}

variable "cloud_flare_api_proxied" {
  description = "Create the records as proxied (orange cloud) in Cloudflare"
  type        = bool
}

variable "cloud_flare_zone_id" {
  description = "Optional Cloudflare zone ID to restrict external-dns to"
  type        = string
}
