# KAT-648 T-005 — the registry. An image is pushed once by the pipeline and pulled
# by digest (ARD-059 §1). Staging's is also read by a release to production, which copies
# what staging ran (tcm KAT-684 T-006), and by a visitor's door. Nobody else holds either right.

resource "azurerm_container_registry" "this" {
  name                = var.name
  resource_group_name = var.resource_group_name
  location            = var.location
  sku                 = var.sku

  admin_enabled          = false
  anonymous_pull_enabled = false

  tags = var.tags
}

resource "azurerm_role_assignment" "pull" {
  for_each = var.pull_principal_ids

  scope                = azurerm_container_registry.this.id
  role_definition_name = "AcrPull"
  principal_id         = each.value
  principal_type       = "ServicePrincipal"
}

resource "azurerm_role_assignment" "push" {
  for_each = var.push_principal_ids

  scope                = azurerm_container_registry.this.id
  role_definition_name = "AcrPush"
  principal_id         = each.value
  principal_type       = "ServicePrincipal"
}
