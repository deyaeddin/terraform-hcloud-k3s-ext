
## Common
variable "hcloud_token" {
  description = "Hetzner cloud auth token"
  sensitive   = true
}

variable "k3s_config_file" {
  description = "String path to config file"
  default     = "~/.kubeconfig/hetzner.config"
}

variable "public_key_path" {
  description = "string path to public key which will be used to access all the servers including the nodes"
  default     = "~/.ssh/id_rsa.pub"
}

variable "private_key_path" {
  description = "string path to private key which will be used to access all the servers including the nodes"
  default     = "~/.ssh/id_rsa"
}

variable "enable_apps" {
  type        = bool
  description = "Install cert-manager, external-dns (Cloudflare) and the default backend. On a new cluster they are installed by the apply after the one that creates it"
  default     = false
}

## Hetzner Cloud
variable "hcloud_network_ip_range" {
  description = "ip_range of the main network "
  default     = "10.0.0.0/8"
}

variable "hcloud_network_subnet_type" {
  description = "subnet type"
  default     = "cloud"
}

variable "hcloud_network_subnet_zone" {
  description = "Subnet Zon"
  default     = "eu-central"
}

variable "hcloud_network_subnet_ip_range" {
  description = "ip_range of the subnetwork "
  default     = "10.0.0.0/16"
}

variable "cluster_name" {
  description = "Cluster name (prefix for all resource names)"
  default     = "my-cluster"
}

variable "hcloud_location" {
  description = "Hetzner location where servers are created, e.g. hel1 (Helsinki), fsn1 (Falkenstein), nbg1 (Nuremberg)"
  default     = "hel1"
}

variable "image" {
  description = "Node boot image"
  default     = "ubuntu-24.04"
}

variable "k3s_channel" {
  description = "k3s channel (stable, latest, v1.19 and so on)"
  default     = "stable"
}

variable "k3s_version" {
  description = "k3s version to install, e.g. v1.36.6+k3s1. Takes precedence over k3s_channel."
  default     = "v1.36.6+k3s1"
}

# "cx23" # 2 vCPU, 4 GB RAM, 40 GB Disk space
variable "node_groups" {
  description = "Map of worker node groups, key is server_type, value is count of nodes in group. NOTE: pass emtpy map to use a single master"
  type        = map(string)
  default = {
    "cx23" = 2
    "cx33" = 1
  }
}

variable "master_groups_type" {
  description = "Node type (size)"
  default     = "cx23"
  validation {
    condition     = can(regex("^(cx|cpx|ccx|cax)[0-9]{2}$", var.master_groups_type))
    error_message = "Must be a Hetzner Cloud server type name such as cx23, cx33, cpx22, ccx13 or cax11 (cax = ARM)."
  }
}

variable "master_groups_count" {
  description = "Number of control plane nodes."
  default     = 1
}

variable "firewall_ssh_source_ips" {
  description = "CIDRs allowed to SSH (port 22) into the servers. Terraform SSHes into the first master, so keep the machine you run it from in this list"
  type        = list(string)
  default     = ["0.0.0.0/0", "::/0"]
}

variable "firewall_kube_api_source_ips" {
  description = "CIDRs allowed to reach the Kubernetes API (port 6443)"
  type        = list(string)
  default     = ["0.0.0.0/0", "::/0"]
}

variable "hcloud_ccm_chart_version" {
  description = "Version of the hcloud-cloud-controller-manager Helm chart (https://charts.hetzner.cloud)"
  type        = string
  default     = "1.39.3"
}

variable "hcloud_csi_chart_version" {
  description = "Version of the hcloud-csi Helm chart (https://charts.hetzner.cloud)"
  type        = string
  default     = "2.24.3"
}

variable "cleanup_on_destroy" {
  description = "On destroy, delete the Hetzner load balancers and volumes that Kubernetes created (they are not in Terraform state)"
  type        = bool
  default     = true
}

variable "hcloud_masters_extra_scripts" {
  description = "Additional list of commands to be added to initial master server creation"
  type        = list(string)
}

variable "hcloud_node_extra_scripts" {
  description = "Additional list of commands to be added to initial node server creation"
  type        = list(string)
}


# Apps
variable "default_domain" {
  description = "Root domain (a Cloudflare zone) for the default backend and external-dns, e.g. example.com. Required with enable_apps"
  type        = string
  default     = null
}

variable "issuer_email" {
  description = "Email for the Let's Encrypt account. Required with enable_apps"
  type        = string
  default     = null
}

variable "cloud_flare_api_token" {
  description = "Cloudflare API token with Zone:Read and DNS:Edit for default_domain. Used by external-dns and by cert-manager with DNS01_CLOUDFLARE. Required with enable_apps"
  type        = string
  sensitive   = true
  default     = null
}

variable "cloud_flare_zone_id" {
  description = "Optional Cloudflare zone ID. Set it when the API token is scoped to that zone only (external-dns --zone-id-filter)"
  type        = string
  default     = null
}

variable "cloud_flare_api_proxied" {
  description = "Create the DNS records as proxied (orange cloud) in Cloudflare"
  type        = bool
  default     = false
}

variable "cert_manager_solver_type" {
  description = "How cert-manager proves domain ownership: HTTP01 (through Traefik) or DNS01_CLOUDFLARE"
  type        = string
  default     = "HTTP01"
  validation {
    condition     = contains(["HTTP01", "DNS01_CLOUDFLARE"], var.cert_manager_solver_type)
    error_message = "cert_manager_solver_type must be HTTP01 or DNS01_CLOUDFLARE."
  }
}

variable "cluster_issuer_name" {
  description = "Name prefix of the cert-manager ClusterIssuer (-prod or -stage is appended)"
  default     = "letsencrypt"
}

variable "letsencrypt_is_prod" {
  type        = bool
  description = "Use the Let's Encrypt production directory instead of staging"
  default     = false
}

variable "cert_manager_version" {
  description = "cert-manager Helm chart version (https://charts.jetstack.io)"
  type        = string
  default     = "v1.21.3"
}

variable "external_dns_chart_version" {
  description = "external-dns Helm chart version (https://kubernetes-sigs.github.io/external-dns/)"
  type        = string
  default     = "1.24.0"
}

variable "default_namespace" {
  description = "Namespace for the default backend"
  default     = "apps"
}

variable "default_backend_image" {
  description = "Image of the default backend; must serve HTTP on port 8080 as a non-root user"
  type        = string
  default     = "docker.io/nginxinc/nginx-unprivileged:1.30.6-alpine"
}

# Load balancer in front of Traefik (created by the Hetzner CCM)
variable "lb_hcloud_name" {
  description = "Name of the Hetzner load balancer in front of Traefik. Defaults to <cluster_name>-lb"
  type        = string
  default     = null
}

variable "lb_hcloud_location" {
  description = "Location of the Hetzner load balancer in front of Traefik. Defaults to hcloud_location"
  type        = string
  default     = null
}

variable "lb_hcloud_protocol" {
  description = "Protocol of the Hetzner load balancer services (tcp, http or https)"
  default     = "tcp"
}

variable "lb_hcloud_proxy_protocol" {
  description = "Send the PROXY protocol from the Hetzner load balancer to Traefik, so apps see each visitor's IP address instead of the load balancer's. Traefik trusts the header only from the private network and the pod network"
  type        = bool
  default     = false
}
