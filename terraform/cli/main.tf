terraform {
  required_version = ">= 1.4.0"
}

# The abandoned k3d provider embeds an older k3d implementation. This local
# lab instead manages the standalone k3d CLI through Terraform's built-in
# resource. No third-party provider or cloud credentials are required.
resource "terraform_data" "governor" {
  input = {
    name    = var.cluster_name
    servers = var.server_count
    agents  = var.agent_count
    api     = var.api_port
    ingress = var.lb_host_port
    image   = var.k3s_image
  }
  triggers_replace = [
    var.cluster_name, var.server_count, var.agent_count,
    var.api_port, var.lb_host_port, var.k3s_image
  ]

  provisioner "local-exec" {
    interpreter = ["bash", "-c"]
    environment = {
      CLUSTER = self.input.name
      SERVERS = tostring(self.input.servers)
      AGENTS  = tostring(self.input.agents)
      API     = tostring(self.input.api)
      INGRESS = tostring(self.input.ingress)
      IMAGE   = self.input.image
    }
    command = <<-EOT
      set -euo pipefail
      k3d cluster list -o json | jq -e --arg name "$CLUSTER" 'all(.[]; .name != $name)' >/dev/null || {
        echo "Cluster already exists, refusing to adopt or overwrite it" >&2; exit 1;
      }
      k3d cluster create "$CLUSTER" --servers "$SERVERS" --agents "$AGENTS" \
        --image "$IMAGE" --api-port "127.0.0.1:$API" \
        --port "127.0.0.1:$INGRESS:80@loadbalancer" \
        --wait --timeout 5m --kubeconfig-update-default=false --kubeconfig-switch-context=false
    EOT
  }

  provisioner "local-exec" {
    when = destroy
    interpreter = ["bash", "-c"]
    environment = { CLUSTER = self.input.name }
    command = <<-EOT
      set -euo pipefail
      if k3d cluster list -o json | jq -e --arg name "$CLUSTER" 'any(.[]; .name == $name)' >/dev/null; then
        k3d cluster delete "$CLUSTER"
      fi
      k3d cluster list -o json | jq -e --arg name "$CLUSTER" 'all(.[]; .name != $name)' >/dev/null
    EOT
  }
}
