locals {
  namespace = "external-dns"
  secret    = "cloudflare-api-token"
}

resource "kubernetes_namespace_v1" "external_dns" {
  metadata {
    name = local.namespace
  }
}

resource "kubernetes_secret_v1" "cloudflare_api_token" {
  metadata {
    name      = local.secret
    namespace = kubernetes_namespace_v1.external_dns.metadata[0].name
  }
  data = {
    "api-token" = var.cloud_flare_api_token
  }
  type = "Opaque"
}

# Official chart: https://kubernetes-sigs.github.io/external-dns/
resource "helm_release" "external_dns" {
  name       = "external-dns"
  repository = "https://kubernetes-sigs.github.io/external-dns/"
  chart      = "external-dns"
  version    = var.external_dns_chart_version
  namespace  = kubernetes_namespace_v1.external_dns.metadata[0].name

  values = [yamlencode({
    provider = { name = "cloudflare" }
    env = [{
      name = "CF_API_TOKEN"
      valueFrom = { secretKeyRef = {
        name = kubernetes_secret_v1.cloudflare_api_token.metadata[0].name
        key  = "api-token"
      } }
    }]
    sources       = ["ingress"]
    domainFilters = [var.domain]
    # Only touch records this cluster created (TXT ownership records), never delete any.
    policy     = "upsert-only"
    registry   = "txt"
    txtOwnerId = var.cluster_name
    extraArgs = concat(
      var.cloud_flare_api_proxied ? ["--cloudflare-proxied"] : [],
      var.cloud_flare_zone_id != null ? ["--zone-id-filter=${var.cloud_flare_zone_id}"] : [],
    )
  })]
}
