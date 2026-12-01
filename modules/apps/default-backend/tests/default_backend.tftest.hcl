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
      length(kubernetes_deployment_v1.default_backend.spec[0].strategy) == 0 &&
      length(kubernetes_deployment_v1.default_backend.spec[0].template[0].spec[0].affinity) == 0 &&
      length(kubernetes_deployment_v1.default_backend.spec[0].template[0].spec[0].container[0].liveness_probe) == 0 &&
      try(kubernetes_deployment_v1.default_backend.spec[0].template[0].metadata[0].annotations["checksum/config"], null) == null
    )
    error_message = "No strategy, affinity, liveness probe or config checksum without a website bucket."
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
      "proxy_no_cache $website_skip_cache;",
      "proxy_pass_request_headers off;",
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
      kubernetes_deployment_v1.default_backend.spec[0].template[0].spec[0].volume[1].empty_dir[0].size_limit == "2Gi"
    )
    error_message = "The config and a 2Gi cache volume must be mounted."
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
