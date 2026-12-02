# Terraform to Argo CD proof

Run `bash scripts/gitops-proof.sh` with Docker, Terraform, k3d, kubectl, jq and curl. The script provisions a disposable three-node k3d cluster through the existing locked Terraform provider, imports the exact manifest image tag, installs pinned Argo CD, waits for actual Git reconciliation, checks ingress health and metrics, injects a deployment-label drift and measures its correction. Cleanup targets only the generated lab cluster; it verifies that the cluster and its containers are gone. No production cluster is used and kubeconfig/state are not published.

The previous recovery workflow used direct k3d creation (K3s 1.31.5). This proof deliberately exercises Terraform rather than silently falling back to direct k3d. The K3s 1.34.12 and Argo CD 3.4.16 pins are a new compatibility candidate (Argo CD 3.4 tests Kubernetes 1.32–1.35; see https://argo-cd.readthedocs.io/en/release-3.4/operator-manual/tested-kubernetes-versions/). They are not a verified combination until this workflow passes.

This does not include Prometheus recovery: the separate recovery proof covers that. The Terraform provider is old; if its embedded k3d cannot start the pinned K3s, inspect the failure and migrate the provider separately. The evidence artifact includes stage, verdict, cleanup status, application status, health and observed drift time. No secret or Terraform state file is uploaded.

Local setup now writes a dedicated kubeconfig at .governor/kubeconfig; export KUBECONFIG="$PWD/.governor/kubeconfig" for subsequent kubectl/monitoring commands. The setup imports the manifest's actual image tag. This is a local lab, not a production security baseline. Existing clusters are not automatically migrated.
