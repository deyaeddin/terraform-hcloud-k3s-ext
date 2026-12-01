output "secrets" {
  description = "Secret for each app bucket, as <namespace>/<name>"
  value       = { for bucket, s in kubernetes_secret_v1.bucket : bucket => "${s.metadata[0].namespace}/${s.metadata[0].name}" }
}
