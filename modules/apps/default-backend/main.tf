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

resource "kubernetes_namespace_v1" "apps" {
  metadata {
    name = var.namespace
  }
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
        # The proxy keeps its cache under 800 MB and doesn't cache files of 100 MB or more,
        # so this volume always has headroom and the pod is never evicted for filling it.
        dynamic "volume" {
          for_each = local.proxy ? [1] : []
          content {
            name = "cache"
            empty_dir {
              size_limit = "2Gi"
            }
          }
        }
      }
    }
  }

  depends_on = [kubernetes_config_map_v1.nginx]
}

resource "kubernetes_service_v1" "default_backend" {
  metadata {
    name      = local.name
    namespace = kubernetes_namespace_v1.apps.metadata[0].name
    labels    = local.labels
  }
  spec {
    selector = local.labels
    port {
      name        = "http"
      port        = 80
      target_port = "http"
    }
  }
}

# Served by the bundled Traefik. external-dns creates the DNS records from the hosts,
# cert-manager issues the certificate.
resource "kubernetes_ingress_v1" "default_backend" {
  metadata {
    name      = local.name
    namespace = kubernetes_namespace_v1.apps.metadata[0].name
    annotations = {
      "cert-manager.io/cluster-issuer" = var.cluster_issuer
    }
  }
  spec {
    ingress_class_name = "traefik"
    tls {
      hosts       = local.hosts
      secret_name = "${local.name}-tls"
    }
    dynamic "rule" {
      for_each = local.hosts
      content {
        host = rule.value
        http {
          path {
            path      = "/"
            path_type = "Prefix"
            backend {
              service {
                name = kubernetes_service_v1.default_backend.metadata[0].name
                port {
                  name = "http"
                }
              }
            }
          }
        }
      }
    }
  }
}
