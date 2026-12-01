locals {
  manifests = templatefile("${path.module}/templates/addons.yaml", {
    ccm_chart_version = var.ccm_chart_version
    csi_chart_version = var.csi_chart_version
    cluster_cidr      = var.cluster_cidr
    lb_name           = var.lb_name
    lb_location       = var.lb_location
    lb_protocol       = var.lb_protocol
    lb_proxy_protocol = var.lb_proxy_protocol
    # The load balancer connects from the private network. kube-proxy may forward the
    # connection to Traefik on another node, which then sees a pod-network address.
    proxy_protocol_trusted_ips = distinct([var.network_ip_range, var.cluster_cidr])
  })
  # Relative to the root module (local-exec's working directory), so a moved checkout still works.
  scripts          = "${path.module}/scripts"
  private_key_path = pathexpand(var.private_key_path)
}

# Installs the Hetzner CCM + CSI driver and the Traefik load balancer settings, and
# creates the hcloud token Secret. Re-runs when the manifests, the token or the master change.
resource "terraform_data" "addons" {
  triggers_replace = [
    var.master_id,
    var.hcloud_network_id,
    sha256(local.manifests),
    sha256(var.hcloud_token),
  ]

  provisioner "local-exec" {
    command = "bash '${local.scripts}/push-manifests.sh'"
    environment = {
      MASTER_IP = var.master_ipv4
      SSH_KEY   = local.private_key_path
      MANIFESTS = local.manifests
    }
  }

  # Separate step: Terraform hides the output of commands that receive sensitive values.
  provisioner "local-exec" {
    command = "bash '${local.scripts}/push-secret.sh'"
    environment = {
      MASTER_IP      = var.master_ipv4
      SSH_KEY        = local.private_key_path
      HCLOUD_TOKEN   = var.hcloud_token
      HCLOUD_NETWORK = var.hcloud_network_id
    }
  }
}

# On destroy, delete the load balancers and volumes Kubernetes created outside Terraform.
# Kept separate from terraform_data.addons so that re-pushing add-ons never triggers it.
resource "terraform_data" "cleanup_on_destroy" {
  count            = var.cleanup_on_destroy ? 1 : 0
  triggers_replace = [var.master_id]
  input = {
    master_ipv4      = var.master_ipv4
    private_key_path = local.private_key_path
    scripts          = local.scripts
  }

  provisioner "local-exec" {
    when       = destroy
    on_failure = continue
    command    = "bash '${self.input.scripts}/cleanup.sh'"
    environment = {
      MASTER_IP = self.input.master_ipv4
      SSH_KEY   = self.input.private_key_path
    }
  }
}
