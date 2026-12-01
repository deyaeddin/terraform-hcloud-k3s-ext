# Renders the default backend's nginx template with the values the proxy test uses: a
# plain-HTTP fake bucket instead of Hetzner, and a 2-second cache lifetime. With tls = true
# it renders the production shape (a Hetzner bucket over HTTPS) for a syntax check.
variable "spa" {
  type    = bool
  default = false
}

variable "tls" {
  type    = bool
  default = false
}

output "config" {
  value = templatefile("${path.module}/../../../templates/default.conf.tpl", {
    domain        = "example.test"
    upstream_host = var.tls ? "site.hel1.your-objectstorage.com" : "fake-bucket"
    upstream_port = var.tls ? 443 : 8080
    upstream_tls  = var.tls
    bucket_host   = var.tls ? "site.hel1.your-objectstorage.com" : "site.bucket.test"
    spa           = var.spa
    cache_valid   = "2s"
    resolver      = "$${NGINX_LOCAL_RESOLVERS}"
  })
}
