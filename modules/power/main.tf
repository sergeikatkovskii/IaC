# KAT-648 T-005 — staging turned off on a schedule and on demand (the founder,
# 2026-11-07), by .github/workflows/staging-power.yml in tcm. That job runs unattended,
# at night, so unlike a release nobody presses it. What it signs in as may read, start
# and stop the cluster, the database server and the machine that leads to the cluster, and
# see and remove a Bastion (tcm KAT-688 T-003), and nothing else. The right to take a visitor's
# door away is modules/door's to give (tcm KAT-695 T-008).
# It holds no right inside the cluster, the database or the machine, reads no secret, and
# changes no setting: the worst a stolen sign-in does is turn staging off or on, and close
# the way in while somebody uses it.

resource "azurerm_user_assigned_identity" "power" {
  name                = "${var.name_prefix}-power"
  resource_group_name = var.resource_group_name
  location            = var.location
  tags                = var.tags
}

resource "azurerm_federated_identity_credential" "power" {
  name                      = "github-${var.github_environment}-power"
  user_assigned_identity_id = azurerm_user_assigned_identity.power.id
  issuer                    = "https://token.actions.githubusercontent.com"
  subject                   = "repo:${var.github_repository}:environment:${var.github_environment}-power"
  audience                  = ["api://AzureADTokenExchange"]
}

resource "azurerm_role_definition" "power" {
  name        = "${var.name_prefix} power"
  scope       = var.resource_group_id
  description = "Read, start and stop ${var.name_prefix}'s cluster, database server and way in, and nothing else (KAT-648 T-005)."

  permissions {
    actions = [
      "Microsoft.ContainerService/managedClusters/read",
      "Microsoft.ContainerService/managedClusters/start/action",
      "Microsoft.ContainerService/managedClusters/stop/action",
      "Microsoft.DBforPostgreSQL/flexibleServers/read",
      "Microsoft.DBforPostgreSQL/flexibleServers/start/action",
      "Microsoft.DBforPostgreSQL/flexibleServers/stop/action",
      "Microsoft.Compute/virtualMachines/read",
      "Microsoft.Compute/virtualMachines/start/action",
      # Asleep. Azure charges for a machine that is only stopped, so there is no right to that.
      "Microsoft.Compute/virtualMachines/deallocate/action",
    ]
    not_actions  = []
    data_actions = []
  }

  assignable_scopes = [var.resource_group_id]
}

resource "azurerm_role_assignment" "cluster" {
  scope              = var.cluster_id
  role_definition_id = azurerm_role_definition.power.role_definition_resource_id
  principal_id       = azurerm_user_assigned_identity.power.principal_id
  principal_type     = "ServicePrincipal"
}

resource "azurerm_role_assignment" "server" {
  scope              = var.server_id
  role_definition_id = azurerm_role_definition.power.role_definition_resource_id
  principal_id       = azurerm_user_assigned_identity.power.principal_id
  principal_type     = "ServicePrincipal"
}

resource "azurerm_role_assignment" "machine" {
  scope              = var.machine_id
  role_definition_id = azurerm_role_definition.power.role_definition_resource_id
  principal_id       = azurerm_user_assigned_identity.power.principal_id
  principal_type     = "ServicePrincipal"
}

# A command makes a Bastion for each visit, so there is none to name here, and the right is on
# the group. It is a role of its own: with the one above on the group, the switch could stop
# whatever else is ever put there. The machine takes a Bastion away after a visit by itself
# (modules/way-in). This is for the night after which it sleeps.
resource "azurerm_role_definition" "remove_bastion" {
  name        = "${var.name_prefix} power, remove a Bastion"
  scope       = var.resource_group_id
  description = "See and remove a Bastion in ${var.name_prefix}, and nothing else (tcm KAT-688 T-003)."

  permissions {
    actions = [
      "Microsoft.Network/bastionHosts/read",
      "Microsoft.Network/bastionHosts/delete",
    ]
    not_actions  = []
    data_actions = []
  }

  assignable_scopes = [var.resource_group_id]
}

resource "azurerm_role_assignment" "remove_bastion" {
  scope              = var.resource_group_id
  role_definition_id = azurerm_role_definition.remove_bastion.role_definition_resource_id
  principal_id       = azurerm_user_assigned_identity.power.principal_id
  principal_type     = "ServicePrincipal"
}
