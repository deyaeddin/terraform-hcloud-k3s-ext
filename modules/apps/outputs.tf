output "object_storage_secrets" {
  description = "Secret with the app key for each app bucket, as <namespace>/<name>"
  value       = length(module.object_storage_secrets) > 0 ? module.object_storage_secrets[0].secrets : {}
}
