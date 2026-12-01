output "secrets" {
  description = "Secret for each app bucket, as <namespace>/<name>"
  value       = { for bucket, s in kubernetes_secret_v1.bucket : bucket => "${s.metadata[0].namespace}/${s.metadata[0].name}" }
}

output "access_keys" {
  description = "Access key in each app bucket's Secret"
  value       = { for bucket, s in kubernetes_secret_v1.bucket : bucket => local.own_key[bucket] ? var.bucket_access_keys[bucket] : var.access_key }
}
