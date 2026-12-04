#!/usr/bin/env bash
# Standalone resilience proof. Never targets the caller's kube context.
set -Eeuo pipefail
cd "$(dirname "$0")/.."
for cmd in docker k3d kubectl jq git; do command -v "$cmd" >/dev/null; done
out=$(mkdir -p "${PROOF_OUTPUT:-artifacts/resilience}" && cd "${PROOF_OUTPUT:-artifacts/resilience}" && pwd)
work=$(mktemp -d)
suffix=$(basename "$work" | tr '[:upper:]' '[:lower:]' | tr -cd 'a-z0-9' | tail -c 9)
cluster="governor-resilience-$suffix"
image="governor-resilience:$suffix"
export KUBECONFIG="$work/kubeconfig"
revision=$(git rev-parse HEAD)
stage=create
verdict=FAIL
image_built=false
cluster_created=false
cleanup=false
hpa_replicas=null
sustained_trials=0
observer=
ha_samples=null
recovery_seconds=null
worker=
finish() {
    rc=$?
    trap - EXIT
    set +e
    if [[ -n "$observer" ]]; then kill "$observer" 2>/dev/null; wait "$observer" 2>/dev/null; fi
    if "$cluster_created"; then
        kubectl --request-timeout=5s get events -A >"$out/events.txt" 2>&1
        kubectl --request-timeout=5s get pods -A -o wide >"$out/pods.txt" 2>&1
        k3d cluster delete "$cluster" >"$out/cleanup.txt" 2>&1 &&
            k3d cluster list -o json | jq -e --arg n "$cluster" 'all(.[]; .name != $n)' >/dev/null && cleanup=true
    fi
    if "$image_built"; then docker image rm "$image" >/dev/null 2>&1; fi
    if [[ "$cleanup" != true ]]; then verdict=FAIL; rc=1; fi
    jq -n --arg commit "$revision" --arg verdict "$verdict" --arg stage "$stage" --arg worker "$worker" \
        --argjson cleanup "$cleanup" --argjson replicas "$hpa_replicas" --argjson seconds "$recovery_seconds" \
        --argjson trials "$sustained_trials" --argjson samples "$ha_samples" '
        {commit:$commit,verdict:$verdict,stage:$stage,cleanup_verified:$cleanup,
         hpa_ready_replicas:$replicas,sustained_trials:$trials,sustained_health_samples:$samples,stopped_worker:$worker,worker_recovery_seconds:$seconds,
         worker_measurement:"docker stop request to recovered pod UIDs and healthy service sample"}' >"$out/proof.json"
    rm -rf "$work"
    exit "$rc"
}
trap finish EXIT
trap 'exit 130' INT
trap 'exit 143' TERM
if k3d cluster list -o json | jq -e --arg n "$cluster" 'any(.[]; .name == $n)' >/dev/null; then
    echo "Refusing to alter an existing cluster" >&2
    exit 1
fi
cluster_created=true
k3d cluster create "$cluster" --agents 2 --image rancher/k3s:v1.34.12-k3s1 --wait --timeout 5m \
    --kubeconfig-update-default=false --kubeconfig-switch-context=false
(umask 077; k3d kubeconfig get "$cluster" >"$KUBECONFIG")
[[ "$(kubectl config current-context)" == "k3d-$cluster" ]]
kubectl wait --for=condition=Ready node --all --timeout=180s
docker build -t "$image" app
image_built=true
k3d image import "$image" -c "$cluster"
kubectl set image -f manifests/deployment.yaml --local -o yaml "governor=$image" | kubectl apply -f -
kubectl apply -f manifests/service.yaml -f manifests/hpa.yaml
kubectl rollout status deployment/governor --timeout=180s

wait_until() {
    local duration=$1 deadline
    shift
    deadline=$((SECONDS + duration))
    until "$@"; do
        ((SECONDS < deadline)) || return 1
        sleep 3
    done
}
governor_ready() {
    kubectl --request-timeout=5s get deployment/governor -o json |
        jq -e --argjson want "$1" '(.status.readyReplicas // 0) >= $want' >/dev/null
}
api_health() {
    kubectl --request-timeout=5s get --raw '/api/v1/namespaces/default/services/governor:http/proxy/health' |
        jq -e '.status == "healthy"' >/dev/null
}
hpa_baseline() {
    kubectl --request-timeout=5s get hpa/governor-hpa -o json >"$out/hpa-before.json" &&
        jq -e '.status.currentReplicas == 3 and .status.desiredReplicas == 3 and
          any(.status.conditions[]?; .type == "ScalingActive" and .status == "True")' "$out/hpa-before.json" >/dev/null
}
hpa_scaled() {
    kubectl --request-timeout=5s get hpa/governor-hpa -o json >"$out/hpa-under-load.json" &&
        jq -e '.status.desiredReplicas >= 4 and .status.desiredReplicas <= 6' "$out/hpa-under-load.json" >/dev/null &&
        governor_ready 4
}
stage=hpa_baseline
wait_until 180 hpa_baseline
api_health
stage=hpa_under_cpu_load
# Bounded clients, isolated service, no paid infrastructure or external traffic.
load_code=$(cat <<'PY'
from concurrent.futures import ThreadPoolExecutor
from time import monotonic, sleep
from urllib.error import URLError
from urllib.request import urlopen

deadline = monotonic() + 240
def load(worker):
    successes = 0
    while monotonic() < deadline:
        try:
            with urlopen("http://governor:8080/health", timeout=2) as response:
                response.read()
                successes += 1
                if successes == 10:
                    print(f'worker {worker}: 10 healthy responses', flush=True)
        except (URLError, TimeoutError):
            pass
        sleep(0.025)

with ThreadPoolExecutor(max_workers=24) as workers:
    list(workers.map(load, range(24)))
PY
)
kubectl run governor-load --image="$image" --image-pull-policy=Never --restart=Never --command -- python3 -c "$load_code"
kubectl wait --for=condition=Ready pod/governor-load --timeout=90s
wait_until 225 hpa_scaled
hpa_replicas=$(kubectl get deployment/governor -o json | jq -er '.status.readyReplicas | select(. >= 4 and . <= 6)')
api_health
kubectl logs pod/governor-load >"$out/load-client.txt"
grep -q '10 healthy responses' "$out/load-client.txt"
kubectl delete pod/governor-load --wait --timeout=90s
kubectl delete hpa/governor-hpa
kubectl scale deployment/governor --replicas=3
kubectl rollout status deployment/governor --timeout=180s

stage=sustained_pod_loss
# Exercise the same ten-loss profile as the interactive demo, but wait for
# distinct Ready replacements, probe independent service availability, and
# fail on evidence gaps instead of simply reporting a countdown.
(
    trap 'exit 0' TERM
    while true; do
        if api_health; then healthy=true; else healthy=false; fi
        printf '{"timestamp":"%s","healthy":%s}\n' "$(date -u +%FT%TZ)" "$healthy"
        sleep 1
    done
) > "$out/sustained-health.jsonl" 2> "$out/sustained-health-errors.txt" &
observer=$!
for ((trial=1; trial<=10; trial++)); do
    kubectl --request-timeout=5s get pods -l app=governor -o json >"$out/sustained-before-$trial.json"
    read -r victim uid < <(jq -er '
        [.items[] | select(.metadata.deletionTimestamp == null) |
         select(any(.status.conditions[]?; .type == "Ready" and .status == "True"))] |
        if length == 3 then .[0] | [.metadata.name,.metadata.uid] | @tsv else empty end
        ' "$out/sustained-before-$trial.json")
    round=$SECONDS
    kubectl delete pod "$victim" --wait=false --request-timeout=10s
    replacement_ready() {
        kubectl --request-timeout=5s get pods -l app=governor -o json >"$out/sustained-after-$trial.json" &&
            jq -e --arg uid "$uid" '
              [.items[] | select(.metadata.deletionTimestamp == null) |
               select(any(.status.conditions[]?; .type == "Ready" and .status == "True"))] |
              length == 3 and all(.[]; .metadata.uid != $uid)
            ' "$out/sustained-after-$trial.json" >/dev/null
    }
    wait_until 90 replacement_ready
    ((sustained_trials+=1))
    remaining=$((15 - (SECONDS-round)))
    if ((remaining > 0)); then sleep "$remaining"; fi
done
kill "$observer"
wait "$observer" || true
observer=
ha_samples=$(jq -sc '{total:length, healthy:(map(select(.healthy)) | length)}' "$out/sustained-health.jsonl")
jq -e '.total >= 10 and .healthy == .total' <<<"$ha_samples" >/dev/null

stage=worker_baseline
baseline() {
    kubectl --request-timeout=5s get pods -l app=governor -o json >"$out/worker-before.json" &&
        jq -e '[.items[] | select(.metadata.deletionTimestamp == null) |
            select(any(.status.conditions[]?; .type == "Ready" and .status == "True"))] |
            length == 3' "$out/worker-before.json" >/dev/null
}
wait_until 120 baseline
worker=$(jq -er --arg prefix "k3d-$cluster-agent-" '
    [.items[] | select(.metadata.deletionTimestamp == null) |
     select(.spec.nodeName | startswith($prefix)) |
     select(any(.status.conditions[]?; .type == "Ready" and .status == "True")) |
     .spec.nodeName] | first // empty' "$out/worker-before.json")
[[ "$worker" =~ ^k3d-governor-resilience-[a-z0-9]+-agent-[01]$ ]]
[[ "$(docker inspect --format '{{.Name}}' "$worker")" == "/$worker" ]]
lost_uids=$(jq -c --arg node "$worker" '[.items[] | select(.spec.nodeName == $node) | .metadata.uid]' "$out/worker-before.json")
stage=worker_stopped
began=$SECONDS
docker stop --timeout 5 "$worker" >"$out/stopped-worker.txt"
node_unavailable() {
    kubectl --request-timeout=5s get node "$worker" -o json >"$out/worker-not-ready.json" &&
        jq -e 'any(.status.conditions[]; .type == "Ready" and .status != "True")' "$out/worker-not-ready.json" >/dev/null
}
recovered_elsewhere() {
    kubectl --request-timeout=5s get pods -l app=governor -o json >"$out/worker-recovered.json" &&
        jq -e --arg node "$worker" --argjson lost "$lost_uids" '
          [.items[] | select(.metadata.deletionTimestamp == null) |
           select(any(.status.conditions[]?; .type == "Ready" and .status == "True"))] |
          length == 3 and all(.[]; .spec.nodeName != $node and
            (.metadata.uid as $uid | $lost | index($uid) == null))
        ' "$out/worker-recovered.json" >/dev/null && api_health
}
wait_until 120 node_unavailable
stage=waiting_for_rescheduling
# Kubernetes normally gives workloads a five-minute NoExecute toleration.
wait_until 420 recovered_elsewhere
recovery_seconds=$((SECONDS-began))
stage=worker_rejoin
docker start "$worker"
kubectl wait "node/$worker" --for=condition=Ready --timeout=180s
api_health
stage=complete
verdict=PASS
