# Object Storage buckets and bucket-backed website: implementation plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task by task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Optional Hetzner Object Storage for the module:
- a public website bucket, served by the default backend running as a caching nginx proxy;
- private app buckets that pods reach through per-bucket Secrets holding a least-privilege app key.

**Architecture:**
- **New `modules/object-storage`:** creates the buckets, policies, CORS and lifecycle rules with the `aminueza/minio` provider. It is called from the root, so buckets exist after the first apply.
- **Apps module, which needs the kubeconfig:**
  - the default backend gains a "website mode": a ConfigMap-rendered nginx proxy config, 2 replicas and local health checks;
  - a new `object-storage-secrets` module writes one Secret per app bucket.
- **Root:** checks that span several inputs are preconditions on a `terraform_data` that only exists while Object Storage is used.

**Tech stack:**
- Terraform ≥ 1.8 (local: 1.17.2) with `terraform test` and mock providers;
- `aminueza/minio` ~> 3.48 with `s3_compat_mode`;
- `hashicorp/kubernetes`;
- nginx 1.30 (`nginxinc/nginx-unprivileged:1.30.6-alpine`);
- Docker, for the proxy behaviour test.

**Spec:** `docs/superpowers/specs/2026-12-01-object-storage-design.md`. Read it before starting a task.

**Refinements to the spec's file table:**
- The root's Object Storage locals, checks and module call live in a new root file `object_storage.tf` instead of being spread over `main.tf` and `providers.tf`. `providers.tf` only gains the `provider "minio"` block, and `main.tf` only gains the new `module "apps"` arguments.
- The nginx template takes a `cache_valid` value (`"1m"` in the module, `"2s"` in the Docker test), so the outage test doesn't have to wait a minute.

## Global constraints

- **Terraform 1.8 minimum:** must keep working on Terraform `>= 1.8.0`. No cross-variable references inside `validation` blocks; use preconditions. Conditions must not rely on `||` / `&&` short-circuiting around function calls; wrap nullable values in `coalesce(...)` instead.
- **Provider pins:** `minio` is `version = "~> 3.48"` in the root and `">= 3.48.0"` in child modules. The provider is always configured with `s3_compat_mode = true`.
- **Locations:** Object Storage locations are `fsn1`, `nbg1`, `hel1`. The endpoint is `https://<location>.your-objectstorage.com`, and a bucket host is `<bucket>.<location>.your-objectstorage.com`.
- **Bucket names:** match `^[a-z0-9][a-z0-9-]{1,61}[a-z0-9]$` (no dots).
- **No change when unused:** with none of the new inputs set, the plan of an existing cluster must show **no changes**. No new resources, and no changed attributes on the default backend.
- **Admin key:** never written into the cluster. Secret keys are `sensitive`; access key IDs are not.
- **Default backend:** keeps image `docker.io/nginxinc/nginx-unprivileged:1.30.6-alpine`, runs as non-root, drops ALL capabilities, and uses `RuntimeDefault` seccomp.
- **Nothing private committed:** never commit a `cloud`/`backend` block, credentials, or a tfvars file holding keys. Real keys go only into `TF_VAR_*` / `AWS_*` environment variables.
- **Leave `make test` alone:** it runs ShellSpec. New targets are `tf-test` and `proxy-test`.
- **Comments:** short and plain, saying why, like the existing code.
- **Commits:** conventional style (`feat:`, `test:`, `docs:`), each message ending with the line `Co-Authored-By: Claude Opus 5.5 <noreply@anthropic.com>`. Work on branch `feat/object-storage`.

## File structure

| File | Responsibility |
|---|---|
| `modules/object-storage/{versions,variables,main,outputs}.tf` | Buckets, bucket policies, CORS, lifecycle rules (minio provider) |
| `modules/object-storage/tests/object_storage.tftest.hcl` | Mocked tests for the above |
| `object_storage.tf` (root) | Locals, `terraform_data.object_storage_checks`, `module "object_storage"` |
| `providers.tf`, `versions.tf`, `variables.tf`, `outputs.tf`, `main.tf` (root) | Provider, version pin, inputs, outputs, `module "apps"` arguments |
| `tests/object_storage_inputs.tftest.hcl`, `tests/object_storage_wiring.tftest.hcl`, `tests/fixtures/*` | Root tests with every provider mocked |
| `modules/apps/default-backend/templates/default.conf.tpl` | The nginx proxy config template |
| `modules/apps/default-backend/tests/proxy/*` | Docker test of the proxy config against a fake bucket |
| `modules/apps/default-backend/{main,variables,outputs}.tf` | Website mode for the deployment, ConfigMap, `namespace` output |
| `modules/apps/default-backend/tests/default_backend.tftest.hcl` | Mocked tests of both modes |
| `modules/apps/object-storage-secrets/{versions,variables,main,outputs}.tf` + `tests/` | Namespaces and one Secret per app bucket |
| `modules/apps/{main,variables,outputs}.tf` | Pass the new settings through; output the Secrets |
| `Makefile`, `.gitignore` | `tf-test` and `proxy-test` targets; ignore module lock files |
| `README.md`, `example/main.tf`, `values.auto.tfvars` | Docs and commented examples |

---

### Task 1: `modules/object-storage`: buckets, policies, CORS, lifecycle

**Files:**
- Create: `modules/object-storage/versions.tf`, `modules/object-storage/variables.tf`, `modules/object-storage/main.tf`, `modules/object-storage/outputs.tf`
- Create: `modules/object-storage/tests/object_storage.tftest.hcl`
- Modify: `.gitignore` (append), `Makefile` (append `tf-test`)

**Interfaces:**
- Consumes: nothing.
- Produces: module inputs `location` (string), `website_bucket` (string, nullable), `app_buckets` (`map(object({ cors_origins = list(string), abort_uploads_days = number }))`), `app_principal` (string, nullable), `force_destroy` (bool). Outputs:
  - `endpoint` (string, `https://<location>.your-objectstorage.com`);
  - `website_bucket_host` (string or null);
  - `app_buckets` (list of bucket names).
- Resources: `minio_s3_bucket.website[0]`, `minio_s3_bucket_policy.website[0]`, `minio_s3_bucket_lifecycle.website[0]`, `minio_s3_bucket.app["<name>"]`, `minio_s3_bucket_policy.app["<name>"]`, `minio_s3_bucket_cors.app["<name>"]` (only buckets with origins), `minio_s3_bucket_lifecycle.app["<name>"]`.

- [ ] **Step 1: Write the failing test**

Create `modules/object-storage/tests/object_storage.tftest.hcl`:

```hcl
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
    condition = minio_s3_bucket_policy.app["app-uploads"].policy == jsonencode({
      Version = "2012-10-17"
      Statement = [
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
    })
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
```

- [ ] **Step 2: Run the test to verify that it fails**

Run: `terraform -chdir=modules/object-storage init -input=false -backend=false && terraform -chdir=modules/object-storage test`

Expected: `init` may fail with "no required_providers" warnings or succeed with nothing to install. `test` FAILS with errors such as `Reference to undeclared resource` / `An input variable with the name "location" has not been declared`.

- [ ] **Step 3: Write the module**

`modules/object-storage/versions.tf`:

```hcl
terraform {
  required_providers {
    minio = {
      source  = "aminueza/minio"
      version = ">= 3.48.0"
    }
  }
  required_version = ">= 1.8.0"
}
```

`modules/object-storage/variables.tf`:

```hcl
variable "location" {
  description = "Object Storage location: fsn1, nbg1 or hel1"
  type        = string
}

variable "website_bucket" {
  description = "Public bucket whose files the default backend serves, or null"
  type        = string
  default     = null
}

variable "app_buckets" {
  description = "Private buckets for apps: name => origins allowed to upload from browsers, and days after which unfinished multipart uploads are deleted"
  type = map(object({
    cors_origins       = list(string)
    abort_uploads_days = number
  }))
  default = {}
}

variable "app_principal" {
  description = "Bucket policy principal of the app key, arn:aws:iam:::user/p<project_id>:<access_key>. Required with app_buckets"
  type        = string
  default     = null
}

variable "force_destroy" {
  description = "Let terraform destroy delete buckets that still hold files"
  type        = bool
  default     = false
}
```

`modules/object-storage/main.tf`:

```hcl
# Hetzner Object Storage buckets. Every key in the cluster's project (the admin key) can use
# all of them; the app key comes from another project, so it can only do what the app
# bucket policies below allow.

locals {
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

# App buckets: private; the app key may read, write and delete files and run multipart
# uploads, but not change the bucket, its policy or its rules.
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
        Principal = { AWS = [var.app_principal] }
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
        Principal = { AWS = [var.app_principal] }
        Action    = ["s3:ListBucket", "s3:ListBucketMultipartUploads", "s3:GetBucketLocation"]
        Resource  = ["arn:aws:s3:::${each.key}"]
      },
    ]
  })

  lifecycle {
    precondition {
      condition     = var.app_principal != null
      error_message = "app_principal is required for app buckets."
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
```

`modules/object-storage/outputs.tf`:

```hcl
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
```

Append to `.gitignore`:

```
# Lock files that terraform init writes in module folders for `terraform test`; only the
# root lock file is used
modules/**/.terraform.lock.hcl
```

Append to `Makefile`:

```make

.PHONY: tf-test
tf-test: ## Runs terraform test in every module that has tests, then in the root (providers are mocked)
	@set -e; for dir in $$(find modules -path '*/tests/*.tftest.hcl' -exec dirname {} \; | xargs -n1 dirname | sort -u); do \
		echo "== $$dir"; \
		terraform -chdir=$$dir init -input=false -backend=false >/dev/null; \
		terraform -chdir=$$dir test; \
	done
	@echo "== ."; terraform test
```

- [ ] **Step 4: Run the test to verify that it passes**

Run: `terraform -chdir=modules/object-storage init -input=false -backend=false && terraform -chdir=modules/object-storage test`

Expected: `Success! 6 passed, 0 failed.`

If an `abort_incomplete_multipart_upload` assertion errors because the rule's nested block is unknown at plan time, change that run to `command = apply`. Mock apply keeps configured values, so the assertion still checks what we set.

Then run: `terraform fmt -check -recursive modules/object-storage`. Expected: no output.

- [ ] **Step 5: Commit**

```bash
git add modules/object-storage .gitignore Makefile
git commit -m "feat: add object-storage module for website and app buckets" -m "Co-Authored-By: Claude Opus 5.5 <noreply@anthropic.com>"
```

---

### Task 2: Root inputs, checks, provider and outputs

**Files:**
- Modify: `versions.tf` (add `minio`), `providers.tf` (add `provider "minio"`), `variables.tf` (append), `outputs.tf` (append two outputs), `.terraform.lock.hcl` (generated)
- Create: `object_storage.tf`, `tests/object_storage_inputs.tftest.hcl`, `tests/fixtures/id_test.pub`

**Interfaces:**
- Consumes: `module "object_storage"` from Task 1 (inputs and outputs above).
- Produces:
  - **Root variables:** `object_storage_location`, `object_storage_access_key`, `object_storage_secret_key`, `object_storage_app_access_key`, `object_storage_app_secret_key`, `object_storage_app_project_id`, `website_bucket`, `website_spa`, `app_buckets` (`map(object({ namespace = optional(string), cors_origins = optional(list(string), []), abort_uploads_days = optional(number, 3) }))`), `object_storage_force_destroy`.
  - **Root locals used by Task 5:**
    - `local.object_storage_location`;
    - `local.object_storage_enabled`;
    - `local.object_storage_endpoint`;
    - `local.app_bucket_namespaces` (`map(string)`, bucket → namespace).
  - **Outputs:** `object_storage_endpoint`, `website_upload_command`.

- [ ] **Step 1: Write the failing test**

Create `tests/fixtures/id_test.pub` (any one-line public key; it is only read by `file()` and sent to the mocked hcloud provider):

```
ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAIGZha2UtdGVzdC1rZXktZm9yLXRlcnJhZm9ybS10ZXN0cw test@example
```

Create `tests/object_storage_inputs.tftest.hcl`:

```hcl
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
```

- [ ] **Step 2: Run the test to verify that it fails**

Run: `terraform test -filter=tests/object_storage_inputs.tftest.hcl`

Expected: FAIL with `Reference to undeclared resource "terraform_data" "object_storage_checks"` or undeclared input variables. The repository uses HCP Terraform for state (`cloud_override.tf`, gitignored); `terraform test` runs locally with its own in-memory state and does not touch the workspace.

- [ ] **Step 3: Add the provider pin and install it**

In `versions.tf`, add inside `required_providers` after `kubernetes`:

```hcl
    minio = {
      source  = "aminueza/minio"
      version = "~> 3.48"
    }
```

Run:

```bash
terraform init -input=false
terraform providers lock -platform=darwin_arm64 -platform=darwin_amd64 -platform=linux_amd64 -platform=linux_arm64 registry.terraform.io/aminueza/minio
```

Expected: `aminueza/minio v3.48.x` is installed and `.terraform.lock.hcl` gains its block. `terraform init` connects to HCP Terraform with the existing `terraform login` token; that's expected.

- [ ] **Step 4: Add the provider block**

Append to `providers.tf`:

```hcl

# Hetzner Object Storage speaks S3, and the hcloud provider can't manage it. With
# s3_compat_mode the provider skips its MinIO-only server probe, so it doesn't contact
# Hetzner unless there are buckets to manage, and the placeholders below are never sent.
provider "minio" {
  minio_server   = "${local.object_storage_location}.your-objectstorage.com"
  minio_region   = local.object_storage_location
  minio_ssl      = true
  minio_user     = coalesce(var.object_storage_access_key, "unused")
  minio_password = coalesce(var.object_storage_secret_key, "unused")
  s3_compat_mode = true
}
```

- [ ] **Step 5: Add the variables**

Append to `variables.tf`:

```hcl

// ----------------------------------------------------------------------------
// Object Storage (optional; nothing is created until a bucket is named)
// ----------------------------------------------------------------------------

variable "object_storage_location" {
  description = "Hetzner Object Storage location: fsn1, nbg1 or hel1. Defaults to hcloud_location"
  type        = string
  default     = null
  validation {
    condition     = contains(["fsn1", "nbg1", "hel1"], coalesce(var.object_storage_location, "hel1"))
    error_message = "object_storage_location must be fsn1, nbg1 or hel1."
  }
}

variable "object_storage_access_key" {
  description = "Access key of an S3 key from the cluster's Hetzner project. Terraform creates the buckets with it, and you publish the website with it. Never stored in the cluster. Required with website_bucket or app_buckets"
  type        = string
  default     = null
}

variable "object_storage_secret_key" {
  description = "Secret key of object_storage_access_key"
  type        = string
  sensitive   = true
  default     = null
}

variable "object_storage_app_access_key" {
  description = "Access key of an S3 key from a second, empty Hetzner project. Pods get it through the app bucket Secrets, and the bucket policies allow it only object access on the app buckets. Required with app_buckets"
  type        = string
  default     = null
}

variable "object_storage_app_secret_key" {
  description = "Secret key of object_storage_app_access_key"
  type        = string
  sensitive   = true
  default     = null
}

variable "object_storage_app_project_id" {
  description = "ID of the Hetzner project that holds the app key: the number in https://console.hetzner.com/projects/<id>/... Required with app_buckets"
  type        = string
  default     = null
  validation {
    condition     = can(regex("^[0-9]+$", coalesce(var.object_storage_app_project_id, "0")))
    error_message = "object_storage_app_project_id must be the project's numeric ID."
  }
}

variable "website_bucket" {
  description = "Public bucket whose files the default backend serves on default_domain, through a caching proxy. Bucket names are unique across all of Hetzner. null keeps the plain nginx page. Needs enable_apps"
  type        = string
  default     = null
  validation {
    condition     = can(regex("^[a-z0-9][a-z0-9-]{1,61}[a-z0-9]$", coalesce(var.website_bucket, "unset")))
    error_message = "website_bucket must be 3-63 lowercase letters, digits and hyphens (no dots), starting and ending with a letter or digit."
  }
}

variable "website_spa" {
  description = "For single-page apps: missing paths serve /index.html with status 200 instead of 404.html with status 404"
  type        = bool
  default     = false
}

variable "app_buckets" {
  description = "Private buckets for apps, keyed by bucket name. Each gets a Secret <bucket>-s3 with the app key in namespace (default: default_namespace; any other namespace is created and deleted with the cluster). cors_origins lets browsers upload from those origins; unfinished multipart uploads are deleted after abort_uploads_days"
  type = map(object({
    namespace          = optional(string)
    cors_origins       = optional(list(string), [])
    abort_uploads_days = optional(number, 3)
  }))
  default = {}

  validation {
    condition     = alltrue([for name in keys(var.app_buckets) : can(regex("^[a-z0-9][a-z0-9-]{1,61}[a-z0-9]$", name))])
    error_message = "App bucket names must be 3-63 lowercase letters, digits and hyphens (no dots), starting and ending with a letter or digit."
  }

  validation {
    condition     = alltrue([for b in values(var.app_buckets) : b.abort_uploads_days >= 1])
    error_message = "abort_uploads_days must be at least 1."
  }

  validation {
    condition = alltrue([for b in values(var.app_buckets) :
      !contains(["default", "kube-system", "kube-public", "kube-node-lease", "cert-manager", "external-dns"], coalesce(b.namespace, "unset"))
    ])
    error_message = "An app bucket's namespace is created and deleted by Terraform, so it can't be default, a kube-* namespace, cert-manager or external-dns."
  }
}

variable "object_storage_force_destroy" {
  description = "Let terraform destroy delete Object Storage buckets that still hold files. With false, destroy stops at a bucket that isn't empty"
  type        = bool
  default     = false
}
```

- [ ] **Step 6: Add `object_storage.tf`**

Create `object_storage.tf`:

```hcl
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
```

- [ ] **Step 7: Add the outputs**

Append to `outputs.tf`:

```hcl

output "object_storage_endpoint" {
  description = "S3 endpoint of the Object Storage location, or null when no bucket is configured"
  value       = local.object_storage_enabled ? local.object_storage_endpoint : null
}

output "website_upload_command" {
  description = "Publishes ./public to the website bucket. Run it with the admin key in AWS_ACCESS_KEY_ID and AWS_SECRET_ACCESS_KEY"
  value       = var.website_bucket == null ? null : "aws s3 sync ./public s3://${var.website_bucket} --endpoint-url ${local.object_storage_endpoint} --region ${local.object_storage_location}"
}
```

- [ ] **Step 8: Run the tests to verify that they pass**

Run: `terraform test -filter=tests/object_storage_inputs.tftest.hcl`

Expected: `Success! 14 passed, 0 failed.`

Then run: `terraform validate && terraform fmt -check -recursive`

Expected: `Success! The configuration is valid.` and no fmt output.

- [ ] **Step 9: Commit**

```bash
git add versions.tf providers.tf variables.tf outputs.tf object_storage.tf .terraform.lock.hcl tests/object_storage_inputs.tftest.hcl tests/fixtures/id_test.pub
git commit -m "feat: add Object Storage inputs, checks and the minio provider" -m "Co-Authored-By: Claude Opus 5.5 <noreply@anthropic.com>"
```

---

### Task 3: The nginx proxy template, tested in Docker

**Files:**
- Create: `modules/apps/default-backend/templates/default.conf.tpl`
- Create: `modules/apps/default-backend/tests/proxy/run.sh` (executable), `modules/apps/default-backend/tests/proxy/fake-bucket.conf`, `modules/apps/default-backend/tests/proxy/render/main.tf`
- Create site fixtures under `modules/apps/default-backend/tests/proxy/site/`: `index.html`, `404.html`, `app.js`, `docs/index.html`, `about/index.html`, `my file.html`
- Modify: `Makefile` (append `proxy-test`)

**Interfaces:**
- Consumes: nothing.
- Produces: template `templates/default.conf.tpl` taking exactly these `templatefile` variables:
  - `domain` (string);
  - `upstream_host` (string);
  - `upstream_port` (number);
  - `upstream_tls` (bool);
  - `bucket_host` (string);
  - `spa` (bool);
  - `cache_valid` (string, e.g. `"1m"`);
  - `resolver` (string; the module passes the literal `${NGINX_LOCAL_RESOLVERS}`).

  It listens on 8080 (site and `healthy.<domain>`) and 8081 (`/healthz`).

- [ ] **Step 1: Write the fixtures and the failing test**

Site fixtures, each one line of text with a trailing newline:

| File | Content |
|---|---|
| `site/index.html` | `home` |
| `site/404.html` | `custom 404` |
| `site/docs/index.html` | `docs` |
| `site/about/index.html` | `about` |
| `site/my file.html` | `spaced` |
| `site/app.js` | `console.log("served through the default backend's caching proxy");` |

`modules/apps/default-backend/tests/proxy/fake-bucket.conf`:

```nginx
# A stand-in for a public Hetzner bucket. It serves /site by path and answers 403 for a
# missing key, as a bucket does for anonymous requests it doesn't let list. It sends
# S3-style headers, and refuses requests a real bucket would treat as API calls or
# signed requests. It echoes the URI it received so the test can check the proxy.
server {
    listen 8080;
    root /site;

    add_header x-amz-request-id fake-request-id always;
    add_header x-amz-id-2 fake-id-2 always;
    add_header X-Upstream-Uri $request_uri always;

    location / {
        if ($host != "site.bucket.test") {
            return 400;
        }
        if ($http_authorization) {
            return 400;
        }
        if ($args) {
            return 400;
        }
        try_files $uri =403;
    }
}
```

`modules/apps/default-backend/tests/proxy/render/main.tf`:

```hcl
# Renders the default backend's nginx template with the values the proxy test uses: a
# plain-HTTP fake bucket instead of Hetzner, and a 2-second cache lifetime.
variable "spa" {
  type    = bool
  default = false
}

output "config" {
  value = templatefile("${path.module}/../../../templates/default.conf.tpl", {
    domain        = "example.test"
    upstream_host = "fake-bucket"
    upstream_port = 8080
    upstream_tls  = false
    bucket_host   = "site.bucket.test"
    spa           = var.spa
    cache_valid   = "2s"
    resolver      = "$${NGINX_LOCAL_RESOLVERS}"
  })
}
```

`modules/apps/default-backend/tests/proxy/run.sh` (then `chmod +x` it):

```bash
#!/usr/bin/env bash
# Runs the default backend's nginx proxy config in Docker in front of a fake bucket and
# checks its behaviour with curl. Needs docker, terraform and curl.
#   modules/apps/default-backend/tests/proxy/run.sh            missing paths -> 404.html
#   SPA=true modules/apps/default-backend/tests/proxy/run.sh   missing paths -> index.html
set -euo pipefail

here="$(cd "$(dirname "$0")" && pwd)"
image="${IMAGE:-docker.io/nginxinc/nginx-unprivileged:1.30.6-alpine}"
spa="${SPA:-false}"
name="default-backend-proxy-test-$$"
work="$(mktemp -d)"

cleanup() {
  docker rm -f "$name-bucket" "$name-proxy" >/dev/null 2>&1 || true
  docker network rm "$name" >/dev/null 2>&1 || true
  rm -rf "$work" "$here/render/terraform.tfstate" "$here/render/terraform.tfstate.backup"
}
trap cleanup EXIT

# Render the template the way the module does, pointed at the fake bucket.
terraform -chdir="$here/render" init -input=false >/dev/null
terraform -chdir="$here/render" apply -input=false -auto-approve -var "spa=$spa" >/dev/null
terraform -chdir="$here/render" output -raw config >"$work/default.conf.template"
chmod 644 "$work/default.conf.template"

docker network create "$name" >/dev/null
docker run -d --name "$name-bucket" --network "$name" --network-alias fake-bucket \
  -v "$here/fake-bucket.conf:/etc/nginx/conf.d/default.conf:ro" \
  -v "$here/site:/site:ro" \
  "$image" >/dev/null

# Started like the pod: the image's entrypoint renders the template and fills in the
# resolver from /etc/resolv.conf; non-root and without capabilities.
docker run -d --name "$name-proxy" --network "$name" \
  --user 101 --cap-drop ALL --security-opt no-new-privileges \
  -e NGINX_ENTRYPOINT_LOCAL_RESOLVERS=1 \
  -e 'NGINX_ENVSUBST_FILTER=^NGINX_LOCAL_RESOLVERS$' \
  -v "$work/default.conf.template:/etc/nginx/templates/default.conf.template:ro" \
  -p 127.0.0.1::8080 -p 127.0.0.1::8081 \
  "$image" >/dev/null

web="$(docker port "$name-proxy" 8080/tcp | head -n1)"
health="$(docker port "$name-proxy" 8081/tcp | head -n1)"

ready=""
for _ in $(seq 1 40); do
  if curl -fs "http://$health/healthz" >/dev/null 2>&1; then
    ready=1
    break
  fi
  sleep 0.25
done
if [ -z "$ready" ]; then
  echo "The proxy did not start:"
  docker logs "$name-proxy" 2>&1 | tail -n 30
  exit 1
fi

failures=0
expect() { # description, expected, actual
  if [ "$2" = "$3" ]; then
    echo "ok    $1"
  else
    echo "FAIL  $1: expected '$2', got '$3'"
    failures=$((failures + 1))
  fi
}
site() { curl -s -H "Host: example.test" "$@"; }
code() { curl -s -o /dev/null -w '%{http_code}' -H "Host: example.test" "$@"; }
header() { # header name, curl arguments; prints the response header's value
  local want
  want="$(printf '%s' "$1" | tr '[:upper:]' '[:lower:]')"
  shift
  curl -s -o /dev/null -D - -H "Host: example.test" "$@" | tr -d '\r' |
    awk -F': ' -v want="$want" 'tolower($1) == want { print $2; exit }'
}

expect "the resolver comes from /etc/resolv.conf" "1" \
  "$(docker exec "$name-proxy" grep -c '^resolver 127.0.0.11 ' /etc/nginx/conf.d/default.conf || true)"
expect "the image has the CA bundle for the bucket's TLS" "yes" \
  "$(docker exec "$name-proxy" sh -c 'test -s /etc/ssl/certs/ca-certificates.crt && echo yes || echo no')"
expect "the health port answers locally" "200" "$(curl -s -o /dev/null -w '%{http_code}' "http://$health/healthz")"
expect "healthy.<domain> answers locally" "ok" "$(curl -s -H 'Host: healthy.example.test' "http://$web/")"

expect "/ serves index.html" "home" "$(site "http://$web/")"
expect "a first request is a cache miss" "MISS" "$(header X-Cache-Status "http://$web/docs/")"
expect "a second request is a cache hit" "HIT" "$(header X-Cache-Status "http://$web/docs/")"
expect "/docs/ serves docs/index.html" "docs" "$(site "http://$web/docs/")"
expect "/about falls back to about/index.html" "about" "$(site "http://$web/about")"
expect "percent-encoded paths reach the bucket unchanged" "/my%20file.html" "$(header X-Upstream-Uri "http://$web/my%20file.html")"
expect "percent-encoded paths are served" "spaced" "$(site "http://$web/my%20file.html")"
expect "query strings never reach the bucket" "home" "$(site "http://$web/?list-type=2")"
expect "query strings are not part of the cache key (1/2)" "MISS" "$(header X-Cache-Status "http://$web/app.js?v=1")"
expect "query strings are not part of the cache key (2/2)" "HIT" "$(header X-Cache-Status "http://$web/app.js?v=2")"
expect "the visitor's Authorization header is not passed on" "200" "$(code -H 'Authorization: AWS4-HMAC-SHA256 fake' "http://$web/")"
expect "POST is refused" "405" "$(code -X POST "http://$web/")"
expect "S3 headers are hidden" "" "$(header x-amz-request-id "http://$web/")"
expect "text is gzip-compressed" "gzip" "$(header Content-Encoding -H 'Accept-Encoding: gzip' "http://$web/app.js")"

if [ "$spa" = "true" ]; then
  expect "SPA: a missing path serves index.html" "home" "$(site "http://$web/settings/profile")"
  expect "SPA: ... with status 200" "200" "$(code "http://$web/settings/profile")"
else
  expect "a missing path serves 404.html" "custom 404" "$(site "http://$web/nope")"
  expect "... with status 404" "404" "$(code "http://$web/nope")"
  expect "a missing file with an extension gets 404 too" "404" "$(code "http://$web/nope.css")"
fi

# Bucket outage: once the cached copy has expired, it is served stale instead of failing.
site "http://$web/docs/" >/dev/null
docker stop "$name-bucket" >/dev/null
sleep 3 # longer than this test's 2-second cache lifetime
expect "during an outage, cached pages are still served" "docs" "$(site "http://$web/docs/")"
expect "... marked STALE" "STALE" "$(header X-Cache-Status "http://$web/docs/")"

if [ "$failures" -gt 0 ]; then
  echo "$failures check(s) failed. Proxy log:"
  docker logs "$name-proxy" 2>&1 | tail -n 30
  exit 1
fi
echo "All checks passed (spa=$spa)."
```

Append to `Makefile`:

```make

.PHONY: proxy-test
proxy-test: ## Runs the default backend's nginx proxy config in Docker against a fake bucket (needs Docker)
	modules/apps/default-backend/tests/proxy/run.sh
	SPA=true modules/apps/default-backend/tests/proxy/run.sh
```

- [ ] **Step 2: Run the test to verify that it fails**

Run: `docker info >/dev/null && make proxy-test`

Expected: FAIL at the render step with `Invalid value for "path" parameter: no file exists at ".../templates/default.conf.tpl"`. The first run also pulls the pinned nginx image, about 20 MB, if it isn't cached locally.

- [ ] **Step 3: Write the template**

`modules/apps/default-backend/templates/default.conf.tpl`:

```nginx
# Default backend in website mode: a caching proxy in front of the website bucket.
# Rendered by Terraform (modules/apps/default-backend). At start the image's entrypoint
# fills in the resolver taken from /etc/resolv.conf (15-local-resolvers.envsh + envsubst).

proxy_cache_path /var/cache/nginx/site levels=1:2 keys_zone=site:10m max_size=800m inactive=7d use_temp_path=off;

resolver ${resolver} valid=60s ipv6=off;
resolver_timeout 5s;

# Re-resolved while running (resolve), so new bucket addresses need no restart.
upstream website_bucket {
    zone website_bucket 64k;
    server ${upstream_host}:${upstream_port} resolve;
    keepalive 16;
    keepalive_timeout 30s;
}

# The object key: the path as the visitor sent it (still percent-encoded), without the
# query string, so visitors can't send S3 API requests (?acl, ?list-type=2, ...) through
# the site or skip the cache with random query strings. Folders get their index.html.
map $request_uri $site_key {
    "~^([^?]*/)(\?.*)?$"  $1index.html;
    "~^([^?]*)"           $1;
}

# Second try for a missing path without a file extension: /about -> /about/index.html.
map $site_key $site_key_dir {
    "~^(.*/[^/.]+)$"  $1/index.html;
    default           "";
}

# Probes are answered locally, so a slow bucket never takes the pods out of service.
server {
    listen 8081;

    location = /healthz {
        access_log off;
        default_type text/plain;
        return 200 "ok\n";
    }

    location / {
        return 404;
    }
}

# healthy.<domain> checks DNS, TLS, ingress and the cluster, not the bucket.
server {
    listen 8080;
    server_name healthy.${domain};

    location / {
        access_log off;
        default_type text/plain;
        return 200 "ok\n";
    }
}

server {
    listen 8080 default_server;
    server_name ${domain};
    server_tokens off;

    if ($request_method !~ "^(GET|HEAD)$") {
        return 405;
    }

    gzip on;
    gzip_proxied any;
    gzip_vary on;
    gzip_types text/css text/plain text/xml text/javascript application/javascript application/json application/xml application/manifest+json image/svg+xml;

    proxy_http_version 1.1;
    proxy_set_header Connection "";
    proxy_set_header Host ${bucket_host};
    proxy_set_header Accept-Encoding "";
    proxy_set_header Authorization "";
    proxy_set_header Cookie "";
%{ if upstream_tls ~}
    proxy_ssl_server_name on;
    proxy_ssl_name ${bucket_host};
    proxy_ssl_verify on;
    proxy_ssl_verify_depth 3;
    proxy_ssl_trusted_certificate /etc/ssl/certs/ca-certificates.crt;
    proxy_ssl_session_reuse on;
%{ endif ~}
    proxy_connect_timeout 5s;
    proxy_read_timeout 30s;

    proxy_hide_header x-amz-request-id;
    proxy_hide_header x-amz-id-2;
    proxy_hide_header x-amz-version-id;
    proxy_hide_header x-rgw-object-type;
    proxy_hide_header Set-Cookie;
    proxy_ignore_headers Set-Cookie;

    proxy_cache site;
    proxy_cache_valid 200 ${cache_valid};
    proxy_cache_valid 403 404 10s;
    proxy_cache_revalidate on;
    proxy_cache_use_stale error timeout updating http_500 http_502 http_503 http_504;
    proxy_cache_background_update on;
    proxy_cache_lock on;
    add_header X-Cache-Status $upstream_cache_status always;

    # A public bucket answers 403 for a missing key, because anonymous users can't list it.
    proxy_intercept_errors on;
    recursive_error_pages on;

    location / {
        proxy_cache_key $site_key;
        proxy_pass ${upstream_tls ? "https" : "http"}://website_bucket$site_key;
        error_page 403 404 = @dir;
    }

    location @dir {
        if ($site_key_dir = "") {
            return 404;
        }
        proxy_cache_key $site_key_dir;
        proxy_pass ${upstream_tls ? "https" : "http"}://website_bucket$site_key_dir;
        error_page 403 404 ${spa ? "=" : "=404"} @notfound;
    }

    location @notfound {
        set $notfound_key /${spa ? "index.html" : "404.html"};
        proxy_cache_key $notfound_key;
        proxy_pass ${upstream_tls ? "https" : "http"}://website_bucket$notfound_key;
        error_page 403 404 = @plain404;
    }

    location @plain404 {
        default_type text/plain;
        return 404 "Not found\n";
    }
}
```

- [ ] **Step 4: Run the test to verify that it passes**

Run: `make proxy-test`

Expected: every line `ok`, ending with `All checks passed (spa=false).` and then `All checks passed (spa=true).`

If nginx fails to start, `docker logs` is printed. Fix the template and rerun; don't weaken a check. Two checks resolve spec open items 4 and 5: "percent-encoded paths reach the bucket unchanged" and "the image has the CA bundle".

Then run: `terraform fmt -check -recursive modules/apps/default-backend`. Expected: no output.

- [ ] **Step 5: Commit**

```bash
git add modules/apps/default-backend/templates modules/apps/default-backend/tests/proxy Makefile
git commit -m "feat: add the default backend's caching proxy config for a website bucket" -m "Tested in Docker against a fake bucket: index.html mapping, 404 and SPA fallbacks, query string stripping, header hiding, gzip, local health checks and stale-on-error." -m "Co-Authored-By: Claude Opus 5.5 <noreply@anthropic.com>"
```

---

### Task 4: Website mode in the default backend module

**Files:**
- Modify: `modules/apps/default-backend/variables.tf` (append `website`), `modules/apps/default-backend/main.tf` (replace the `locals` block and the deployment; add the ConfigMap)
- Create: `modules/apps/default-backend/outputs.tf`, `modules/apps/default-backend/tests/default_backend.tftest.hcl`

**Interfaces:**
- Consumes: `templates/default.conf.tpl` from Task 3 and its variables.
- Produces:
  - **Module input:** `website` (`object({ bucket_host = string, spa = bool })`, default `null`).
  - **Module output:** `namespace` (string).
  - **Resource:** `kubernetes_config_map_v1.nginx[0]` named `default-backend-nginx`, with key `default.conf.template`.

- [ ] **Step 1: Write the failing test**

`modules/apps/default-backend/tests/default_backend.tftest.hcl`:

```hcl
mock_provider "kubernetes" {}

variables {
  domain         = "example.test"
  namespace      = "apps"
  image          = "docker.io/nginxinc/nginx-unprivileged:1.30.6-alpine"
  cluster_issuer = "letsencrypt-stage"
}

run "without_a_website_the_backend_stays_as_before" {
  command = plan

  assert {
    condition     = length(kubernetes_config_map_v1.nginx) == 0
    error_message = "No proxy config without a website bucket."
  }

  assert {
    condition     = kubernetes_deployment_v1.default_backend.spec[0].replicas == "1"
    error_message = "One replica, as before."
  }

  assert {
    condition = (
      length(kubernetes_deployment_v1.default_backend.spec[0].template[0].spec[0].volume) == 0 &&
      length(kubernetes_deployment_v1.default_backend.spec[0].template[0].spec[0].container[0].env) == 0 &&
      length(kubernetes_deployment_v1.default_backend.spec[0].template[0].spec[0].container[0].port) == 1
    )
    error_message = "No volumes, env or extra ports without a website bucket."
  }

  assert {
    condition = (
      kubernetes_deployment_v1.default_backend.spec[0].template[0].spec[0].container[0].readiness_probe[0].http_get[0].path == "/" &&
      kubernetes_deployment_v1.default_backend.spec[0].template[0].spec[0].container[0].readiness_probe[0].http_get[0].port == "http" &&
      kubernetes_deployment_v1.default_backend.spec[0].template[0].spec[0].container[0].resources[0].limits["memory"] == "64Mi"
    )
    error_message = "The probe and memory limit must stay as before."
  }

  assert {
    condition     = output.namespace == "apps"
    error_message = "The module must output its namespace."
  }
}

run "website_mode_proxies_the_bucket" {
  command = plan

  variables {
    website = { bucket_host = "site.hel1.your-objectstorage.com", spa = false }
  }

  assert {
    condition = alltrue([for line in [
      "server site.hel1.your-objectstorage.com:443 resolve;",
      "proxy_set_header Host site.hel1.your-objectstorage.com;",
      "proxy_ssl_name site.hel1.your-objectstorage.com;",
      "proxy_ssl_verify on;",
      "resolver $${NGINX_LOCAL_RESOLVERS} valid=60s ipv6=off;",
      "proxy_cache_valid 200 1m;",
      "server_name example.test;",
      "server_name healthy.example.test;",
      "error_page 403 404 =404 @notfound;",
      "set $notfound_key /404.html;",
      "proxy_pass https://website_bucket$site_key;",
    ] : strcontains(kubernetes_config_map_v1.nginx[0].data["default.conf.template"], line)])
    error_message = "The rendered proxy config is missing an expected line."
  }

  assert {
    condition     = kubernetes_deployment_v1.default_backend.spec[0].replicas == "2"
    error_message = "Two replicas in website mode."
  }

  assert {
    condition     = kubernetes_deployment_v1.default_backend.spec[0].strategy[0].rolling_update[0].max_unavailable == "0"
    error_message = "Rolling updates must keep every replica until its replacement is ready."
  }

  assert {
    condition     = kubernetes_deployment_v1.default_backend.spec[0].template[0].metadata[0].annotations["checksum/config"] == sha256(kubernetes_config_map_v1.nginx[0].data["default.conf.template"])
    error_message = "A config change must restart the pods."
  }

  assert {
    condition = (
      jsonencode([for v in kubernetes_deployment_v1.default_backend.spec[0].template[0].spec[0].volume : v.name]) == jsonencode(["templates", "cache"]) &&
      kubernetes_deployment_v1.default_backend.spec[0].template[0].spec[0].volume[0].config_map[0].name == "default-backend-nginx" &&
      kubernetes_deployment_v1.default_backend.spec[0].template[0].spec[0].volume[1].empty_dir[0].size_limit == "1Gi"
    )
    error_message = "The config and a 1Gi cache volume must be mounted."
  }

  assert {
    condition = (
      jsonencode([for e in kubernetes_deployment_v1.default_backend.spec[0].template[0].spec[0].container[0].env : e.name]) == jsonencode(["NGINX_ENTRYPOINT_LOCAL_RESOLVERS", "NGINX_ENVSUBST_FILTER"]) &&
      jsonencode([for p in kubernetes_deployment_v1.default_backend.spec[0].template[0].spec[0].container[0].port : p.name]) == jsonencode(["http", "health"])
    )
    error_message = "The resolver env and the health port must be set."
  }

  assert {
    condition = (
      kubernetes_deployment_v1.default_backend.spec[0].template[0].spec[0].container[0].readiness_probe[0].http_get[0].path == "/healthz" &&
      kubernetes_deployment_v1.default_backend.spec[0].template[0].spec[0].container[0].readiness_probe[0].http_get[0].port == "health" &&
      kubernetes_deployment_v1.default_backend.spec[0].template[0].spec[0].container[0].liveness_probe[0].http_get[0].path == "/healthz" &&
      kubernetes_deployment_v1.default_backend.spec[0].template[0].spec[0].container[0].resources[0].limits["memory"] == "128Mi"
    )
    error_message = "Probes on the local health port and a 128Mi memory limit in website mode."
  }
}

run "spa_mode_falls_back_to_index_html" {
  command = plan

  variables {
    website = { bucket_host = "site.hel1.your-objectstorage.com", spa = true }
  }

  assert {
    condition = (
      strcontains(kubernetes_config_map_v1.nginx[0].data["default.conf.template"], "error_page 403 404 = @notfound;") &&
      strcontains(kubernetes_config_map_v1.nginx[0].data["default.conf.template"], "set $notfound_key /index.html;")
    )
    error_message = "SPA mode serves /index.html with the bucket's status for missing paths."
  }
}
```

- [ ] **Step 2: Run the test to verify that it fails**

Run: `terraform -chdir=modules/apps/default-backend init -input=false -backend=false && terraform -chdir=modules/apps/default-backend test`

Expected: FAIL with `An input variable with the name "website" has not been declared` / undeclared `kubernetes_config_map_v1.nginx`.

- [ ] **Step 3: Implement**

Append to `modules/apps/default-backend/variables.tf`:

```hcl

variable "website" {
  description = "Website bucket to serve through a caching proxy: its host name (<bucket>.<location>.your-objectstorage.com) and whether missing paths serve /index.html (single-page apps). null serves the image's plain page"
  type = object({
    bucket_host = string
    spa         = bool
  })
  default = null
}
```

Create `modules/apps/default-backend/outputs.tf`:

```hcl
output "namespace" {
  description = "Namespace of the default backend, created by this module"
  value       = kubernetes_namespace_v1.apps.metadata[0].name
}
```

In `modules/apps/default-backend/main.tf`, replace the `locals` block and the whole `resource "kubernetes_deployment_v1" "default_backend"` block with the following. Leave the namespace, Service and Ingress as they are.

```hcl
locals {
  name   = "default-backend"
  labels = { "app.kubernetes.io/name" = local.name }
  hosts  = [var.domain, "healthy.${var.domain}"]

  # Website mode: nginx proxies and caches the website bucket. Without a website the
  # deployment is exactly what it was before website mode existed.
  proxy = var.website != null
  nginx_config = local.proxy ? templatefile("${path.module}/templates/default.conf.tpl", {
    domain        = var.domain
    upstream_host = var.website.bucket_host
    upstream_port = 443
    upstream_tls  = true
    bucket_host   = var.website.bucket_host
    spa           = var.website.spa
    cache_valid   = "1m"
    resolver      = "$${NGINX_LOCAL_RESOLVERS}"
  }) : null
}

resource "kubernetes_config_map_v1" "nginx" {
  count = local.proxy ? 1 : 0

  metadata {
    name      = "${local.name}-nginx"
    namespace = kubernetes_namespace_v1.apps.metadata[0].name
    labels    = local.labels
  }

  data = {
    "default.conf.template" = local.nginx_config
  }
}

resource "kubernetes_deployment_v1" "default_backend" {
  metadata {
    name      = local.name
    namespace = kubernetes_namespace_v1.apps.metadata[0].name
    labels    = local.labels
  }
  spec {
    replicas = local.proxy ? 2 : 1
    selector {
      match_labels = local.labels
    }

    dynamic "strategy" {
      for_each = local.proxy ? [1] : []
      content {
        type = "RollingUpdate"
        rolling_update {
          max_unavailable = "0"
          max_surge       = "1"
        }
      }
    }

    template {
      metadata {
        labels = local.labels
        # Restarts the pods when the proxy config changes.
        annotations = local.proxy ? { "checksum/config" = sha256(local.nginx_config) } : null
      }
      spec {
        security_context {
          run_as_non_root = true
          seccomp_profile {
            type = "RuntimeDefault"
          }
        }

        # Two replicas on different nodes where possible.
        dynamic "affinity" {
          for_each = local.proxy ? [1] : []
          content {
            pod_anti_affinity {
              preferred_during_scheduling_ignored_during_execution {
                weight = 100
                pod_affinity_term {
                  topology_key = "kubernetes.io/hostname"
                  label_selector {
                    match_labels = local.labels
                  }
                }
              }
            }
          }
        }

        container {
          name  = "nginx"
          image = var.image
          port {
            name           = "http"
            container_port = 8080
          }
          dynamic "port" {
            for_each = local.proxy ? [1] : []
            content {
              name           = "health"
              container_port = 8081
            }
          }
          # The image's entrypoint renders /etc/nginx/templates into conf.d, filling in
          # only the resolver taken from /etc/resolv.conf.
          dynamic "env" {
            for_each = local.proxy ? {
              NGINX_ENTRYPOINT_LOCAL_RESOLVERS = "1"
              NGINX_ENVSUBST_FILTER            = "^NGINX_LOCAL_RESOLVERS$"
            } : {}
            content {
              name  = env.key
              value = env.value
            }
          }
          readiness_probe {
            http_get {
              path = local.proxy ? "/healthz" : "/"
              port = local.proxy ? "health" : "http"
            }
          }
          dynamic "liveness_probe" {
            for_each = local.proxy ? [1] : []
            content {
              http_get {
                path = "/healthz"
                port = "health"
              }
            }
          }
          resources {
            requests = { cpu = "10m", memory = "16Mi" }
            limits   = { memory = local.proxy ? "128Mi" : "64Mi" }
          }
          security_context {
            allow_privilege_escalation = false
            capabilities {
              drop = ["ALL"]
            }
          }
          dynamic "volume_mount" {
            for_each = local.proxy ? { templates = "/etc/nginx/templates", cache = "/var/cache/nginx/site" } : {}
            content {
              name       = volume_mount.key
              mount_path = volume_mount.value
              read_only  = volume_mount.key == "templates"
            }
          }
        }

        dynamic "volume" {
          for_each = local.proxy ? [1] : []
          content {
            name = "templates"
            config_map {
              name = "${local.name}-nginx"
            }
          }
        }
        # The proxy keeps its cache under 800 MB, below this limit, so the pod is never
        # evicted for filling it.
        dynamic "volume" {
          for_each = local.proxy ? [1] : []
          content {
            name = "cache"
            empty_dir {
              size_limit = "1Gi"
            }
          }
        }
      }
    }
  }

  depends_on = [kubernetes_config_map_v1.nginx]
}
```

- [ ] **Step 4: Run the tests to verify that they pass**

Run: `terraform -chdir=modules/apps/default-backend test`

Expected: `Success! 3 passed, 0 failed.`

If an absence check in the first run errors as "unknown" because the provider marks that block as computed, move only that assertion into a separate run with `command = apply`. Mock apply keeps configured values and fills computed ones. Keep the assertion itself unchanged.

Then run: `terraform fmt -check -recursive modules/apps/default-backend`. Expected: no output.

- [ ] **Step 5: Commit**

```bash
git add modules/apps/default-backend
git commit -m "feat: let the default backend serve a website bucket through a caching proxy" -m "Co-Authored-By: Claude Opus 5.5 <noreply@anthropic.com>"
```

---

### Task 5: Secrets for app buckets, and wiring through the apps and root modules

**Files:**
- Create: `modules/apps/object-storage-secrets/{versions,variables,main,outputs}.tf`, `modules/apps/object-storage-secrets/tests/object_storage_secrets.tftest.hcl`
- Modify: `modules/apps/variables.tf` (append), `modules/apps/main.tf` (default backend `website`; new module call), `main.tf` (root `module "apps"` arguments), `outputs.tf` (append `app_bucket_secrets`)
- Create: `modules/apps/outputs.tf`, `tests/object_storage_wiring.tftest.hcl`, `tests/fixtures/kubeconfig.yaml`

**Interfaces:**
- **Consumes:**
  - Task 2 root locals: `local.object_storage_location`, `local.object_storage_endpoint`, `local.app_bucket_namespaces`.
  - Task 1 output: `module.object_storage[0].website_bucket_host`.
  - Task 4 module input `website` and output `namespace`.
- **Produces:**
  - Module `object-storage-secrets` with inputs `buckets` (`map(string)`), `existing_namespace` (string), `endpoint`, `region`, `access_key` (strings), `secret_key` (sensitive string), and output `secrets` (bucket → `"<namespace>/<bucket>-s3"`).
  - Apps module inputs `website`, `app_buckets` (`map(string)`), `object_storage_endpoint`, `object_storage_region`, `object_storage_app_access_key`, `object_storage_app_secret_key`, and its output `object_storage_secrets`.
  - Root output `app_bucket_secrets`.

- [ ] **Step 1: Write the failing tests**

`modules/apps/object-storage-secrets/tests/object_storage_secrets.tftest.hcl`:

```hcl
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
```

Create `tests/fixtures/kubeconfig.yaml`. It only has to contain a context named like `cluster_name`, so that the root plans the apps module:

```yaml
apiVersion: v1
kind: Config
clusters:
  - name: test-cluster
    cluster:
      server: https://127.0.0.1:6443
contexts:
  - name: test-cluster
    context:
      cluster: test-cluster
      user: test-cluster
current-context: test-cluster
users:
  - name: test-cluster
    user:
      token: not-a-real-token
```

`tests/object_storage_wiring.tftest.hcl`:

```hcl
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
```

- [ ] **Step 2: Run the tests to verify that they fail**

Run: `terraform -chdir=modules/apps/object-storage-secrets init -input=false -backend=false; terraform -chdir=modules/apps/object-storage-secrets test; terraform test -filter=tests/object_storage_wiring.tftest.hcl`

Expected: the module test FAILS (no configuration), and the root test FAILS with `Reference to undeclared output value "app_bucket_secrets"`.

- [ ] **Step 3: Write the Secrets module**

`modules/apps/object-storage-secrets/versions.tf`:

```hcl
terraform {
  required_providers {
    kubernetes = {
      source  = "hashicorp/kubernetes"
      version = ">= 3.0.0"
    }
  }
  required_version = ">= 1.8.0"
}
```

`modules/apps/object-storage-secrets/variables.tf`:

```hcl
variable "buckets" {
  description = "App buckets: bucket name => namespace of its Secret"
  type        = map(string)
}

variable "existing_namespace" {
  description = "Namespace that already exists (the default backend's). Every other namespace in buckets is created here"
  type        = string
}

variable "endpoint" {
  description = "S3 endpoint, e.g. https://hel1.your-objectstorage.com"
  type        = string
}

variable "region" {
  description = "S3 region: the Object Storage location"
  type        = string
}

variable "access_key" {
  description = "Access key of the app key"
  type        = string
}

variable "secret_key" {
  description = "Secret key of the app key"
  type        = string
  sensitive   = true
}
```

`modules/apps/object-storage-secrets/main.tf`:

```hcl
# Namespaces for app buckets other than the default backend's. Terraform owns them, so
# they are deleted with everything in them on destroy.
resource "kubernetes_namespace_v1" "bucket" {
  for_each = toset([for ns in values(var.buckets) : ns if ns != var.existing_namespace])

  metadata {
    name = each.key
  }
}

locals {
  namespaces = merge(
    { (var.existing_namespace) = var.existing_namespace },
    { for ns, r in kubernetes_namespace_v1.bucket : ns => r.metadata[0].name },
  )
}

# One Secret per app bucket; pods load it with envFrom, and the AWS CLI and SDKs read
# these names on their own. The checksum settings turn off the extra checksums that newer
# AWS SDKs add to every request, which some S3-compatible services reject.
resource "kubernetes_secret_v1" "bucket" {
  for_each = var.buckets

  metadata {
    name      = "${each.key}-s3"
    namespace = local.namespaces[each.value]
    labels = {
      "app.kubernetes.io/managed-by" = "terraform"
      "k3s-ext/bucket"               = each.key
    }
  }

  data = {
    AWS_ACCESS_KEY_ID                = var.access_key
    AWS_SECRET_ACCESS_KEY            = var.secret_key
    AWS_ENDPOINT_URL_S3              = var.endpoint
    AWS_REGION                       = var.region
    S3_BUCKET                        = each.key
    AWS_REQUEST_CHECKSUM_CALCULATION = "when_required"
    AWS_RESPONSE_CHECKSUM_VALIDATION = "when_required"
  }
}
```

`modules/apps/object-storage-secrets/outputs.tf`:

```hcl
output "secrets" {
  description = "Secret for each app bucket, as <namespace>/<name>"
  value       = { for bucket, s in kubernetes_secret_v1.bucket : bucket => "${s.metadata[0].namespace}/${s.metadata[0].name}" }
}
```

- [ ] **Step 4: Wire the apps module**

Append to `modules/apps/variables.tf`:

```hcl

variable "website" {
  description = "Website bucket for the default backend to serve, or null"
  type = object({
    bucket_host = string
    spa         = bool
  })
  default = null
}

variable "app_buckets" {
  description = "App buckets: bucket name => namespace of its Secret"
  type        = map(string)
  default     = {}
}

variable "object_storage_endpoint" {
  description = "S3 endpoint of the Object Storage location"
  type        = string
  default     = null
}

variable "object_storage_region" {
  description = "Object Storage location, used as the S3 region"
  type        = string
  default     = null
}

variable "object_storage_app_access_key" {
  description = "Access key of the app key"
  type        = string
  default     = null
}

variable "object_storage_app_secret_key" {
  description = "Secret key of the app key"
  type        = string
  sensitive   = true
  default     = null
}
```

In `modules/apps/main.tf`, add `website = var.website` to `module "default_backend"` after `cluster_issuer = ...`, and append:

```hcl

module "object_storage_secrets" {
  count  = length(var.app_buckets) > 0 ? 1 : 0
  source = "./object-storage-secrets"

  buckets            = var.app_buckets
  existing_namespace = module.default_backend.namespace
  endpoint           = var.object_storage_endpoint
  region             = var.object_storage_region
  access_key         = var.object_storage_app_access_key
  secret_key         = var.object_storage_app_secret_key
}
```

Create `modules/apps/outputs.tf`:

```hcl
output "object_storage_secrets" {
  description = "Secret with the app key for each app bucket, as <namespace>/<name>"
  value       = length(module.object_storage_secrets) > 0 ? module.object_storage_secrets[0].secrets : {}
}
```

- [ ] **Step 5: Wire the root**

In root `main.tf`, in `module "apps"`, add after `cloud_flare_zone_id = var.cloud_flare_zone_id` (before `depends_on`):

```hcl

  website = var.website_bucket == null ? null : {
    bucket_host = one(module.object_storage[*].website_bucket_host)
    spa         = var.website_spa
  }
  app_buckets                   = local.app_bucket_namespaces
  object_storage_endpoint       = local.object_storage_endpoint
  object_storage_region         = local.object_storage_location
  object_storage_app_access_key = var.object_storage_app_access_key
  object_storage_app_secret_key = var.object_storage_app_secret_key
```

Append to root `outputs.tf`:

```hcl

output "app_bucket_secrets" {
  description = "Secret with the app key for each app bucket, as <namespace>/<name>. Empty until the apps are installed"
  value       = length(module.apps) > 0 ? module.apps[0].object_storage_secrets : {}
}
```

- [ ] **Step 6: Run all tests to verify that they pass**

Run: `make tf-test`

Expected: every module prints `Success! N passed, 0 failed.`; the root prints `Success! 16 passed, 0 failed.` (14 input runs and 2 wiring runs).

Then run: `terraform validate && terraform fmt -check -recursive`. Expected: valid, no fmt output.

- [ ] **Step 7: Commit**

```bash
git add modules/apps main.tf outputs.tf tests
git commit -m "feat: give pods a Secret with the app key for each app bucket" -m "Co-Authored-By: Claude Opus 5.5 <noreply@anthropic.com>"
```

---

### Task 6: Documentation and examples

**Files:**
- Modify: `README.md`, `example/main.tf`, `values.auto.tfvars`

**Interfaces:**
- Consumes: the variable and output names from Tasks 2 and 5.
- Produces: docs only.

- [ ] **Step 1: README, "What gets deployed"**

Insert this section after the `### Apps (enable_apps = true)` section, before `## Example`:

```markdown
### Object Storage (optional)
[Hetzner Object Storage](https://www.hetzner.com/storage/object-storage/) buckets, created with the [MinIO provider](https://registry.terraform.io/providers/aminueza/minio/latest), because the hcloud provider can't manage Object Storage. Nothing is created until you name a bucket. Hetzner charges €6.49/month (excl. VAT) from the hour the first bucket exists, even an empty one; that includes 1 TB of storage and 1 TB of outbound traffic.
 - **Website bucket** (`website_bucket`, needs `enable_apps = true`): a public bucket whose files the default backend serves on `default_domain`. The default backend becomes a caching nginx proxy with two replicas:
   - `/` and folders serve their `index.html`; missing pages serve `404.html`, or `/index.html` with `website_spa = true`.
   - Query strings never reach the bucket.
   - Files are cached on the pods' disk and revalidated after a minute, and cached pages keep working while the bucket is unreachable.
 - **App buckets** (`app_buckets`): private buckets for your apps, for example for user uploads. Each one gets a Secret `<bucket>-s3` with a separate app key. The bucket policy lets that key read, write and delete files and run multipart uploads in its own bucket, and nothing else. `cors_origins` lets browsers upload straight to the bucket, and unfinished uploads are deleted after `abort_uploads_days`.
```

- [ ] **Step 2: README, "Example"**

Inside the example `module "k3s-ext"` block, after `node_groups = { ... }`, add:

```terraform

   // optional: Object Storage (see "Object Storage keys" below)
   // object_storage_access_key     = "<S3 access key, cluster project>"
   // object_storage_app_access_key = "<S3 access key, second empty project>"
   // object_storage_app_project_id = "<ID of the second project>"
   // website_bucket                = "example-com-site"
   // app_buckets = {
   //   "example-com-uploads" = { cors_origins = ["https://app.example.com"] }
   // }
```

- [ ] **Step 3: README, "Requirements to init/plan/apply"**

Add to the tool list after `jq`:

```markdown
 - [aws CLI](https://docs.aws.amazon.com/cli/latest/userguide/getting-started-install.html) (optional, to publish a website bucket)
```

- [ ] **Step 4: README, "Operating the cluster"**

Append these bullets to the end of the `## Operating the cluster` list (before `## Known issues`):

````markdown
 - **Object Storage keys:** Hetzner creates S3 keys only in the Console, and a key can use every bucket in its own project. You need two:
   1. An **admin key** in the cluster's project (Console → Security → S3 credentials). Terraform creates the buckets with it, and you publish the website with it. It goes in `object_storage_access_key` / `object_storage_secret_key` and is never stored in the cluster.
   2. An **app key** in a second, empty project that you create just for it. A key from another project can do nothing until a bucket policy allows it, so pods get only what the app bucket policies grant. It goes in `object_storage_app_access_key` / `object_storage_app_secret_key`, with that project's ID (the number in `https://console.hetzner.com/projects/<id>/…`) in `object_storage_app_project_id`. The second project costs nothing while it has no buckets.

   Pass the secret keys as environment variables (`TF_VAR_object_storage_secret_key`, `TF_VAR_object_storage_app_secret_key`), not in a committed tfvars file. They are kept in the Terraform state, so keep the state private.
 - **Publishing the website:** with the admin key in `AWS_ACCESS_KEY_ID` / `AWS_SECRET_ACCESS_KEY`, run the command from `terraform output -raw website_upload_command` (`aws s3 sync ./public s3://<bucket> --endpoint-url https://<location>.your-objectstorage.com --region <location>`). Changes show within about a minute. Upload fingerprinted assets with `--cache-control "public, max-age=31536000, immutable"`, and add `--delete` to remove files you deleted locally. Visitors can see object metadata (`x-amz-meta-*`), so don't put private data there.
 - **Using an app bucket from a pod:** load its Secret with `envFrom`:
   ```yaml
   envFrom:
     - secretRef:
         name: my-uploads-s3
   ```
   The AWS CLI and SDKs read `AWS_ACCESS_KEY_ID`, `AWS_SECRET_ACCESS_KEY`, `AWS_ENDPOINT_URL_S3` and `AWS_REGION` on their own, and `S3_BUCKET` holds the bucket name. After changing the app key, restart the pods (`kubectl rollout restart deployment/<name>`), because they read the Secret only when they start.
 - **Large uploads from browsers:** let browsers upload straight to the bucket instead of through your app:
   1. The app creates a multipart upload and returns presigned URLs for the parts.
   2. The browser `PUT`s each part to the bucket.
   3. The app completes the upload.

   The uploaded data never passes through Traefik, whose default 60-second read timeout would cut off long uploads. [Uppy](https://uppy.io/docs/aws-s3/) handles the browser side, and any AWS SDK presigner handles the server side. Hetzner sends no upload notifications, so the app learns that an upload finished from the browser's "complete" call. Put the app's origin in `cors_origins`.
 - **Bucket changes take a while:** Hetzner can take up to 15 minutes to apply new CORS rules and bucket policies everywhere, so browser uploads may fail for a few minutes after the first apply.
 - **Destroying with buckets:**
   - `terraform destroy` stops at a bucket that still holds files, so uploads are never deleted by accident. Empty the bucket first, or set `object_storage_force_destroy = true` and apply.
   - Namespaces created for app buckets are deleted along with everything in them.
   - App buckets are created even with `enable_apps = false`, but their Secrets are not.
````

- [ ] **Step 5: `example/main.tf` and `values.auto.tfvars`**

In `example/main.tf`, before the closing `}` of the module block, add:

```hcl

  // Optional Object Storage; pass the secret keys as TF_VAR_object_storage_secret_key and
  // TF_VAR_object_storage_app_secret_key.
  // object_storage_access_key     = "" // S3 key from the cluster's project
  // object_storage_app_access_key = "" // S3 key from a second, empty project
  // object_storage_app_project_id = "" // that project's ID
  // website_bucket                = "deyaeddin-com-site"
  // app_buckets = {
  //   "deyaeddin-com-uploads" = { cors_origins = ["https://app.deyaeddin.com"] }
  // }
```

Append to `values.auto.tfvars`:

```hcl

// ----------------------------------------------------------------------------
// Object Storage (optional). Secret keys go in TF_VAR_* environment variables,
// never in this file.
// ----------------------------------------------------------------------------
// object_storage_location       = "hel1" // defaults to hcloud_location
// object_storage_access_key     = ""     // admin key, cluster's project
// object_storage_app_access_key = ""     // app key, second empty project
// object_storage_app_project_id = ""
// website_bucket                = "my-site"
// website_spa                   = false
// app_buckets = {
//   "my-uploads" = { cors_origins = ["https://app.example.com"] }
// }
```

- [ ] **Step 6: Regenerate the Inputs/Outputs tables**

Install terraform-docs if it's missing (`brew install terraform-docs`). Then replace everything from `## Requirements` (the generated part, after "Known issues") to the end of the README:

```bash
terraform-docs markdown table . > "$TMPDIR/tfdocs.md"
awk '/^## Requirements$/{exit} {print}' README.md > "$TMPDIR/readme-head.md"
cat "$TMPDIR/readme-head.md" "$TMPDIR/tfdocs.md" > README.md
git diff --stat README.md
```

Expected:
- The diff adds the `minio` provider and requirement, the `module_object_storage` module and the `terraform_data.object_storage_checks` resource.
- It adds the 10 new inputs and 3 new outputs. Existing rows are unchanged.
- If terraform-docs reorders or reformats unrelated rows, check that the content is the same and keep it.

- [ ] **Step 7: Check and commit**

Run: `terraform fmt -check -recursive && terraform validate`. Expected: clean.

```bash
git add README.md example/main.tf values.auto.tfvars
git commit -m "docs: document Object Storage buckets, keys, publishing and uploads" -m "Co-Authored-By: Claude Opus 5.5 <noreply@anthropic.com>"
```

---

### Task 7: Test against a real cluster and real buckets (with the user)

This task needs the user. It can't run in a subagent.

**Cost:** a test cluster (the `values.auto.tfvars` sizes) plus the load balancer, about €0.05–0.10 per hour. Buckets are billed hourly, from €0.0104 per hour. Destroy everything at the end.

**Files:** none planned. Fixes found here go into the files of Tasks 1–5 with their tests, and resolved open items are written into the spec's "Open items" section.

**Prerequisites (the user does these; never ask for key values in chat):**
- Hetzner Console:
  - S3 key in the cluster's project (admin);
  - a second, empty project with one S3 key (app);
  - that project's ID.
- Export in the shell that runs Terraform: `TF_VAR_object_storage_access_key`, `TF_VAR_object_storage_secret_key`, `TF_VAR_object_storage_app_access_key`, `TF_VAR_object_storage_app_secret_key`, `TF_VAR_object_storage_app_project_id`, plus the usual `TF_VAR_hcloud_token` and Cloudflare token.
- Non-secret test settings go in a file outside the repository, e.g. `<scratchpad>/object-storage-test.tfvars`:

  ```hcl
  website_bucket = "<unique>-k3s-ext-test-site"
  app_buckets = {
    "<unique>-k3s-ext-test-uploads" = { cors_origins = ["https://app.example.test"] }
  }
  ```

- [ ] **Step 1: Regression, existing clusters see no change**
  1. `git switch main && terraform init -input=false`
  2. `terraform apply -var-file values.auto.tfvars` twice: the first apply creates the cluster, the second installs the apps.
  3. `git switch feat/object-storage && terraform init -input=false`
  4. Run `terraform plan -var-file values.auto.tfvars`.

  Expected: `No changes.` Anything else is a bug in Task 4 (website-mode guards) or Task 2 (checks resource). Fix it with a test, then repeat this step.

- [ ] **Step 2: Create the buckets**

  Run `terraform apply -var-file values.auto.tfvars -var-file <scratchpad>/object-storage-test.tfvars`, then `terraform plan` again with the same files.

  Expected: the apply succeeds, and the second plan shows `No changes.`, so the policy JSON and compat mode don't keep producing diffs.

  This resolves spec open items 2 and 3. If the lifecycle rule fails to create, record Hetzner's error. Then test adding `filter { prefix = "" }` to the rule in Task 1 (with a matching test assertion) before considering dropping the rule.

- [ ] **Step 3: Website through the real domain**

  1. Publish the Task 3 fixtures with the real `terraform output -raw website_upload_command`, pointed at the fixtures folder (`modules/apps/default-backend/tests/proxy/site` instead of `./public`), with the admin key in `AWS_*` and AWS CLI v2.23 or newer. If Hetzner rejects the CLI's default checksums, record it and add `AWS_REQUEST_CHECKSUM_CALCULATION=when_required` to the README publishing bullet.
  2. Wait for `kubectl -n apps rollout status deployment/default-backend`.
  3. Check with `curl -s https://<default_domain>/…`:
     - `/` → `home`; `/docs/` → `docs`; `/about` → `about`;
     - `/nope` → `custom 404` with status 404;
     - `/?list-type=2` → `home`;
     - `POST /` → 405;
     - the second request to a path → `X-Cache-Status: HIT`;
     - no `x-amz-request-id` header;
     - `https://healthy.<default_domain>/` → `ok`;
     - both pods Ready, on different nodes (`kubectl -n apps get pods -o wide`).

- [ ] **Step 4: Bucket outage keeps the site up**

  Apply this NetworkPolicy, which allows only DNS, wait 70 s (longer than the 1-minute cache lifetime), then request `/docs/`:

  ```yaml
  apiVersion: networking.k8s.io/v1
  kind: NetworkPolicy
  metadata:
    name: test-block-bucket
    namespace: apps
  spec:
    podSelector:
      matchLabels:
        app.kubernetes.io/name: default-backend
    policyTypes: [Egress]
    egress:
      - to:
          - namespaceSelector: {}
            podSelector:
              matchLabels:
                k8s-app: kube-dns
        ports:
          - { port: 53, protocol: UDP }
          - { port: 53, protocol: TCP }
  ```

  Expected: body `docs`, `X-Cache-Status: STALE` or `UPDATING`, and the pods stay Ready. Then run `kubectl -n apps delete networkpolicy test-block-bucket`.

- [ ] **Step 5: App key, from inside the cluster**

  1. Start a pod with the Secret: `kubectl -n apps run s3-test --image=docker.io/library/python:3.13-alpine --restart=Never --overrides='{"spec":{"containers":[{"name":"s3-test","image":"docker.io/library/python:3.13-alpine","command":["sleep","3600"],"envFrom":[{"secretRef":{"name":"<uploads bucket>-s3"}}]}]}}'`
  2. Install the clients: `kubectl -n apps exec s3-test -- pip install -q boto3 awscli`.
  3. Check, with each expected result:
     - `aws s3 cp /etc/hostname s3://$S3_BUCKET/t.txt`, `aws s3 ls s3://$S3_BUCKET/`, `aws s3 rm s3://$S3_BUCKET/t.txt` → all succeed.
     - `aws s3 cp /etc/hostname s3://<site bucket>/x.txt` → `AccessDenied`.
     - `aws s3api put-bucket-policy --bucket $S3_BUCKET --policy '{"Version":"2012-10-17","Statement":[]}'` → `AccessDenied`.
     - Public-object check: `aws s3 cp /etc/hostname s3://$S3_BUCKET/p.txt --acl public-read` with the app key, then from the laptop `curl -s -o /dev/null -w '%{http_code}' https://<uploads bucket>.hel1.your-objectstorage.com/p.txt` → expected 403. If it is 200, the app key can publish objects: add a Deny statement for the app principal on `s3:PutObject` with `StringEquals` on `s3:x-amz-acl` = `public-read`, `public-read-write`, `authenticated-read`, plus `Null` conditions on `s3:x-amz-grant-read` / `s3:x-amz-grant-full-control` = false, with a module test, apply, confirm Hetzner accepts it and the check now returns 403.
     - Presigned multipart upload. Run with `kubectl exec -i … python -` and this script:

       ```python
       import os, urllib.request, boto3
       s3 = boto3.client("s3")  # reads the AWS_* settings from the Secret
       bucket, key = os.environ["S3_BUCKET"], "multipart-test.bin"
       upload = s3.create_multipart_upload(Bucket=bucket, Key=key)
       part, parts = b"x" * (5 * 1024 * 1024), []
       for number in (1, 2):
           url = s3.generate_presigned_url("upload_part", ExpiresIn=600, Params={
               "Bucket": bucket, "Key": key, "UploadId": upload["UploadId"], "PartNumber": number})
           with urllib.request.urlopen(urllib.request.Request(url, data=part, method="PUT")) as r:
               parts.append({"PartNumber": number, "ETag": r.headers["ETag"]})
       s3.complete_multipart_upload(Bucket=bucket, Key=key, UploadId=upload["UploadId"],
                                    MultipartUpload={"Parts": parts})
       print(s3.head_object(Bucket=bucket, Key=key)["ContentLength"])  # expect 10485760
       s3.delete_object(Bucket=bucket, Key=key)
       ```
     - Run the same script once with `AWS_REQUEST_CHECKSUM_CALCULATION=when_supported AWS_RESPONSE_CHECKSUM_VALIDATION=when_supported` set in front. Record whether Hetzner accepts the default checksums (spec open item 6). The Secret keeps `when_required` either way.
  4. Delete the pod: `kubectl -n apps delete pod s3-test`.

- [ ] **Step 6: CORS and lifecycle, from the laptop (admin key)**

  - `curl -si -X OPTIONS "https://<uploads bucket>.hel1.your-objectstorage.com/k" -H "Origin: https://app.example.test" -H "Access-Control-Request-Method: PUT"` → `Access-Control-Allow-Origin: https://app.example.test` and `Access-Control-Expose-Headers` containing `ETag`. It may take up to 15 minutes after the apply.
  - `aws s3api get-bucket-lifecycle-configuration --bucket <uploads bucket> --endpoint-url https://hel1.your-objectstorage.com --region hel1` → a rule `abort-incomplete-uploads` with `DaysAfterInitiation: 3`.

- [ ] **Step 7: Destroy**

  1. Put one file in the uploads bucket with the APP key, from a test pod (start the Step 5 pod again if it is gone, and delete it afterwards), so the destroy proves the admin key can delete objects owned by the other project.
  2. Run `terraform destroy` with both var files. Expected: it stops with an error at the non-empty bucket.
  3. Apply with `-var object_storage_force_destroy=true`, then destroy again. Expected: everything is gone.
  4. Run `aws s3api list-buckets --endpoint-url https://hel1.your-objectstorage.com --region hel1` with the admin key. Expected: neither test bucket is listed, so billing stops if they were the only buckets.

- [ ] **Step 8: Record the results and commit**

  Update the spec's "Open items to verify" section with what each test showed, and commit any fixes along with their tests:

```bash
git add -A docs/superpowers/specs modules tests
git commit -m "test: record real-bucket results for Object Storage" -m "Co-Authored-By: Claude Opus 5.5 <noreply@anthropic.com>"
```

---

### Task 8: Pull request (and a release only if the user asks)

- [ ] **Step 1:** Run `make fmt`, `make tf-test` and `make proxy-test`. All must pass. Run `make tf-test` once under Terraform 1.8.5 in a throwaway worktree (e.g. `git worktree add /tmp/k3s-ext-tf18 HEAD`, then `docker run --rm -v /tmp/k3s-ext-tf18:/w -w /w --entrypoint sh hashicorp/terraform:1.8.5 -c 'terraform init -backend=false -input=false >/dev/null && terraform test'` plus the module dirs), then remove the worktree.
- [ ] **Step 2:** With the user's OK, push `feat/object-storage` and open a PR against `main`. The description should give a summary, the test results from Task 7, and the cost note. It ends with the line `🤖 Generated with [Claude Code](https://claude.com/claude-code)`.
- [ ] **Step 3:** Features land on `main` without a version tag unless the user asks. If they ask for `v0.3.0-rc.1`, follow the repository's release flow:
  1. a `chore: release v0.3.0-rc.1` commit in a PR;
  2. the merge commit;
  3. an annotated tag on the merge commit;
  4. GitHub release notes.

  The registry takes versions from git tags.
