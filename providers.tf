provider "hcloud" {
  token = var.hcloud_token
}

locals {
  # The kubeconfig is written by modules/hcloud/kubeconfig while the cluster is created.
  # Providers are configured at plan time, so the apps can only be installed by a run
  # that starts after the file has this cluster's context (see module "apps" in main.tf).
  # Checking the context, not just the file: `terraform destroy` empties the file but
  # leaves it in place, and a later apply must then start without the apps again.
  kubeconfig_path = pathexpand(var.k3s_config_file)
  kubeconfig_contexts = fileexists(local.kubeconfig_path) ? try(
    [for c in yamldecode(file(local.kubeconfig_path)).contexts : c.name], []
  ) : []
  kubeconfig_ready = contains(local.kubeconfig_contexts, var.cluster_name)
}

# Both providers use this cluster's file and context explicitly, so they never act on
# whatever cluster is current in your default kubeconfig. Until the context exists they
# load no kubeconfig at all (and no resource uses them, because module "apps" is skipped).
provider "helm" {
  kubernetes = {
    config_path    = local.kubeconfig_ready ? local.kubeconfig_path : null
    config_context = local.kubeconfig_ready ? var.cluster_name : null
  }
}

provider "kubernetes" {
  config_path    = local.kubeconfig_ready ? local.kubeconfig_path : null
  config_context = local.kubeconfig_ready ? var.cluster_name : null
}
