variable "cluster_name" {
  description = "Cluster name (prefix for all resource names)"
}

variable "hcloud_location" {
  description = "Hetzner location where servers are created, e.g. hel1 (Helsinki), fsn1 (Falkenstein), nbg1 (Nuremberg)"
}

variable "masters_node_type" {
  description = "Node type (size)"
}

variable "masters_node_count" {
  description = "Number of control plane nodes."
}

variable "k3s_ha" {
  description = "Whether the control plane is highly available (embedded etcd with --cluster-init)"
  type        = bool
}

variable "taint_control_plane" {
  description = "Taint control-plane nodes NoSchedule, so workloads only run on workers"
  type        = bool
}

variable "image" {
  description = "Node boot image"
}

variable "k3s_token" {
  description = "k3s server token (joins control-plane nodes)"
  sensitive   = true
}

variable "k3s_agent_token" {
  description = "k3s agent token (joins worker nodes only)"
  sensitive   = true
}

variable "k3s_channel" {
  description = "k3s channel (stable, latest, v1.36 and so on)"
}

variable "k3s_version" {
  description = "k3s version, e.g. v1.36.6+k3s1"
}

variable "ssh_keys" {
  description = "Public SSH keys ids (list) used to login"
}

variable "hcloud_network_id" {
  description = "Hetzner cloud private network Id"
}

variable "hcloud_firewall_base_id" {
  description = "Hetzner firewall ID for masters and nodes"
}

variable "hcloud_firewall_k3s_master_id" {
  description = "Hetzner firewall ID for masters"
}

variable "discover_network_script" {
  description = "Shell snippet that sets PUBLIC_IP, PRIVATE_IP and PRIVATE_IFACE"
  type        = string
}

variable "hcloud_masters_extra_scripts" {
  description = "Additional list of commands to be added to initial master server creation"
  type        = list(string)
}
