#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")/.."
root=$PWD
for tool in terraform k3d kubectl docker jq curl; do command -v "$tool" >/dev/null; done
out=$(mkdir -p "${PROOF_OUTPUT:-artifacts/gitops}" && cd "${PROOF_OUTPUT:-artifacts/gitops}" && pwd)
work=$(mktemp -d)
cluster="governor-iac-$(basename "$work" | tr '[:upper:]' '[:lower:]' | tr -cd 'a-z0-9' | tail -c 9)"
mkdir "$work/tf"
cp terraform/cli/*.tf "$work/tf/"
export TF_VAR_cluster_name="$cluster" TF_VAR_api_port=16443 TF_VAR_lb_host_port=18080
export GOVERNOR_CLUSTER_NAME="$cluster" KUBECONFIG="$work/kubeconfig"
export GOVERNOR_REVISION="${GOVERNOR_REVISION:-$(git rev-parse HEAD)}"
stage=init
verdict=FAIL
cleanup_ok=false
image=
image_built=false
started=$(date -u +%FT%TZ)
finish() {
    rc=$?
    trap - EXIT
    set +e
    if [[ -s "$KUBECONFIG" ]]; then
        kubectl get nodes -o wide > "$out/nodes.txt" 2>&1
        kubectl get pods -A -o wide > "$out/pods.txt" 2>&1
        kubectl -n argocd get application governor -o json > "$out/application.json" 2>/dev/null
        kubectl get events -A > "$out/events.txt" 2>&1
    fi
    docker ps -a --filter "name=k3d-$cluster-" --format '{{.Names}} {{.Status}}' > "$out/containers.txt"
    if [[ -f "$work/tf/terraform.tfstate" ]]; then
        terraform -chdir="$work/tf" destroy -auto-approve -input=false > "$out/destroy.txt" 2>&1
    fi
    if k3d cluster list -o json | jq -e --arg n "$cluster" 'any(.[]; .name == $n)' >/dev/null; then
        k3d cluster delete "$cluster" > "$out/cleanup.txt" 2>&1
        [[ "$verdict" != PASS ]] || { verdict=FAIL; rc=1; }
    fi
    if k3d cluster list -o json | jq -e --arg n "$cluster" 'all(.[]; .name != $n)' >/dev/null &&
       [[ -z "$(docker ps -a --filter "name=k3d-$cluster-" -q)" ]]; then cleanup_ok=true; fi
    [[ "$cleanup_ok" == true ]] || { verdict=FAIL; rc=1; }
    if "$image_built"; then docker image rm "$image" >/dev/null 2>&1; fi
    jq -n --arg verdict "$verdict" --arg stage "$stage" --arg revision "$GOVERNOR_REVISION" --arg commit "$(git rev-parse HEAD)" --arg start "$started" --arg end "$(date -u +%FT%TZ)" --argjson cleanup "$cleanup_ok" '{verdict:$verdict,stage:$stage,source_revision:$revision,commit:$commit,started_at:$start,finished_at:$end,cleanup_verified:$cleanup}' > "$out/proof.json"
    rm -rf "$work"
    exit "$rc"
}
trap finish EXIT
trap 'exit 130' INT
trap 'exit 143' TERM
terraform -chdir="$work/tf" init -input=false
terraform -chdir="$work/tf" validate
stage=terraform_apply
terraform -chdir="$work/tf" apply -auto-approve -input=false
terraform -chdir="$work/tf" plan -detailed-exitcode -input=false > "$out/idempotence.txt"
terraform -chdir="$work/tf" output -raw architecture_diagram > "$out/topology.mmd"
stage=node_readiness
(umask 077; k3d kubeconfig get "$cluster" > "$KUBECONFIG")
kubectl wait --for=condition=Ready nodes --all --timeout=300s
kubectl get nodes -o json | jq -e '(.items|length)==3 and all(.items[]; any(.status.conditions[]; .type=="Ready" and .status=="True"))' >/dev/null
stage=image_import
image=$(kubectl create --dry-run=client --validate=false -f manifests/deployment.yaml -o jsonpath='{.spec.template.spec.containers[0].image}')
if docker image inspect "$image" >/dev/null 2>&1; then echo "Refusing to overwrite existing local image $image" >&2; exit 1; fi
docker build -t "$image" app
image_built=true
k3d image import "$image" -c "$cluster"
stage=gitops_sync
bash setup_argocd.sh
kubectl rollout status deploy/governor --timeout=300s
stage=workload_identity
kubectl get pods -l app=governor -o json > "$out/workload-identity.json"
jq -e '(.items|length)>0 and all(.items[];
  .spec.automountServiceAccountToken == false and
  .spec.securityContext.seccompProfile.type == "RuntimeDefault" and
  ([.spec.volumes[]? | .projected.sources[]? | select(has("serviceAccountToken"))] | length) == 0
)' "$out/workload-identity.json" >/dev/null
stage=ingress
for ((i=0;i<90;i++)); do
    if curl -fsS --max-time 5 http://127.0.0.1:18080/health >"$out/health.json" && jq -e '.status=="healthy"' "$out/health.json" >/dev/null; then break; fi
    sleep 2
done
jq -e '.status=="healthy"' "$out/health.json" >/dev/null
curl -fsS --max-time 5 http://127.0.0.1:18080/metrics > "$out/metrics.txt"
grep -q http_requests_total "$out/metrics.txt"
stage=network_policy
# On this disposable cluster use equivalent clients outside the workload. A
# positive control to the exact same ClusterIP distinguishes deny from app failure.
kubectl get networkpolicy governor-netpol -o json > "$out/network-policy.json"
kubectl create namespace governor-policy-probe
for namespace in default governor-policy-probe; do
    kubectl -n "$namespace" run policy-probe --image=curlimages/curl:8.12.1 --restart=Never --command -- sleep 600
    kubectl -n "$namespace" wait --for=condition=Ready pod/policy-probe --timeout=120s
done
service_ip=$(kubectl get service governor -o jsonpath='{.spec.clusterIP}')
[[ -n "$service_ip" && "$service_ip" != None ]]
url="http://$service_ip:8080/health"
check_allowed() {
    kubectl --request-timeout=10s -n "$1" exec policy-probe -- curl --fail --silent --show-error --noproxy '*' --max-time 5 "$url" |
        jq -e '.status == "healthy"' >/dev/null
}
check_denied() {
    local destination=$1
    # Return code 7 is an immediate connection reject; 28 is a timeout.
    # Inspect the exit inside the pod so kubectl/exec failures cannot pass.
    kubectl --request-timeout=10s -n governor-policy-probe exec policy-probe -- sh -c '
        rc=0
        curl --fail --silent --show-error --noproxy "*" --connect-timeout 3 --max-time 5 "$1" || rc=$?
        printf "\\nCURL_STATUS=%s\\n" "$rc"
    ' probe "$url" > "$destination" 2>&1 &&
        grep -Eq '^CURL_STATUS=(7|28)$' "$destination"
}
check_allowed default
check_denied "$out/network-denied-before.txt" || { cat "$out/network-denied-before.txt" >&2; exit 1; }

# On the disposable cluster only, open a narrow control for the same isolated
# client, verify it can actually reach the same destination, then remove it.
# This distinguishes policy enforcement from an unrelated broken network path.
kubectl apply -f - <<'POLICY'
apiVersion: networking.k8s.io/v1
kind: NetworkPolicy
metadata:
  name: governor-policy-probe-control
  namespace: default
spec:
  podSelector:
    matchLabels:
      app: governor
  policyTypes: [Ingress]
  ingress:
    - from:
        - namespaceSelector:
            matchLabels:
              kubernetes.io/metadata.name: governor-policy-probe
          podSelector:
            matchLabels:
              run: policy-probe
      ports:
        - port: 8080
          protocol: TCP
POLICY
for ((attempt=1; attempt<=15; attempt++)); do
    if check_allowed governor-policy-probe; then break; fi
    sleep 2
done
check_allowed governor-policy-probe
kubectl delete networkpolicy governor-policy-probe-control
for ((attempt=1; attempt<=15; attempt++)); do
    if check_denied "$out/network-denied-restored.txt"; then break; fi
    sleep 2
done
for ((attempt=1; attempt<=3; attempt++)); do
    destination="$out/network-denied-$attempt.txt"
    check_denied "$destination" || { cat "$destination" >&2; exit 1; }
done
check_allowed default
jq -n --arg service "$service_ip" '{service_ip:$service, same_namespace:"allowed", isolated_before:"blocked", isolated_control:"allowed", isolated_after:"blocked", denied_attempts_after_control:3}' > "$out/network-verdict.json"
stage=drift_recovery
kubectl label deployment governor app=governor-drift --overwrite
[[ "$(kubectl get deploy governor -o jsonpath='{.metadata.labels.app}')" == governor-drift ]]
begin=$SECONDS
for ((i=0;i<90;i++)); do
    if [[ "$(kubectl get deploy governor -o jsonpath='{.metadata.labels.app}')" == governor ]]; then break; fi
    sleep 2
done
[[ "$(kubectl get deploy governor -o jsonpath='{.metadata.labels.app}')" == governor ]]
printf '%s\n' "$((SECONDS-begin))" > "$out/drift-recovery-seconds.txt"
stage=complete
verdict=PASS
