#!/bin/bash
set -e

echo "==> Installing K3s in server mode ..."
curl -sfL https://get.k3s.io | INSTALL_K3S_EXEC="--bind-address=${SERVER_IP} \
  --node-ip=${SERVER_IP} \
  --flannel-iface=eth1 \
  --write-kubeconfig-mode=644" sh -

echo "==> Waiting for K3s to be ready ..."
until kubectl get nodes 2>/dev/null | grep -q "Ready"; do
  sleep 3
done

echo "==> Deploying 3 applications ..."
kubectl apply -f /vagrant/confs/


echo "==> Waiting for all pods to be running ..."
until [ "$(kubectl get pods --all-namespaces --no-headers 2>/dev/null \
  | grep -v "Running\|Completed" | wc -l)" -eq 0 ]; do
  echo "    Pods not ready yet..."
  sleep 5
done
echo "==> All pods are running!"

