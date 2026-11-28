output "cluster_issuer_name" {
  description = "Name of the ClusterIssuer to reference in cert-manager.io/cluster-issuer annotations"
  value       = local.issuer_name
  depends_on  = [terraform_data.cluster_issuer]
}
