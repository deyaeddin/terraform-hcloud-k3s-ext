#!/usr/bin/env bash
# Runs on `terraform destroy`, before the servers go away. Removes the Hetzner resources
# that Kubernetes created outside Terraform's state, which would otherwise keep running
# (and billing): load balancers for LoadBalancer Services, and volumes for PVCs.
# Best effort: failures are reported but never block the destroy. Env: MASTER_IP, SSH_KEY.
set -uo pipefail
: "${MASTER_IP:?}" "${SSH_KEY:?}"
source "$(dirname "$0")/common.sh"

if ! remote true; then
  echo "WARNING: $MASTER_IP is not reachable over SSH; skipping cleanup." >&2
  echo "Check the Hetzner console for leftover load balancers and volumes." >&2
  exit 0
fi

remote 'bash -s' <<'EOF'
k() { k3s kubectl "$@"; }

# Keep k3s from re-deploying the bundled Traefik, then uninstall it.
touch /var/lib/rancher/k3s/server/manifests/traefik.yaml.skip
k -n kube-system delete helmchart traefik --ignore-not-found --timeout=180s

# Delete LoadBalancer Services; the CCM finalizer makes this wait until the Hetzner LB is gone.
k get svc -A -o jsonpath='{range .items[?(@.spec.type=="LoadBalancer")]}{.metadata.namespace}{" "}{.metadata.name}{"\n"}{end}' |
  while read -r ns name; do
    [ -n "$name" ] && k -n "$ns" delete svc "$name" --timeout=180s
  done

# Delete workloads and PVCs outside kube-system, so the CSI driver deletes the volumes.
for ns in $(k get ns -o jsonpath='{.items[*].metadata.name}'); do
  case "$ns" in kube-system | kube-public | kube-node-lease) continue ;; esac
  k -n "$ns" delete deploy,sts,ds,job,cronjob,pod --all --timeout=180s
  k -n "$ns" delete pvc --all --timeout=180s
done
if [ -n "$(k get pv -o name)" ]; then
  k wait --for=delete pv --all --timeout=300s
fi
echo "Cleanup finished"
EOF
exit 0
