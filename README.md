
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
}
```

## Requirements to init/plan/apply
Required tools on the machine that runs Terraform:
 - [terraform](https://developer.hashicorp.com/terraform/install) >= 1.8 (tested with 1.17)
 - `ssh`: Terraform connects to the first master as root to install the add-ons and fetch the kubeconfig, so that machine must be allowed by `firewall_ssh_source_ips`
 - [kubectl](https://kubernetes.io/docs/tasks/tools/install-kubectl/)
 - [jq](https://jqlang.org/download/)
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
| <a name="requirement_random"></a> [random](#requirement\_random) | ~> 3.9 |

## Providers

| Name | Version |
| ---- | ------- |
| <a name="provider_hcloud"></a> [hcloud](#provider\_hcloud) | 1.70.2 |

## Modules

| Name | Source | Version |
| ---- | ------ | ------- |
| <a name="module_apps"></a> [apps](#module\_apps) | ./modules/apps | n/a |
| <a name="module_hcloud"></a> [hcloud](#module\_hcloud) | ./modules/hcloud | n/a |

## Resources

| Name | Type |
| ---- | ---- |
| [hcloud_ssh_key.default](https://registry.terraform.io/providers/hetznercloud/hcloud/latest/docs/resources/ssh_key) | resource |

## Inputs

| Name | Description | Type | Default | Required |
| ---- | ----------- | ---- | ------- | :------: |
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
| <a name="input_private_key_path"></a> [private\_key\_path](#input\_private\_key\_path) | string path to private key which will be used to access all the servers including the nodes | `string` | `"~/.ssh/id_rsa"` | no |
| <a name="input_public_key_path"></a> [public\_key\_path](#input\_public\_key\_path) | string path to public key which will be used to access all the servers including the nodes | `string` | `"~/.ssh/id_rsa.pub"` | no |

## Outputs

| Name | Description |
| ---- | ----------- |
| <a name="output_apps_status"></a> [apps\_status](#output\_apps\_status) | Whether the apps (cert-manager, external-dns, default backend) are installed |
| <a name="output_kubeconfig"></a> [kubeconfig](#output\_kubeconfig) | Kubeconfig file and context of this cluster |
| <a name="output_master_internal_ipv4"></a> [master\_internal\_ipv4](#output\_master\_internal\_ipv4) | Private IP Address of the master node |
| <a name="output_master_ipv4"></a> [master\_ipv4](#output\_master\_ipv4) | Public IP Address of the master node |
| <a name="output_master_nodes_internal_ipv4"></a> [master\_nodes\_internal\_ipv4](#output\_master\_nodes\_internal\_ipv4) | Public IP Address of the master nodes in groups |
| <a name="output_master_nodes_ipv4"></a> [master\_nodes\_ipv4](#output\_master\_nodes\_ipv4) | Public IP Address of the master nodes in groups |
| <a name="output_nodes_ipv4"></a> [nodes\_ipv4](#output\_nodes\_ipv4) | Public IP Address of the worker nodes in groups |
