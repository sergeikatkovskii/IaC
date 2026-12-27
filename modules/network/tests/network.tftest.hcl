# KAT-648 T-005 — the network. Asserts only what the configuration states, so a
# mocked provider can answer it with no subscription.
mock_provider "azurerm" {}

variables {
  name_prefix         = "katachi-test"
  resource_group_name = "katachi-test"
  location            = "centralus"
}

run "the_database_subnet_is_delegated_to_postgres_only" {
  command = plan

  assert {
    condition     = length(azurerm_subnet.postgres.delegation) == 1 && azurerm_subnet.postgres.delegation[0].service_delegation[0].name == "Microsoft.DBforPostgreSQL/flexibleServers"
    error_message = "The database subnet must be delegated to PostgreSQL Flexible Server and to nothing else."
  }
}

run "the_node_subnet_reaches_the_vault_storage_and_foundry_by_service_endpoint" {
  command = plan

  assert {
    condition     = toset([for e in azurerm_subnet.aks.service_endpoint : e.service]) == toset(["Microsoft.KeyVault", "Microsoft.Storage", "Microsoft.CognitiveServices"])
    error_message = "The node subnet needs exactly the Key Vault, Storage and Cognitive Services service endpoints: all three are default-deny and admit this subnet (Foundry since KAT-650 T-001)."
  }
}

run "the_database_name_resolves_privately" {
  command = plan

  assert {
    condition     = endswith(azurerm_private_dns_zone.postgres.name, ".private.postgres.database.azure.com")
    error_message = "A Flexible Server with private access needs a private zone ending in .private.postgres.database.azure.com."
  }

  assert {
    condition     = azurerm_private_dns_zone_virtual_network_link.postgres.registration_enabled == false
    error_message = "Nothing should register itself into the database's zone."
  }
}

# tcm KAT-688 T-002: the way in. Azure's Bastion lives in a subnet of its own, by a name and a
# size Azure sets, and the machine it leads to in the one after it.
run "bastion_has_the_subnet_azure_asks_for" {
  command = plan

  assert {
    condition     = azurerm_subnet.bastion.name == "AzureBastionSubnet"
    error_message = "Azure makes a Bastion only in a subnet with exactly this name."
  }

  assert {
    condition     = tonumber(split("/", one(azurerm_subnet.bastion.address_prefixes))[1]) <= 26
    error_message = "Azure makes no Bastion in a subnet smaller than /26."
  }

  assert {
    condition     = output.bastion_subnet_prefix == one(azurerm_subnet.bastion.address_prefixes) && output.aks_subnet_prefix == one(azurerm_subnet.aks.address_prefixes)
    error_message = "The machine's rules name these two ranges, so they have to be the real ones."
  }
}

run "the_machines_subnet_may_go_out" {
  command = plan

  assert {
    condition     = azurerm_subnet.way_in.default_outbound_access_enabled == true
    error_message = "The machine has no address of its own, and a new network's subnets have no way out unless they say so: without it there are no updates and no sign-in."
  }

  assert {
    condition     = length(setintersection(toset(azurerm_subnet.way_in.address_prefixes), toset(concat(azurerm_subnet.aks.address_prefixes, azurerm_subnet.postgres.address_prefixes, azurerm_subnet.bastion.address_prefixes)))) == 0
    error_message = "The machine is in nobody else's subnet: its rules are its subnet's."
  }

  assert {
    condition     = length(azurerm_subnet.way_in.service_endpoint) == 0 && length(azurerm_subnet.bastion.service_endpoint) == 0
    error_message = "Neither subnet reaches a vault, the files or the AI: those admit the nodes' subnet alone."
  }
}
