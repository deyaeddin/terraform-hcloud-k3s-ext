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
