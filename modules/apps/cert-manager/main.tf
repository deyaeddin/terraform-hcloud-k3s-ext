locals {
  namespace         = "cert-manager"
  issuer_name       = "${var.cluster_issuer_name}-${var.letsencrypt_is_prod ? "prod" : "stage"}"
  cloudflare_secret = "cloudflare-api-token"

  cluster_issuer = templatefile("${path.module}/manifests/clusterIssuer.yaml", {
    issuer_name       = local.issuer_name
    acme_email        = var.issuer_email
    server            = var.letsencrypt_is_prod ? "https://acme-v02.api.letsencrypt.org/directory" : "https://acme-staging-v02.api.letsencrypt.org/directory"
    solver_type       = var.cert_manager_solver_type
    cloudflare_secret = local.cloudflare_secret
  })
}

resource "helm_release" "cert_manager" {
  name             = "cert-manager"
  repository       = "https://charts.jetstack.io"
  chart            = "cert-manager"
  version          = var.cert_manager_version
  namespace        = local.namespace
  create_namespace = true

  set = [
    {
      name  = "crds.enabled"
      value = "true"
    },
    {
      # Keep the CRDs (and every Certificate) if the release is ever uninstalled.
      name  = "crds.keep"
      value = "true"
    },
  ]
}

resource "kubernetes_secret_v1" "cloudflare_api_token" {
  count = var.cert_manager_solver_type == "DNS01_CLOUDFLARE" ? 1 : 0
  metadata {
    name      = local.cloudflare_secret
    namespace = local.namespace
  }
  data = {
    "api-token" = var.cloud_flare_api_token
  }
  type       = "Opaque"
  depends_on = [helm_release.cert_manager]
}

# The ClusterIssuer is applied with kubectl: kubernetes_manifest would need the
# cert-manager CRDs to exist at plan time, before this release has installed them.
resource "terraform_data" "cluster_issuer" {
  triggers_replace = [sha256(local.cluster_issuer), helm_release.cert_manager.id]

  provisioner "local-exec" {
    interpreter = ["bash", "-c"]
    # Retries while the cert-manager webhook that validates issuers is still starting.
    command = <<-EOT
      for attempt in $(seq 1 12); do
        printf '%s\n' "$MANIFEST" | kubectl --kubeconfig "$KUBECONFIG_PATH" --context "$KUBE_CONTEXT" apply -f - && exit 0
        echo "Waiting for the cert-manager webhook ($attempt/12)"
        sleep 10
      done
      exit 1
    EOT
    environment = {
      MANIFEST        = local.cluster_issuer
      KUBECONFIG_PATH = pathexpand(var.k3s_config_file)
      KUBE_CONTEXT    = var.kube_context
    }
  }

  depends_on = [kubernetes_secret_v1.cloudflare_api_token]
}
