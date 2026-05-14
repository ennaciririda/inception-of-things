#!/bin/bash
set -e

ARGO_NS="argocd"
DEV_NS="dev"
CLUSTER_NAME="iot-cluster"
ARGO_VERSION="v2.10.5"

echo "Installing dependencies ..."
sudo apt-get update -q
sudo apt-get install -y -q curl ca-certificates

# Docker
if ! command -v docker &>/dev/null; then
  echo "Installing Docker ..."
  sudo install -m 0755 -d /etc/apt/keyrings
  sudo curl -fsSL https://download.docker.com/linux/ubuntu/gpg -o /etc/apt/keyrings/docker.asc
  sudo chmod a+r /etc/apt/keyrings/docker.asc
  echo "deb [arch=$(dpkg --print-architecture) signed-by=/etc/apt/keyrings/docker.asc] \
    https://download.docker.com/linux/ubuntu $(. /etc/os-release && echo "${UBUNTU_CODENAME:-$VERSION_CODENAME}") stable" \
    | sudo tee /etc/apt/sources.list.d/docker.list > /dev/null
  sudo apt-get update -q
  sudo apt-get install -y -q docker-ce docker-ce-cli containerd.io
  sudo usermod -aG docker $(logname)
fi

# kubectl
if ! command -v kubectl &>/dev/null; then
  echo " Installing kubectl ..."
  curl -fsSLo /usr/local/bin/kubectl \
    "https://dl.k8s.io/release/$(curl -sL https://dl.k8s.io/release/stable.txt)/bin/linux/amd64/kubectl"
  chmod +x /usr/local/bin/kubectl
fi

# K3d
if ! command -v k3d &>/dev/null; then
  echo "Installing K3d ..."
  curl -s https://raw.githubusercontent.com/k3d-io/k3d/main/install.sh | bash
fi

echo "Creating K3d cluster ..."
k3d cluster delete ${CLUSTER_NAME} 2>/dev/null || true
k3d cluster create ${CLUSTER_NAME} \
  --port "8888:443@loadbalancer" \
  --port "443:443@loadbalancer" \
  --wait

echo "Creating namespaces ..."
kubectl create namespace ${ARGO_NS}  --dry-run=client -o yaml | kubectl apply -f -
kubectl create namespace ${DEV_NS}   --dry-run=client -o yaml | kubectl apply -f -

echo "Installing Argo CD ..."
kubectl apply -n ${ARGO_NS} -f \
  https://raw.githubusercontent.com/argoproj/argo-cd/${ARGO_VERSION}/manifests/install.yaml


echo "Waiting for Argo CD pods to be ready ..."

until kubectl wait --for=condition=ready pod \
  -l app.kubernetes.io/name=argocd-server \
  -n ${ARGO_NS} --timeout=30s; do
  echo "Not ready yet, retrying..."
  sleep 3
done

echo "Applying Argo CD Application manifest ..."
kubectl apply -f "$(dirname "$0")/../confs/argocd/"


echo "Patching ArgoCD server to run in insecure mode..."
kubectl -n argocd patch deployment argocd-server \
  --type='json' \
  -p='[{"op":"add","path":"/spec/template/spec/containers/0/args/-","value":"--insecure"}]'


ARGO_PASS=$(kubectl -n ${ARGO_NS} get secret argocd-initial-admin-secret \
  -o jsonpath="{.data.password}" | base64 -d)

echo "\n======================================"
echo " User : admin"
echo " Password : ${ARGO_PASS}"
echo "======================================"