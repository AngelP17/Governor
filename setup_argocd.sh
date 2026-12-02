#!/usr/bin/env bash
set -euo pipefail
root=$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)
cluster=${GOVERNOR_CLUSTER_NAME:-governor}
export KUBECONFIG="${KUBECONFIG:-$root/.governor/kubeconfig}"
[[ "$(kubectl config current-context)" == "k3d-$cluster" ]] || { echo "Refusing non-Governor Kubernetes context" >&2; exit 1; }
version=v3.4.16
repo=${GOVERNOR_REPO_URL:-https://github.com/AngelP17/Governor.git}
revision=${GOVERNOR_REVISION:-main}
[[ "$repo" == https://github.com/AngelP17/Governor.git ]] || { echo "Unexpected Git source" >&2; exit 1; }
[[ "$revision" =~ ^[a-zA-Z0-9._/-]+$ ]] || exit 1
kubectl create namespace argocd --dry-run=client -o yaml | kubectl apply -f -
kubectl apply -n argocd --server-side --force-conflicts -f "https://raw.githubusercontent.com/argoproj/argo-cd/$version/manifests/install.yaml"
kubectl wait --for=condition=Established crd/applications.argoproj.io --timeout=120s
kubectl -n argocd rollout status deploy/argocd-server --timeout=300s
kubectl -n argocd rollout status deploy/argocd-repo-server --timeout=300s
kubectl -n argocd rollout status statefulset/argocd-application-controller --timeout=300s
# HPA controls replicas, so do not have GitOps fight the autoscaler.
cat <<EOF | kubectl apply -f -
apiVersion: argoproj.io/v1alpha1
kind: Application
metadata:
  name: governor
  namespace: argocd
spec:
  project: default
  source:
    repoURL: $repo
    targetRevision: $revision
    path: manifests
  destination:
    server: https://kubernetes.default.svc
    namespace: default
  ignoreDifferences:
    - group: apps
      kind: Deployment
      name: governor
      jsonPointers: ["/spec/replicas"]
  syncPolicy:
    automated:
      prune: true
      selfHeal: true
      allowEmpty: false
    syncOptions:
      - RespectIgnoreDifferences=true
    retry:
      limit: 5
      backoff:
        duration: 5s
        factor: 2
        maxDuration: 3m
EOF
echo "Argo CD installed; waiting for Git reconciliation."
for ((i=0;i<120;i++)); do
    status=$(kubectl -n argocd get application governor -o jsonpath='{.status.sync.status}/{.status.health.status}' 2>/dev/null || true)
    if [[ "$status" == Synced/Healthy ]]; then
        echo "Governor is Synced/Healthy"
        echo "To access Argo CD: kubectl -n argocd port-forward svc/argocd-server 8443:443"
        exit 0
    fi
    sleep 5
done
kubectl -n argocd get application governor -o yaml
exit 1
