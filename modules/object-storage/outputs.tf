output "endpoint" {
  description = "S3 endpoint of the location"
  value       = "https://${var.location}.your-objectstorage.com"
}

# Built from the policy resource, so whatever uses the host waits for the public-read policy.
output "website_bucket_host" {
  description = "Host name of the website bucket (<bucket>.<location>.your-objectstorage.com), or null"
  value       = var.website_bucket == null ? null : "${minio_s3_bucket_policy.website[0].bucket}.${var.location}.your-objectstorage.com"
}

output "app_buckets" {
  description = "Names of the app buckets"
  value       = keys(minio_s3_bucket.app)
}

output "app_bucket_principals" {
  description = "Principal that each app bucket's policy allows: the bucket's own key, or the shared app key"
  value       = local.app_principals
}
