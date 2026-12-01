
locals {
  lb_name     = coalesce(var.lb_hcloud_name, "${var.cluster_name}-lb")
  lb_location = coalesce(var.lb_hcloud_location, var.hcloud_location)
}

resource "hcloud_ssh_key" "default" {
  name       = "${var.cluster_name}-terraform"
  public_key = file(var.public_key_path)
}

module "hcloud" {
  source                         = "./modules/hcloud"
  hcloud_token                   = var.hcloud_token
  ssh_keys                       = [hcloud_ssh_key.default.id]
  k3s_config_file                = var.k3s_config_file
  private_key_path               = var.private_key_path
  cluster_name                   = var.cluster_name
  master_groups_type             = var.master_groups_type
  master_groups_count            = var.master_groups_count
  node_groups                    = var.node_groups
  hcloud_location                = var.hcloud_location
  hcloud_network_ip_range        = var.hcloud_network_ip_range
  hcloud_network_subnet_ip_range = var.hcloud_network_subnet_ip_range
  hcloud_network_subnet_type     = var.hcloud_network_subnet_type
  hcloud_network_subnet_zone     = var.hcloud_network_subnet_zone
  image                          = var.image
  k3s_channel                    = var.k3s_channel
  k3s_version                    = var.k3s_version
  hcloud_masters_extra_scripts   = var.hcloud_masters_extra_scripts
  hcloud_node_extra_scripts      = var.hcloud_node_extra_scripts
  firewall_ssh_source_ips        = var.firewall_ssh_source_ips
  firewall_kube_api_source_ips   = var.firewall_kube_api_source_ips
  hcloud_ccm_chart_version       = var.hcloud_ccm_chart_version
  hcloud_csi_chart_version       = var.hcloud_csi_chart_version
  lb_hcloud_name                 = local.lb_name
  lb_hcloud_location             = local.lb_location
  lb_hcloud_protocol             = var.lb_hcloud_protocol
  lb_hcloud_proxy_protocol       = var.lb_hcloud_proxy_protocol
  cleanup_on_destroy             = var.cleanup_on_destroy
}


# The apps need the cluster's kubeconfig when Terraform plans. On a brand-new cluster it
# doesn't exist yet, so the first apply creates the cluster and the next one installs them.
module "apps" {
  count  = var.enable_apps && local.kubeconfig_ready ? 1 : 0
  source = "./modules/apps"

  cluster_name    = var.cluster_name
  k3s_config_file = var.k3s_config_file
  kube_context    = var.cluster_name

  default_domain        = var.default_domain
  default_namespace     = var.default_namespace
  default_backend_image = var.default_backend_image

  cert_manager_version       = var.cert_manager_version
  external_dns_chart_version = var.external_dns_chart_version
  cluster_issuer_name        = var.cluster_issuer_name
  letsencrypt_is_prod        = var.letsencrypt_is_prod
  issuer_email               = var.issuer_email
  cert_manager_solver_type   = var.cert_manager_solver_type

  cloud_flare_api_token   = var.cloud_flare_api_token
  cloud_flare_api_proxied = var.cloud_flare_api_proxied
  cloud_flare_zone_id     = var.cloud_flare_zone_id

  website = var.website_bucket == null ? null : {
    bucket_host = one(module.object_storage[*].website_bucket_host)
    spa         = var.website_spa
  }
  app_buckets                   = local.app_bucket_namespaces
  object_storage_endpoint       = local.object_storage_endpoint
  object_storage_region         = local.object_storage_location
  object_storage_app_access_key = var.object_storage_app_access_key
  object_storage_app_secret_key = var.object_storage_app_secret_key

  object_storage_app_bucket_access_keys = local.app_bucket_access_keys
  object_storage_app_bucket_secret_keys = var.app_bucket_secret_keys

  depends_on = [module.hcloud]
}
