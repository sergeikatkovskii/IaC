# KAT-648 T-005 — the network. Asserts only what the configuration states, so a
# mocked provider can answer it with no subscription.
mock_provider "azurerm" {}

variables {
  name_prefix         = "katachi-test"
  resource_group_name = "katachi-test"
  location            = "centralus"
  public_gateway      = true
  public_address      = "203.0.113.10"
  pod_cidr            = "10.244.0.0/16"
}

run "the_database_subnet_is_delegated_to_postgres_only" {
  command = plan

  assert {
    condition     = length(azurerm_subnet.postgres.delegation) == 1 && azurerm_subnet.postgres.delegation[0].service_delegation[0].name == "Microsoft.DBforPostgreSQL/flexibleServers"
    error_message = "The database subnet must be delegated to PostgreSQL Flexible Server and to nothing else."
  }

  # tcm KAT-695 T-006: so whoever may call this range may call the database and nothing else.
  assert {
    condition     = output.database_cidr == "10.40.8.0/24" && output.database_cidr == one(azurerm_subnet.postgres.address_prefixes)
    error_message = "The network rules in the cluster open the database by the range of its own subnet."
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

# tcm KAT-695 T-001 (ARD-070): where the gateway has no public address, it answers in a small
# part of the network that holds nothing else, so no machine of the cluster can ever be given
# its address, and a rule can name it.
run "the_gateways_subnet_is_there_only_where_it_is_private" {
  command = plan

  variables {
    public_gateway = false
  }

  assert {
    condition     = length(azurerm_subnet.gateway) == 1 && azurerm_subnet.gateway[0].name == "katachi-test-gateway" && one(azurerm_subnet.gateway[0].address_prefixes) == "10.40.9.80/28"
    error_message = "One small subnet for the load balancer, right after the machine's."
  }

  assert {
    condition     = output.gateway_subnet_name == "katachi-test-gateway" && output.gateway_address == "10.40.9.84"
    error_message = "The playbook names both. Azure keeps the first four addresses of a range for itself."
  }

  assert {
    condition     = length(azurerm_subnet.gateway[0].service_endpoint) == 0 && length(azurerm_subnet.gateway[0].delegation) == 0
    error_message = "It reaches no vault, no files and no AI, and it's lent to nobody."
  }

  assert {
    condition     = length(setintersection(toset(azurerm_subnet.gateway[0].address_prefixes), toset(concat(azurerm_subnet.aks.address_prefixes, azurerm_subnet.postgres.address_prefixes, azurerm_subnet.bastion.address_prefixes, azurerm_subnet.way_in.address_prefixes)))) == 0
    error_message = "It is nobody else's part of the network."
  }
}

run "a_public_gateway_needs_no_part_of_the_network" {
  command = plan

  assert {
    condition     = length(azurerm_subnet.gateway) == 0 && output.gateway_subnet_name == null && output.gateway_address == null
    error_message = "Its address is Azure's to give, outside this network."
  }

  assert {
    condition     = length(azurerm_subnet.door) == 0 && output.door_subnet_id == null
    error_message = "And whoever wants to visit it needs no door."
  }
}

# tcm KAT-695 T-008 (ARD-070 §8): the web app at a visitor's door runs on Microsoft's machines, and
# reaches into this network from a part that is lent to it and holds nothing else. So a rule that
# names this part names the door.
run "the_visitors_door_has_a_part_of_its_own" {
  command = plan

  variables {
    public_gateway = false
  }

  assert {
    condition     = length(azurerm_subnet.door) == 1 && azurerm_subnet.door[0].name == "katachi-test-door" && one(azurerm_subnet.door[0].address_prefixes) == "10.40.9.96/28"
    error_message = "The next small part after the gateway's. A /28 is the smallest that a web app takes."
  }

  assert {
    condition     = one(one(azurerm_subnet.door[0].delegation).service_delegation).name == "Microsoft.Web/serverFarms" && toset(one(one(azurerm_subnet.door[0].delegation).service_delegation).actions) == toset(["Microsoft.Network/virtualNetworks/subnets/action"])
    error_message = "It is lent to web apps, and to nothing else."
  }

  assert {
    condition     = length(azurerm_subnet.door[0].service_endpoint) == 0
    error_message = "It reaches no vault, no files and no AI."
  }

  assert {
    condition     = azurerm_subnet.door[0].default_outbound_access_enabled
    error_message = "The sign-in in front of it asks Microsoft's sign-in, which is on the internet. Where else it may go is modules/door's."
  }

  assert {
    condition     = length(setintersection(toset(azurerm_subnet.door[0].address_prefixes), toset(concat(azurerm_subnet.aks.address_prefixes, azurerm_subnet.postgres.address_prefixes, azurerm_subnet.bastion.address_prefixes, azurerm_subnet.way_in.address_prefixes, azurerm_subnet.gateway[0].address_prefixes)))) == 0
    error_message = "It is nobody else's part of the network."
  }
}

# tcm KAT-695 T-003 (ARD-070 §4): AKS opens its own firewall for every address that somebody asks
# for, by mistake too. This one is ours, around the part of the network where its machines are.
run "the_nodes_part_has_the_group" {
  command = plan

  override_resource {
    target          = azurerm_subnet.aks
    override_during = plan
    values          = { id = "/subscriptions/00000000-0000-0000-0000-000000000000/resourceGroups/katachi-test/providers/Microsoft.Network/virtualNetworks/katachi-test-vnet/subnets/aks-nodes" }
  }

  override_resource {
    target          = azurerm_network_security_group.nodes
    override_during = plan
    values          = { id = "/subscriptions/00000000-0000-0000-0000-000000000000/resourceGroups/katachi-test/providers/Microsoft.Network/networkSecurityGroups/katachi-test-nodes" }
  }

  assert {
    condition     = azurerm_network_security_group.nodes.name == "katachi-test-nodes" && azurerm_subnet_network_security_group_association.nodes.subnet_id == azurerm_subnet.aks.id && azurerm_subnet_network_security_group_association.nodes.network_security_group_id == azurerm_network_security_group.nodes.id
    error_message = "The rules are on the machines' own part of the network, and count only there."
  }
}

run "the_last_rule_refuses_everybody" {
  command = plan

  assert {
    condition = [for r in azurerm_network_security_group.nodes.security_rule : [r.direction, r.access, r.protocol, r.source_address_prefix, r.source_port_range, r.destination_address_prefix, r.destination_port_range] if r.priority == 4096] == [
      ["Inbound", "Deny", "*", "*", "*", "*", "*"]
    ]
    error_message = "Without it Azure's own rules let in every part of the network."
  }

  assert {
    condition     = alltrue([for r in azurerm_network_security_group.nodes.security_rule : r.direction == "Inbound" && (r.access == "Allow" || r.priority == 4096)])
    error_message = "It is about what comes in. What goes out stays as AKS needs it."
  }

  assert {
    condition     = length(distinct([for r in azurerm_network_security_group.nodes.security_rule : r.priority])) == length(azurerm_network_security_group.nodes.security_rule)
    error_message = "Azure takes one rule for each number."
  }
}

run "a_public_gateway_without_its_address_is_refused" {
  command = plan

  variables {
    public_address = ""
  }

  expect_failures = [var.public_address]
}
