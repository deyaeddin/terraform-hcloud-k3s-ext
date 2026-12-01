# The apps module is planned here (the fixture kubeconfig has this cluster's context), so
# these runs check how the root hands Object Storage settings to the apps.

mock_provider "hcloud" {}
mock_provider "random" {}
mock_provider "local" {}
mock_provider "helm" {}
mock_provider "kubernetes" {}
mock_provider "minio" {}

variables {
  hcloud_token                 = "test-token"
  hcloud_masters_extra_scripts = []
  hcloud_node_extra_scripts    = []
  public_key_path              = "tests/fixtures/id_test.pub"
  private_key_path             = "tests/fixtures/id_test"
  k3s_config_file              = "tests/fixtures/kubeconfig.yaml"
  cluster_name                 = "test-cluster"
  hcloud_location              = "hel1"
  enable_apps                  = true
  default_domain               = "example.test"
  issuer_email                 = "admin@example.test"
  cloud_flare_api_token        = "test-cloudflare-token"
}

run "no_secrets_without_app_buckets" {
  command = plan

  assert {
    condition     = length(module.apps) == 1 && jsonencode(output.app_bucket_secrets) == jsonencode({})
    error_message = "The apps are planned and there are no bucket Secrets."
  }
}

run "app_buckets_get_secrets_in_their_namespaces" {
  command = plan

  variables {
    object_storage_access_key     = "ADMINACCESSKEY"
    object_storage_secret_key     = "admin-secret"
    object_storage_app_access_key = "APPACCESSKEY"
    object_storage_app_secret_key = "app-secret"
    object_storage_app_project_id = "1234567"
    website_bucket                = "test-site"
    app_buckets = {
      "test-uploads" = {}
      "team-files"   = { namespace = "team" }
    }
  }

  assert {
    condition     = jsonencode(output.app_bucket_secrets) == jsonencode({ "team-files" = "team/team-files-s3", "test-uploads" = "apps/test-uploads-s3" })
    error_message = "Secrets go to default_namespace unless a bucket names its own namespace."
  }
}
