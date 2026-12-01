variable "master_id" {
  description = "ID of the first k3s server"
  type        = string
}

variable "master_ipv4" {
  description = "Public IPv4 of the first k3s server (reached over SSH)"
  type        = string
}

variable "private_key_path" {
  description = "Path to the SSH private key for root on the servers"
  type        = string
}

variable "hcloud_token" {
  description = "Hetzner Cloud API token used by the CCM and CSI driver inside the cluster"
  type        = string
  sensitive   = true
}

variable "hcloud_network_id" {
  description = "ID of the private network the nodes are attached to"
  type        = string
}

variable "cluster_cidr" {
  description = "Pod CIDR of the cluster (k3s default)"
  type        = string
  default     = "10.42.0.0/16"
}

variable "ccm_chart_version" {
  description = "hcloud-cloud-controller-manager Helm chart version"
  type        = string
}

variable "csi_chart_version" {
  description = "hcloud-csi Helm chart version"
  type        = string
}

variable "lb_name" {
  description = "Name of the Hetzner load balancer in front of Traefik"
  type        = string
}

variable "lb_location" {
  description = "Location of the Hetzner load balancer in front of Traefik"
  type        = string
}

variable "lb_protocol" {
  description = "Protocol of the Hetzner load balancer services (tcp, http or https)"
  type        = string
}

variable "lb_proxy_protocol" {
  description = "Send the PROXY protocol from the Hetzner load balancer to Traefik"
  type        = bool
  default     = false
}

variable "network_ip_range" {
  description = "IP range of the private network the load balancer reaches the nodes through"
  type        = string
}

variable "cleanup_on_destroy" {
  description = "On destroy, delete the load balancers and volumes created by Kubernetes"
  type        = bool
  default     = true
}
