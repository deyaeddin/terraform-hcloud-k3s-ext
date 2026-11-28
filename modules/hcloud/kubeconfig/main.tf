


locals {
  set_kube_config = templatefile("${path.module}/templates/setkubeconfig.sh", {
    cluster_name = var.cluster_name
    master_ipv4  = var.master_ipv4
    private_key  = var.private_key_path
    config_file  = var.k3s_config_file
  })

  unset_kube_config = templatefile("${path.module}/templates/unsetkubeconfig.sh", {
    cluster_name = var.cluster_name
    config_file  = var.k3s_config_file
  })
}


// Setting KubeConfig
resource "local_file" "set_kube_config" {
  content         = local.set_kube_config
  filename        = "${path.module}/exec/setkubeconfig.sh"
  file_permission = "0755"
  provisioner "local-exec" {
    command = "${path.module}/exec/setkubeconfig.sh"
  }
}




// Clearing KubeConfig

resource "local_file" "unset_kube_config" {
  content         = local.unset_kube_config
  filename        = "${path.module}/exec/unsetkubeconfig.sh"
  file_permission = "0755"

  provisioner "local-exec" {
    when    = destroy
    command = "${path.module}/exec/unsetkubeconfig.sh"
  }
}

