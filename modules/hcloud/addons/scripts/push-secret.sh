#!/usr/bin/env bash
# Creates/updates the kube-system/hcloud Secret used by the CCM and CSI driver.
# The token travels over SSH (stdin), never through cloud-init user_data, so pods cannot
# read it from the Hetzner metadata service. Env: MASTER_IP, SSH_KEY, HCLOUD_TOKEN, HCLOUD_NETWORK.
set -euo pipefail
: "${MASTER_IP:?}" "${SSH_KEY:?}" "${HCLOUD_TOKEN:?}" "${HCLOUD_NETWORK:?}"
source "$(dirname "$0")/common.sh"

wait_for_k3s
printf 'apiVersion: v1\nkind: Secret\nmetadata:\n  name: hcloud\n  namespace: kube-system\ntype: Opaque\nstringData:\n  token: "%s"\n  network: "%s"\n' \
  "$HCLOUD_TOKEN" "$HCLOUD_NETWORK" |
  remote 'k3s kubectl apply -f -'
