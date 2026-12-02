# Claims and evidence

Governor is a local Kubernetes reliability lab.

| Claim | Evidence | Status |
|---|---|---|
| The monitoring rules define eight alerts | `monitoring/prometheus-rules.yaml` defines eight named alerts for pod health, request SLIs, replica availability and error-budget burn | Defined. The recovery proof exercises ServiceDown. |
| Deployment recovers after a pod is deleted | `make proof` builds the application, deletes its pod and checks rollout readiness | Passed in [recovery run 46991602168](https://github.com/AngelP17/Governor/actions/runs/46991602168) on PR #8. |
| ServiceDown fires and resolves | `make proof` temporarily cordons the lab node, checks the real Prometheus rule, then uncordons and checks that the rule clears | Passed in [recovery run 46991602168](https://github.com/AngelP17/Governor/actions/runs/46991602168) on PR #8. |
| The sustained, scaling and node failure experiments run end to end | `experiment-1-sustained-chaos.sh`, `experiment-2-scale-test.sh`, `experiment-3-node-failure.sh` | Full scenario runs pending. |
| Terraform and Argo CD provision the complete workflow | `terraform/cli/`, `scripts/gitops-proof.sh`, `make gitops-proof` | Passed in [Terraform/GitOps run 46991602004](https://github.com/AngelP17/Governor/actions/runs/46991602004) on the merged PR #8 head `f0c15be`. Verified disposable provisioning, Argo health, ingress, drift reconciliation and cleanup. The separate recovery proof uses k3d directly. |
| DevSecOps scanners run | `.github/workflows/devsecops.yml` | [DevSecOps run 46991714412](https://github.com/AngelP17/Governor/actions/runs/46991714412) passed on merge commit `a90298a`. Consult individual logs for coverage; no production certification. |
