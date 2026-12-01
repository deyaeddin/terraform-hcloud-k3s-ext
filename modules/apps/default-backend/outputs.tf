output "namespace" {
  description = "Namespace of the default backend, created by this module"
  value       = kubernetes_namespace_v1.apps.metadata[0].name
}
