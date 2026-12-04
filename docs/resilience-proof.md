# Disposable lab resilience proof

Run `make resilience-proof` from a clean checkout with Docker, k3d 5.9, kubectl and jq. It creates a uniquely named, pinned K3s cluster with two worker nodes and a private kubeconfig. It builds the app image locally and cleans up the cluster and image when done. Do not run it against a production system; it never uses the caller's active kubeconfig.

The proof requires an active CPU metrics source and an HPA baseline of three replicas. It then sends ordinary HTTP requests from a bounded in-cluster client and requires the HPA to request at least four replicas and the deployment to report at least four Ready replicas. It records HPA status and a health/traffic control; it does not claim throughput or scale-down latency.

The sustained pod-loss test restores three fixed replicas, deletes ten individual Ready pods at least fifteen seconds apart, and verifies the three-replica Ready set no longer includes each deleted UID. It independently samples HTTP health throughout. Those samples are a smoke check, not proof of continuous availability, an SLA, or production SLO attainment.

The worker test then stops a uniquely named lab worker that hosts at least one Ready Governor pod, requires Kubernetes to mark it unavailable, and waits for three Ready pods on remaining nodes with none of the displaced UIDs. It samples health after recovery and requires the worker to rejoin. The measured interval includes the standard eviction toleration, polling and health sample; it is not user-visible outage or a production MTTR. This is a worker outage, not a control-plane failure or an uninterrupted-availability proof.

GitHub Actions uploads `artifacts/resilience` with exact commit, raw HPA and pod data and a machine-readable verdict. A skipped or missing run provides no runtime evidence.
