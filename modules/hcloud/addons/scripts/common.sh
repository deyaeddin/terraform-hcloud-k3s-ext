# Shared helpers for the add-on scripts. Expects MASTER_IP and SSH_KEY in the environment.

SSH_OPTS=(-i "$SSH_KEY" -o StrictHostKeyChecking=no -o UserKnownHostsFile=/dev/null
  -o BatchMode=yes -o ConnectTimeout=5 -o LogLevel=ERROR)

remote() {
  ssh "${SSH_OPTS[@]}" "root@$MASTER_IP" "$@"
}

# retry <attempts> <delay-seconds> <description> <command...>
retry() {
  local attempts=$1 delay=$2 what=$3
  shift 3
  for ((i = 1; i <= attempts; i++)); do
    "$@" && return 0
    echo "Waiting for $what ($i/$attempts)"
    sleep "$delay"
  done
  echo "ERROR: gave up waiting for $what" >&2
  return 1
}

wait_for_k3s() {
  retry 120 5 "SSH on $MASTER_IP" remote true
  retry 120 5 "the k3s API on $MASTER_IP" \
    remote 'test -d /var/lib/rancher/k3s/server/manifests && k3s kubectl get --raw=/readyz >/dev/null 2>&1'
}
