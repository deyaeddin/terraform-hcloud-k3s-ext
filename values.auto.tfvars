
// ----------------------------------------------------------------------------
// Hetzner Cloud Variables
// ----------------------------------------------------------------------------

# hcloud_token                   = <hcloud token>" "set TF_VAR_hcloud_token value in your Environment Variables"
k3s_config_file                = "~/.kube/hcloud_config"
public_key_path                = "~/.ssh/id_rsa_hcloud.pub" // Generate SSH key pair separately
private_key_path               = "~/.ssh/id_rsa_hcloud"     // Generate SSH key pair separately
hcloud_network_ip_range        = "10.0.0.0/8"
hcloud_network_subnet_type     = "cloud"
hcloud_network_subnet_zone     = "eu-central"
hcloud_network_subnet_ip_range = "10.0.0.0/16"
cluster_name                   = "my-cluster"
hcloud_location                = "hel1" // "fsn1", "nbg1"
image                          = "ubuntu-26.04"
k3s_channel                    = "stable"
k3s_version                    = "v1.37.2+k3s1"
master_groups_type             = "cx33" # 4 vCPU, 8 GB RAM, 80 GB Disk space
master_groups_count            = 1      // Odd number for HA enabled
node_groups = {                         // NOTE: pass empty map to use a single master
  "cx23" = 2
  //"cpx22" = 2
}
hcloud_masters_extra_scripts = [
  "echo \"----starting additional script----\"",
  #   "echo \"----installing additional packages----\"",
  #     "apt-get update",
  #     "apt-get install -y curl",
  #     "apt-get install -y vim",
  #     "apt-get install -y git",
  #     "apt-get install -y jq",
  #     "apt-get install -y tree",
  #     "apt-get install -y htop",
  #     "apt-get install -y net-tools",
  #     "apt-get install -y dnsutils",
  #     "apt-get install -y bash-completion",
  #     "apt-get install -y apt-transport-https",
  #     "apt-get install -y ca-certificates",
  #     "apt-get install -y software-properties-common",
  #     "apt-get install -y gnupg",
  "echo \"----finished additional script----\"",
]

hcloud_node_extra_scripts = [
  "echo \"----starting additional script----\"",
  #     "echo \"----installing additional packages----\"",
  #         "apt-get update",
  #         "apt-get install -y curl",
  #         "apt-get install -y vim",
  #         "apt-get install -y git",
  #         "apt-get install -y jq",
  #         "apt-get install -y tree",
  #         "apt-get install -y htop",
  #         "apt-get install -y net-tools",
  #         "apt-get install -y dnsutils",
  #         "apt-get install -y bash-completion",
  #         "apt-get install -y apt-transport-https",
  #         "apt-get install -y ca-certificates",
  #         "apt-get install -y software-properties-common",
  #         "apt-get install -y gnupg",
  "echo \"----finished additional script----\"",
]


// ----------------------------------------------------------------------------
// Core Apps Variables
// ----------------------------------------------------------------------------
enable_apps = true // on a new cluster the apps are installed by the second `terraform apply`
# default_domain        = "example.com"       // set TF_VAR_default_domain in your environment
# issuer_email          = "admin@example.com" // set TF_VAR_issuer_email in your environment
# cloud_flare_api_token = "<token>"           // set TF_VAR_cloud_flare_api_token (Zone:Read + DNS:Edit)
# cloud_flare_zone_id   = "<zone id>"         // only if the token is scoped to that single zone
cloud_flare_api_proxied  = false
cert_manager_solver_type = "DNS01_CLOUDFLARE" // HTTP01 or DNS01_CLOUDFLARE
cluster_issuer_name      = "letsencrypt"
letsencrypt_is_prod      = false // switch to true once staging certificates work
default_namespace        = "apps"
# lb_hcloud_name         = "my-cluster-lb" // defaults to <cluster_name>-lb
# lb_hcloud_location     = "hel1"          // defaults to hcloud_location
lb_hcloud_protocol = "tcp"
# lb_hcloud_proxy_protocol = true // let apps see visitors' IP addresses instead of the load balancer's

// ----------------------------------------------------------------------------
// Object Storage (optional). Secret keys go in TF_VAR_* environment variables,
// never in this file.
// ----------------------------------------------------------------------------
// object_storage_location       = "hel1" // defaults to hcloud_location
// object_storage_access_key     = ""     // admin key, cluster's project
// object_storage_app_access_key = ""     // app key, second empty project
// object_storage_app_project_id = ""
// website_bucket                = "my-site"
// website_spa                   = false
// app_buckets = {
//   "my-uploads" = { cors_origins = ["https://app.example.com"] }
// }
