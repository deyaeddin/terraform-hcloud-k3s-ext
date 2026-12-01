module "k3s-ext" {
  # To try unreleased changes, point at the repository instead:
  # source = "git::https://github.com/deyaeddin/terraform-hcloud-k3s-ext.git?ref=<tag-or-branch>"
  source  = "deyaeddin/k3s-ext/hcloud"
  version = "0.2.0-rc.1"

  hcloud_token                 = "" // Hetzner Cloud API token (read/write)
  hcloud_masters_extra_scripts = []
  hcloud_node_extra_scripts    = []

  enable_apps              = true
  default_domain           = "deyaeddin.com" // a Cloudflare zone
  issuer_email             = "info@deyaeddin.com"
  cloud_flare_api_token    = "" // Cloudflare API token: Zone:Read + DNS:Edit
  cert_manager_solver_type = "DNS01_CLOUDFLARE"

  // Optional Object Storage; pass the secret keys as TF_VAR_object_storage_secret_key and
  // TF_VAR_object_storage_app_secret_key.
  // object_storage_access_key     = "" // S3 key from the cluster's project
  // object_storage_app_access_key = "" // S3 key from a second, empty project
  // object_storage_app_project_id = "" // that project's ID
  // website_bucket                = "deyaeddin-com-site"
  // app_buckets = {
  //   "deyaeddin-com-uploads" = { cors_origins = ["https://app.deyaeddin.com"] }
  // }
}
