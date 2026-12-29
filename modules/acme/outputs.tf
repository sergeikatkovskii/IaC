output "zone_name" {
  description = "ACME_ZONE: the issuer writes into it, and a release asks its name servers whether the DNS answers at all."
  value       = azurerm_dns_zone.proofs.name
}

output "zone_resource_group" {
  value = azurerm_dns_zone.proofs.resource_group_name
}

output "client_id" {
  description = "CERT_MANAGER_CLIENT_ID: whom cert-manager signs in as."
  value       = azurerm_user_assigned_identity.cert_manager.client_id
}

output "trusts" {
  description = "The cluster whose word Azure takes for who cert-manager is."
  value       = azurerm_federated_identity_credential.cert_manager.issuer
}

output "records" {
  description = "What leads from our names to the small zone, each named without the domain."
  value       = local.records
}

output "records_to_read" {
  description = "The same for a person, with what to do with them."
  value       = join("\n", concat([local.heading, ""], [for r in local.records : format("%-28s %-6s %s", r.name, r.type, r.value)]))
}
