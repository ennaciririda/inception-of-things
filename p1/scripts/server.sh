#!/bin/bash
set -e

echo "==> [Server] Installing K3s in controller mode ..."

curl -sfL https://get.k3s.io | INSTALL_K3S_EXEC="--bind-address=${SERVER_IP} \
    --node-ip=${SERVER_IP} \
    --flannel-iface=eth1 \
    --write-kubeconfig-mode=644" sh -

# Wait until K3s is ready
echo "==> [Server] Waiting for K3s to be ready ..."
until kubectl get nodes 2>/dev/null | grep -q "Ready"; do
  sleep 3
done

# Save the node token so the worker can join
NODE_TOKEN=$(cat /var/lib/rancher/k3s/server/node-token)

# Share the token via a shared file accessible from the host
mkdir -p /vagrant/confs
echo "${NODE_TOKEN}" > /vagrant/confs/node-token

echo "==> [Server] K3s server ready. Token saved to /vagrant/confs/node-token"