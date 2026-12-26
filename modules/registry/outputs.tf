output "id" {
  value = azurerm_container_registry.this.id
}

output "name" {
  value = azurerm_container_registry.this.name
}

output "login_server" {
  value = azurerm_container_registry.this.login_server
}

# Who may pull and who may push, by name: tested at the composition, where it matters.
output "puller_names" {
  value = sort(keys(var.pull_principal_ids))
}

output "pusher_names" {
  value = sort(keys(var.push_principal_ids))
}
