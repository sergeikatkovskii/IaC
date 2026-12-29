output "vnet_id" {
  value = azurerm_virtual_network.this.id
}

output "vnet_name" {
  description = "Where a Bastion is made (tcm KAT-688)."
  value       = azurerm_virtual_network.this.name
}

output "aks_subnet_id" {
  value = azurerm_subnet.aks.id
}

output "postgres_subnet_id" {
  value = azurerm_subnet.postgres.id
}

output "database_cidr" {
  description = "The range that holds the database and nothing else. The network rules in the cluster open it to the programs that read it (tcm KAT-695 T-006)."
  value       = one(azurerm_subnet.postgres.address_prefixes)
}

# Depends on the link, because a Flexible Server created before its zone is linked
# to the network cannot resolve its own name.
output "postgres_private_dns_zone_id" {
  value      = azurerm_private_dns_zone.postgres.id
  depends_on = [azurerm_private_dns_zone_virtual_network_link.postgres]
}

# tcm KAT-688 T-002: the machine's subnet, and the two ranges its rules name.
output "way_in_subnet_id" {
  value = azurerm_subnet.way_in.id
}

output "bastion_subnet_prefix" {
  value = one(azurerm_subnet.bastion.address_prefixes)
}

output "aks_subnet_prefix" {
  description = "The nodes' subnet, where the cluster's private control address is too."
  value       = one(azurerm_subnet.aks.address_prefixes)
}

# tcm KAT-695 T-001: null where the gateway is on the internet.
output "gateway_subnet_name" {
  value = one(azurerm_subnet.gateway[*].name)
}

output "gateway_address" {
  value = local.private_gateway
}

# tcm KAT-695 T-008: null where the gateway is on the internet.
output "door_subnet_id" {
  value = one(azurerm_subnet.door[*].id)
}

output "nodes_let_in" {
  description = "Who may come to the cluster's machines, in the order Azure reads it. Held by modules/environment's tests."
  value = tolist([
    for r in { for r in azurerm_network_security_group.nodes.security_rule : format("%04d", r.priority) => r if r.access == "Allow" } :
    "${r.priority} ${r.name}: ${r.protocol == "*" && r.destination_port_range == "*" ? "any port" : "${r.protocol} ${join(", ", sort(r.destination_port_ranges))}"} of ${r.destination_address_prefix == "*" ? "anything" : r.destination_address_prefix} from ${r.source_address_prefix}"
  ])
}
