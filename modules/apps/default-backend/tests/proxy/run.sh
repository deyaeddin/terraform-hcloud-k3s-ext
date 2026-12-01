#!/usr/bin/env bash
# Runs the default backend's nginx proxy config in Docker in front of a fake bucket and
# checks its behaviour with curl. Needs docker, terraform and curl.
#   modules/apps/default-backend/tests/proxy/run.sh            missing paths -> 404.html
#   SPA=true modules/apps/default-backend/tests/proxy/run.sh   missing paths -> index.html
set -euo pipefail

here="$(cd "$(dirname "$0")" && pwd)"
image="${IMAGE:-docker.io/nginxinc/nginx-unprivileged:1.30.6-alpine}"
spa="${SPA:-false}"
name="default-backend-proxy-test-$$"
work="$(mktemp -d)"

cleanup() {
  docker rm -f "$name-bucket" "$name-proxy" >/dev/null 2>&1 || true
  docker network rm "$name" >/dev/null 2>&1 || true
  rm -rf "$work" "$here/render/terraform.tfstate" "$here/render/terraform.tfstate.backup"
}
trap cleanup EXIT

# Render the template the way the module does, pointed at the fake bucket.
terraform -chdir="$here/render" init -input=false >/dev/null
terraform -chdir="$here/render" apply -input=false -auto-approve -var "tls=true" >/dev/null
terraform -chdir="$here/render" output -raw config >"$work/tls.conf.template"
chmod 644 "$work/tls.conf.template"
terraform -chdir="$here/render" apply -input=false -auto-approve -var "spa=$spa" -var "tls=false" >/dev/null
terraform -chdir="$here/render" output -raw config >"$work/default.conf.template"
chmod 644 "$work/default.conf.template"

# A sparse 100 MiB file for the fake bucket, to check that big files are not cached.
mkdir -p "$work/big"
dd if=/dev/zero of="$work/big/big.bin" bs=1 count=0 seek=104857600 2>/dev/null
chmod 755 "$work/big"
chmod 644 "$work/big/big.bin"

docker network create "$name" >/dev/null
docker run -d --name "$name-bucket" --network "$name" --network-alias fake-bucket \
  -v "$here/fake-bucket.conf:/etc/nginx/conf.d/default.conf:ro" \
  -v "$here/site:/site:ro" \
  -v "$work/big:/big-files:ro" \
  "$image" >/dev/null

# Started like the pod: the image's entrypoint renders the template and fills in the
# resolver from /etc/resolv.conf; non-root and without capabilities.
docker run -d --name "$name-proxy" --network "$name" \
  --user 101 --cap-drop ALL --security-opt no-new-privileges \
  -e NGINX_ENTRYPOINT_LOCAL_RESOLVERS=1 \
  -e 'NGINX_ENVSUBST_FILTER=^NGINX_LOCAL_RESOLVERS$' \
  -v "$work/default.conf.template:/etc/nginx/templates/default.conf.template:ro" \
  -p 127.0.0.1::8080 -p 127.0.0.1::8081 \
  "$image" >/dev/null

web="$(docker port "$name-proxy" 8080/tcp | head -n1)"
health="$(docker port "$name-proxy" 8081/tcp | head -n1)"

ready=""
for _ in $(seq 1 40); do
  if curl -fs "http://$health/healthz" >/dev/null 2>&1; then
    ready=1
    break
  fi
  sleep 0.25
done
if [ -z "$ready" ]; then
  echo "The proxy did not start:"
  docker logs "$name-proxy" 2>&1 | tail -n 30
  exit 1
fi

failures=0
expect() { # description, expected, actual
  if [ "$2" = "$3" ]; then
    echo "ok    $1"
  else
    echo "FAIL  $1: expected '$2', got '$3'"
    failures=$((failures + 1))
  fi
}
site() { curl -s -H "Host: example.test" "$@"; }
code() { curl -s -o /dev/null -w '%{http_code}' -H "Host: example.test" "$@"; }
header() { # header name, curl arguments; prints the response header's value
  local want
  want="$(printf '%s' "$1" | tr '[:upper:]' '[:lower:]')"
  shift
  curl -s -o /dev/null -D - -H "Host: example.test" "$@" | tr -d '\r' |
    awk -F': ' -v want="$want" 'tolower($1) == want { print $2; exit }'
}

# The production rendering (HTTPS to a Hetzner bucket) goes through the image's entrypoint
# like in the pod, and nginx checks its syntax.
if docker run --rm --user 101 --cap-drop ALL \
  -e NGINX_ENTRYPOINT_LOCAL_RESOLVERS=1 -e 'NGINX_ENVSUBST_FILTER=^NGINX_LOCAL_RESOLVERS$' \
  -v "$work/tls.conf.template:/etc/nginx/templates/default.conf.template:ro" \
  "$image" nginx -t >"$work/tls-check.log" 2>&1; then
  tls_check="passes"
else
  tls_check="fails"
  cat "$work/tls-check.log"
fi
expect "the TLS (production) rendering passes nginx -t" "passes" "$tls_check"

expect "the resolver comes from /etc/resolv.conf" "1" \
  "$(docker exec "$name-proxy" grep -c '^resolver 127.0.0.11 ' /etc/nginx/conf.d/default.conf || true)"
expect "the image has the CA bundle for the bucket's TLS" "yes" \
  "$(docker exec "$name-proxy" sh -c 'test -s /etc/ssl/certs/ca-certificates.crt && echo yes || echo no')"
expect "the health port answers locally" "200" "$(curl -s -o /dev/null -w '%{http_code}' "http://$health/healthz")"
expect "healthy.<domain> answers locally" "ok" "$(curl -s -H 'Host: healthy.example.test' "http://$web/")"

expect "/ serves index.html" "home" "$(site "http://$web/")"
expect "a first request is a cache miss" "MISS" "$(header X-Cache-Status "http://$web/docs/")"
expect "a second request is a cache hit" "HIT" "$(header X-Cache-Status "http://$web/docs/")"
expect "/docs/ serves docs/index.html" "docs" "$(site "http://$web/docs/")"
expect "/about falls back to about/index.html" "about" "$(site "http://$web/about")"
expect "percent-encoded paths reach the bucket unchanged" "/my%20file.html" "$(header X-Upstream-Uri "http://$web/my%20file.html")"
expect "percent-encoded paths are served" "spaced" "$(site "http://$web/my%20file.html")"
expect "query strings never reach the bucket" "home" "$(site "http://$web/?list-type=2")"
expect "query strings are not part of the cache key (1/2)" "MISS" "$(header X-Cache-Status "http://$web/app.js?v=1")"
expect "query strings are not part of the cache key (2/2)" "HIT" "$(header X-Cache-Status "http://$web/app.js?v=2")"
expect "the visitor's Authorization header is not passed on" "200" "$(code -H 'Authorization: AWS4-HMAC-SHA256 fake' "http://$web/")"
# These paths are not cached yet, so the request really reaches the fake bucket, which
# answers 400 to any of these headers.
expect "the visitor's Cookie header is not passed on" "200" "$(code -H 'Cookie: a=b' "http://$web/hdr-cookie.txt")"
expect "the visitor's X-Forwarded-For header is not passed on" "200" "$(code -H 'X-Forwarded-For: 1.2.3.4' "http://$web/hdr-xff.txt")"
expect "the visitor's X-Amz-Acl header is not passed on" "200" "$(code -H 'X-Amz-Acl: public-read' "http://$web/hdr-acl.txt")"
expect "the visitor's Accept-Encoding header is not passed on" "200" "$(code -H 'Accept-Encoding: gzip' "http://$web/hdr-ae.txt")"
expect "POST is refused" "405" "$(code -X POST "http://$web/")"
expect "S3 headers are hidden" "" "$(header x-amz-request-id "http://$web/")"
expect "x-amz-id-2 is hidden too" "" "$(header x-amz-id-2 "http://$web/")"
expect "x-amz-storage-class is hidden too" "" "$(header x-amz-storage-class "http://$web/")"
expect "the bucket's HSTS header doesn't reach the site's visitors" "" "$(header Strict-Transport-Security "http://$web/")"
expect "text is gzip-compressed" "gzip" "$(header Content-Encoding -H 'Accept-Encoding: gzip' "http://$web/app.js")"

curl -s -o /dev/null -H "Host: example.test" "http://$web/big/big.bin"
curl -s -o /dev/null -H "Host: example.test" "http://$web/big/big.bin"
expect "files of 100 MB or more are not cached" "MISS" "$(header X-Cache-Status "http://$web/big/big.bin")"

if [ "$spa" = "true" ]; then
  expect "SPA: a missing path serves index.html" "home" "$(site "http://$web/settings/profile")"
  expect "SPA: ... with status 200" "200" "$(code "http://$web/settings/profile")"
  expect "SPA: a missing file with an extension serves index.html" "home" "$(site "http://$web/nope.css")"
  expect "SPA: ... with status 200 too" "200" "$(code "http://$web/nope.css")"
else
  expect "a missing path serves 404.html" "custom 404" "$(site "http://$web/nope")"
  expect "... with status 404" "404" "$(code "http://$web/nope")"
  expect "a missing file with an extension gets 404 too" "404" "$(code "http://$web/nope.css")"
  expect "... and the custom 404 page" "custom 404" "$(site "http://$web/nope.css")"
fi

# Bucket outage: once the cached copy has expired, it is served stale instead of failing.
site "http://$web/docs/" >/dev/null
docker stop "$name-bucket" >/dev/null
sleep 3 # longer than this test's 2-second cache lifetime
expect "during an outage, cached pages are still served" "docs" "$(site "http://$web/docs/")"
# Both values mean the cached copy was served: a background update may be in flight against the dead bucket.
outage_status="$(header X-Cache-Status "http://$web/docs/")"
case "$outage_status" in STALE | UPDATING) outage_status="STALE or UPDATING" ;; esac
expect "... marked STALE or UPDATING" "STALE or UPDATING" "$outage_status"

if [ "$failures" -gt 0 ]; then
  echo "$failures check(s) failed. Proxy log:"
  docker logs "$name-proxy" 2>&1 | tail -n 30
  exit 1
fi
echo "All checks passed (spa=$spa)."
