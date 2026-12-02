################################################################################
# Variables for The Governor Cluster
#
# These variables allow customization of the k3d cluster for different
# environments and resource constraints.
################################################################################

variable "cluster_name" {
  description = "Name of the k3d cluster"
  type        = string
  default     = "governor"
  validation {
    condition = can(regex("^[a-z][a-z0-9-]{0,30}$", var.cluster_name))
    error_message = "Use a lowercase cluster name of at most 31 characters."
  }
}

variable "server_count" {
  description = "Number of server (control plane) nodes. Keep at 1 for local development."
  type        = number
  default     = 1
  
  validation {
    condition     = contains([1, 3], var.server_count)
    error_message = "Server count must be 1 or 3 (odd quorum)."
  }
}

variable "agent_count" {
  description = "Number of agent (worker) nodes. More agents allow better pod distribution."
  type        = number
  default     = 2
  
  validation {
    condition     = var.agent_count >= 1 && var.agent_count <= 5 && floor(var.agent_count) == var.agent_count
    error_message = "Agent count must be between 1 and 5."
  }
}

variable "api_port" {
  description = "Host port for Kubernetes API server access"
  type        = number
  default     = 6443
}

variable "lb_host_port" {
  description = "Host port mapped to the loadbalancer (for ingress access)"
  type        = number
  default     = 8080
}

variable "k3s_image" {
  description = "K3s image to use for the cluster nodes"
  type        = string
  default     = "rancher/k3s:v1.34.12-k3s1"
}
