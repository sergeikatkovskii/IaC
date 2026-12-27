# KAT-648 T-005 — staging is turned off on a schedule and on demand (the founder,
# 2026-11-07). The scheduled job runs unattended, so it cannot wait for his approval
# as a release does; what it signs in as may therefore read, start and stop staging's
# cluster, its database server and the machine that leads to the cluster, remove a Bastion
# that somebody's window left (tcm KAT-688 T-003), and do nothing else anywhere.
mock_provider "azurerm" {
  mock_resource "azurerm_role_definition" {
    override_during = plan
    defaults = {
      role_definition_resource_id = "/subscriptions/00000000-0000-0000-0000-000000000000/providers/Microsoft.Authorization/roleDefinitions/11111111-0000-0000-0000-000000000001"
    }
  }
  mock_resource "azurerm_user_assigned_identity" {
    override_during = plan
    defaults = {
      id           = "/subscriptions/00000000-0000-0000-0000-000000000000/resourceGroups/katachi-test/providers/Microsoft.ManagedIdentity/userAssignedIdentities/katachi-test-power"
      principal_id = "22222222-0000-0000-0000-000000000001"
    }
  }
}

variables {
  name_prefix         = "katachi-test"
  resource_group_name = "katachi-test"
  resource_group_id   = "/subscriptions/00000000-0000-0000-0000-000000000000/resourceGroups/katachi-test"
  location            = "centralus"
  cluster_id          = "/subscriptions/00000000-0000-0000-0000-000000000000/resourceGroups/katachi-test/providers/Microsoft.ContainerService/managedClusters/aks"
  server_id           = "/subscriptions/00000000-0000-0000-0000-000000000000/resourceGroups/katachi-test/providers/Microsoft.DBforPostgreSQL/flexibleServers/pg"
  machine_id          = "/subscriptions/00000000-0000-0000-0000-000000000000/resourceGroups/katachi-test/providers/Microsoft.Compute/virtualMachines/way-in"
  github_repository   = "sergeikatkovskii/tcm"
  github_environment  = "staging"
}

run "the_role_reads_starts_and_stops_and_does_nothing_else" {
  command = plan

  assert {
    condition = toset(azurerm_role_definition.power.permissions[0].actions) == toset([
      "Microsoft.ContainerService/managedClusters/read",
      "Microsoft.ContainerService/managedClusters/start/action",
      "Microsoft.ContainerService/managedClusters/stop/action",
      "Microsoft.DBforPostgreSQL/flexibleServers/read",
      "Microsoft.DBforPostgreSQL/flexibleServers/start/action",
      "Microsoft.DBforPostgreSQL/flexibleServers/stop/action",
      "Microsoft.Compute/virtualMachines/read",
      "Microsoft.Compute/virtualMachines/start/action",
      "Microsoft.Compute/virtualMachines/deallocate/action",
    ])
    error_message = "Read, start and stop, on a cluster, a database server and a machine: nothing that changes one, reads a secret, runs a command or reaches inside. A machine sleeps when it is deallocated; Azure charges for one that is only stopped."
  }

  assert {
    condition     = length(azurerm_role_definition.power.permissions[0].data_actions) == 0 && length(azurerm_role_definition.power.permissions[0].not_actions) == 0
    error_message = "No data action: it never reaches inside the cluster, the database or the machine."
  }
}

run "it_holds_that_role_on_the_three_resources_alone" {
  command = plan

  assert {
    condition     = azurerm_role_assignment.cluster.scope == var.cluster_id && azurerm_role_assignment.server.scope == var.server_id && azurerm_role_assignment.machine.scope == var.machine_id
    error_message = "The role is held on staging's cluster, its database server and the machine that leads to the cluster, and nowhere else."
  }

  assert {
    condition     = toset([for a in [azurerm_role_assignment.cluster, azurerm_role_assignment.server, azurerm_role_assignment.machine, azurerm_role_assignment.remove_bastion] : a.principal_id]) == toset([azurerm_user_assigned_identity.power.principal_id])
    error_message = "And by the switch's own identity."
  }

  assert {
    condition     = toset(azurerm_role_definition.power.assignable_scopes) == toset([var.resource_group_id])
    error_message = "The role can be given only inside staging's resource group."
  }
}

# A Bastion isn't there when Terraform runs: a command makes one for each visit. So this right
# is on the group, and it is a role of its own, or the switch could stop whatever else is
# started there.
run "a_second_role_removes_a_bastion_and_nothing_else" {
  command = plan

  assert {
    condition = (toset(azurerm_role_definition.remove_bastion.permissions[0].actions) == toset([
      "Microsoft.Network/bastionHosts/read",
      "Microsoft.Network/bastionHosts/delete",
    ]) && length(azurerm_role_definition.remove_bastion.permissions[0].data_actions) == 0 && length(azurerm_role_definition.remove_bastion.permissions[0].not_actions) == 0)
    error_message = "It sees a Bastion and removes one. It makes none, and has no right over addresses: the gateway's is in this group."
  }

  assert {
    condition     = azurerm_role_assignment.remove_bastion.scope == var.resource_group_id && toset(azurerm_role_definition.remove_bastion.assignable_scopes) == toset([var.resource_group_id])
    error_message = "In staging's group alone."
  }

  assert {
    condition     = azurerm_role_definition.remove_bastion.name != azurerm_role_definition.power.name
    error_message = "Azure takes a role's name once in the whole directory."
  }
}

run "only_a_job_in_its_own_environment_signs_in_as_it" {
  command = plan

  assert {
    condition     = azurerm_federated_identity_credential.power.subject == "repo:sergeikatkovskii/tcm:environment:staging-power" && azurerm_federated_identity_credential.power.issuer == "https://token.actions.githubusercontent.com"
    error_message = "Only a GitHub job in the environment staging-power, which a release can never use, signs in as the power identity."
  }
}
