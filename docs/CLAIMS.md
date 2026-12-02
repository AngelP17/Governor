# Claims and evidence

Governor is a local Kubernetes reliability lab.

| Claim | Evidence | Status |
|---|---|---|
| The monitoring rules define eight alerts | `monitoring/prometheus-rules.yaml` defines eight named alerts for pod health, request SLIs, replica availability and error-budget burn | Defined. The recovery proof exercises ServiceDown. |
| Deployment recovers after a pod is deleted | `make proof` builds the application, deletes its pod and checks rollout readiness | Checked by the recovery workflow when it completes. |
| ServiceDown fires and resolves | `make proof` temporarily cordons the lab node, checks the real Prometheus rule, then uncordons and checks that the rule clears | Checked by the recovery workflow when it completes. |
| The sustained, scaling and node failure experiments run end to end | `experiment-1-sustained-chaos.sh`, `experiment-2-scale-test.sh`, `experiment-3-node-failure.sh` | Full scenario runs pending. |
| Terraform and Argo CD provision the complete workflow | `terraform/`, `setup_argocd.sh` | Terraform initializes and validates with provider 0.0.7. Cluster provisioning and GitOps setup are tracked separately. The recovery proof uses k3d directly. |
| DevSecOps scanners run | `.github/workflows/devsecops.yml` | Workflow defined. Consult individual job logs for its actual coverage. |
