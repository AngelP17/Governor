# Guided demo

Break a pod on a local cluster, watch Kubernetes recover it, and read the records Governor leaves behind. It takes a few minutes once the cluster is up.

## Set up

```bash
./setup.sh
export KUBECONFIG="$PWD/.governor/kubeconfig"
# Port-forwards
kubectl port-forward -n monitoring svc/prometheus-kube-prometheus-prometheus 9090:9090 &
kubectl port-forward -n monitoring svc/prometheus-grafana 3000:80 &
# In another terminal, keep some traffic flowing
./generate-load.sh
```

Check that all three pods show `Running` and `1/1 Ready`:

```bash
kubectl get pods -l app=governor
```

## 1. Look at the baseline

Three replicas of a stateless app sit behind a Deployment with rolling updates, pod anti-affinity and a hardened security context. Prometheus collects the metrics, Grafana charts them, and ArgoCD keeps the cluster in line with Git.

```bash
kubectl get pods -o wide
kubectl top pods
kubectl -n argocd get application governor
```

## 2. Inject a failure

The chaos script picks a random pod, kills it, and measures how long the cluster takes to recover. It checks that time against a 30-second SLO.

```bash
./chaos_monkey.sh
```

The output shows the recovery time, the SLO result and a new `INC-*` incident directory.

## 3. Read the incident record

Each incident has a machine-readable result, a written report and a snapshot of the cluster at the time of failure.

```bash
ls incidents/INC-*/
cat incidents/INC-*/result.json
cat incidents/INC-*/report.md
ls incidents/INC-*/snapshot-pre/
```

## 4. Send an alert

The webhook receiver records alert context and never starts a fix by itself. You run remediation scripts yourself, and each one has a dry-run mode.

```bash
python3 scripts/alert_webhook_receiver.py --port 9095 &
sleep 1
curl -X POST http://localhost:9095/alert \
  -H 'Content-Type: application/json' \
  -d '{"receiver":"webhook-local","status":"firing","alerts":[{"status":"firing","labels":{"alertname":"HighPodRestartRate","namespace":"default","severity":"warning"},"annotations":{"summary":"High pod restart rate detected"},"startsAt":"2026-04-22T10:00:00Z"}]}'
ls incidents/INC-*-HighPodRestartRate/alert-context.json
kill %1 2>/dev/null
```

## 5. Summarize the runs

```bash
python3 scripts/summarize_experiments.py
```

This collects every incident directory into `incidents/experiment-summary.md`.

## Next

- [Architecture](architecture.md)
- [Remediation contract](remediation-contract.md)
- [AWS deployment plan](aws-deployment-plan.md)
