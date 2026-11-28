variable "k3s_config_file" {
  description = "Path to the kubeconfig file written for this cluster"
  type        = string
}

variable "kube_context" {
  description = "Context of this cluster in the kubeconfig file"
  type        = string
}

variable "cert_manager_version" {
  description = "cert-manager Helm chart version"
  type        = string
}

variable "cluster_issuer_name" {
  description = "Name prefix of the cert-manager ClusterIssuer (-prod or -stage is appended)"
  type        = string
}

variable "letsencrypt_is_prod" {
  description = "Use the Let's Encrypt production directory instead of staging"
  type        = bool
}

variable "issuer_email" {
  description = "Email for the Let's Encrypt account"
  type        = string
}

variable "cert_manager_solver_type" {
  description = "ACME challenge type: HTTP01 (through Traefik) or DNS01_CLOUDFLARE"
  type        = string
}

variable "cloud_flare_api_token" {
  description = "Cloudflare API token (Zone:Read, DNS:Edit), used for DNS01_CLOUDFLARE"
  type        = string
  sensitive   = true
}
