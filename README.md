# Governor

[![DevSecOps Pipeline](https://github.com/AngelP17/Governor/actions/workflows/devsecops.yml/badge.svg)](https://github.com/AngelP17/Governor/actions/workflows/devsecops.yml)

A Kubernetes reliability lab that runs on your own computer. It builds a small cluster, breaks it on purpose, and checks that Kubernetes, Prometheus and Argo CD bring it back.

It uses k3d and Docker. No cloud account is needed, and it has never run in production.

## What is proven

Three scripts build a throwaway cluster, run a test, fail if a check fails, and delete the cluster. GitHub Actions runs them on pull requests that touch the matching files.

| Command | What it checks | Last recorded pass |
|---|---|---|
| `make proof` | A deleted pod is replaced five times in a row, and the `ServiceDown` alert fires and clears in a real Prometheus | [run 51442984519](https://github.com/AngelP17/Governor/actions/runs/51442984519) |
| `make gitops-proof` | Terraform builds the cluster, Argo CD deploys the app and undoes a manual change, and the NetworkPolicy blocks another namespace | [run 51435845389](https://github.com/AngelP17/Governor/actions/runs/51435845389) |
| `make resilience-proof` | The autoscaler adds pods under load, ten pods in a row are replaced, and the app survives the loss of a worker node | [run 51435845428](https://github.com/AngelP17/Governor/actions/runs/51435845428) |

Each run saves its measured times as an artifact. They describe one small lab, not an availability figure. [docs/CLAIMS.md](docs/CLAIMS.md) lists every claim and its evidence.

## What is sample data

The web console is a walkthrough, not a monitor. It does not read the cluster.

- Replica counts, SLO values, trend charts, Argo CD status and the first runbook history are fixed or generated samples.
- The runbook buttons only simulate a run. The real scripts are in `scripts/` and you start them from a shell.
- The postmortem is a template. Only the incident ID, title, duration and SLO result come from the incident record.
- Two things are real: incidents created by `chaos_monkey.sh` appear in the list, and the chaos buttons make the running API's `/health` fail half the time.

Real measurements are in Prometheus and Grafana, and in the files the scripts write.

## Try the console, no cluster

You need Python 3.11 and Node.js 22.

```bash
git clone https://github.com/AngelP17/Governor.git
cd Governor
python3 -m venv .venv && source .venv/bin/activate
pip install -r app/requirements.txt
make ui-install
make api-dev        # terminal 1, port 8080
make demo-ui        # terminal 2, port 5173
```

Open http://localhost:5173. It also opens without the API, on sample data only.

![Guided walkthrough](ui/docs/ui-screenshots/09-demo.png)

The screenshots in `ui/docs/ui-screenshots/` are older than the current labels, so some still say "live" or "execute".

## Run the lab

You need Docker, Terraform, kubectl, Helm, k3d and jq. `make doctor` shows what is missing.

```bash
./setup.sh
export KUBECONFIG="$PWD/.governor/kubeconfig"
curl http://localhost:8080/health
./chaos_monkey.sh
```

`setup.sh` builds a three-node cluster with Terraform, deploys the app, and installs Prometheus, Grafana and Argo CD. `chaos_monkey.sh` deletes a random pod, times the recovery against a 30-second target, and writes a record to `incidents/INC-*/`. `./cleanup.sh` removes everything.

[USAGE_GUIDE.md](USAGE_GUIDE.md) covers Grafana, Argo CD and troubleshooting.

## How it fits together

```mermaid
flowchart LR
    Git[manifests in Git] --> Argo[Argo CD] --> App[FastAPI app, 3 pods]
    App -->|metrics| Prom[Prometheus, 8 alert rules] --> Graf[Grafana]
    Chaos[chaos_monkey.sh] -->|deletes a pod| App
    Chaos --> Inc[incident record]
    You --> Fix[remediation scripts, dry run first] --> App
```

- Nothing is fixed automatically by Governor. Kubernetes replaces failed pods, and you run the remediation scripts yourself.
- The alert webhook receiver only saves the alert. It is local and has no TLS or login.
- CI scans the image with Trivy and stops on a fixable critical finding. Bandit writes a report but does not block. A passing build on main pushes the image and updates the manifest that Argo CD follows.
- `NetworkPolicy`, a disruption budget, autoscaling, non-root containers and OPA policy checks are in `manifests/` and `policy/`.

More: [architecture](docs/architecture.md), [incident workflow](docs/operational-feedback-loop.md), [remediation rules](docs/remediation-contract.md), [GitOps proof](docs/gitops-proof.md), [resilience proof](docs/resilience-proof.md), [AWS plan, not built](docs/aws-deployment-plan.md), [runbooks](runbooks/).

## Checks

```bash
make validate                 # shell, Python, YAML and JSON syntax
make validate-summary         # incident summary on a sample record
make ui-build                 # type check and build
make api-smoke                # with make api-dev running
make validate-k8s             # skipped without kubeconform
make validate-policy          # skipped without conftest
```

CI runs the last two for real. There are no unit tests for the API or the console.

## Not covered

- `experiment-1-sustained-chaos.sh`, `experiment-2-scale-test.sh` and `experiment-3-node-failure.sh` are manual scripts with no recorded run. The resilience proof covers the same three cases.
- No TLS, no user login and no paging.

MIT. See [LICENSE](LICENSE) and [CONTRIBUTING.md](CONTRIBUTING.md).
