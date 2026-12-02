#!/usr/bin/env bash
set -euo pipefail
root=$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)
force=false
case "${1:-}" in
  -f|--force) force=true;;
  "") ;;
  *) echo "Usage: $0 [--force]" >&2; exit 2;;
esac
dir="$root/terraform/cli"
if [[ ! -f "$dir/terraform.tfstate" ]]; then
  echo "No CLI Terraform state; no cluster or images deleted."
  echo "Legacy state, if present, must be destroyed using the original terraform/ module."
  exit 0
fi
cluster=$(terraform -chdir="$dir" output -raw cluster_name)
if ! "$force"; then
  read -r -p "Destroy Terraform-managed local cluster '$cluster'? [y/N] " answer
  [[ "$answer" == y || "$answer" == Y ]] || exit 0
fi
terraform -chdir="$dir" destroy -auto-approve -input=false
k3d cluster list -o json | jq -e --arg name "$cluster" 'all(.[]; .name != $name)' >/dev/null
rm -f "$root/.governor/kubeconfig"
echo "Verified cluster '$cluster' removed; other images, clusters and state untouched."
