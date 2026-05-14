#!/bin/bash
set -e

echo "==> [Worker] Waiting for server token ..."
while [ ! -f /vagrant/confs/node-token ]; do
  sleep 3
done

NODE_TOKEN=$(cat /vagrant/confs/node-token)

echo "==> [Worker] Installing K3s in agent mode ..."

curl -sfL https://get.k3s.io | INSTALL_K3S_EXEC="agent \
  --server=https://${SERVER_IP}:6443 \
  --token=${NODE_TOKEN} \
  --node-ip=${WORKER_IP} \
  --flannel-iface=eth1" sh -


echo "==> [Worker] K3s agent started and joined the cluster."
