output "client_id" {
  description = "What staging-power.yml signs in as (tcm's environment.env, POWER_CLIENT_ID)."
  value       = azurerm_user_assigned_identity.power.client_id
}

output "principal_id" {
  description = "The same identity by the number that a right is given to: modules/door lets it take a visitor's door away."
  value       = azurerm_user_assigned_identity.power.principal_id
}

output "turns_off" {
  description = "What it may start and stop. Held by modules/environment's tests."
  value       = [azurerm_role_assignment.cluster.scope, azurerm_role_assignment.server.scope, azurerm_role_assignment.machine.scope]
}
