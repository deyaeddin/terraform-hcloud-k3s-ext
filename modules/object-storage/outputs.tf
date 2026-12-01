output "endpoint" {
  description = "S3 endpoint of the location"
  value       = "https://${var.location}.your-objectstorage.com"
}

output "website_bucket_host" {
  description = "Host name of the website bucket (<bucket>.<location>.your-objectstorage.com), or null"
  value       = var.website_bucket == null ? null : "${minio_s3_bucket.website[0].bucket}.${var.location}.your-objectstorage.com"
}

output "app_buckets" {
  description = "Names of the app buckets"
  value       = keys(minio_s3_bucket.app)
}
