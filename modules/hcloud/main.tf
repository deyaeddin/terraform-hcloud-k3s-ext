resource "hcloud_network" "private" {
  name     = "${var.cluster_name}-network"
  ip_range = var.hcloud_network_ip_range
}

resource "hcloud_network_subnet" "subnet" {
  network_id   = hcloud_network.private.id
  type         = var.hcloud_network_subnet_type
  network_zone = var.hcloud_network_subnet_zone
  ip_range     = var.hcloud_network_subnet_ip_range
}

# Hetzner Cloud firewalls only filter the public interface. All cluster traffic (etcd,
# kubelet, flannel, load balancer -> nodes) runs over the private network, so only SSH
# and the Kubernetes API are opened publicly.
resource "hcloud_firewall" "base" {
  name = "${var.cluster_name}-base"
  rule {
    direction  = "in"
    protocol   = "icmp"
    source_ips = ["0.0.0.0/0", "::/0"]
  }

  rule {
    direction  = "in"
    protocol   = "tcp"
    port       = "22"
    source_ips = var.firewall_ssh_source_ips
  }
}

resource "hcloud_firewall" "k3s_master" {
  name = "${var.cluster_name}-k3s-server"
  rule {
    direction  = "in"
    protocol   = "tcp"
    port       = "6443"
    source_ips = var.firewall_kube_api_source_ips
  }
}

resource "random_password" "k3s_token" {
  length  = 48
  upper   = false
  special = false
}

resource "random_password" "k3s_agent_token" {
  length  = 48
  upper   = false
  special = false
}

locals {
  discover_network_script = file("${path.module}/templates/discover_network.sh")
  worker_count            = sum(concat([0], [for count in values(var.node_groups) : tonumber(count)]))
}

module "master_group" {
  source = "./master_group"

  cluster_name    = var.cluster_name
  hcloud_location = var.hcloud_location
  image           = var.image
  ssh_keys        = var.ssh_keys

  hcloud_network_id             = hcloud_network.private.id
  hcloud_firewall_base_id       = hcloud_firewall.base.id
  hcloud_firewall_k3s_master_id = hcloud_firewall.k3s_master.id
  discover_network_script       = local.discover_network_script

  k3s_token       = random_password.k3s_token.result
  k3s_agent_token = random_password.k3s_agent_token.result
  k3s_channel     = var.k3s_channel
  k3s_version     = var.k3s_version

  hcloud_masters_extra_scripts = var.hcloud_masters_extra_scripts

  masters_node_type  = var.master_groups_type
  masters_node_count = var.master_groups_count
  k3s_ha             = var.master_groups_count > 1
  # With no workers, the control plane has to run the workloads itself.
  taint_control_plane = local.worker_count > 0

  depends_on = [hcloud_network_subnet.subnet]
}

module "node_group" {
  source          = "./node_group"
  cluster_name    = var.cluster_name
  hcloud_location = var.hcloud_location
  image           = var.image
  ssh_keys        = var.ssh_keys

  master_internal_ipv4 = module.master_group.master_internal_ipv4

  hcloud_network_id       = hcloud_network.private.id
  hcloud_firewall_base_id = hcloud_firewall.base.id
  discover_network_script = local.discover_network_script

  k3s_agent_token = random_password.k3s_agent_token.result
  k3s_channel     = var.k3s_channel
  k3s_version     = var.k3s_version

  hcloud_node_extra_scripts = var.hcloud_node_extra_scripts

  for_each   = var.node_groups
  node_type  = each.key
  node_count = each.value

  depends_on = [module.master_group]
}

module "addons" {
  source = "./addons"

  master_id         = module.master_group.master_id
  master_ipv4       = module.master_group.master_ipv4
  private_key_path  = var.private_key_path
  hcloud_token      = var.hcloud_token
  hcloud_network_id = hcloud_network.private.id

  ccm_chart_version  = var.hcloud_ccm_chart_version
  csi_chart_version  = var.hcloud_csi_chart_version
  lb_name            = var.lb_hcloud_name
  lb_location        = var.lb_hcloud_location
  lb_protocol        = var.lb_hcloud_protocol
  lb_proxy_protocol  = var.lb_hcloud_proxy_protocol
  network_ip_range   = var.hcloud_network_ip_range
  cleanup_on_destroy = var.cleanup_on_destroy

  # Also makes `terraform destroy` run the cleanup before any server is deleted.
  depends_on = [module.node_group]
}

module "kubeconfig" {
  source           = "./kubeconfig"
  cluster_name     = var.cluster_name
  master_ipv4      = module.master_group.master_ipv4
  k3s_config_file  = var.k3s_config_file
  private_key_path = var.private_key_path

  depends_on = [module.master_group, module.node_group]
}
