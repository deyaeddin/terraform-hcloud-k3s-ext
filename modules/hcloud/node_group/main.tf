locals {
  node_init = templatefile("${path.module}/templates/init.sh", {
    discover_network     = var.discover_network_script
    k3s_agent_token      = var.k3s_agent_token
    k3s_channel          = var.k3s_channel
    k3s_version          = var.k3s_version
    master_internal_ipv4 = var.master_internal_ipv4
    extra_scripts        = join("\n", var.hcloud_node_extra_scripts)
  })
}

resource "hcloud_server" "node" {
  count       = var.node_count
  name        = "${var.cluster_name}-${var.node_type}-${count.index}"
  server_type = var.node_type
  location    = var.hcloud_location
  image       = var.image
  ssh_keys    = var.ssh_keys
  user_data   = local.node_init

  # Attach the private network at creation, so it is up before cloud-init installs k3s.
  network {
    network_id = var.hcloud_network_id
  }

  labels = {
    provisioner = "terraform",
    engine      = "k3s",
    node_type   = "worker"
  }

  firewall_ids = [var.hcloud_firewall_base_id]

  lifecycle {
    # user_data only runs on first boot; don't recreate workers when it changes.
    # The inline network block has no ip/alias_ips, so the provider sees it as changed on
    # every plan and detaches + reattaches the private NIC, which drops flannel's routes.
    # The network is only meant to be attached at creation.
    ignore_changes = [user_data, network]
  }
}
