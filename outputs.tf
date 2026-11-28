
output "master_ipv4" {
  depends_on  = [module.hcloud]
  description = "Public IP Address of the master node"
  value       = module.hcloud.master_ipv4
}

output "master_internal_ipv4" {
  depends_on  = [module.hcloud]
  description = "Private IP Address of the master node"
  value       = module.hcloud.master_internal_ipv4
}

output "master_nodes_ipv4" {
  depends_on  = [module.hcloud]
  description = "Public IP Address of the master nodes in groups"
  value       = module.hcloud.*.master_nodes_ipv4
}

output "master_nodes_internal_ipv4" {
  depends_on  = [module.hcloud]
  description = "Public IP Address of the master nodes in groups"
  value       = module.hcloud.*.master_nodes_internal_ipv4
}

output "nodes_ipv4" {
  depends_on  = [module.hcloud]
  description = "Public IP Address of the worker nodes in groups"
  value       = module.hcloud.nodes_ipv4
}

output "apps_status" {
  description = "Whether the apps (cert-manager, external-dns, default backend) are installed"
  value = (!var.enable_apps ? "disabled (enable_apps = false)" :
    local.kubeconfig_ready ? "installed" :
  "pending: the kubeconfig had no context for this cluster when this run was planned; run terraform apply again to install the apps")
}

output "kubeconfig" {
  description = "Kubeconfig file and context of this cluster"
  value       = "${var.k3s_config_file} (context ${var.cluster_name})"
}
