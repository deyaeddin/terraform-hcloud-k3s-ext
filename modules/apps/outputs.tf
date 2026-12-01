output "object_storage_secrets" {
  description = "Secret with the app key for each app bucket, as <namespace>/<name>"
  value       = length(module.object_storage_secrets) > 0 ? module.object_storage_secrets[0].secrets : {}
}

output "object_storage_secret_access_keys" {
  description = "Access key in each app bucket's Secret: the bucket's own key, or the shared app key"
  value       = length(module.object_storage_secrets) > 0 ? module.object_storage_secrets[0].access_keys : {}
}
