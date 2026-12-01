# Object Storage buckets and a bucket-backed website: design

- **Date:** 2026-12-01
- **Status:** design approved; not implemented

## Goal

Give the cluster optional Hetzner Object Storage:

1. **Website bucket:** a public bucket whose files the default backend serves on `default_domain`. The default backend becomes a caching nginx proxy in front of the bucket.
2. **App buckets:** private buckets that apps in the cluster can use, mainly for large user uploads. Browsers upload straight to the bucket through presigned multipart URLs that the app creates. Upload bytes never pass through Traefik or pods.

When none of the new inputs are set, nothing changes. No buckets are created, nothing is billed, and the default backend stays as it is today.

## Hetzner facts this design rests on

Checked on 2026-12-01:

- **Price:** €6.49/month (excl. VAT), billed hourly from the hour the first bucket exists, even an empty one. This includes 1 TB of storage and 1 TB of egress. Ingress and API calls are free. The quota is per account.
- **No Terraform support in `hcloud`:** the provider has no Object Storage resources (1.70.2 checked). The maintainers say it is not in the public API ([hetznercloud/terraform-provider-hcloud#1005](https://github.com/hetznercloud/terraform-provider-hcloud/issues/1005)).
- **Keys are created in the Console only.** A key reads and writes every bucket in its own project. A key from another project can do nothing until a bucket policy allows it. Principal format: `arn:aws:iam:::user/p<project_id>:<access_key>`. `NotAction` is not supported.
- **No static website hosting and no custom domains:**
  - A public bucket answers anonymous `GET` on `https://<bucket>.<location>.your-objectstorage.com/<key>` and refuses listing.
  - It does not map `index.html` and cannot serve TLS for your own domain.
  - Hetzner documents a reverse proxy as the workaround.
- **Supported:**
  - presigned URLs;
  - multipart uploads (5 GB per part, 10,000 parts, 5 TB per object);
  - CORS;
  - lifecycle rules, including `AbortIncompleteMultipartUpload`.
- **Not supported:** bucket event notifications.
- **Request limits:** 750 requests/s per source IP and per bucket, and 256 parallel connections per source IP.
- **Propagation delay:** CORS, ACL and policy changes can take up to 15 minutes to apply everywhere.
- **Locations:** `fsn1`, `nbg1`, `hel1`. Endpoint: `https://<location>.your-objectstorage.com`.

## Decisions

| Question | Decision | Rejected alternatives |
|---|---|---|
| How the website is served | Public bucket behind the default backend as a caching nginx proxy | Private bucket synced into the pod by an rclone sidecar (keys in the pod, a sidecar, a full copy per replica); mounting the bucket |
| How apps store user uploads | Browsers upload straight to a private bucket through presigned multipart URLs; the app only signs | Mounting the bucket with csi-s3 or geesefs: uploads would pass through Traefik, whose v3 default `readTimeout` of 60 s ends uploads that take longer; mounts need privileged pods and `/dev/fuse`, buffer whole files on the node, and clash with the Ubuntu 26.04 AppArmor issue |
| Terraform provider | `aminueza/minio` `~> 3.48` with `s3_compat_mode = true`, as Hetzner's own guide does; it has CORS, lifecycle (with abort of incomplete multipart uploads) and bucket policy resources | `hcloud` (no support); `hashicorp/aws` (no reports of it working with Hetzner); an aws CLI script run by Terraform (no drift detection, adds a local tool) |
| Key for pods | A separate app key from a second, empty Hetzner project; each app bucket's policy allows it only object operations on that bucket | One key for everything: a compromised app could delete the website or make private buckets public |
| Keeping apps apart | Optional `access_key` per app bucket: another key from the same second project, which only that bucket's policy allows. Buckets without one share the app key | One shared app key only: any pod that can read one app bucket's Secret can use every app bucket |

## Architecture

```
                       first apply (root)                 second apply (apps, needs kubeconfig)
                ┌──────────────────────────┐        ┌─────────────────────────────────────────┐
 admin key ───▶ │ modules/object-storage   │        │ modules/apps/default-backend            │
 (Terraform)    │  minio provider          │        │  nginx caching proxy ──▶ website bucket │
                │  website bucket (public) │        │ modules/apps/object-storage-secrets     │
                │  app buckets (private)   │        │  Secret <bucket>-s3 per app bucket      │
                └──────────────────────────┘        └─────────────────────────────────────────┘

 visitor ─▶ LB ─▶ Traefik (TLS) ─▶ nginx (cache on pod disk) ─▶ https://<site>.<loc>.your-objectstorage.com
 browser ─▶ app pod: "sign upload" ─▶ presigned part URLs ─▶ browser PUTs parts straight to the app bucket
```

Buckets are created at the root, so they don't wait for the kubeconfig. The Secrets and the proxy need the cluster, so they live in the apps module, which is installed on the second apply.

## 1. Inputs

New root variables. All are optional.

| Variable | Type | Default | Notes |
|---|---|---|---|
| `object_storage_location` | `string` | `null` | Falls back to `hcloud_location`. The effective value must be `fsn1`, `nbg1` or `hel1` |
| `object_storage_access_key` | `string` | `null` | Admin key (same project as the cluster). Used by Terraform and for publishing the website. Never stored in the cluster |
| `object_storage_secret_key` | `string`, sensitive | `null` | |
| `object_storage_app_access_key` | `string` | `null` | App key, created in a second, empty Hetzner project. Goes into the Secrets |
| `object_storage_app_secret_key` | `string`, sensitive | `null` | |
| `object_storage_app_project_id` | `string` | `null` | ID of the app keys' project (from the Console URL `console.hetzner.com/projects/<id>/…`). Digits only |
| `website_bucket` | `string` | `null` | `null` keeps today's default backend |
| `website_spa` | `bool` | `false` | Missing paths serve `/index.html` with status 200 (single-page apps) |
| `app_buckets` | `map(object({ namespace = optional(string), access_key = optional(string), cors_origins = optional(list(string), []), abort_uploads_days = optional(number, 3) }))` | `{}` | Key = bucket name. `namespace` defaults to `default_namespace`. `access_key` gives the bucket its own key from the second project |
| `app_bucket_secret_keys` | `map(string)`, sensitive | `{}` | Secret key of each bucket that sets `access_key`, keyed by bucket name |
| `object_storage_force_destroy` | `bool` | `false` | Allows `destroy` to delete buckets that still hold files |

**Access key IDs are not marked sensitive.** They are identifiers, not secrets, and keeping them visible means plans show bucket policy diffs. Secret keys are sensitive.

**Single-variable validation** (in `validation` blocks):
- Bucket names (`website_bucket` and every `app_buckets` key) match `^[a-z0-9][a-z0-9-]{1,61}[a-z0-9]$`. Dots are not allowed: they break the `*.your-objectstorage.com` certificate.
- `object_storage_app_project_id` is digits.
- `abort_uploads_days` is at least 1.

**Cross-variable checks** are `precondition`s, because the module's minimum is Terraform 1.8 and cross-variable `validation` needs 1.9. They sit on a root `terraform_data "object_storage_checks"` with `count = local.object_storage_enabled ? 1 : 0`, so there is no new resource in state while the feature is off. `module "object_storage"` has `depends_on` on it, so a failed check stops the plan before any bucket is planned:
- Any bucket requires `object_storage_access_key` and `object_storage_secret_key`.
- Any app bucket requires `object_storage_app_project_id`.
- An app bucket without `access_key` requires `object_storage_app_access_key` and `object_storage_app_secret_key`.
- An app bucket with `access_key` requires its secret key in `app_bucket_secret_keys`, and every key of `app_bucket_secret_keys` must be an app bucket with `access_key`.
- `website_bucket` requires `enable_apps = true`.
- `website_bucket` must not also be a key of `app_buckets`.
- The effective location is one of the three Object Storage locations.

**App buckets with `enable_apps = false`:** the buckets are still created, but no Secrets are, because the apps module isn't installed. The README says this.

## 2. Buckets and policies (`modules/object-storage`)

### Provider (root `providers.tf`, `versions.tf`)

```hcl
provider "minio" {
  minio_server   = "${local.object_storage_location}.your-objectstorage.com"
  minio_region   = local.object_storage_location
  minio_ssl      = true
  minio_user     = coalesce(var.object_storage_access_key, "unused")
  minio_password = coalesce(var.object_storage_secret_key, "unused")
  s3_compat_mode = true
}
```

When nothing is enabled the provider gets placeholders. It must configure without contacting Hetzner (to verify, see the open items).

The module is called with `count = local.object_storage_enabled ? 1 : 0`, where `object_storage_enabled = website_bucket != null || length(app_buckets) > 0`.

### Resources

| | Website bucket | Each app bucket |
|---|---|---|
| `minio_s3_bucket` | `acl = "private"`, `force_destroy = var.force_destroy` | same |
| `minio_s3_bucket_policy` | Allow `Principal: "*"` `s3:GetObject` on `<bucket>/*` | Allow the app principal: `s3:GetObject`, `s3:PutObject`, `s3:DeleteObject`, `s3:AbortMultipartUpload`, `s3:ListMultipartUploadParts` on `<bucket>/*`; and `s3:ListBucket`, `s3:ListBucketMultipartUploads`, `s3:GetBucketLocation` on `<bucket>`. Deny the app principal `s3:PutObject` with a public canned ACL or any `x-amz-grant-*` header, and `s3:PutObjectAcl`/`s3:PutObjectVersionAcl` (added after the real test, see "Found in the real test") |
| `minio_s3_bucket_cors` | none | Only when `cors_origins` is not empty: origins = `cors_origins`, methods `GET PUT HEAD`, headers `*`, expose `ETag`, max age 3600 |
| `minio_s3_bucket_lifecycle` | abort incomplete multipart uploads after 3 days | after `abort_uploads_days` |

- **Policy text:** built with `jsonencode`, not `minio_iam_policy_document`. That data source has a reported problem with non-`*` principals ([aminueza/terraform-provider-minio#657](https://github.com/aminueza/terraform-provider-minio/issues/657)).
- **App principal:** `arn:aws:iam:::user/p${app_project_id}:${app_access_key}`, where the access key is the bucket's own `access_key` if it has one, and the shared app key otherwise. A bucket's policy names only that one principal.
- **Admin key:** keeps full access to every bucket, because it is in the same project. The app key has no access to the website bucket and cannot change policies, CORS, lifecycle rules or buckets.

### Destroy

- With `force_destroy = false`, `terraform destroy` fails at a bucket that still holds files, so uploads are never deleted by accident. Empty the bucket, or set `object_storage_force_destroy = true` and apply, then destroy.
- Destroying the buckets stops the base charge once no bucket is left in the account.

## 3. Default backend as a caching proxy

This applies when `website_bucket` is set. With `website_bucket = null`, the deployment, Service and Ingress stay exactly as today, and plans show no changes.

### Behaviour

- **Mapping URLs to files:**
  - `/` and paths ending in `/` serve the `index.html` in that folder.
  - If a path without a file extension (e.g. `/about`) is missing, nginx tries `/about/index.html`.
  - If the file is still missing, nginx serves `/404.html` from the bucket with status 404, or a plain 404 when that file doesn't exist.
  - With `website_spa = true`, missing paths serve `/index.html` with status 200 instead.
  - The bucket answers anonymous requests for missing keys with 403 (listing is not allowed), so 403 is treated like 404.
- **Requests:**
  - Only `GET` and `HEAD` are allowed.
  - The query string is removed before the request reaches the bucket and is not part of the cache key (`proxy_cache_key $uri`). This stops S3 sub-resource requests (`?acl`, `?list-type=2`, `?uploads`, …) through the domain. It also stops query strings from skipping the cache. Random paths still reach the bucket (one to three requests each), and cached pages keep being served if the bucket throttles requests.
- **Caching:**
  - The cache is on an `emptyDir` with `sizeLimit: 2Gi`, using `proxy_cache_path … max_size=800m inactive=7d use_temp_path=off`. nginx writes a response fully into the cache before `max_size` applies, so files of 100 MB or more are not cached (`proxy_no_cache` on a `Content-Length` of 9 or more digits). The cache then always has headroom under the limit, so the pod is not evicted.
  - `proxy_cache_valid 200 1m`, then `proxy_cache_revalidate on`: a conditional GET, which gets a 304 when the file hasn't changed.
  - `proxy_cache_background_update on` and `proxy_cache_lock on`: visitors don't wait for revalidation, and one request per file goes to the bucket at a time.
  - Objects uploaded with their own `Cache-Control` keep it, because nginx honours upstream headers.
  - 403 and 404 responses are cached for 10 s.
- **Outages:**
  - `proxy_cache_use_stale error timeout updating http_500 http_502 http_503 http_504`.
  - `proxy_connect_timeout 5s` and `proxy_read_timeout 30s`.
- **Upstream connection:**
  - An `upstream` with `zone`, `server <bucket>.<location>.your-objectstorage.com:443 resolve` and `keepalive 16`. `resolve` is in open-source nginx since 1.27.3, and the image runs 1.30.
  - `resolver ${NGINX_LOCAL_RESOLVERS} valid=60s ipv6=off`, filled in from `/etc/resolv.conf` by the image's `15-local-resolvers.envsh` (with `NGINX_ENTRYPOINT_LOCAL_RESOLVERS=1`).
  - `proxy_http_version 1.1` and an empty `Connection` header.
  - `proxy_ssl_server_name on`, `proxy_ssl_verify on`, `proxy_ssl_trusted_certificate /etc/ssl/certs/ca-certificates.crt`, `proxy_ssl_session_reuse on`.
  - `Host` is set to the bucket host.
  - `proxy_pass_request_headers off`, so visitors' request headers never reach the bucket (only `Host` and nginx's own cache revalidation headers do), and the cache stores objects as uploaded.
- **Responses:**
  - Hide `x-amz-request-id`, `x-amz-id-2`, `x-amz-version-id` and `x-rgw-object-type` with `proxy_hide_header`. nginx cannot hide headers by prefix, so `x-amz-meta-*` metadata set at upload reaches visitors; the README says not to put private data in object metadata on the website bucket.
  - `gzip on; gzip_proxied any;` for text types.
  - Add `X-Cache-Status $upstream_cache_status`.
- **Health:**
  - A separate `server` on port 8081 answers `GET /healthz` locally. Readiness and liveness probes use it.
  - Port 8081 is not in the Service.
  - A server block for `healthy.<domain>` returns a local `ok`, so that host keeps checking DNS, TLS, ingress and the cluster, not the bucket.

### Pod and Kubernetes objects

- **ConfigMap:** holds the rendered config template, mounted at `/etc/nginx/templates/default.conf.template`. The image's `20-envsubst-on-templates.sh` writes `/etc/nginx/conf.d/default.conf`, replacing the image's default server.
  - The Terraform template escapes the runtime variable as `$${NGINX_LOCAL_RESOLVERS}`.
  - nginx variables such as `$uri` don't use `${`, so `templatefile` leaves them alone.
  - The image's envsubst only replaces variables that are defined in the environment.
- **Rollout:** a pod template annotation `checksum/config = sha256(rendered config)` rolls the pods when the config changes.
- **Replicas and placement:** 2 replicas, a preferred pod anti-affinity on `kubernetes.io/hostname`, and `RollingUpdate` with `maxUnavailable: 0` and `maxSurge: 1`.
- **Volumes:** an `emptyDir` at `/var/cache/nginx/site` with `sizeLimit: 2Gi`.
- **Ports:** container port `health` 8081, used by the probes.
- **Resources:** memory limit 128Mi (from 64Mi); requests unchanged.
- **Image:** same image and security context (non-root, all capabilities dropped, `RuntimeDefault` seccomp).
- **Ubuntu 26.04 AppArmor issue (README Known issues):** pods may need the full 30 s grace period to stop. With 2 replicas and rolling updates, visitors don't notice. It is unchanged from today.

### Publishing

- Use `aws s3 sync ./public s3://<website_bucket> --endpoint-url https://<location>.your-objectstorage.com` with the admin key.
- Output `website_upload_command` prints this command for the configured bucket.
- The README suggests syncing the fingerprinted `assets/` folder first with `--cache-control "public, max-age=31536000, immutable"`, then everything else without it.

## 4. Secrets for pods (`modules/apps/object-storage-secrets`)

For each app bucket, create a `kubernetes_secret_v1` named `<bucket>-s3` in the bucket's namespace:

```
AWS_ACCESS_KEY_ID                  = app access key
AWS_SECRET_ACCESS_KEY              = app secret key
AWS_ENDPOINT_URL_S3                = https://<location>.your-objectstorage.com
AWS_REGION                         = <location>
S3_BUCKET                          = <bucket>
AWS_REQUEST_CHECKSUM_CALCULATION   = when_required
AWS_RESPONSE_CHECKSUM_VALIDATION   = when_required
```

- **Namespaces:**
  - Namespaces other than `default_namespace` are created by this module, and `terraform destroy` deletes them with everything in them. The README says this.
  - The `default_namespace` namespace is created by the default backend module. `modules/apps/default-backend` gains an output `namespace`, so the Secrets depend on it.
- **Using the Secret:** pods use `envFrom: [{secretRef: {name: <bucket>-s3}}]`.
- **Checksum settings:** the two `*_CHECKSUM_*` variables restore the SDK behaviour from before 2025. They are safe on any S3-compatible service; whether Hetzner needs them is checked in the real-bucket test.
- **Key rotation:** change the variables and apply, then run `kubectl rollout restart` on the workloads, because env vars are read at start.
- **Admin key:** never written to the cluster.

## 5. Outputs

| Output | Value |
|---|---|
| `object_storage_endpoint` | `https://<location>.your-objectstorage.com`, or `null` when disabled |
| `website_upload_command` | the `aws s3 sync` command, or `null` without `website_bucket` |
| `app_bucket_secrets` | map of bucket → `"<namespace>/<bucket>-s3"`; `{}` until the apps are installed |

## 6. Files

| File | Change |
|---|---|
| `versions.tf` | add `minio = { source = "aminueza/minio", version = "~> 3.48" }` |
| `providers.tf` | `locals` for location/enabled; `provider "minio"` |
| `variables.tf` | the inputs in section 1 |
| `main.tf` | `terraform_data "object_storage_checks"` (preconditions); `module "object_storage"`; pass website and app bucket settings to `module "apps"` |
| `outputs.tf` | the outputs in section 5 |
| `modules/object-storage/{main,variables,outputs,versions}.tf` | new: buckets, policies, CORS, lifecycle |
| `modules/apps/{main,variables}.tf` | pass the new settings through; call `object-storage-secrets` |
| `modules/apps/default-backend/{main,variables,outputs}.tf` | proxy mode as in section 3; output `namespace` |
| `modules/apps/default-backend/templates/default.conf.tpl` | new: nginx config template |
| `modules/apps/object-storage-secrets/{main,variables,versions}.tf` | new: namespaces and Secrets |
| `README.md` | see section 8; regenerate inputs/outputs with terraform-docs |
| `example/main.tf`, `values.auto.tfvars` | commented Object Storage example |

## 7. Testing

### Without Hetzner

- `terraform fmt -check -recursive` and `terraform validate`.
- With none of the new inputs set, `terraform plan` against an existing cluster shows **no changes**. This is the main regression check.
- Preconditions and validations reject:
  - a bucket without the admin key;
  - an app bucket without the app key or project ID;
  - a bucket name with dots or capitals;
  - `hcloud_location = "ash"` with no `object_storage_location`;
  - a website bucket with `enable_apps = false`;
  - the same name as both website and app bucket.

### Against a real bucket

This is done once. It needs both keys created in the Console. It costs cents, because billing is hourly, and the test buckets are deleted at the end.

1. **Terraform:** apply creates both buckets, their policies, CORS and lifecycle rules. A second `plan` shows no changes, so there's no drift from policy JSON normalisation or compatibility mode.
2. **Website**, upload a small test site, then check through the domain:
   - `/`, `/docs/` and `/about` serve the right `index.html`;
   - a missing path returns `404.html` with status 404;
   - `website_spa = true` returns `/index.html` with status 200;
   - `?list-type=2` lists nothing;
   - `POST` is refused;
   - `X-Cache-Status` goes from `MISS` to `HIT`;
   - S3 headers are gone;
   - `healthy.<domain>` returns `ok`.
3. **Outage:** a NetworkPolicy denying egress for the default backend pods. Pages visited before return `STALE`, and the pods stay Ready. Remove the policy afterwards.
4. **App key**, from a test pod with `envFrom` the Secret:
   - put, get, list and delete work on its bucket;
   - put to the website bucket is denied;
   - `put-bucket-policy` is denied;
   - a presigned multipart upload works (create, presign parts, `curl -T`, complete);
   - a CORS preflight with the allowed `Origin` returns `Access-Control-Allow-Origin` and exposes `ETag`;
   - note whether the checksum env vars are needed.
5. **Destroy:**
   - With `force_destroy = false`, destroy stops at a bucket holding files.
   - With `true`, the buckets are deleted.
   - Confirm in the Console that no buckets are left, so billing stops.

## 8. Docs and release

- **README, "What gets deployed":** an Object Storage section with the cost, and a note that nothing is created unless a bucket is named.
- **README, "Operating the cluster":**
  - Creating the admin key and the app key in a second, empty project, and finding the project ID.
  - Publishing the website.
  - Using a bucket from a pod (`envFrom` example) and a pointer to presigned multipart uploads (e.g. Uppy's S3 plugin in the browser, any AWS SDK presigner on the server).
  - Propagation delay of up to 15 minutes for CORS and policy changes.
  - How destroy treats buckets and namespaces.
  - App buckets without `enable_apps`.
- **README, inputs and outputs:** regenerated with terraform-docs.
- **Release:** a minor version, first as `v0.3.0-rc.1`, following the existing tag-based release flow.

## Open items to verify during implementation

1. ~~The minio provider configures with placeholder credentials and makes no network call when no bucket resources exist.~~ Verified 2026-12-01 in the provider source (`minio/new_client.go`, v3.48.0): with `s3_compat_mode = true`, `detectEdition` returns before the `ServerInfo` probe, and creating the clients makes no request.
2. ~~Hetzner accepts the app bucket policy with a cross-project principal and these specific actions, and the provider shows no perpetual diff on it.~~ Verified 2026-12-01 on fsn1: all three policies (website, shared app key, a bucket's own key) were created, and the next plan showed `No changes.` Enforcement, checked from pods with the shared app key and with a bucket's own key: each key reads, lists, writes and deletes in its own bucket, and gets `AccessDenied` on the other app bucket and the website bucket and on getting, putting or deleting its own bucket's policy or CORS. Hetzner only enforced "can't make files public" once the Deny statements were added (see below).
3. ~~`minio_s3_bucket_lifecycle` with only `abort_incomplete_multipart_upload` creates successfully on Hetzner.~~ Verified 2026-12-01 on fsn1 without a `filter`: `get-bucket-lifecycle-configuration` returns the rule `abort-incomplete-uploads`, `Prefix: ""`, `Status: Enabled`, `DaysAfterInitiation: 3`, on all three buckets.
4. ~~The image has `/etc/ssl/certs/ca-certificates.crt`, and `/etc/nginx/conf.d` is writable by the image user.~~ Verified in Docker (`make proxy-test`) and on the real cluster, where the proxy reaches the bucket over verified TLS.
5. ~~Removing the query string keeps percent-encoded paths intact when passed to the bucket.~~ Verified in Docker and against the real bucket: `/my%20file.html` serves `my file.html`, and `/?list-type=2` serves the home page, not a bucket listing.
6. ~~Whether the checksum env vars are needed with Hetzner.~~ Not needed, verified 2026-12-01: `aws s3 sync` with AWS CLI 2.42.7, and boto3 1.44.16 `put_object` plus a presigned multipart upload (2 × 5 MiB), all work with the default checksums (`when_supported`) as well as with `when_required`. The Secret keeps `when_required`, the safer choice for S3-compatible stores.

### Found in the real test (2026-12-01)

- **hel1 was full.** Creating any bucket there failed with `No more capacity in the given location.`, while fsn1 and nbg1 worked. The test cluster stayed in hel1 with its buckets in fsn1 (`object_storage_location = "fsn1"`), and everything worked across locations.
- **Two bucket headers leaked through the proxy:** `x-amz-storage-class: STANDARD` and Hetzner's own `Strict-Transport-Security: max-age=63072000`. The bucket's HSTS would have set a two-year policy for the site's domain. Both are now hidden, and the Docker test's fake bucket sends both.
- **CORS applied at once.** The preflight from the allowed origin returned `Access-Control-Allow-Origin` and `Access-Control-Expose-Headers: ETag` right after the apply, and another origin got 403. The README keeps Hetzner's "up to 15 minutes" warning.
- **Bucket outage:** with the pods' egress limited to DNS for 70 s, `/docs/` kept returning `docs` with `X-Cache-Status: STALE` from both pods, and both stayed Ready. A path never cached failed at once with 502.
- **App keys could make files public.** Hetzner lets the uploader of an object set its ACL, and accepts `x-amz-acl` and `x-amz-grant-*` headers that a presigned URL didn't sign. Before the fix, an app key could upload with `ACL=public-read`, with `GrantRead`/`GrantFullControl` for AllUsers, or call `put_object_acl`, and a browser holding a plain presigned PUT URL could add `x-amz-acl: public-read` or `x-amz-grant-read` itself; each of those files was then readable anonymously (200). `authenticated-read` stayed private. The app bucket policies now deny, for the app principal, `s3:PutObject` with a public canned ACL (`StringEquals` on `s3:x-amz-acl`), `s3:PutObject` with any of the five `s3:x-amz-grant-*` headers (one `StringLike "*"` statement each), and `s3:PutObjectAcl`/`s3:PutObjectVersionAcl`. Verified after the apply: all of those are refused (`AccessDenied`, or 403 for presigned requests) and every resulting file is private, while plain uploads, `ACL=private`, `ACL=bucket-owner-full-control`, presigned uploads and multipart uploads still work.
- **Hetzner evaluates `Null` the wrong way round.** A Deny with `Null: {"s3:x-amz-grant-read": "false"}` (AWS: "the header is present") blocked every upload without the header and let uploads with it through. `StringLike: {"s3:x-amz-grant-read": "*"}` works as intended. The module test forbids `Null` in the app policies.
- **Remaining gap: starting a multipart upload.** `create_multipart_upload(ACL="public-read")` is accepted even with the Deny statements, and the completed file is public. Only code holding an app key can start a multipart upload (browsers get presigned URLs for the parts), so the README tells apps never to pass a user-chosen ACL or presign that call. `put-public-access-block` with `IgnorePublicAcls=true` closes the gap completely (every public-ACL file then answers 403, and uploads keep working), but the MinIO provider has no resource for it, and adding the AWS provider to every user of the module for one setting was judged too heavy, so the README gives the one-time command instead. `BlockPublicAcls=true` must stay off: on Hetzner it refused every upload from the app keys, private ones too.
- **A refused upload spoils the connection.** Hetzner answers before reading the upload body, so the next request on the same keep-alive connection fails with `MethodNotAllowed`. The first round's "list another bucket → MethodNotAllowed" results were this; with a fresh connection per call they are `AccessDenied`.
- **Removing a bucket protects its files.** Dropping the team bucket (still holding files from its own key) from `app_buckets` deleted its Secret, policy, lifecycle rule and its Terraform-owned namespace `team-test`, then stopped with `bucket "deya-k3s-test-team" is not empty. Set force_destroy = true …`.
- **Destroy with `object_storage_force_destroy = true`** removed the cluster and the website bucket, and the admin key emptied and deleted the app buckets, including the files Keys B and C had uploaded from the other project. Afterwards no bucket was listed in any location and the Hetzner Cloud project had no servers, load balancers, volumes, IPs or networks left.
- **The MinIO provider can't delete CORS rules on Hetzner.** `minioDeleteBucketCors` (v3.48.0, unchanged on the main branch) calls `SetBucketCors` with an empty rule list, which minio-go sends as a PUT of an empty `<CORSConfiguration>`; Hetzner answers `MalformedXML`. Only a nil config makes minio-go send `DELETE ?cors`, which Hetzner accepts (`aws s3api delete-bucket-cors` worked). So removing `cors_origins` or destroying a bucket with CORS fails, and Terraform always deletes the CORS rule before its bucket. The README gives the workaround (`aws s3api delete-bucket-cors`, then `terraform state rm` of the CORS resource); the real fix belongs in the provider.
- **AWS CLI 2.42.7 hides Hetzner's errors.** Hetzner sends an empty `<Message>`, and the CLI then fails with `argument of type 'NoneType' is not a container or iterable` instead of showing the error. `--debug` shows the real code (`InvalidAccessKeyId`, `SignatureDoesNotMatch`).

## Out of scope

- Versioning, Object Lock, bucket quotas.
- Bucket notifications (not supported by Hetzner).
- A CDN in front of the site.
- Moving Terraform state into a bucket.
- The application code that creates presigned URLs.
- Bumping the nginx image (1.30.6 → 1.30.8).
