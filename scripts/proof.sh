#!/usr/bin/env bash
set -euo pipefail

cd "$(dirname "$0")/.."
for command in docker k3d kubectl helm curl jq; do command -v "$command" >/dev/null; done
out=${PROOF_OUTPUT:-artifacts/latest}
mkdir -p "$out" tmp
work=$(mktemp -d tmp/recovery.XXXXXX)
cluster="governor-proof-${work##*.}"
cluster=${cluster,,}
export KUBECONFIG="$PWD/$work/kubeconfig"
export TMPDIR="$PWD/$work"
start=$(date -u +%FT%TZ)
verdict=FAIL
phase=setup
recovery_seconds=null
forward_pid=
cluster_created=false
finish() {
    status=$?
    if [[ -n "$forward_pid" ]]; then kill "$forward_pid" 2>/dev/null || true; fi
    if "$cluster_created"; then
        if [[ "$verdict" != PASS ]]; then
            kubectl get events -A >"$out/events.txt" 2>&1 || true
            kubectl logs deploy/governor >"$out/application.log" 2>&1 || true
        fi
        k3d cluster delete "$cluster" || true
        docker image rm "governor-proof:$cluster" >/dev/null 2>&1 || true
    fi
    jq -n --arg verdict "$verdict" --arg phase "$phase" --arg start "$start" \
        --arg end "$(date -u +%FT%TZ)" --arg runner "$(uname -sm)" \
        --argjson recovery "$recovery_seconds" \
        '{verdict:$verdict, stage:$phase, started_at:$start, finished_at:$end, runner:$runner, recovery_seconds:$recovery}' >"$out/proof.json"
    rm -rf -- "$work"
    exit "$status"
}
trap finish EXIT
trap 'exit 130' INT
trap 'exit 143' TERM

k3d cluster create "$cluster" --wait --timeout 3m --kubeconfig-update-default=false
cluster_created=true
k3d kubeconfig get "$cluster" >"$KUBECONFIG"
docker build -t "governor-proof:$cluster" app
k3d image import "governor-proof:$cluster" -c "$cluster"
kubectl set image -f manifests/deployment.yaml --local -o yaml \
    '*='"governor-proof:$cluster" | kubectl apply -f -
kubectl scale deploy/governor --replicas=1
kubectl apply -f manifests/service.yaml
kubectl rollout status deploy/governor --timeout=180s

helm repo add prometheus-community https://prometheus-community.github.io/helm-charts --force-update
helm upgrade --install proof prometheus-community/kube-prometheus-stack \
    --version 55.5.0 --namespace monitoring --create-namespace \
    --set prometheus.prometheusSpec.ruleSelectorNilUsesHelmValues=false \
    --set prometheus.prometheusSpec.evaluationInterval=15s --wait --timeout 8m
kubectl apply -f monitoring/prometheus-rules.yaml
service=$(kubectl -n monitoring get svc -l app=kube-prometheus-stack-prometheus -o jsonpath='{.items[0].metadata.name}')
kubectl -n monitoring port-forward "svc/$service" :9090 >"$work/forward" 2>&1 &
forward_pid=$!
for ((attempt=0; attempt<50; attempt++)); do
    port=$(sed -n 's/Forwarding from 127\.0\.0\.1:\([0-9]*\) -> 9090/\1/p' "$work/forward" | head -1)
    [[ -n "$port" ]] && break
    sleep 1
done
[[ -n "$port" ]]
prometheus="http://127.0.0.1:$port"
wait_query() {
    local query=$1 destination=$2 deadline=$((SECONDS + 180))
    while ((SECONDS < deadline)); do
        if curl -fsS --max-time 5 --get --data-urlencode "query=$query" "$prometheus/api/v1/query" >"$destination" &&
            jq -e '.status == "success" and (.data.result | length > 0)' "$destination" >/dev/null; then
            return
        fi
        sleep 3
    done
    return 1
}
replicas='kube_deployment_status_replicas_available{deployment="governor",namespace="default"}'
alert='ALERTS{alertname="ServiceDown",alertstate="firing"}'
phase=baseline
wait_query "$replicas == 1" "$out/baseline.json"
node=$(kubectl get nodes -o jsonpath='{.items[0].metadata.name}')
phase=waiting_for_alert
kubectl cordon "$node"
kubectl delete pod -l app=governor --wait=true --timeout=90s
wait_query "$alert" "$out/alert-fired.json"
phase=recovering
began=$SECONDS
kubectl uncordon "$node"
kubectl rollout status deploy/governor --timeout=180s
recovery_seconds=$((SECONDS - began))
wait_query "($replicas == 1) unless on(namespace) $alert" "$out/alert-resolved.json"
phase=complete
verdict=PASS
