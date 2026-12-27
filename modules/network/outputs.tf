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
