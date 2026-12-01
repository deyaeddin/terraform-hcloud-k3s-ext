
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

output "object_storage_endpoint" {
  description = "S3 endpoint of the Object Storage location, or null when no bucket is configured"
  value       = local.object_storage_enabled ? local.object_storage_endpoint : null
}

output "website_upload_command" {
  description = "Publishes ./public to the website bucket. Run it with the admin key in AWS_ACCESS_KEY_ID and AWS_SECRET_ACCESS_KEY"
  value       = var.website_bucket == null ? null : "aws s3 sync ./public s3://${var.website_bucket} --endpoint-url ${local.object_storage_endpoint} --region ${local.object_storage_location}"
}

output "app_bucket_secrets" {
  description = "Secret with the app key of each app bucket (its own key, or the shared one), as <namespace>/<name>. Empty until the apps are installed"
  value       = length(module.apps) > 0 ? module.apps[0].object_storage_secrets : {}
}
