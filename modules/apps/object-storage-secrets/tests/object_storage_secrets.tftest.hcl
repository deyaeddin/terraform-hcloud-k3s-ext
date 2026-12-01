mock_provider "kubernetes" {}

variables {
  buckets            = { "app-uploads" = "apps", "team-files" = "team" }
  existing_namespace = "apps"
  endpoint           = "https://hel1.your-objectstorage.com"
  region             = "hel1"
  access_key         = "APPACCESSKEY"
  secret_key         = "app-secret"
}

run "one_secret_per_bucket" {
  command = plan

  assert {
    condition     = jsonencode(output.secrets) == jsonencode({ "app-uploads" = "apps/app-uploads-s3", "team-files" = "team/team-files-s3" })
    error_message = "Each app bucket gets <bucket>-s3 in its namespace."
  }

  assert {
    condition = nonsensitive(
      kubernetes_secret_v1.bucket["app-uploads"].data["AWS_ACCESS_KEY_ID"] == "APPACCESSKEY" &&
      kubernetes_secret_v1.bucket["app-uploads"].data["AWS_SECRET_ACCESS_KEY"] == "app-secret" &&
      kubernetes_secret_v1.bucket["app-uploads"].data["AWS_ENDPOINT_URL_S3"] == "https://hel1.your-objectstorage.com" &&
      kubernetes_secret_v1.bucket["app-uploads"].data["AWS_REGION"] == "hel1" &&
      kubernetes_secret_v1.bucket["app-uploads"].data["AWS_DEFAULT_REGION"] == "hel1" &&
      kubernetes_secret_v1.bucket["app-uploads"].data["S3_BUCKET"] == "app-uploads" &&
      kubernetes_secret_v1.bucket["app-uploads"].data["AWS_REQUEST_CHECKSUM_CALCULATION"] == "when_required" &&
      kubernetes_secret_v1.bucket["app-uploads"].data["AWS_RESPONSE_CHECKSUM_VALIDATION"] == "when_required"
    )
    error_message = "The Secret must hold the app key and the standard AWS settings."
  }
}

run "creates_only_namespaces_that_dont_exist" {
  command = plan

  assert {
    condition     = jsonencode(keys(kubernetes_namespace_v1.bucket)) == jsonencode(["team"])
    error_message = "Only namespaces other than the existing one are created."
  }
}

run "a_bucket_with_its_own_key_gets_that_key" {
  command = plan

  variables {
    bucket_access_keys = { "team-files" = "TEAMACCESSKEY" }
    bucket_secret_keys = { "team-files" = "team-secret" }
  }

  assert {
    condition = nonsensitive(
      kubernetes_secret_v1.bucket["team-files"].data["AWS_ACCESS_KEY_ID"] == "TEAMACCESSKEY" &&
      kubernetes_secret_v1.bucket["team-files"].data["AWS_SECRET_ACCESS_KEY"] == "team-secret" &&
      kubernetes_secret_v1.bucket["team-files"].data["S3_BUCKET"] == "team-files"
    )
    error_message = "A bucket with its own key gets that key in its Secret."
  }

  assert {
    condition = nonsensitive(
      kubernetes_secret_v1.bucket["app-uploads"].data["AWS_ACCESS_KEY_ID"] == "APPACCESSKEY" &&
      kubernetes_secret_v1.bucket["app-uploads"].data["AWS_SECRET_ACCESS_KEY"] == "app-secret"
    )
    error_message = "A bucket without its own key keeps the shared app key."
  }

  assert {
    condition     = jsonencode(output.access_keys) == jsonencode({ "app-uploads" = "APPACCESSKEY", "team-files" = "TEAMACCESSKEY" })
    error_message = "access_keys must name the access key in each bucket's Secret."
  }
}

run "buckets_with_their_own_keys_need_no_shared_key" {
  command = plan

  variables {
    buckets            = { "team-files" = "team" }
    access_key         = null
    secret_key         = null
    bucket_access_keys = { "team-files" = "TEAMACCESSKEY" }
    bucket_secret_keys = { "team-files" = "team-secret" }
  }

  assert {
    condition     = nonsensitive(kubernetes_secret_v1.bucket["team-files"].data["AWS_ACCESS_KEY_ID"] == "TEAMACCESSKEY")
    error_message = "A bucket with its own key plans without the shared key."
  }
}

run "a_bucket_with_its_own_access_key_needs_its_secret_key" {
  command = plan

  variables {
    bucket_access_keys = { "team-files" = "TEAMACCESSKEY" }
  }

  expect_failures = [kubernetes_secret_v1.bucket]
}

run "a_bucket_without_its_own_key_needs_the_shared_key" {
  command = plan

  variables {
    access_key         = null
    secret_key         = null
    bucket_access_keys = { "team-files" = "TEAMACCESSKEY" }
    bucket_secret_keys = { "team-files" = "team-secret" }
  }

  expect_failures = [kubernetes_secret_v1.bucket]
}
