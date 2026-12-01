
# Kubernetes K3S Terraform Module
This module is inspired by [cicdteam/terraform-hcloud-k3s](https://github.com/cicdteam/terraform-hcloud-k3s) with extra applications ready to be installed with ``` make apply```. All Applications are using HELM charts, and highly customizable.

## What gets deployed

### Cluster (always)
 - k3s servers and workers on a Hetzner private network. All node-to-node traffic (flannel vxlan, etcd, kubelet) stays on the private network; the firewall only opens SSH and the Kubernetes API publicly (`firewall_ssh_source_ips`, `firewall_kube_api_source_ips`).
 - [Hetzner Cloud Controller Manager](https://github.com/hetznercloud/hcloud-cloud-controller-manager) and [CSI driver](https://github.com/hetznercloud/csi-driver), installed from the official charts at `https://charts.hetzner.cloud` through the k3s Helm controller. The default StorageClass is `hcloud-volumes`.
 - The k3s bundled [Traefik](https://docs.k3s.io/networking/networking-services#traefik-ingress-controller) as ingress controller, behind a Hetzner load balancer that reaches the nodes over the private network.

The Hetzner API token is sent to the cluster over SSH after boot and is never written to cloud-init `user_data`, which any pod can read from the Hetzner metadata service.

### Apps (`enable_apps = true`)
DNS is managed in **Cloudflare** (`default_domain` must be a Cloudflare zone):
 - [cert-manager](https://cert-manager.io/) from the official chart, with a Let's Encrypt `ClusterIssuer` (`<cluster_issuer_name>-stage` or `-prod`). Challenges: `HTTP01` through Traefik, or `DNS01_CLOUDFLARE`.
 - [external-dns](https://kubernetes-sigs.github.io/external-dns/) from the official kubernetes-sigs chart: creates Cloudflare records for every Ingress host in `default_domain` (`upsert-only`, owner ID `cluster_name`).
 - A default backend (unprivileged official nginx image) answering on `default_domain` and `healthy.<default_domain>` with a cert-manager certificate. Handy as an end-to-end check of DNS, TLS and ingress.

Create a Cloudflare **API token** (My Profile → API Tokens) with *Zone → Zone → Read* and *Zone → DNS → Edit* and pass it as `cloud_flare_api_token`. If you limit the token to one zone, also set `cloud_flare_zone_id`.

Moving a domain from Cloudflare to Hetzner DNS: see [docs/dns-migration-cloudflare-to-hetzner.md](docs/dns-migration-cloudflare-to-hetzner.md).

***refer to [Inputs](#Inputs) for more options***


### Object Storage (optional)
[Hetzner Object Storage](https://www.hetzner.com/storage/object-storage/) buckets, created with the [MinIO provider](https://registry.terraform.io/providers/aminueza/minio/latest), because the hcloud provider can't manage Object Storage. Nothing is created until you name a bucket. Hetzner charges €6.49/month (excl. VAT) from the hour the first bucket exists, even an empty one; that includes 1 TB of storage and 1 TB of outbound traffic.
 - **Website bucket** (`website_bucket`, needs `enable_apps = true`): a public bucket whose files the default backend serves on `default_domain`. The default backend becomes a caching nginx proxy with two replicas:
   - `/` and folders serve their `index.html`; missing pages serve `404.html`, or `/index.html` with `website_spa = true`.
   - Query strings never reach the bucket.
   - Files are cached on the pods' disk and revalidated after a minute, and cached pages keep working while the bucket is unreachable.
   - Files of 100 MB or more are passed through without caching; link big downloads straight to the bucket (`https://<bucket>.<location>.your-objectstorage.com/<file>`).
   - The site answers 404 until you publish files, and for up to 15 minutes after the first apply while Hetzner applies the bucket policy.
 - **App buckets** (`app_buckets`): private buckets for your apps, for example for user uploads. Each one gets a Secret `<bucket>-s3` holding an app key, a separate key from a second Hetzner project: the bucket's own key if you give it one (`access_key`), or else the app key shared by the buckets without one. A bucket's policy lets its key read, write and delete files and run multipart uploads, and nothing else: the key can't touch the website bucket or change any bucket's settings. Buckets on the shared key aren't kept apart: a pod that can read one of their Secrets can use all of them. Give each app's bucket its own key to keep apps apart (see "Object Storage keys" below). `cors_origins` lets browsers upload straight to a bucket, and unfinished uploads are deleted after `abort_uploads_days`.


## Example
```terraform
module "k3s-ext" {
   source                       = "deyaeddin/k3s-ext/hcloud"
   version                      = "0.2.0-rc.1"
   cloud_flare_api_token        = "<Cloudflare API token: Zone:Read + DNS:Edit>"
   default_domain               = "example.com"  // a Cloudflare zone
   cert_manager_solver_type     = "DNS01_CLOUDFLARE"
   hcloud_masters_extra_scripts = []
   hcloud_node_extra_scripts    = []
   hcloud_token                 = "<Hetzner Cloud api token>"
   issuer_email                 = "admin@example.com"
   enable_apps                  = true

   //optional
   k3s_version                  = "v1.37.2+k3s1"
   hcloud_location              = "hel1"         // "fsn1", "nbg1"
   master_groups_type           = "cx33"         # 4 vCPU, 8 GB RAM, 80 GB Disk space
   master_groups_count          = 3              // Odd number for HA enabled
   node_groups = {                               // NOTE: pass emtpy map to use a single master
      "cx23" = 4
      "cpx22" = 2
   }

   // optional: Object Storage (see "Object Storage keys" below)
   // object_storage_access_key     = "<S3 access key, cluster project>"
   // object_storage_app_access_key = "<S3 access key, second empty project>"
   // object_storage_app_project_id = "<ID of the second project>"
   // website_bucket                = "example-com-site"
   // app_buckets = {
   //   "example-com-uploads" = { cors_origins = ["https://app.example.com"] }
   //   "example-com-reports" = { access_key = "<S3 access key for this bucket only, second project>" }
   // }
}
```

## Requirements to init/plan/apply
Required tools on the machine that runs Terraform:
 - [terraform](https://developer.hashicorp.com/terraform/install) >= 1.8 (tested with 1.17)
 - `ssh`: Terraform connects to the first master as root to install the add-ons and fetch the kubeconfig, so that machine must be allowed by `firewall_ssh_source_ips`
 - [kubectl](https://kubernetes.io/docs/tasks/tools/install-kubectl/)
 - [jq](https://jqlang.org/download/)
 - [aws CLI](https://docs.aws.amazon.com/cli/latest/userguide/getting-started-install.html) (optional, to publish a website bucket)
 - [graphviz](https://graphviz.org/download/) (optional)
 - [terraform-docs](https://github.com/terraform-docs/terraform-docs) (optional)
 - [shellspec](https://shellspec.info/) (optional)


## Operating the cluster

 - **First apply with `enable_apps = true`:** the Helm and Kubernetes providers need the cluster's kubeconfig when Terraform *plans*, and on a new cluster it is only written during the apply. So the first `terraform apply` creates the cluster (the `apps_status` output says the apps are pending) and a second `terraform apply` installs the apps. The providers always use `k3s_config_file` with the context `cluster_name`, never your default kubectl context.

 - **Upgrading k3s:** changing `k3s_version` does not touch existing servers (`user_data` changes are ignored, so servers are never recreated by accident). It is used for servers created later. Upgrade running nodes in place, for example with the [system-upgrade-controller](https://docs.k3s.io/upgrades/automated), servers before workers.
 - **Changing the OS image:** unlike `k3s_version`, changing `image` (e.g. `ubuntu-24.04` → `ubuntu-26.04`) makes Terraform **destroy and recreate every server**, including the masters, so the cluster and its etcd data are rebuilt. Only change it on a new cluster, or upgrade the OS in place on running servers (`do-release-upgrade`) and leave `image` as it is.
 - **Visitors' IP addresses:** by default Traefik and your apps see the load balancer's private address as the client. Set `lb_hcloud_proxy_protocol = true` and the load balancer sends each visitor's address in a PROXY protocol header, which Traefik reads and passes on in `X-Forwarded-For` / `X-Real-Ip`. Traefik only trusts the header on connections from `hcloud_network_ip_range` and the pod network (`10.42.0.0/16`), and still accepts connections without it, so traffic from inside the cluster keeps working. Because the pod network is trusted, a workload running in the cluster can connect to Traefik directly and send a forged address, so don't rely on the visitor's address alone for security checks (such as IP allowlists) if you run workloads you don't trust. On a running cluster, turning it on causes about 10–15 seconds of failed requests, because the load balancer starts sending the header before the new Traefik pod is ready; turning it off is close to seamless.
 - **Upgrading the CCM, CSI driver or Traefik settings:** change `hcloud_ccm_chart_version` / `hcloud_csi_chart_version` (or `modules/hcloud/addons/templates/addons.yaml`) and run `terraform apply`. The manifests are re-pushed and the k3s Helm controller upgrades the charts.
 - **Destroying:** load balancers and volumes created by Kubernetes are not in Terraform state. With `cleanup_on_destroy = true` (default), `terraform destroy` first removes Traefik, every LoadBalancer Service and every PVC so the CCM and CSI driver delete them in Hetzner. Check the Hetzner console afterwards if the master was unreachable.
 - **Upgrading to this version:** run `terraform init` after upgrading: the module now needs the aminueza/minio provider even when no bucket is configured. Without buckets nothing is created and Hetzner isn't contacted.
 - **Object Storage keys:** Hetzner creates S3 keys only in the Console, and a key can use every bucket in its own project. You need two keys, and can add one per app bucket:
   1. An **admin key** in the cluster's project (Console → Security → S3 credentials). Terraform creates the buckets with it, and you publish the website with it. It goes in `object_storage_access_key` / `object_storage_secret_key` and is never stored in the cluster.
   2. An **app key** in a second, empty project that you create just for it. A key from another project can do nothing until a bucket policy allows it, so pods get only what the app bucket policies grant. It goes in `object_storage_app_access_key` / `object_storage_app_secret_key`, with that project's ID (the number in `https://console.hetzner.com/projects/<id>/…`) in `object_storage_app_project_id`. The second project costs nothing while it has no buckets. Every app bucket without a key of its own shares this key: a pod that can read one of their Secrets can use all of them, whichever namespace the Secret is in.
   3. Optionally, **a key per app bucket**, so one app can't reach another app's files. Create another S3 key in the second project for each bucket (the same project, so it still starts with no access). Put its access key in the bucket's `access_key` and its secret key in `app_bucket_secret_keys`, keyed by bucket name. That bucket's policy then allows only its own key, and its Secret holds that key; the shared app key can't use it, and its key can't use any other bucket. Once every app bucket has its own key, you can leave out the shared app key. For example:
      ```terraform
      object_storage_app_project_id = "<ID of the second project>"
      app_buckets = {
        "my-uploads" = { access_key = "<S3 access key for my-uploads, second project>" }
        "my-reports" = { access_key = "<S3 access key for my-reports, second project>", namespace = "reports" }
      }
      ```
      ```bash
      export TF_VAR_app_bucket_secret_keys='{"my-uploads" = "<secret key>", "my-reports" = "<secret key>"}'
      ```
      Giving an existing bucket its own key (or taking it away) changes the bucket's policy and its Secret on the next apply. Restart the bucket's pods afterwards, and expect the new key to be refused for up to 15 minutes while Hetzner applies the new policy.

   Pass the secret keys as environment variables (`TF_VAR_object_storage_secret_key`, `TF_VAR_object_storage_app_secret_key`, `TF_VAR_app_bucket_secret_keys`), not in a committed tfvars file. They are kept in the Terraform state, so keep the state private. Even with a key per bucket, anyone who can read a bucket's Secret can use that bucket, so keep workloads you don't trust away from the Secrets in its namespace.
 - **Publishing the website:** with the admin key in `AWS_ACCESS_KEY_ID` / `AWS_SECRET_ACCESS_KEY`, run the command from `terraform output -raw website_upload_command` (`aws s3 sync ./public s3://<bucket> --endpoint-url https://<location>.your-objectstorage.com --region <location>`). Changes show within about a minute. Upload in two passes, so only fingerprinted files get a year-long cache (a year-long cache on HTML can't be taken back from visitors' browsers): first `aws s3 sync ./public/assets s3://<bucket>/assets --endpoint-url https://<location>.your-objectstorage.com --region <location> --cache-control "public, max-age=31536000, immutable"`, then `aws s3 sync ./public s3://<bucket> --endpoint-url https://<location>.your-objectstorage.com --region <location> --exclude "assets/*"` for everything else. Add `--delete` to remove files you deleted locally. Link folder pages with a trailing slash (`/docs/`): `/docs` is served without a redirect, so relative links on it would resolve against `/`. Visitors can see object metadata (`x-amz-meta-*`), so don't put private data there.
 - **Using an app bucket from a pod:** load its Secret with `envFrom`:
   ```yaml
   envFrom:
     - secretRef:
         name: my-uploads-s3
   ```
   The AWS CLI and SDKs read `AWS_ACCESS_KEY_ID`, `AWS_SECRET_ACCESS_KEY`, `AWS_ENDPOINT_URL_S3`, `AWS_REGION` and `AWS_DEFAULT_REGION` on their own, and `S3_BUCKET` holds the bucket name. `AWS_ENDPOINT_URL_S3` needs an AWS SDK or CLI from 2023 or later. After changing a bucket's key, restart its pods (`kubectl rollout restart deployment/<name>`), because they read the Secret only when they start.
 - **Large uploads from browsers:** let browsers upload straight to the bucket instead of through your app:
   1. The app creates a multipart upload and returns presigned URLs for the parts.
   2. The browser `PUT`s each part to the bucket.
   3. The app completes the upload.

   The uploaded data never passes through Traefik, whose default 60-second read timeout would cut off long uploads. [Uppy](https://uppy.io/docs/aws-s3/) handles the browser side, and any AWS SDK presigner handles the server side. Hetzner sends no upload notifications, so the app learns that an upload finished from the browser's "complete" call. Put the app's origin in `cors_origins`.
 - **App bucket files stay private:** Hetzner lets whoever uploads a file set its ACL, and it accepts `x-amz-acl` and `x-amz-grant-*` headers that a presigned URL didn't sign, so without a guard a browser could make its own upload public. The app bucket policies therefore refuse public ACLs, ACL grant headers and ACL changes from the app keys. One gap remains: Hetzner doesn't check the ACL when a multipart upload starts, so code holding an app key can still create a public file that way. Start multipart uploads in your app, never pass an ACL that a user chose, and never give a browser a presigned URL for starting one. To close the gap completely, run this once per app bucket, with the admin key:
   ```bash
   aws s3api put-public-access-block --bucket <bucket> --endpoint-url https://<location>.your-objectstorage.com --region <location> \
     --public-access-block-configuration BlockPublicAcls=false,IgnorePublicAcls=true,BlockPublicPolicy=false,RestrictPublicBuckets=false
   ```
   Hetzner then ignores public ACLs when serving files. Keep `BlockPublicAcls` off: on Hetzner it refuses every upload from the app keys, private ones too. Terraform doesn't manage this setting, because the MinIO provider has no resource for it, so run the command again if you recreate a bucket.
 - **Bucket changes take a while:** Hetzner can take up to 15 minutes to apply new CORS rules and bucket policies everywhere, so browser uploads may fail for a few minutes after the first apply.
 - **A location can be full:** if creating a bucket fails with `No more capacity in the given location`, set `object_storage_location` to another location (`fsn1`, `nbg1` or `hel1`). The buckets don't have to be in the cluster's location; the site and the apps reach them over the internet either way.
 - **Unclear AWS CLI errors:** Hetzner's errors carry an empty message, and some AWS CLI versions then fail with `argument of type 'NoneType' is not a container or iterable` instead of showing the error. Add `--debug` and look for `<Code>`: `InvalidAccessKeyId` means the access key is wrong, `SignatureDoesNotMatch` means the secret key is wrong. After Hetzner refuses an upload, the next request on the same connection can fail with `MethodNotAllowed`, so look at the first error.
 - **Destroying with buckets:**
   - `terraform destroy` stops at a bucket that still holds files, so uploads are never deleted by accident. Empty the bucket first, or set `object_storage_force_destroy = true` and apply.
   - Keep `object_storage_access_key` / `object_storage_secret_key` set until the buckets are destroyed; Terraform needs them to delete the buckets.
   - Removing a bucket's `cors_origins`, or destroying a bucket that has them, fails with `deleting CORS configuration (<bucket>): The XML you provided was not well-formed`. The MinIO provider (v3.48.0) deletes CORS rules by uploading an empty set, which Hetzner refuses. Delete the rules yourself, make Terraform forget them (`terraform state list | grep bucket_cors` shows the address), then run the apply or destroy again:
     ```bash
     aws s3api delete-bucket-cors --bucket <bucket> --endpoint-url https://<location>.your-objectstorage.com --region <location>
     terraform state rm '<address of minio_s3_bucket_cors.app["<bucket>"]>'
     ```
   - Namespaces created for app buckets belong to Terraform: removing the last app bucket that uses one, or changing its `namespace`, deletes the namespace and everything in it, including PVCs and their Hetzner volumes, on the next apply, not only on destroy. Keep data you can't lose out of them.
   - App buckets are created even with `enable_apps = false`, but their Secrets are not.

## Known issues

 - **Ubuntu 26.04: processes in a container can't signal each other.** With the default `image = "ubuntu-26.04"` and k3s v1.37.2, AppArmor denies signals sent between processes inside the same container (`kill` fails with "Permission denied"). This affects workloads that signal their own children, such as nginx reloading or stopping its workers, PostgreSQL, or `tini`/`dumb-init` forwarding signals. It is [k3s-io/k3s#13625](https://github.com/k3s-io/k3s/issues/13625): containerd's AppArmor profile doesn't match the stacked profile labels of newer kernels. containerd has merged the fix ([containerd/containerd#14590](https://github.com/containerd/containerd/pull/14590)), and k3s will include it once it moves to containerd v2.3.8 or later. Until then, either set `image = "ubuntu-24.04"` (not affected) or run the affected pods without AppArmor (`securityContext.appArmorProfile.type: Unconfined`), which removes that layer of confinement for them.

## Requirements

| Name | Version |
| ---- | ------- |
| <a name="requirement_terraform"></a> [terraform](#requirement\_terraform) | >= 1.8.0 |
| <a name="requirement_hcloud"></a> [hcloud](#requirement\_hcloud) | ~> 1.70 |
| <a name="requirement_helm"></a> [helm](#requirement\_helm) | ~> 3.3 |
| <a name="requirement_kubernetes"></a> [kubernetes](#requirement\_kubernetes) | ~> 3.6 |
| <a name="requirement_local"></a> [local](#requirement\_local) | ~> 2.9 |
| <a name="requirement_minio"></a> [minio](#requirement\_minio) | ~> 3.48 |
| <a name="requirement_random"></a> [random](#requirement\_random) | ~> 3.9 |

## Providers

| Name | Version |
| ---- | ------- |
| <a name="provider_hcloud"></a> [hcloud](#provider\_hcloud) | 1.70.2 |
| <a name="provider_terraform"></a> [terraform](#provider\_terraform) | n/a |

## Modules

| Name | Source | Version |
| ---- | ------ | ------- |
| <a name="module_apps"></a> [apps](#module\_apps) | ./modules/apps | n/a |
| <a name="module_hcloud"></a> [hcloud](#module\_hcloud) | ./modules/hcloud | n/a |
| <a name="module_object_storage"></a> [object\_storage](#module\_object\_storage) | ./modules/object-storage | n/a |

## Resources

| Name | Type |
| ---- | ---- |
| [hcloud_ssh_key.default](https://registry.terraform.io/providers/hetznercloud/hcloud/latest/docs/resources/ssh_key) | resource |
| [terraform_data.object_storage_checks](https://registry.terraform.io/providers/hashicorp/terraform/latest/docs/resources/data) | resource |

## Inputs

| Name | Description | Type | Default | Required |
| ---- | ----------- | ---- | ------- | :------: |
| <a name="input_app_bucket_secret_keys"></a> [app\_bucket\_secret\_keys](#input\_app\_bucket\_secret\_keys) | Secret key of each app bucket that sets access\_key, keyed by bucket name. Pass it in the TF\_VAR\_app\_bucket\_secret\_keys environment variable, not in a committed tfvars file | `map(string)` | `{}` | no |
| <a name="input_app_buckets"></a> [app\_buckets](#input\_app\_buckets) | Private buckets for apps, keyed by bucket name. Each gets a Secret <bucket>-s3 with its app key in namespace (default: default\_namespace; any other namespace must not exist yet: Terraform creates it, and deletes it with everything in it once no app bucket uses it). access\_key gives the bucket a key of its own: another S3 key from the second project, whose secret key goes in app\_bucket\_secret\_keys. The bucket's policy then allows only that key, and its Secret holds it. Buckets without access\_key share object\_storage\_app\_access\_key, so namespaces don't isolate them from each other. cors\_origins lets browsers upload from those origins; unfinished multipart uploads are deleted after abort\_uploads\_days | <pre>map(object({<br/>    namespace          = optional(string)<br/>    access_key         = optional(string)<br/>    cors_origins       = optional(list(string), [])<br/>    abort_uploads_days = optional(number, 3)<br/>  }))</pre> | `{}` | no |
| <a name="input_cert_manager_solver_type"></a> [cert\_manager\_solver\_type](#input\_cert\_manager\_solver\_type) | How cert-manager proves domain ownership: HTTP01 (through Traefik) or DNS01\_CLOUDFLARE | `string` | `"HTTP01"` | no |
| <a name="input_cert_manager_version"></a> [cert\_manager\_version](#input\_cert\_manager\_version) | cert-manager Helm chart version (https://charts.jetstack.io) | `string` | `"v1.21.3"` | no |
| <a name="input_cleanup_on_destroy"></a> [cleanup\_on\_destroy](#input\_cleanup\_on\_destroy) | On destroy, delete the Hetzner load balancers and volumes that Kubernetes created (they are not in Terraform state) | `bool` | `true` | no |
| <a name="input_cloud_flare_api_proxied"></a> [cloud\_flare\_api\_proxied](#input\_cloud\_flare\_api\_proxied) | Create the DNS records as proxied (orange cloud) in Cloudflare | `bool` | `false` | no |
| <a name="input_cloud_flare_api_token"></a> [cloud\_flare\_api\_token](#input\_cloud\_flare\_api\_token) | Cloudflare API token with Zone:Read and DNS:Edit for default\_domain. Used by external-dns and by cert-manager with DNS01\_CLOUDFLARE. Required with enable\_apps | `string` | `null` | no |
| <a name="input_cloud_flare_zone_id"></a> [cloud\_flare\_zone\_id](#input\_cloud\_flare\_zone\_id) | Optional Cloudflare zone ID. Set it when the API token is scoped to that zone only (external-dns --zone-id-filter) | `string` | `null` | no |
| <a name="input_cluster_issuer_name"></a> [cluster\_issuer\_name](#input\_cluster\_issuer\_name) | Name prefix of the cert-manager ClusterIssuer (-prod or -stage is appended) | `string` | `"letsencrypt"` | no |
| <a name="input_cluster_name"></a> [cluster\_name](#input\_cluster\_name) | Cluster name (prefix for all resource names) | `string` | `"my-cluster"` | no |
| <a name="input_default_backend_image"></a> [default\_backend\_image](#input\_default\_backend\_image) | Image of the default backend; must serve HTTP on port 8080 as a non-root user | `string` | `"docker.io/nginxinc/nginx-unprivileged:1.30.6-alpine"` | no |
| <a name="input_default_domain"></a> [default\_domain](#input\_default\_domain) | Root domain (a Cloudflare zone) for the default backend and external-dns, e.g. example.com. Required with enable\_apps | `string` | `null` | no |
| <a name="input_default_namespace"></a> [default\_namespace](#input\_default\_namespace) | Namespace for the default backend | `string` | `"apps"` | no |
| <a name="input_enable_apps"></a> [enable\_apps](#input\_enable\_apps) | Install cert-manager, external-dns (Cloudflare) and the default backend. On a new cluster they are installed by the apply after the one that creates it | `bool` | `false` | no |
| <a name="input_external_dns_chart_version"></a> [external\_dns\_chart\_version](#input\_external\_dns\_chart\_version) | external-dns Helm chart version (https://kubernetes-sigs.github.io/external-dns/) | `string` | `"1.24.0"` | no |
| <a name="input_firewall_kube_api_source_ips"></a> [firewall\_kube\_api\_source\_ips](#input\_firewall\_kube\_api\_source\_ips) | CIDRs allowed to reach the Kubernetes API (port 6443) | `list(string)` | <pre>[<br/>  "0.0.0.0/0",<br/>  "::/0"<br/>]</pre> | no |
| <a name="input_firewall_ssh_source_ips"></a> [firewall\_ssh\_source\_ips](#input\_firewall\_ssh\_source\_ips) | CIDRs allowed to SSH (port 22) into the servers. Terraform SSHes into the first master, so keep the machine you run it from in this list | `list(string)` | <pre>[<br/>  "0.0.0.0/0",<br/>  "::/0"<br/>]</pre> | no |
| <a name="input_hcloud_ccm_chart_version"></a> [hcloud\_ccm\_chart\_version](#input\_hcloud\_ccm\_chart\_version) | Version of the hcloud-cloud-controller-manager Helm chart (https://charts.hetzner.cloud) | `string` | `"1.39.3"` | no |
| <a name="input_hcloud_csi_chart_version"></a> [hcloud\_csi\_chart\_version](#input\_hcloud\_csi\_chart\_version) | Version of the hcloud-csi Helm chart (https://charts.hetzner.cloud) | `string` | `"2.24.3"` | no |
| <a name="input_hcloud_location"></a> [hcloud\_location](#input\_hcloud\_location) | Hetzner location where servers are created, e.g. hel1 (Helsinki), fsn1 (Falkenstein), nbg1 (Nuremberg) | `string` | `"hel1"` | no |
| <a name="input_hcloud_masters_extra_scripts"></a> [hcloud\_masters\_extra\_scripts](#input\_hcloud\_masters\_extra\_scripts) | Additional list of commands to be added to initial master server creation | `list(string)` | n/a | yes |
| <a name="input_hcloud_network_ip_range"></a> [hcloud\_network\_ip\_range](#input\_hcloud\_network\_ip\_range) | ip\_range of the main network | `string` | `"10.0.0.0/8"` | no |
| <a name="input_hcloud_network_subnet_ip_range"></a> [hcloud\_network\_subnet\_ip\_range](#input\_hcloud\_network\_subnet\_ip\_range) | ip\_range of the subnetwork | `string` | `"10.0.0.0/16"` | no |
| <a name="input_hcloud_network_subnet_type"></a> [hcloud\_network\_subnet\_type](#input\_hcloud\_network\_subnet\_type) | subnet type | `string` | `"cloud"` | no |
| <a name="input_hcloud_network_subnet_zone"></a> [hcloud\_network\_subnet\_zone](#input\_hcloud\_network\_subnet\_zone) | Subnet Zon | `string` | `"eu-central"` | no |
| <a name="input_hcloud_node_extra_scripts"></a> [hcloud\_node\_extra\_scripts](#input\_hcloud\_node\_extra\_scripts) | Additional list of commands to be added to initial node server creation | `list(string)` | n/a | yes |
| <a name="input_hcloud_token"></a> [hcloud\_token](#input\_hcloud\_token) | Hetzner cloud auth token | `any` | n/a | yes |
| <a name="input_image"></a> [image](#input\_image) | Node boot image | `string` | `"ubuntu-26.04"` | no |
| <a name="input_issuer_email"></a> [issuer\_email](#input\_issuer\_email) | Email for the Let's Encrypt account. Required with enable\_apps | `string` | `null` | no |
| <a name="input_k3s_channel"></a> [k3s\_channel](#input\_k3s\_channel) | k3s channel (stable, latest, v1.19 and so on) | `string` | `"stable"` | no |
| <a name="input_k3s_config_file"></a> [k3s\_config\_file](#input\_k3s\_config\_file) | String path to config file | `string` | `"~/.kubeconfig/hetzner.config"` | no |
| <a name="input_k3s_version"></a> [k3s\_version](#input\_k3s\_version) | k3s version to install, e.g. v1.37.2+k3s1. Takes precedence over k3s\_channel. | `string` | `"v1.37.2+k3s1"` | no |
| <a name="input_lb_hcloud_location"></a> [lb\_hcloud\_location](#input\_lb\_hcloud\_location) | Location of the Hetzner load balancer in front of Traefik. Defaults to hcloud\_location | `string` | `null` | no |
| <a name="input_lb_hcloud_name"></a> [lb\_hcloud\_name](#input\_lb\_hcloud\_name) | Name of the Hetzner load balancer in front of Traefik. Defaults to <cluster\_name>-lb | `string` | `null` | no |
| <a name="input_lb_hcloud_protocol"></a> [lb\_hcloud\_protocol](#input\_lb\_hcloud\_protocol) | Protocol of the Hetzner load balancer services (tcp, http or https) | `string` | `"tcp"` | no |
| <a name="input_lb_hcloud_proxy_protocol"></a> [lb\_hcloud\_proxy\_protocol](#input\_lb\_hcloud\_proxy\_protocol) | Send the PROXY protocol from the Hetzner load balancer to Traefik, so apps see each visitor's IP address instead of the load balancer's. Traefik trusts the header only from the private network and the pod network | `bool` | `false` | no |
| <a name="input_letsencrypt_is_prod"></a> [letsencrypt\_is\_prod](#input\_letsencrypt\_is\_prod) | Use the Let's Encrypt production directory instead of staging | `bool` | `false` | no |
| <a name="input_master_groups_count"></a> [master\_groups\_count](#input\_master\_groups\_count) | Number of control plane nodes. | `number` | `1` | no |
| <a name="input_master_groups_type"></a> [master\_groups\_type](#input\_master\_groups\_type) | Node type (size) | `string` | `"cx23"` | no |
| <a name="input_node_groups"></a> [node\_groups](#input\_node\_groups) | Map of worker node groups, key is server\_type, value is count of nodes in group. NOTE: pass emtpy map to use a single master | `map(string)` | <pre>{<br/>  "cx23": 2,<br/>  "cx33": 1<br/>}</pre> | no |
| <a name="input_object_storage_access_key"></a> [object\_storage\_access\_key](#input\_object\_storage\_access\_key) | Access key of an S3 key from the cluster's Hetzner project. Terraform creates the buckets with it, and you publish the website with it. Never stored in the cluster. Required with website\_bucket or app\_buckets | `string` | `null` | no |
| <a name="input_object_storage_app_access_key"></a> [object\_storage\_app\_access\_key](#input\_object\_storage\_app\_access\_key) | Access key of the shared app key: an S3 key from a second, empty Hetzner project. App buckets without an access\_key of their own put it in their Secrets, and their bucket policies allow it object access on those buckets only, never the website bucket, a bucket with its own key, or bucket settings. Those buckets share it, so a pod that can read one of their Secrets can use all of them. Required while an app bucket has no access\_key | `string` | `null` | no |
| <a name="input_object_storage_app_project_id"></a> [object\_storage\_app\_project\_id](#input\_object\_storage\_app\_project\_id) | ID of the second Hetzner project, which holds the app keys: the number in https://console.hetzner.com/projects/<id>/... Required with app\_buckets | `string` | `null` | no |
| <a name="input_object_storage_app_secret_key"></a> [object\_storage\_app\_secret\_key](#input\_object\_storage\_app\_secret\_key) | Secret key of object\_storage\_app\_access\_key. Required while an app bucket has no access\_key | `string` | `null` | no |
| <a name="input_object_storage_force_destroy"></a> [object\_storage\_force\_destroy](#input\_object\_storage\_force\_destroy) | Let terraform destroy delete Object Storage buckets that still hold files. With false, destroy stops at a bucket that isn't empty | `bool` | `false` | no |
| <a name="input_object_storage_location"></a> [object\_storage\_location](#input\_object\_storage\_location) | Hetzner Object Storage location: fsn1, nbg1 or hel1. Defaults to hcloud\_location | `string` | `null` | no |
| <a name="input_object_storage_secret_key"></a> [object\_storage\_secret\_key](#input\_object\_storage\_secret\_key) | Secret key of object\_storage\_access\_key | `string` | `null` | no |
| <a name="input_private_key_path"></a> [private\_key\_path](#input\_private\_key\_path) | string path to private key which will be used to access all the servers including the nodes | `string` | `"~/.ssh/id_rsa"` | no |
| <a name="input_public_key_path"></a> [public\_key\_path](#input\_public\_key\_path) | string path to public key which will be used to access all the servers including the nodes | `string` | `"~/.ssh/id_rsa.pub"` | no |
| <a name="input_website_bucket"></a> [website\_bucket](#input\_website\_bucket) | Public bucket whose files the default backend serves on default\_domain, through a caching proxy. Bucket names are unique across all of Hetzner. null keeps the plain nginx page. Needs enable\_apps | `string` | `null` | no |
| <a name="input_website_spa"></a> [website\_spa](#input\_website\_spa) | For single-page apps: missing paths serve /index.html with status 200 instead of 404.html with status 404 | `bool` | `false` | no |

## Outputs

| Name | Description |
| ---- | ----------- |
| <a name="output_app_bucket_secrets"></a> [app\_bucket\_secrets](#output\_app\_bucket\_secrets) | Secret with the app key of each app bucket (its own key, or the shared one), as <namespace>/<name>. Empty until the apps are installed |
| <a name="output_apps_status"></a> [apps\_status](#output\_apps\_status) | Whether the apps (cert-manager, external-dns, default backend) are installed |
| <a name="output_kubeconfig"></a> [kubeconfig](#output\_kubeconfig) | Kubeconfig file and context of this cluster |
| <a name="output_master_internal_ipv4"></a> [master\_internal\_ipv4](#output\_master\_internal\_ipv4) | Private IP Address of the master node |
| <a name="output_master_ipv4"></a> [master\_ipv4](#output\_master\_ipv4) | Public IP Address of the master node |
| <a name="output_master_nodes_internal_ipv4"></a> [master\_nodes\_internal\_ipv4](#output\_master\_nodes\_internal\_ipv4) | Public IP Address of the master nodes in groups |
| <a name="output_master_nodes_ipv4"></a> [master\_nodes\_ipv4](#output\_master\_nodes\_ipv4) | Public IP Address of the master nodes in groups |
| <a name="output_nodes_ipv4"></a> [nodes\_ipv4](#output\_nodes\_ipv4) | Public IP Address of the worker nodes in groups |
| <a name="output_object_storage_endpoint"></a> [object\_storage\_endpoint](#output\_object\_storage\_endpoint) | S3 endpoint of the Object Storage location, or null when no bucket is configured |
| <a name="output_website_upload_command"></a> [website\_upload\_command](#output\_website\_upload\_command) | Publishes ./public to the website bucket. Run it with the admin key in AWS\_ACCESS\_KEY\_ID and AWS\_SECRET\_ACCESS\_KEY |
