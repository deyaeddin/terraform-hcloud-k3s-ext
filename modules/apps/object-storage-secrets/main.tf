# Namespaces for app buckets other than the default backend's. Terraform owns them, so
# they are deleted with everything in them on destroy.
resource "kubernetes_namespace_v1" "bucket" {
  for_each = toset([for ns in values(var.buckets) : ns if ns != var.existing_namespace])

  metadata {
    name = each.key
  }
}

locals {
  namespaces = merge(
    { (var.existing_namespace) = var.existing_namespace },
    { for ns, r in kubernetes_namespace_v1.bucket : ns => r.metadata[0].name },
  )
}

# One Secret per app bucket; pods load it with envFrom, and the AWS CLI and SDKs read
# these names on their own. The checksum settings turn off the extra checksums that newer
# AWS SDKs add to every request, which some S3-compatible services reject.
resource "kubernetes_secret_v1" "bucket" {
  for_each = var.buckets

  metadata {
    name      = "${each.key}-s3"
    namespace = local.namespaces[each.value]
    labels = {
      "app.kubernetes.io/managed-by" = "terraform"
      "k3s-ext/bucket"               = each.key
    }
  }

  data = {
    AWS_ACCESS_KEY_ID                = var.access_key
    AWS_SECRET_ACCESS_KEY            = var.secret_key
    AWS_ENDPOINT_URL_S3              = var.endpoint
    AWS_REGION                       = var.region
    AWS_DEFAULT_REGION               = var.region
    S3_BUCKET                        = each.key
    AWS_REQUEST_CHECKSUM_CALCULATION = "when_required"
    AWS_RESPONSE_CHECKSUM_VALIDATION = "when_required"
  }
}
