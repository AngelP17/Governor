################################################################################
# Terraform Outputs
#
# These outputs provide useful information after cluster creation,
# including values needed for kubectl configuration and service access.
################################################################################

output "cluster_name" {
  description = "Name of the created k3d cluster"
  value       = terraform_data.governor.output.name
}

output "api_endpoint" {
  description = "Kubernetes API endpoint"
  value       = "https://127.0.0.1:${var.api_port}"
}

output "lb_endpoint" {
  description = "LoadBalancer endpoint for application access"
  value       = "http://localhost:${var.lb_host_port}"
}

output "node_count" {
  description = "Total number of nodes in the cluster"
  value       = var.server_count + var.agent_count
}

output "kubeconfig_hint" {
  description = "How to access the cluster"
  value       = "k3d kubeconfig get ${var.cluster_name} > kubeconfig; export KUBECONFIG=\"$PWD/kubeconfig\""
}

output "architecture_diagram" {
  description = "Mermaid topology from configured node counts, not pod scheduling."
  value = join("\n", concat(
    ["graph TB", "  LB[Load balancer]"],
    [for i in range(var.server_count) : "  S${i}[Server ${i}]"],
    [for i in range(var.agent_count) : "  A${i}[Agent ${i}]"],
    [for i in range(var.server_count) : "  LB --> S${i}"],
    [for i in range(var.agent_count) : "  S0 --> A${i}"]
  ))
}
