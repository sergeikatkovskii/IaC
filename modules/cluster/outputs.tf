output "id" {
  value = azurerm_kubernetes_cluster.this.id
}

output "name" {
  value = azurerm_kubernetes_cluster.this.name
}

output "private_fqdn" {
  description = "The control address's name, which this network alone can look up (tcm KAT-688 T-001). The way-in machine leads there and nowhere else, and the cluster's certificate is checked by it."
  value       = azurerm_kubernetes_cluster.this.private_fqdn
}

output "oidc_issuer_url" {
  value = azurerm_kubernetes_cluster.this.oidc_issuer_url
}

output "kubelet_object_id" {
  description = "The identity the nodes pull images as."
  value       = azurerm_user_assigned_identity.kubelet.principal_id
}

output "principal_id" {
  description = "The cluster's own identity, which attaches the load balancer to the gateway's address."
  value       = azurerm_user_assigned_identity.control_plane.principal_id
}

output "node_resource_group" {
  value = azurerm_kubernetes_cluster.this.node_resource_group
}

output "pod_cidr" {
  value = var.pod_cidr
}

output "kubernetes_version" {
  description = "The minor the cluster runs (null: AKS's default)."
  value       = azurerm_kubernetes_cluster.this.kubernetes_version
}

output "container_log_workspace_id" {
  description = "Where the monitoring add-on sends the containers' standard output (tcm KAT-661 T-004), or null when it is off."
  value       = one(azurerm_kubernetes_cluster.this.oms_agent[*].log_analytics_workspace_id)
}
