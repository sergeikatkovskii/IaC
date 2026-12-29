# tcm KAT-695 T-008 (ARD-070 §8) — what stays of a visitor's door: where it may go, whom it is, and
# who may take it away. The door itself, the web app with its address and its certificate, is made by
# a command for the days that the founder names, so none of it is here.
mock_provider "azurerm" {
  mock_resource "azurerm_resource_group" {
    override_during = plan
    defaults = {
      id = "/subscriptions/00000000-0000-0000-0000-000000000000/resourceGroups/katachi-test-door"
    }
  }
  mock_resource "azurerm_user_assigned_identity" {
    override_during = plan
    defaults = {
      id           = "/subscriptions/00000000-0000-0000-0000-000000000000/resourceGroups/katachi-test-door/providers/Microsoft.ManagedIdentity/userAssignedIdentities/katachi-test-door"
      principal_id = "22222222-0000-0000-0000-000000000002"
    }
  }
}

variables {
  name_prefix         = "katachi-test"
  resource_group_name = "katachi-test"
  resource_group_id   = "/subscriptions/00000000-0000-0000-0000-000000000000/resourceGroups/katachi-test"
  location            = "centralus"
  subnet_id           = "/subscriptions/00000000-0000-0000-0000-000000000000/resourceGroups/katachi-test/providers/Microsoft.Network/virtualNetworks/katachi-test-vnet/subnets/katachi-test-door"
  gateway_address     = "10.40.9.84"
  suffix              = "ab12c"
  zone_name           = "test.example.test"
  zone_id             = "/subscriptions/00000000-0000-0000-0000-000000000000/resourceGroups/katachi-test/providers/Microsoft.Network/dnsZones/test.example.test"
  taken_away_by       = { night = "22222222-0000-0000-0000-000000000001" }
}

run "it_reaches_the_gateway_and_microsofts_sign_in_alone" {
  command = plan

  assert {
    condition = [for r in { for r in azurerm_network_security_group.this.security_rule : format("%s %04d", r.direction, r.priority) => r } :
      "${r.direction} ${r.priority} ${r.access} ${r.protocol} ${r.source_address_prefix}:${r.source_port_range} > ${r.destination_address_prefix}:${r.destination_port_range}"
      ] == [
      "Inbound 4096 Deny * *:* > *:*",
      "Outbound 100 Allow Tcp *:* > 10.40.9.84:443",
      "Outbound 110 Allow Tcp *:* > AzureActiveDirectory:443",
      "Outbound 4096 Deny * *:* > *:*",
    ]
    error_message = "The app, and Microsoft's own sign-in. Not the database, not the cluster's control address, not the machine, not the internet."
  }

  assert {
    condition     = output.lets_through == tolist(["out 443 to 10.40.9.84", "out 443 to AzureActiveDirectory"])
    error_message = "And it says so for modules/environment's tests."
  }
}

run "the_rules_are_on_its_own_part_of_the_network" {
  command = plan

  override_resource {
    target          = azurerm_network_security_group.this
    override_during = plan
    values          = { id = "/subscriptions/00000000-0000-0000-0000-000000000000/resourceGroups/katachi-test/providers/Microsoft.Network/networkSecurityGroups/katachi-test-door" }
  }

  assert {
    condition     = azurerm_subnet_network_security_group_association.this.subnet_id == var.subnet_id && azurerm_subnet_network_security_group_association.this.network_security_group_id == azurerm_network_security_group.this.id
    error_message = "A rule counts only where it is bound."
  }
}

run "one_name_says_where_everything_of_it_is" {
  command = plan

  assert {
    condition     = output.name == "katachi-test-door" && azurerm_resource_group.this.name == output.name && azurerm_user_assigned_identity.this.name == output.name && azurerm_user_assigned_identity.this.resource_group_name == output.name
    error_message = "The group and the identity in it. The command makes the rest in that group, and whatever is in it is the door's."
  }

  assert {
    condition     = output.site_name == "katachi-test-door-ab12c"
    error_message = "A web app's name is taken once in all of Azure."
  }

  assert {
    condition     = output.principal_id == azurerm_user_assigned_identity.this.principal_id
    error_message = "Whom the registry lets pull."
  }
}

run "the_night_may_take_it_away_and_nothing_more" {
  command = plan

  override_resource {
    target          = azurerm_role_definition.door
    override_during = plan
    values          = { role_definition_resource_id = "/subscriptions/00000000-0000-0000-0000-000000000000/providers/Microsoft.Authorization/roleDefinitions/11111111-0000-0000-0000-000000000001" }
  }

  assert {
    condition = toset(azurerm_role_definition.door.permissions[0].actions) == toset([
      "Microsoft.Web/sites/read",
      "Microsoft.Web/sites/delete",
      "Microsoft.Web/sites/networkConfig/delete",
      "Microsoft.Web/certificates/read",
      "Microsoft.Web/certificates/delete",
      "Microsoft.Web/serverfarms/read",
      "Microsoft.Web/serverfarms/delete",
    ]) && length(azurerm_role_definition.door.permissions[0].data_actions) == 0 && length(azurerm_role_definition.door.permissions[0].not_actions) == 0
    error_message = "It sees the web app, its certificate and its plan, and removes them. It makes none, changes none, and reads no setting."
  }

  assert {
    condition     = one(values(azurerm_role_assignment.door)).scope == azurerm_resource_group.this.id && one(values(azurerm_role_assignment.door)).principal_id == "22222222-0000-0000-0000-000000000001" && one(values(azurerm_role_assignment.door)).role_definition_id == azurerm_role_definition.door.role_definition_resource_id
    error_message = "In the door's own group, by the night's own identity."
  }

  assert {
    condition     = toset(azurerm_role_definition.door.assignable_scopes) == toset([azurerm_resource_group.this.id]) && azurerm_role_definition.door.scope == azurerm_resource_group.this.id
    error_message = "And it can be given nowhere else."
  }
}

# The name goes first, so that it never leads to an address that is about to be somebody else's.
run "the_night_may_take_its_name_away" {
  command = plan

  override_resource {
    target          = azurerm_role_definition.name
    override_during = plan
    values          = { role_definition_resource_id = "/subscriptions/00000000-0000-0000-0000-000000000000/providers/Microsoft.Authorization/roleDefinitions/11111111-0000-0000-0000-000000000002" }
  }

  assert {
    condition = toset(azurerm_role_definition.name.permissions[0].actions) == toset([
      "Microsoft.Network/dnszones/A/read",
      "Microsoft.Network/dnszones/A/delete",
    ]) && length(azurerm_role_definition.name.permissions[0].data_actions) == 0 && length(azurerm_role_definition.name.permissions[0].not_actions) == 0
    error_message = "A name that leads to an address, and no other kind of record: not the mail's, not the certificate's. It writes none."
  }

  assert {
    condition     = one(values(azurerm_role_assignment.name)).scope == var.zone_id && one(values(azurerm_role_assignment.name)).principal_id == "22222222-0000-0000-0000-000000000001" && one(values(azurerm_role_assignment.name)).role_definition_id == azurerm_role_definition.name.role_definition_resource_id
    error_message = "In this one zone, by the night's own identity."
  }

  assert {
    condition     = toset(azurerm_role_definition.name.assignable_scopes) == toset([var.resource_group_id]) && azurerm_role_definition.name.name != azurerm_role_definition.door.name
    error_message = "Azure takes a role's name once in the whole directory."
  }
}

run "without_a_night_the_founder_alone_takes_it_away" {
  command = plan

  variables {
    taken_away_by = {}
  }

  assert {
    condition     = length(azurerm_role_assignment.door) == 0 && length(azurerm_role_assignment.name) == 0
    error_message = "An environment that nothing turns off has nobody to give the right to."
  }
}

run "a_zone_that_is_served_elsewhere_gives_no_right" {
  command = plan

  variables {
    zone_name = ""
    zone_id   = null
  }

  assert {
    condition     = length(azurerm_role_assignment.name) == 0 && length(azurerm_role_assignment.door) == 1
    error_message = "There is no zone here to give it on, and the command makes no door without one."
  }
}
