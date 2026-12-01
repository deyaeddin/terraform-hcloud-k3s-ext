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
