# Empty, all three, where the gateway has no public address (tcm KAT-695).
output "ip_name" {
  value = var.public ? azurerm_public_ip.gateway[0].name : ""
}

output "ip_resource_group" {
  value = var.public ? azurerm_public_ip.gateway[0].resource_group_name : ""
}

output "ip_address" {
  value = var.public ? azurerm_public_ip.gateway[0].ip_address : ""
}

output "name_servers" {
  description = "Give these to the registrar when the zone is served here. Empty when it is not."
  value       = var.dns_zone_name == "" ? [] : tolist(azurerm_dns_zone.this[0].name_servers)
}

output "zone_name" {
  description = "The zone served here, or empty when DNS lives elsewhere: what records outside this module are written into (KAT-648 T-005: mail's)."
  value       = var.dns_zone_name == "" ? "" : azurerm_dns_zone.this[0].name
}

output "zone_id" {
  description = "The same zone, for a right that is given on it alone (tcm KAT-695 T-008: a visitor's door's name). Null when DNS lives elsewhere."
  value       = one(azurerm_dns_zone.this[*].id)
}

output "public_hosts" {
  description = "The names this module gives a public record. Never the operator console's (tcm KAT-679)."
  value       = values(local.hosts)
}
