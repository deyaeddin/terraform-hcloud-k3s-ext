# --- Discover this server's addresses from the Hetzner metadata service --------------
# Sets PUBLIC_IP, PRIVATE_IP and PRIVATE_IFACE. k3s is pinned to the private network so
# that node-to-node traffic (flannel, etcd, kubelet) never crosses the public interface.
metadata() {
  curl -sf --retry 10 --retry-delay 2 --retry-connrefused "http://169.254.169.254/hetzner/v1/metadata/$1"
}

PUBLIC_IP=$(metadata public-ipv4)
PRIVATE_IP=""
PRIVATE_IFACE=""
for attempt in $(seq 1 90); do
  PRIVATE_IP=$(metadata private-networks | awk '$1 == "-" && $2 == "ip:" { print $3; exit }')
  if [ -n "$PRIVATE_IP" ]; then
    PRIVATE_IFACE=$(ip -4 -o addr show | awk -v ip="$PRIVATE_IP" 'index($4, ip "/") == 1 { print $2; exit }')
    [ -n "$PRIVATE_IFACE" ] && break
  fi
  echo "Waiting for the private network interface (attempt $attempt)"
  sleep 2
done

if [ -z "$PRIVATE_IP" ] || [ -z "$PRIVATE_IFACE" ]; then
  echo "ERROR: no private network address found; is the server attached to the network?" >&2
  exit 1
fi
echo "Public IP: $PUBLIC_IP, private IP: $PRIVATE_IP on $PRIVATE_IFACE"
