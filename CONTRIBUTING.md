# Contributing

Run `make doctor` to check tool availability. Run `make validate` before
opening a pull request. For the recovery proof install Docker, k3d, kubectl,
Helm, curl and jq, then run `make proof`. The proof creates its own cluster and
uses an isolated kubeconfig. The generated report and alert queries go to
`artifacts/latest/`.

Keep demo data clearly identified. For a change that affects alerts or
recovery, record how you triggered the condition, when the rule fired and
how you verified that it cleared.
