# Root-level checks of the Object Storage inputs. Every provider is mocked, and the
# kubeconfig path doesn't exist, so the apps module is not planned here.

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
  k3s_config_file              = "tests/fixtures/no-kubeconfig"
  cluster_name                 = "test-cluster"
  hcloud_location              = "hel1"
  enable_apps                  = true
  default_domain               = "example.test"
  issuer_email                 = "admin@example.test"
  cloud_flare_api_token        = "test-cloudflare-token"
}

run "nothing_is_created_by_default" {
  command = plan

  assert {
    condition     = length(module.object_storage) == 0 && length(terraform_data.object_storage_checks) == 0
    error_message = "Without bucket names there must be no Object Storage resources at all."
  }

  assert {
    condition     = output.object_storage_endpoint == null && output.website_upload_command == null
    error_message = "Object Storage outputs must be null when it isn't used."
  }
}

run "valid_settings_plan_the_buckets" {
  command = plan

  variables {
    object_storage_access_key     = "ADMINACCESSKEY"
    object_storage_secret_key     = "admin-secret"
    object_storage_app_access_key = "APPACCESSKEY"
    object_storage_app_secret_key = "app-secret"
    object_storage_app_project_id = "1234567"
    website_bucket                = "test-site"
    app_buckets                   = { "test-uploads" = { cors_origins = ["https://app.example.test"] } }
  }

  assert {
    condition     = length(module.object_storage) == 1 && jsonencode(module.object_storage[0].app_buckets) == jsonencode(["test-uploads"])
    error_message = "The object-storage module must be planned with the app bucket."
  }

  assert {
    condition     = output.object_storage_endpoint == "https://hel1.your-objectstorage.com"
    error_message = "Wrong endpoint."
  }

  assert {
    condition     = output.website_upload_command == "aws s3 sync ./public s3://test-site --endpoint-url https://hel1.your-objectstorage.com --region hel1"
    error_message = "Wrong website upload command."
  }
}

run "object_storage_location_overrides_hcloud_location" {
  command = plan

  variables {
    hcloud_location           = "ash"
    object_storage_location   = "fsn1"
    object_storage_access_key = "ADMINACCESSKEY"
    object_storage_secret_key = "admin-secret"
    website_bucket            = "test-site"
  }

  assert {
    condition     = output.object_storage_endpoint == "https://fsn1.your-objectstorage.com"
    error_message = "object_storage_location must win over hcloud_location."
  }
}

run "buckets_need_the_admin_key" {
  command = plan

  variables {
    website_bucket = "test-site"
  }

  expect_failures = [terraform_data.object_storage_checks]
}

run "app_buckets_need_the_app_key" {
  command = plan

  variables {
    object_storage_access_key = "ADMINACCESSKEY"
    object_storage_secret_key = "admin-secret"
    app_buckets               = { "test-uploads" = {} }
  }

  expect_failures = [terraform_data.object_storage_checks]
}

run "app_buckets_need_the_project_id" {
  command = plan

  variables {
    object_storage_access_key     = "ADMINACCESSKEY"
    object_storage_secret_key     = "admin-secret"
    object_storage_app_access_key = "APPACCESSKEY"
    object_storage_app_secret_key = "app-secret"
    app_buckets                   = { "test-uploads" = {} }
  }

  expect_failures = [terraform_data.object_storage_checks]
}

run "buckets_with_their_own_keys_need_no_shared_key" {
  command = plan

  variables {
    object_storage_access_key     = "ADMINACCESSKEY"
    object_storage_secret_key     = "admin-secret"
    object_storage_app_project_id = "1234567"
    app_buckets = {
      "test-uploads" = { access_key = "UPLOADSKEY" }
      "team-files"   = { access_key = "TEAMKEY" }
    }
    app_bucket_secret_keys = { "test-uploads" = "uploads-secret", "team-files" = "team-secret" }
  }

  assert {
    condition = jsonencode(module.object_storage[0].app_bucket_principals) == jsonencode({
      "team-files"   = "arn:aws:iam:::user/p1234567:TEAMKEY"
      "test-uploads" = "arn:aws:iam:::user/p1234567:UPLOADSKEY"
    })
    error_message = "Each bucket's policy must allow its own key, and the shared app key isn't needed."
  }
}

run "a_bucket_without_its_own_key_needs_the_shared_key" {
  command = plan

  variables {
    object_storage_access_key     = "ADMINACCESSKEY"
    object_storage_secret_key     = "admin-secret"
    object_storage_app_project_id = "1234567"
    app_buckets = {
      "test-uploads" = { access_key = "UPLOADSKEY" }
      "team-files"   = {}
    }
    app_bucket_secret_keys = { "test-uploads" = "uploads-secret" }
  }

  expect_failures = [terraform_data.object_storage_checks]
}

run "a_bucket_with_its_own_access_key_needs_its_secret_key" {
  command = plan

  variables {
    object_storage_access_key     = "ADMINACCESSKEY"
    object_storage_secret_key     = "admin-secret"
    object_storage_app_access_key = "APPACCESSKEY"
    object_storage_app_secret_key = "app-secret"
    object_storage_app_project_id = "1234567"
    app_buckets = {
      "test-uploads" = { access_key = "UPLOADSKEY" }
      "team-files"   = { access_key = "TEAMKEY" }
    }
    app_bucket_secret_keys = { "test-uploads" = "uploads-secret" }
  }

  expect_failures = [terraform_data.object_storage_checks]
}

run "secret_keys_need_a_bucket_with_an_access_key" {
  command = plan

  variables {
    object_storage_access_key     = "ADMINACCESSKEY"
    object_storage_secret_key     = "admin-secret"
    object_storage_app_access_key = "APPACCESSKEY"
    object_storage_app_secret_key = "app-secret"
    object_storage_app_project_id = "1234567"
    app_buckets                   = { "test-uploads" = {} }
    app_bucket_secret_keys        = { "test-uploads" = "uploads-secret" }
  }

  expect_failures = [terraform_data.object_storage_checks]
}

run "location_must_have_object_storage" {
  command = plan

  variables {
    hcloud_location           = "ash"
    object_storage_access_key = "ADMINACCESSKEY"
    object_storage_secret_key = "admin-secret"
    website_bucket            = "test-site"
  }

  expect_failures = [terraform_data.object_storage_checks]
}

run "website_needs_the_apps" {
  command = plan

  variables {
    enable_apps               = false
    object_storage_access_key = "ADMINACCESSKEY"
    object_storage_secret_key = "admin-secret"
    website_bucket            = "test-site"
  }

  expect_failures = [terraform_data.object_storage_checks]
}

run "a_bucket_cant_be_website_and_app_bucket" {
  command = plan

  variables {
    object_storage_access_key     = "ADMINACCESSKEY"
    object_storage_secret_key     = "admin-secret"
    object_storage_app_access_key = "APPACCESSKEY"
    object_storage_app_secret_key = "app-secret"
    object_storage_app_project_id = "1234567"
    website_bucket                = "test-site"
    app_buckets                   = { "test-site" = {} }
  }

  expect_failures = [terraform_data.object_storage_checks]
}

# The collision check's fallback for a missing website bucket must not equal a real name.
run "an_app_bucket_named_unset_is_fine_without_a_website_bucket" {
  command = plan

  variables {
    object_storage_access_key     = "ADMINACCESSKEY"
    object_storage_secret_key     = "admin-secret"
    object_storage_app_access_key = "APPACCESSKEY"
    object_storage_app_secret_key = "app-secret"
    object_storage_app_project_id = "1234567"
    website_bucket                = null
    app_buckets                   = { "unset" = {} }
  }

  assert {
    condition     = length(module.object_storage) == 1
    error_message = "An app bucket named unset must plan without a website bucket."
  }
}

run "rejects_unknown_locations" {
  command = plan

  variables {
    object_storage_location = "fra1"
  }

  expect_failures = [var.object_storage_location]
}

run "rejects_bucket_names_with_dots_or_capitals" {
  command = plan

  variables {
    website_bucket = "My.Site"
  }

  expect_failures = [var.website_bucket]
}

run "rejects_bad_app_bucket_names" {
  command = plan

  variables {
    app_buckets = { "bad_name" = {} }
  }

  expect_failures = [var.app_buckets]
}

run "rejects_namespaces_terraform_does_not_own" {
  command = plan

  variables {
    app_buckets = { "test-uploads" = { namespace = "kube-system" } }
  }

  expect_failures = [var.app_buckets]
}

run "rejects_invalid_namespace_names" {
  command = plan

  variables {
    app_buckets = { "test-uploads" = { namespace = "Bad_NS" } }
  }

  expect_failures = [var.app_buckets]
}

run "rejects_abort_days_below_one" {
  command = plan

  variables {
    app_buckets = { "test-uploads" = { abort_uploads_days = 0 } }
  }

  expect_failures = [var.app_buckets]
}

run "project_id_is_numeric" {
  command = plan

  variables {
    object_storage_app_project_id = "my-project"
  }

  expect_failures = [var.object_storage_app_project_id]
}
