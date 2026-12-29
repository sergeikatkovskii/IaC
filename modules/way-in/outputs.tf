output "machine_id" {
  value = azurerm_linux_virtual_machine.this.id
}

output "machine_name" {
  value = azurerm_linux_virtual_machine.this.name
}

output "principal_id" {
  description = "The machine's own identity in Azure."
  value       = azurerm_linux_virtual_machine.this.identity[0].principal_id
}

output "bastion_name" {
  description = "One word for three things that aren't there until a command makes them: the Bastion, its address, and that address's group, which this module does make."
  value       = local.bastion
}

output "admin_object_ids" {
  description = "Who may sign in. Held by each environment's tests: who they are is the founder's call (tcm KAT-688 §8 Q1)."
  value       = sort([for a in azurerm_role_assignment.sign_in : a.principal_id])
}

output "may_run" {
  description = "Which of GitHub's jobs it takes. Held by each environment's tests."
  value       = tolist(local.may_run)
}

output "leads_to" {
  description = "Where a connection through the machine may lead, and nowhere else. Held by modules/environment's tests, and what the sign-in file says of it by this module's."
  value       = tolist(local.leads_to)
}

output "lets_through" {
  description = "Every rule that lets something through, in the order Azure reads them. Held by modules/environment's tests."
  value = tolist([
    for rule in { for r in azurerm_network_security_group.this.security_rule : format("%s %04d", r.direction, r.priority) => r if r.access == "Allow" } :
    rule.direction == "Inbound" ? "in ${rule.destination_port_range} from ${rule.source_address_prefix}" : "out ${rule.destination_port_range != null ? rule.destination_port_range : join(", ", rule.destination_port_ranges)} to ${rule.destination_address_prefix}"
  ])
}
