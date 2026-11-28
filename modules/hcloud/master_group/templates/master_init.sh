#!/bin/bash
# First k3s server (control plane). Rendered by Terraform and run once by cloud-init.
#
# Secrets kept out of here on purpose: the Hetzner API token is pushed to the cluster
# over SSH after boot (see modules/hcloud/addons), because user_data can be read by any
# pod through the Hetzner metadata service.

${discover_network}

# --- k3s server -----------------------------------------------------------------------
install_k3s() {
  curl -sfL https://get.k3s.io | \
    INSTALL_K3S_CHANNEL="${k3s_channel}" INSTALL_K3S_VERSION="${k3s_version}" K3S_TOKEN="${k3s_token}" \
    sh -s - server ${cluster_init_flag} \
      --node-ip="$PRIVATE_IP" \
      --advertise-address="$PRIVATE_IP" \
      --tls-san="$PUBLIC_IP" \
      --flannel-iface="$PRIVATE_IFACE" \
      --agent-token="${k3s_agent_token}" \
      --disable-cloud-controller \
      --disable local-storage \
      --disable servicelb \
      ${taint_flag} \
      --kubelet-arg cloud-provider=external
}

# `curl | sh` exits 0 even when the download fails, so check that k3s really got installed.
for attempt in 1 2 3 4 5; do
  install_k3s && [ -x /usr/local/bin/k3s ] && break
  echo "k3s install failed (attempt $attempt), retrying in 15s"
  sleep 15
done

# --- extra scripts --------------------------------------------------------------------
${extra_scripts}
