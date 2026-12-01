# Default backend in website mode: a caching proxy in front of the website bucket.
# Rendered by Terraform (modules/apps/default-backend). At start the image's entrypoint
# fills in the resolver taken from /etc/resolv.conf (15-local-resolvers.envsh + envsubst).

proxy_cache_path /var/cache/nginx/site levels=1:2 keys_zone=site:10m max_size=800m inactive=7d use_temp_path=off;

resolver ${resolver} valid=60s ipv6=off;
resolver_timeout 5s;

# Re-resolved while running (resolve), so new bucket addresses need no restart.
upstream website_bucket {
    zone website_bucket 64k;
    server ${upstream_host}:${upstream_port} resolve;
    keepalive 16;
    keepalive_timeout 30s;
}

# The object key: the path as the visitor sent it (still percent-encoded), without the
# query string, so visitors can't send S3 API requests (?acl, ?list-type=2, ...) through
# the site or skip the cache with random query strings. Folders get their index.html.
map $request_uri $site_key {
    "~^([^?]*/)(\?.*)?$"  $1index.html;
    "~^([^?]*)"           $1;
}

# Second try for a missing path without a file extension: /about -> /about/index.html.
map $site_key $site_key_dir {
    "~^(.*/[^/.]+)$"  $1/index.html;
    default           "";
}

# Files of 100 MB or more are passed through, not cached, so one big download can't fill
# the cache volume.
map $upstream_http_content_length $website_skip_cache {
    "~^[0-9]{9,}$"  1;
    default         0;
}

# Probes are answered locally, so a slow bucket never takes the pods out of service.
server {
    listen 8081;

    location = /healthz {
        access_log off;
        default_type text/plain;
        return 200 "ok\n";
    }

    location / {
        return 404;
    }
}

# healthy.<domain> checks DNS, TLS, ingress and the cluster, not the bucket.
server {
    listen 8080;
    server_name healthy.${domain};

    location / {
        access_log off;
        default_type text/plain;
        return 200 "ok\n";
    }
}

server {
    listen 8080 default_server;
    server_name ${domain};
    server_tokens off;

    if ($request_method !~ "^(GET|HEAD)$") {
        return 405;
    }

    gzip on;
    gzip_proxied any;
    gzip_vary on;
    gzip_types text/css text/plain text/xml text/javascript application/javascript application/json application/xml application/manifest+json image/svg+xml;

    proxy_http_version 1.1;
    # Visitors' request headers stay here: only Host and nginx's own cache revalidation
    # headers reach the bucket.
    proxy_pass_request_headers off;
    proxy_set_header Connection "";
    proxy_set_header Host ${bucket_host};
%{ if upstream_tls ~}
    proxy_ssl_server_name on;
    proxy_ssl_name ${bucket_host};
    proxy_ssl_verify on;
    proxy_ssl_verify_depth 3;
    proxy_ssl_trusted_certificate /etc/ssl/certs/ca-certificates.crt;
    proxy_ssl_session_reuse on;
%{ endif ~}
    proxy_connect_timeout 5s;
    proxy_read_timeout 30s;

    proxy_hide_header x-amz-request-id;
    proxy_hide_header x-amz-id-2;
    proxy_hide_header x-amz-version-id;
    proxy_hide_header x-rgw-object-type;
    proxy_hide_header x-amz-storage-class;
    # Hetzner's own HSTS policy, not this site's: Traefik terminates TLS for the domain.
    proxy_hide_header Strict-Transport-Security;
    proxy_hide_header Set-Cookie;
    proxy_ignore_headers Set-Cookie;

    proxy_cache site;
    proxy_cache_valid 200 ${cache_valid};
    proxy_cache_valid 403 404 10s;
    proxy_no_cache $website_skip_cache;
    proxy_cache_revalidate on;
    proxy_cache_use_stale error timeout updating http_500 http_502 http_503 http_504;
    proxy_cache_background_update on;
    proxy_cache_lock on;
    add_header X-Cache-Status $upstream_cache_status always;

    # A public bucket answers 403 for a missing key, because anonymous users can't list it.
    proxy_intercept_errors on;
    recursive_error_pages on;

    location / {
        proxy_cache_key $site_key;
        proxy_pass ${upstream_tls ? "https" : "http"}://website_bucket$site_key;
        error_page 403 404 = @dir;
    }

    location @dir {
        if ($site_key_dir = "") {
            return 404;
        }
        proxy_cache_key $site_key_dir;
        proxy_pass ${upstream_tls ? "https" : "http"}://website_bucket$site_key_dir;
        error_page 403 404 ${spa ? "=" : "=404"} @notfound;
    }

    location @notfound {
        set $notfound_key /${spa ? "index.html" : "404.html"};
        proxy_cache_key $notfound_key;
        proxy_pass ${upstream_tls ? "https" : "http"}://website_bucket$notfound_key;
        error_page 403 404 = @plain404;
    }

    location @plain404 {
        default_type text/plain;
        return 404 "Not found\n";
    }
}
