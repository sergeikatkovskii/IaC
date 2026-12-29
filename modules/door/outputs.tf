output "name" {
  description = "DOOR: the group, the identity in it and the part of the network. The command makes the web app's plan and certificate under this name too."
  value       = azurerm_resource_group.this.name
}

output "site_name" {
  description = "DOOR_SITE: what the web app is called while there is one."
  value       = "${local.door}-${var.suffix}"
}

output "principal_id" {
  description = "Whom the registry lets pull."
  value       = azurerm_user_assigned_identity.this.principal_id
}

output "subnet_id" {
  value = azurerm_subnet_network_security_group_association.this.subnet_id
}

output "lets_through" {
  description = "Where it may go, in the order Azure reads it. Held by modules/environment's tests."
  value = tolist([
    for rule in { for r in azurerm_network_security_group.this.security_rule : format("%s %04d", r.direction, r.priority) => r if r.access == "Allow" } :
    "${rule.direction == "Inbound" ? "in" : "out"} ${rule.destination_port_range} to ${rule.destination_address_prefix}"
  ])
}

output "taken_away_by" {
  description = "Who may take it away, and where. Held by the tests of modules/environment and of each root."
  value = tolist(concat(
    [for one in azurerm_role_assignment.door : "${one.principal_id} in ${basename(one.scope)}"],
    [for one in azurerm_role_assignment.name : "${one.principal_id} in ${basename(one.scope)}"],
  ))
}
