module "k3s-ext" {
  # The registry only has 0.0.1 (2021). Until a new release is published, use the repository:
  # source = "git::https://github.com/deyaeddin/terraform-hcloud-k3s-ext.git?ref=<tag-or-branch>"
  source  = "deyaeddin/k3s-ext/hcloud"
  version = "0.0.1"

  hcloud_token                 = "" // Hetzner Cloud API token (read/write)
  hcloud_masters_extra_scripts = []
  hcloud_node_extra_scripts    = []

  enable_apps              = true
  default_domain           = "deyaeddin.com" // a Cloudflare zone
  issuer_email             = "info@deyaeddin.com"
  cloud_flare_api_token    = "" // Cloudflare API token: Zone:Read + DNS:Edit
  cert_manager_solver_type = "DNS01_CLOUDFLARE"
}
