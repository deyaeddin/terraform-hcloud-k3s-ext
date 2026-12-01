# Hetzner Object Storage buckets. Every key in the cluster's project (the admin key) can use
# all of them; the app keys come from another project, so they can only do what the app
# bucket policies below allow.

locals {
  # An app bucket with a key of its own allows only that key; the others allow the shared one.
  app_principals = { for name, b in var.app_buckets : name => b.principal != null ? b.principal : var.app_principal }

  website_policy = var.website_bucket == null ? null : jsonencode({
    Version = "2012-10-17"
    Statement = [{
      Sid       = "PublicRead"
      Effect    = "Allow"
      Principal = { AWS = ["*"] }
      Action    = ["s3:GetObject"]
      Resource  = ["arn:aws:s3:::${var.website_bucket}/*"]
    }]
  })
}

# Website: anyone may download files, nobody may list them.
resource "minio_s3_bucket" "website" {
  count         = var.website_bucket == null ? 0 : 1
  bucket        = var.website_bucket
  acl           = "private"
  force_destroy = var.force_destroy
}

resource "minio_s3_bucket_policy" "website" {
  count  = length(minio_s3_bucket.website)
  bucket = minio_s3_bucket.website[0].bucket
  policy = local.website_policy
}

resource "minio_s3_bucket_lifecycle" "website" {
  count  = length(minio_s3_bucket.website)
  bucket = minio_s3_bucket.website[0].bucket

  rule {
    id = "abort-incomplete-uploads"
    abort_incomplete_multipart_upload {
      days_after_initiation = 3
    }
  }
}

# App buckets: private; the bucket's app key may read, write and delete files and run
# multipart uploads, but not change the bucket, its policy or its rules.
resource "minio_s3_bucket" "app" {
  for_each      = var.app_buckets
  bucket        = each.key
  acl           = "private"
  force_destroy = var.force_destroy
}

resource "minio_s3_bucket_policy" "app" {
  for_each = minio_s3_bucket.app
  bucket   = each.value.bucket
  policy = jsonencode({
    Version = "2012-10-17"
    Statement = [
      {
        Sid       = "AppKeyObjects"
        Effect    = "Allow"
        Principal = { AWS = [local.app_principals[each.key]] }
        Action = [
          "s3:GetObject",
          "s3:PutObject",
          "s3:DeleteObject",
          "s3:AbortMultipartUpload",
          "s3:ListMultipartUploadParts",
        ]
        Resource = ["arn:aws:s3:::${each.key}/*"]
      },
      {
        Sid       = "AppKeyBucket"
        Effect    = "Allow"
        Principal = { AWS = [local.app_principals[each.key]] }
        Action    = ["s3:ListBucket", "s3:ListBucketMultipartUploads", "s3:GetBucketLocation"]
        Resource  = ["arn:aws:s3:::${each.key}"]
      },
    ]
  })

  lifecycle {
    precondition {
      condition     = local.app_principals[each.key] != null
      error_message = "App bucket ${each.key} has no principal of its own, so it needs app_principal."
    }
  }
}

# Browsers upload parts straight to the bucket with presigned URLs, and need the ETag
# header of each part to complete the upload.
resource "minio_s3_bucket_cors" "app" {
  for_each = { for name, b in var.app_buckets : name => b if length(b.cors_origins) > 0 }
  bucket   = minio_s3_bucket.app[each.key].bucket

  cors_rule {
    allowed_origins = each.value.cors_origins
    allowed_methods = ["GET", "PUT", "HEAD"]
    allowed_headers = ["*"]
    expose_headers  = ["ETag"]
    max_age_seconds = 3600
  }
}

# Abandoned multipart uploads would otherwise stay in the bucket as stored data.
resource "minio_s3_bucket_lifecycle" "app" {
  for_each = var.app_buckets
  bucket   = minio_s3_bucket.app[each.key].bucket

  rule {
    id = "abort-incomplete-uploads"
    abort_incomplete_multipart_upload {
      days_after_initiation = each.value.abort_uploads_days
    }
  }
}
