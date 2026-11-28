# --- Discover this server's addresses from the Hetzner metadata service --------------
# Sets PUBLIC_IP, PRIVATE_IP and PRIVATE_IFACE. k3s is pinned to the private network so
# that node-to-node traffic (flannel, etcd, kubelet) never crosses the public interface.
metadata() {
  curl -sf --retry 10 --retry-delay 2 --retry-connrefused "http://169.254.169.254/hetzner/v1/metadata/$1"
}

# Value of the first `key: value` in the private-networks YAML. Don't rely on key order:
# a list item may start with any key (e.g. "- alias_ips: []" before "ip: 10.0.0.2").
private_network_field() {
  metadata private-networks | awk -v key="$1:" '{ for (i = 1; i < NF; i++) if ($i == key) { print $(i + 1); exit } }'
}

# Some boots leave the private NIC without an address even though the server is attached
# to the network. Find the NIC by its MAC address and let netplan run DHCP on it
# (persistent, so it also survives reboots).
configure_private_interface() {
  local mac iface
  mac=$(private_network_field mac_address)
  [ -n "$mac" ] || return 1
  iface=$(ip -o link show | awk -v mac="$mac" 'index($0, "link/ether " mac " ") { sub(/:$/, "", $2); print $2; exit }')
  if [ -z "$iface" ]; then
    echo "No network interface with MAC $mac yet"
    return 1
  fi
  echo "Private interface $iface ($mac) has no address; enabling DHCP on it with netplan"
  cat > /etc/netplan/60-hcloud-private.yaml <<NETPLAN
network:
  version: 2
  ethernets:
    hcloud-private:
      match:
        macaddress: "$mac"
      dhcp4: true
NETPLAN
  chmod 600 /etc/netplan/60-hcloud-private.yaml
  netplan apply
}

PUBLIC_IP=$(metadata public-ipv4)
PRIVATE_IP=""
PRIVATE_IFACE=""
for attempt in $(seq 1 90); do
  PRIVATE_IP=$(private_network_field ip)
  if [ -n "$PRIVATE_IP" ]; then
    PRIVATE_IFACE=$(ip -4 -o addr show | awk -v ip="$PRIVATE_IP" 'index($4, ip "/") == 1 { print $2; exit }')
    [ -n "$PRIVATE_IFACE" ] && break
    # Give the image ~30s to configure the interface itself, then do it (retrying every 30s).
    if [ $((attempt % 15)) -eq 0 ]; then
      configure_private_interface
    fi
  fi
  echo "Waiting for the private network interface (attempt $attempt)"
  sleep 2
done

if [ -z "$PRIVATE_IP" ] || [ -z "$PRIVATE_IFACE" ]; then
  echo "ERROR: no private network address found; is the server attached to the network?" >&2
  metadata private-networks >&2
  ip -4 -o addr show >&2
  exit 1
fi
echo "Public IP: $PUBLIC_IP, private IP: $PRIVATE_IP on $PRIVATE_IFACE"
