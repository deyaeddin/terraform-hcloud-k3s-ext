#!/bin/bash
# Additional k3s server (HA control plane) joining the first server over the private
# network. Rendered by Terraform and run once by cloud-init.

${discover_network}

# --- wait for the first server --------------------------------------------------------
# Nodes are created right after the first server, usually before its k3s API is up.
for attempt in $(seq 1 180); do
  curl -sk -m 5 -o /dev/null "https://${master_internal_ip}:6443/cacerts" && break
  echo "Waiting for the k3s API on ${master_internal_ip} (attempt $attempt)"
  sleep 5
done

# --- k3s server -----------------------------------------------------------------------
install_k3s() {
  curl -sfL https://get.k3s.io | \
    INSTALL_K3S_CHANNEL="${k3s_channel}" INSTALL_K3S_VERSION="${k3s_version}" K3S_TOKEN="${k3s_token}" \
    sh -s - server \
      --server "https://${master_internal_ip}:6443" \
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
