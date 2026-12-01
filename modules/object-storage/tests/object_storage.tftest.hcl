mock_provider "minio" {}

variables {
  location       = "hel1"
  website_bucket = "site-bucket"
  app_buckets = {
    "app-uploads" = { cors_origins = ["https://app.example.com"], abort_uploads_days = 5 }
    "app-backups" = { cors_origins = [], abort_uploads_days = 3 }
  }
  app_principal = "arn:aws:iam:::user/p1234567:APPACCESSKEY"
}

run "website_bucket_allows_anonymous_reads_only" {
  command = plan

  assert {
    condition     = minio_s3_bucket.website[0].acl == "private" && minio_s3_bucket.website[0].force_destroy == false
    error_message = "The website bucket is created private (its policy grants the public reads) and keeps its files on destroy by default."
  }

  assert {
    condition = minio_s3_bucket_policy.website[0].policy == jsonencode({
      Version = "2012-10-17"
      Statement = [{
        Sid       = "PublicRead"
        Effect    = "Allow"
        Principal = { AWS = ["*"] }
        Action    = ["s3:GetObject"]
        Resource  = ["arn:aws:s3:::site-bucket/*"]
      }]
    })
    error_message = "The website policy must allow exactly s3:GetObject for everyone."
  }

  assert {
    condition     = minio_s3_bucket_lifecycle.website[0].rule[0].abort_incomplete_multipart_upload[0].days_after_initiation == 3
    error_message = "Unfinished uploads to the website bucket are cleaned up after 3 days."
  }

  assert {
    condition     = output.endpoint == "https://hel1.your-objectstorage.com" && output.website_bucket_host == "site-bucket.hel1.your-objectstorage.com"
    error_message = "Wrong endpoint or website bucket host."
  }
}

run "app_key_gets_object_access_on_its_bucket_only" {
  command = plan

  assert {
    condition = jsonencode([for s in jsondecode(minio_s3_bucket_policy.app["app-uploads"].policy).Statement : s if s.Effect == "Allow"]) == jsonencode(
      [
        {
          Sid       = "AppKeyObjects"
          Effect    = "Allow"
          Principal = { AWS = ["arn:aws:iam:::user/p1234567:APPACCESSKEY"] }
          Action = [
            "s3:GetObject",
            "s3:PutObject",
            "s3:DeleteObject",
            "s3:AbortMultipartUpload",
            "s3:ListMultipartUploadParts",
          ]
          Resource = ["arn:aws:s3:::app-uploads/*"]
        },
        {
          Sid       = "AppKeyBucket"
          Effect    = "Allow"
          Principal = { AWS = ["arn:aws:iam:::user/p1234567:APPACCESSKEY"] }
          Action    = ["s3:ListBucket", "s3:ListBucketMultipartUploads", "s3:GetBucketLocation"]
          Resource  = ["arn:aws:s3:::app-uploads"]
        },
      ]
    )
    error_message = "The app key gets object and multipart access on its own bucket, and nothing else."
  }

  assert {
    condition     = length(minio_s3_bucket_policy.app) == 2 && length(minio_s3_bucket_lifecycle.app) == 2
    error_message = "Every app bucket needs a policy and a lifecycle rule."
  }

  assert {
    condition     = minio_s3_bucket_lifecycle.app["app-uploads"].rule[0].abort_incomplete_multipart_upload[0].days_after_initiation == 5
    error_message = "abort_uploads_days must reach the lifecycle rule."
  }

  assert {
    condition     = jsonencode(output.app_buckets) == jsonencode(["app-backups", "app-uploads"])
    error_message = "app_buckets output must list the app bucket names."
  }
}

# Hetzner lets the uploader of an object set its ACL, and accepts x-amz-acl and
# x-amz-grant-* headers that a presigned URL didn't sign (seen 2026-12-01). Without these
# Deny statements, an app key, or any browser holding a presigned upload URL, could make
# files public.
run "app_key_cannot_make_objects_public" {
  command = plan

  assert {
    condition = jsonencode([for s in jsondecode(minio_s3_bucket_policy.app["app-uploads"].policy).Statement : s if s.Effect == "Deny"]) == jsonencode([
      {
        Sid       = "NoPublicCannedAcl"
        Effect    = "Deny"
        Principal = { AWS = ["arn:aws:iam:::user/p1234567:APPACCESSKEY"] }
        Action    = ["s3:PutObject"]
        Resource  = ["arn:aws:s3:::app-uploads/*"]
        Condition = { StringEquals = { "s3:x-amz-acl" = ["public-read", "public-read-write", "authenticated-read"] } }
      },
      {
        Sid       = "NoAclChanges"
        Effect    = "Deny"
        Principal = { AWS = ["arn:aws:iam:::user/p1234567:APPACCESSKEY"] }
        Action    = ["s3:PutObjectAcl", "s3:PutObjectVersionAcl"]
        Resource  = ["arn:aws:s3:::app-uploads/*"]
      },
      {
        Sid       = "NoGrantRead"
        Effect    = "Deny"
        Principal = { AWS = ["arn:aws:iam:::user/p1234567:APPACCESSKEY"] }
        Action    = ["s3:PutObject"]
        Resource  = ["arn:aws:s3:::app-uploads/*"]
        Condition = { StringLike = { "s3:x-amz-grant-read" = "*" } }
      },
      {
        Sid       = "NoGrantWrite"
        Effect    = "Deny"
        Principal = { AWS = ["arn:aws:iam:::user/p1234567:APPACCESSKEY"] }
        Action    = ["s3:PutObject"]
        Resource  = ["arn:aws:s3:::app-uploads/*"]
        Condition = { StringLike = { "s3:x-amz-grant-write" = "*" } }
      },
      {
        Sid       = "NoGrantReadAcp"
        Effect    = "Deny"
        Principal = { AWS = ["arn:aws:iam:::user/p1234567:APPACCESSKEY"] }
        Action    = ["s3:PutObject"]
        Resource  = ["arn:aws:s3:::app-uploads/*"]
        Condition = { StringLike = { "s3:x-amz-grant-read-acp" = "*" } }
      },
      {
        Sid       = "NoGrantWriteAcp"
        Effect    = "Deny"
        Principal = { AWS = ["arn:aws:iam:::user/p1234567:APPACCESSKEY"] }
        Action    = ["s3:PutObject"]
        Resource  = ["arn:aws:s3:::app-uploads/*"]
        Condition = { StringLike = { "s3:x-amz-grant-write-acp" = "*" } }
      },
      {
        Sid       = "NoGrantFullControl"
        Effect    = "Deny"
        Principal = { AWS = ["arn:aws:iam:::user/p1234567:APPACCESSKEY"] }
        Action    = ["s3:PutObject"]
        Resource  = ["arn:aws:s3:::app-uploads/*"]
        Condition = { StringLike = { "s3:x-amz-grant-full-control" = "*" } }
      },
    ])
    error_message = "The app key must not be able to make objects public: no public canned ACLs, no ACL grant headers, no ACL changes."
  }

  assert {
    condition     = !strcontains(minio_s3_bucket_policy.app["app-uploads"].policy, "\"Null\"")
    error_message = "Hetzner evaluates the Null condition the wrong way round (a Null false Deny blocked every upload, 2026-12-01); use StringLike \"*\" to test that a header is present."
  }
}

run "cors_only_where_origins_are_set" {
  command = plan

  assert {
    condition     = jsonencode(keys(minio_s3_bucket_cors.app)) == jsonencode(["app-uploads"])
    error_message = "Only buckets with cors_origins get a CORS rule."
  }

  assert {
    condition = (
      jsonencode(minio_s3_bucket_cors.app["app-uploads"].cors_rule[0].allowed_origins) == jsonencode(["https://app.example.com"]) &&
      jsonencode(minio_s3_bucket_cors.app["app-uploads"].cors_rule[0].allowed_methods) == jsonencode(["GET", "PUT", "HEAD"]) &&
      jsonencode(minio_s3_bucket_cors.app["app-uploads"].cors_rule[0].expose_headers) == jsonencode(["ETag"])
    )
    error_message = "Browser uploads need PUT from the app's origin and a readable ETag header."
  }
}

run "force_destroy_reaches_every_bucket" {
  command = plan

  variables {
    force_destroy = true
  }

  assert {
    condition     = minio_s3_bucket.website[0].force_destroy && alltrue([for b in minio_s3_bucket.app : b.force_destroy])
    error_message = "force_destroy must be set on every bucket."
  }
}

run "nothing_without_bucket_names" {
  command = plan

  variables {
    website_bucket = null
    app_buckets    = {}
    app_principal  = null
  }

  assert {
    condition     = length(minio_s3_bucket.website) == 0 && length(minio_s3_bucket.app) == 0 && output.website_bucket_host == null
    error_message = "No bucket without a bucket name."
  }
}

run "app_buckets_need_the_app_principal" {
  command = plan

  variables {
    app_principal = null
  }

  expect_failures = [minio_s3_bucket_policy.app]
}

run "a_bucket_with_its_own_key_allows_only_that_key" {
  command = plan

  variables {
    app_buckets = {
      "app-uploads" = { cors_origins = [], abort_uploads_days = 3, principal = "arn:aws:iam:::user/p1234567:UPLOADSKEY" }
      "app-backups" = { cors_origins = [], abort_uploads_days = 3 }
    }
  }

  assert {
    condition = jsonencode([for s in jsondecode(minio_s3_bucket_policy.app["app-uploads"].policy).Statement : s if s.Effect == "Allow"]) == jsonencode(
      [
        {
          Sid       = "AppKeyObjects"
          Effect    = "Allow"
          Principal = { AWS = ["arn:aws:iam:::user/p1234567:UPLOADSKEY"] }
          Action = [
            "s3:GetObject",
            "s3:PutObject",
            "s3:DeleteObject",
            "s3:AbortMultipartUpload",
            "s3:ListMultipartUploadParts",
          ]
          Resource = ["arn:aws:s3:::app-uploads/*"]
        },
        {
          Sid       = "AppKeyBucket"
          Effect    = "Allow"
          Principal = { AWS = ["arn:aws:iam:::user/p1234567:UPLOADSKEY"] }
          Action    = ["s3:ListBucket", "s3:ListBucketMultipartUploads", "s3:GetBucketLocation"]
          Resource  = ["arn:aws:s3:::app-uploads"]
        },
      ]
    )
    error_message = "A bucket with its own key must allow that key, and not the shared app key."
  }

  assert {
    condition = alltrue([for s in jsondecode(minio_s3_bucket_policy.app["app-uploads"].policy).Statement :
    jsonencode(s.Principal.AWS) == jsonencode(["arn:aws:iam:::user/p1234567:UPLOADSKEY"])])
    error_message = "Every statement of a bucket with its own key, the Deny statements included, must name that key."
  }

  assert {
    condition     = !strcontains(minio_s3_bucket_policy.app["app-backups"].policy, "UPLOADSKEY") && strcontains(minio_s3_bucket_policy.app["app-backups"].policy, "arn:aws:iam:::user/p1234567:APPACCESSKEY")
    error_message = "A bucket without its own key keeps the shared app key, and never gets another bucket's key."
  }

  assert {
    condition = jsonencode(output.app_bucket_principals) == jsonencode({
      "app-backups" = "arn:aws:iam:::user/p1234567:APPACCESSKEY"
      "app-uploads" = "arn:aws:iam:::user/p1234567:UPLOADSKEY"
    })
    error_message = "app_bucket_principals must name the principal each bucket's policy allows."
  }
}

run "buckets_with_their_own_keys_need_no_shared_principal" {
  command = plan

  variables {
    app_buckets = {
      "app-uploads" = { cors_origins = [], abort_uploads_days = 3, principal = "arn:aws:iam:::user/p1234567:UPLOADSKEY" }
    }
    app_principal = null
  }

  assert {
    condition     = strcontains(minio_s3_bucket_policy.app["app-uploads"].policy, "arn:aws:iam:::user/p1234567:UPLOADSKEY")
    error_message = "A bucket with its own key plans without app_principal."
  }
}

run "a_bucket_without_its_own_key_needs_the_shared_principal" {
  command = plan

  variables {
    app_buckets = {
      "app-uploads" = { cors_origins = [], abort_uploads_days = 3, principal = "arn:aws:iam:::user/p1234567:UPLOADSKEY" }
      "app-backups" = { cors_origins = [], abort_uploads_days = 3 }
    }
    app_principal = null
  }

  expect_failures = [minio_s3_bucket_policy.app]
}
