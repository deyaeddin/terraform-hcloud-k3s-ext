#!/bin/bash
# Additional k3s server (HA control plane) joining the first server over the private
# network. Rendered by Terraform and run once by cloud-init.

${discover_network}

# --- k3s server -----------------------------------------------------------------------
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

# --- extra scripts --------------------------------------------------------------------
${extra_scripts}
