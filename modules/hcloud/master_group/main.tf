locals {
  taint_flag = var.taint_control_plane ? "--node-taint node-role.kubernetes.io/control-plane:NoSchedule" : ""

  master_internal_ipv4 = one(hcloud_server.master.network[*].ip)

  master_init = templatefile("${path.module}/templates/master_init.sh", {
    discover_network  = var.discover_network_script
    k3s_token         = var.k3s_token
    k3s_agent_token   = var.k3s_agent_token
    k3s_channel       = var.k3s_channel
    k3s_version       = var.k3s_version
    cluster_init_flag = var.k3s_ha ? "--cluster-init" : ""
    taint_flag        = local.taint_flag
    extra_scripts     = join("\n", var.hcloud_masters_extra_scripts)
  })

  master_node_init = templatefile("${path.module}/templates/node_init.sh", {
    discover_network   = var.discover_network_script
    k3s_token          = var.k3s_token
    k3s_agent_token    = var.k3s_agent_token
    k3s_channel        = var.k3s_channel
    k3s_version        = var.k3s_version
    master_internal_ip = local.master_internal_ipv4
    taint_flag         = local.taint_flag
    extra_scripts      = join("\n", var.hcloud_masters_extra_scripts)
  })
}

resource "hcloud_server" "master" {
  name        = "${var.cluster_name}-master"
  location    = var.hcloud_location
  image       = var.image
  server_type = var.masters_node_type
  ssh_keys    = var.ssh_keys
  user_data   = local.master_init
  keep_disk   = true

  # Attach the private network at creation, so it is up before cloud-init installs k3s.
  network {
    network_id = var.hcloud_network_id
  }

  labels = {
    provisioner = "terraform",
    engine      = "k3s",
    node_type   = "control-plane-master"
  }

  firewall_ids = [var.hcloud_firewall_base_id, var.hcloud_firewall_k3s_master_id]

  lifecycle {
    # user_data only runs on first boot. Without this, changing k3s_version or the extra
    # scripts would destroy and recreate the server. Upgrade k3s in place instead.
    # The inline network block has no ip/alias_ips, so the provider sees it as changed on
    # every plan and detaches + reattaches the private NIC, which drops flannel's routes.
    # The network is only meant to be attached at creation.
    ignore_changes = [user_data, network]
  }
}

resource "hcloud_server" "master_node" {
  count       = var.masters_node_count - 1
  name        = "${var.cluster_name}-master-${count.index}"
  location    = var.hcloud_location
  image       = var.image
  server_type = var.masters_node_type
  ssh_keys    = var.ssh_keys
  user_data   = local.master_node_init
  keep_disk   = true

  network {
    network_id = var.hcloud_network_id
  }

  labels = {
    provisioner = "terraform",
    engine      = "k3s",
    node_type   = "control-plane-${count.index}"
  }

  firewall_ids = [var.hcloud_firewall_base_id, var.hcloud_firewall_k3s_master_id]

  lifecycle {
    # The inline network block has no ip/alias_ips, so the provider sees it as changed on
    # every plan and detaches + reattaches the private NIC, which drops flannel's routes.
    # The network is only meant to be attached at creation.
    ignore_changes = [user_data, network]
  }
}
