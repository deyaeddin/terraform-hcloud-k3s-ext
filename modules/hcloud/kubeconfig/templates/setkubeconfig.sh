#!/bin/bash

MASTER_NODE_HOST=${master_ipv4}
MASTER_NODE_USER=root

K8S_API=https://${master_ipv4}:6443
CLUSTER=${cluster_name}
K3S_CONFIG_FILE=${config_file}
PRIVATE_KEY=${private_key}
###################

sshcheck() {
  ssh -q -i $PRIVATE_KEY -o "StrictHostKeyChecking=no" -o "BatchMode=yes" -o "ConnectTimeout=5" $MASTER_NODE_USER@$MASTER_NODE_HOST 'exit 0'
}

attempt=0
while ! sshcheck ; do
    attempt=$((attempt + 1))
    if [ "$attempt" -ge 300 ]; then
        echo "ERROR: no SSH connection to $MASTER_NODE_HOST after 10 minutes" >&2
        exit 1
    fi
    echo "Can't connect to $MASTER_NODE_HOST ... will try again"
    sleep 2
done

echo "Connection established to $MASTER_NODE_HOST"

sshrun() {
    ssh -q -i $PRIVATE_KEY -o "StrictHostKeyChecking=no" $MASTER_NODE_USER@$MASTER_NODE_HOST -- $@
}

attempt=0
while ! sshrun 'kubectl cluster-info' >/dev/null 2>&1; do
    attempt=$((attempt + 1))
    if [ "$attempt" -ge 300 ]; then
        echo "ERROR: k3s on $MASTER_NODE_HOST did not become ready within 10 minutes" >&2
        exit 1
    fi
    echo "Waiting cluster"
    sleep 2
done


rawconfig="$(sshrun kubectl config view -ojson --raw)"

cacert_file=$(mktemp)
cert_file=$(mktemp)
key_file=$(mktemp)

echo "$rawconfig" | jq -r '.clusters[0].cluster["certificate-authority-data"]' | base64 -d >$cacert_file
echo "$rawconfig" | jq -r '.users[0].user["client-certificate-data"]' | base64 -d >$cert_file
echo "$rawconfig" | jq -r '.users[0].user["client-key-data"]' | base64 -d >$key_file



# create cluster entry in local kubectl config
kubectl config --kubeconfig $K3S_CONFIG_FILE  set-cluster $CLUSTER \
    --server=$K8S_API \
    --certificate-authority=$cacert_file \
    --embed-certs=true

kubectl config --kubeconfig $K3S_CONFIG_FILE set-credentials $CLUSTER \
    --client-certificate=$cert_file \
    --client-key=$key_file \
    --embed-certs=true

rm -f $cacert_file $cert_file $key_file

kubectl config --kubeconfig $K3S_CONFIG_FILE set-context $CLUSTER \
    --cluster=$CLUSTER \
    --user=$CLUSTER

kubectl config --kubeconfig $K3S_CONFIG_FILE use-context $CLUSTER
