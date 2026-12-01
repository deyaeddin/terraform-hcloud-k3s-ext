# Optional Hetzner Object Storage: a public website bucket served by the default backend,
# and private app buckets that pods reach with a separate, least-privilege key.

locals {
  object_storage_location = coalesce(var.object_storage_location, var.hcloud_location)
  object_storage_enabled  = var.website_bucket != null || length(var.app_buckets) > 0
  object_storage_endpoint = "https://${local.object_storage_location}.your-objectstorage.com"

  # Bucket policies name a key as arn:aws:iam:::user/p<project_id>:<access_key>.
  object_storage_app_principal = (
    var.object_storage_app_project_id == null || var.object_storage_app_access_key == null ? null :
    "arn:aws:iam:::user/p${var.object_storage_app_project_id}:${var.object_storage_app_access_key}"
  )

  app_bucket_namespaces = { for name, b in var.app_buckets : name => coalesce(b.namespace, var.default_namespace) }
}

# Checks that span several inputs; variable validation can only see its own variable on
# Terraform 1.8. This resource exists only while Object Storage is used, so plans of
# clusters without buckets don't change.
resource "terraform_data" "object_storage_checks" {
  count = local.object_storage_enabled ? 1 : 0

  lifecycle {
    precondition {
      condition     = contains(["fsn1", "nbg1", "hel1"], local.object_storage_location)
      error_message = "Hetzner Object Storage is only in fsn1, nbg1 and hel1, and hcloud_location is ${var.hcloud_location}. Set object_storage_location."
    }
    precondition {
      condition     = var.object_storage_access_key != null && var.object_storage_secret_key != null
      error_message = "Creating buckets needs object_storage_access_key and object_storage_secret_key: an S3 key from the cluster's Hetzner project."
    }
    precondition {
      condition = length(var.app_buckets) == 0 || (
        var.object_storage_app_access_key != null &&
        var.object_storage_app_secret_key != null &&
        var.object_storage_app_project_id != null
      )
      error_message = "app_buckets needs object_storage_app_access_key, object_storage_app_secret_key and object_storage_app_project_id: an S3 key from a second, empty Hetzner project and that project's ID."
    }
    precondition {
      condition     = var.website_bucket == null || var.enable_apps
      error_message = "website_bucket is served by the default backend, so it needs enable_apps = true."
    }
    precondition {
      condition     = !contains(keys(var.app_buckets), coalesce(var.website_bucket, "unset"))
      error_message = "A bucket can't be both website_bucket and an app bucket."
    }
  }
}

module "object_storage" {
  count  = local.object_storage_enabled ? 1 : 0
  source = "./modules/object-storage"

  location       = local.object_storage_location
  website_bucket = var.website_bucket
  app_buckets = {
    for name, b in var.app_buckets : name => {
      cors_origins       = b.cors_origins
      abort_uploads_days = b.abort_uploads_days
    }
  }
  app_principal = local.object_storage_app_principal
  force_destroy = var.object_storage_force_destroy

  depends_on = [terraform_data.object_storage_checks]
}
