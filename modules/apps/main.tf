# Ingress is the k3s bundled Traefik (configured in modules/hcloud/addons), DNS is
# Cloudflare: external-dns creates the records, cert-manager issues the certificates.

module "cert_manager" {
  source = "./cert-manager"

  k3s_config_file          = var.k3s_config_file
  kube_context             = var.kube_context
  cert_manager_version     = var.cert_manager_version
  cluster_issuer_name      = var.cluster_issuer_name
  letsencrypt_is_prod      = var.letsencrypt_is_prod
  issuer_email             = var.issuer_email
  cert_manager_solver_type = var.cert_manager_solver_type
  cloud_flare_api_token    = var.cloud_flare_api_token
}

module "external_dns" {
  source = "./external-dns"

  cluster_name               = var.cluster_name
  domain                     = var.default_domain
  external_dns_chart_version = var.external_dns_chart_version
  cloud_flare_api_token      = var.cloud_flare_api_token
  cloud_flare_api_proxied    = var.cloud_flare_api_proxied
  cloud_flare_zone_id        = var.cloud_flare_zone_id
}

module "default_backend" {
  source = "./default-backend"

  domain         = var.default_domain
  namespace      = var.default_namespace
  image          = var.default_backend_image
  cluster_issuer = module.cert_manager.cluster_issuer_name
  website        = var.website
}

module "object_storage_secrets" {
  count  = length(var.app_buckets) > 0 ? 1 : 0
  source = "./object-storage-secrets"

  buckets            = var.app_buckets
  existing_namespace = module.default_backend.namespace
  endpoint           = var.object_storage_endpoint
  region             = var.object_storage_region
  access_key         = var.object_storage_app_access_key
  secret_key         = var.object_storage_app_secret_key
  bucket_access_keys = var.object_storage_app_bucket_access_keys
  bucket_secret_keys = var.object_storage_app_bucket_secret_keys
}
