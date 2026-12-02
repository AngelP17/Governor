################################################################################
# Terraform Outputs
#
# These outputs provide useful information after cluster creation,
# including values needed for kubectl configuration and service access.
################################################################################

output "cluster_name" {
  description = "Name of the created k3d cluster"
  value       = k3d_cluster.governor.name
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
  value       = "kubectl config use-context k3d-${var.cluster_name}"
}

################################################################################
# Architecture Diagram (Mermaid)
#
# This output generates a Mermaid.js diagram for documentation.
# Copy this to README.md for visual representation.
################################################################################

output "architecture_diagram" {
  description = "Mermaid.js diagram of the cluster nodes created by Terraform"
  value = join("\n", concat(
    ["```mermaid", "graph TB", "  LB[Load balancer on port ${var.lb_host_port}]", "  subgraph Cluster [k3d cluster ${var.cluster_name}]"],
    [for index in range(var.server_count) : "    S${index}[Server ${index}]"],
    [for index in range(var.agent_count) : "    A${index}[Agent ${index}]"],
    ["  end"],
    [for index in range(var.server_count) : "  LB --> S${index}"],
    ["```"]
  ))
}
