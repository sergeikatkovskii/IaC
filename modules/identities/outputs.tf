output "unit_client_ids" {
  description = "unit => client id, for each service account's azure.workload.identity/client-id annotation."
  value       = { for k, v in azurerm_user_assigned_identity.unit : k => v.client_id }
}

output "unit_principal_ids" {
  value = { for k, v in azurerm_user_assigned_identity.unit : k => v.principal_id }
}

output "pipeline_client_id" {
  value = azurerm_user_assigned_identity.pipeline.client_id
}

output "pipeline_principal_id" {
  value = azurerm_user_assigned_identity.pipeline.principal_id
}

output "pipeline_may" {
  description = "The pipeline's Azure roles, and on what. Held by modules/environment's tests."
  value       = tolist([for r in azurerm_role_assignment.pipeline : "${r.role_definition_name} on ${basename(r.scope)}"])
}

# tcm KAT-695 T-009. Null, and an empty list, where nobody else takes the images.
output "images_reader_client_id" {
  value = one(azurerm_user_assigned_identity.images_reader[*].client_id)
}

output "images_reader_principal_ids" {
  value = azurerm_user_assigned_identity.images_reader[*].principal_id
}
