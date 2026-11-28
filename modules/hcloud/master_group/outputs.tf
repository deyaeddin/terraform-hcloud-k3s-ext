output "master_id" {
  value = hcloud_server.master.id
}

output "master_ipv4" {
  value = hcloud_server.master.ipv4_address
}

output "master_internal_ipv4" {
  value = local.master_internal_ipv4
}

output "masters_node_ipv4" {
  value = hcloud_server.master_node[*].ipv4_address
}

output "master_node_internal_ipv4" {
  value = [for s in hcloud_server.master_node : one(s.network[*].ip)]
}
