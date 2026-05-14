#!/bin/bash
set -e

ARGO_NS="argocd"
DEV_NS="dev"
GITLAB_NS="gitlab"
CLUSTER_NAME="iot-bonus-cluster"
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
  echo "Installing kubectl ..."
  curl -fsSLo /usr/local/bin/kubectl \
    "https://dl.k8s.io/release/$(curl -sL https://dl.k8s.io/release/stable.txt)/bin/linux/amd64/kubectl"
  chmod +x /usr/local/bin/kubectl
fi

# K3d
if ! command -v k3d &>/dev/null; then
  echo "Installing K3d ..."
  curl -s https://raw.githubusercontent.com/k3d-io/k3d/main/install.sh | bash
fi

# Helm
if ! command -v helm &>/dev/null; then
  curl https://raw.githubusercontent.com/helm/helm/main/scripts/get-helm-3 | bash
fi

echo "Creating K3d cluster ..."
k3d cluster delete ${CLUSTER_NAME} 2>/dev/null || true
k3d cluster create ${CLUSTER_NAME} \
  --port "2223:2223@loadbalancer" \
  --port "443:443@loadbalancer" \
  --wait

echo "Creating namespaces ..."
for NS in ${ARGO_NS} ${DEV_NS} ${GITLAB_NS}; do
  kubectl create namespace ${NS} --dry-run=client -o yaml | kubectl apply -f -
done


# CoreDNS — add a custom server block
echo "Waiting for CoreDNS to be ready..."
kubectl -n kube-system rollout status deployment coredns --timeout=120s

echo "Detecting k3d server node IP..."
K3D_SERVER_IP=$(docker inspect k3d-${CLUSTER_NAME}-server-0 \
  -f '{{ range .NetworkSettings.Networks }}{{ .IPAddress }}{{ end }}')

cat <<EOF | kubectl apply -f -
apiVersion: v1
kind: ConfigMap
metadata:
  name: coredns-custom
  namespace: kube-system
data:
  gitlab.server: |
    gitlab.local:53 {
      hosts {
        ${K3D_SERVER_IP} gitlab.local
        fallthrough
      }
      whoami
    }
EOF

echo "Restarting CoreDNS to pick up custom server..."
kubectl -n kube-system delete pod -l k8s-app=kube-dns
kubectl -n kube-system rollout status deployment coredns --timeout=60s

echo "Waiting for CoreDNS to load custom config..."
sleep 10

# GitLab
echo "Installing GitLab via Helm ..."
helm repo add gitlab https://charts.gitlab.io/
helm repo update

helm upgrade --install gitlab gitlab/gitlab \
  --namespace ${GITLAB_NS} \
  --set certmanager-issuer.email=maqbour.moh@gmail.com \
  --set prometheus.install=false \
  --set grafana.install=false \
  --set gitlab-runner.install=false \
  --set registry.enabled=false \
  --set pages.enabled=false \
  --set nginx-ingress.enabled=false \
  --set gitlab.kas.enabled=false \
  --set gitlab.webservice.minReplicas=1 \
  --set gitlab.webservice.maxReplicas=1 \
  --set gitlab.sidekiq.minReplicas=1 \
  --set gitlab.sidekiq.maxReplicas=1 \
  --set gitlab.gitaly.replicas=1 \
  --set gitlab.gitlab-shell.enabled=true \
  --set gitlab.gitlab-shell.minReplicas=1 \
  --set gitlab.gitlab-shell.maxReplicas=1 \
  --set gitlab.gitlab-shell.service.type=LoadBalancer \
  --set gitlab.gitlab-shell.ingress.enabled=false \
  --set global.shell.port=2223 \
  --set global.hosts.https=false \
  --set global.hosts.domain=gitlab.local \
  --set global.hosts.gitlab.name=gitlab.local \
  --set global.hosts.gitlab.https=false \
  --set global.ingress.provider=traefik \
  --set global.ingress.tls.enabled=false \
  --set global.ingress.class=traefik \
  --set global.kas.enabled=false

echo "Waiting for GitLab migrations to complete..."
kubectl -n ${GITLAB_NS} wait --for=condition=complete job \
  -l app=migrations --timeout=300s 2>/dev/null || true


# Argo CD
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

echo "Patching ArgoCD server to run in insecure mode..."
kubectl -n argocd patch deployment argocd-server \
  --type='json' \
  -p='[{"op":"add","path":"/spec/template/spec/containers/0/args/-","value":"--insecure"}]'


# Apply manifests
echo "Applying Argo CD Application (GitLab source) ..."
kubectl apply -f "$(dirname "$0")/../confs/argocd/"
kubectl apply -f "$(dirname "$0")/../confs/gitlab/ingress.yaml"


# Credentials
ARGO_PASS=$(kubectl -n ${ARGO_NS} get secret argocd-initial-admin-secret \
  -o jsonpath="{.data.password}" | base64 -d)

GITLAB_PASS=$(kubectl -n ${GITLAB_NS} get secret gitlab-gitlab-initial-root-password \
  -o jsonpath="{.data.password}" 2>/dev/null | base64 -d || echo "<wait for GitLab to finish>")

echo ""
echo "========================================="
echo " Argo CD  : https://localhost:443"
echo " ArgoCD   user: admin"
echo " ArgoCD   pass: ${ARGO_PASS}"
echo "-----------------------------------------"
echo " GitLab   : http://localhost:8929"
echo " GitLab   user: root"
echo " GitLab   pass: ${GITLAB_PASS}"
echo "========================================="