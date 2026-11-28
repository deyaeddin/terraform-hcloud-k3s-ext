#!/usr/bin/env bash
# Copies the add-on manifests (Hetzner CCM, CSI driver, Traefik settings) into the k3s
# auto-deploy directory on the first server. Env: MASTER_IP, SSH_KEY, MANIFESTS.
set -euo pipefail
: "${MASTER_IP:?}" "${SSH_KEY:?}" "${MANIFESTS:?}"
source "$(dirname "$0")/common.sh"

wait_for_k3s
printf '%s\n' "$MANIFESTS" |
  remote 'install -m 600 /dev/stdin /var/lib/rancher/k3s/server/manifests/hcloud-addons.yaml'
echo "Add-on manifests installed on $MASTER_IP"
