#!/bin/bash
# k3s agent (worker). Joins with the agent token, which can register workers but not
# control-plane nodes. Rendered by Terraform and run once by cloud-init.

${discover_network}

# --- k3s agent ------------------------------------------------------------------------
curl -sfL https://get.k3s.io | \
  INSTALL_K3S_CHANNEL="${k3s_channel}" INSTALL_K3S_VERSION="${k3s_version}" \
  K3S_URL="https://${master_internal_ipv4}:6443" K3S_TOKEN="${k3s_agent_token}" \
  sh -s - agent \
    --node-ip="$PRIVATE_IP" \
    --flannel-iface="$PRIVATE_IFACE" \
    --kubelet-arg cloud-provider=external

# --- extra scripts --------------------------------------------------------------------
${extra_scripts}
