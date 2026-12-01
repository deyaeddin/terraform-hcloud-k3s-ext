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

run "a_bucket_with_its_own_key_gets_it_in_its_policy_and_secret" {
  command = plan

  variables {
    object_storage_access_key     = "ADMINACCESSKEY"
    object_storage_secret_key     = "admin-secret"
    object_storage_app_access_key = "APPACCESSKEY"
    object_storage_app_secret_key = "app-secret"
    object_storage_app_project_id = "1234567"
    app_buckets = {
      "test-uploads" = {}
      "team-files"   = { namespace = "team", access_key = "TEAMKEY" }
    }
    app_bucket_secret_keys = { "team-files" = "team-secret" }
  }

  assert {
    condition = jsonencode(module.object_storage[0].app_bucket_principals) == jsonencode({
      "team-files"   = "arn:aws:iam:::user/p1234567:TEAMKEY"
      "test-uploads" = "arn:aws:iam:::user/p1234567:APPACCESSKEY"
    })
    error_message = "team-files' policy must allow only its own key; test-uploads keeps the shared app key."
  }

  assert {
    condition     = jsonencode(module.apps[0].object_storage_secret_access_keys) == jsonencode({ "team-files" = "TEAMKEY", "test-uploads" = "APPACCESSKEY" })
    error_message = "team-files' Secret must hold its own key; test-uploads' Secret keeps the shared app key."
  }
}

run "every_bucket_with_its_own_key_needs_no_shared_key" {
  command = plan

  variables {
    object_storage_access_key     = "ADMINACCESSKEY"
    object_storage_secret_key     = "admin-secret"
    object_storage_app_project_id = "1234567"
    app_buckets = {
      "test-uploads" = { access_key = "UPLOADSKEY" }
    }
    app_bucket_secret_keys = { "test-uploads" = "uploads-secret" }
  }

  assert {
    condition     = jsonencode(module.apps[0].object_storage_secret_access_keys) == jsonencode({ "test-uploads" = "UPLOADSKEY" })
    error_message = "The Secret holds the bucket's own key when no shared app key is set."
  }
}
