locals {
  name   = "default-backend"
  labels = { "app.kubernetes.io/name" = local.name }
  hosts  = [var.domain, "healthy.${var.domain}"]
}

resource "kubernetes_namespace_v1" "apps" {
  metadata {
    name = var.namespace
  }
}

resource "kubernetes_deployment_v1" "default_backend" {
  metadata {
    name      = local.name
    namespace = kubernetes_namespace_v1.apps.metadata[0].name
    labels    = local.labels
  }
  spec {
    replicas = 1
    selector {
      match_labels = local.labels
    }
    template {
      metadata {
        labels = local.labels
      }
      spec {
        security_context {
          run_as_non_root = true
          seccomp_profile {
            type = "RuntimeDefault"
          }
        }
        container {
          name  = "nginx"
          image = var.image
          port {
            name           = "http"
            container_port = 8080
          }
          readiness_probe {
            http_get {
              path = "/"
              port = "http"
            }
          }
          resources {
            requests = { cpu = "10m", memory = "16Mi" }
            limits   = { memory = "64Mi" }
          }
          security_context {
            allow_privilege_escalation = false
            capabilities {
              drop = ["ALL"]
            }
          }
        }
      }
    }
  }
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
