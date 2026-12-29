# tcm KAT-695 T-008 (ARD-070 §8) — a visitor's door to an environment that isn't on the internet. The
# founder, 2026-12-29: "A small web app that Microsoft runs, with Microsoft's sign-in built in,
# stands in front. Behind it is only the app, on staging's private network."
#
# Here is what stays of it. None of this answers anybody or costs anything: a group that is empty
# but for an identity, the rules of its part of the network, and a right for the night. The door
# itself is the web app with its address and its certificate. tcm's `release.py door` makes that for
# the days that the founder names, and after the last one the night takes it away.

locals {
  # One word for the group, for the identity, for the part of the network, and for whatever the
  # command makes under it.
  door = "${var.name_prefix}-door"
}

resource "azurerm_resource_group" "this" {
  name     = local.door
  location = var.location
  tags     = var.tags
}

# As whom the web app fetches its image from the registry, and as whom the sign-in in front of it
# signs in to our own directory. So nobody holds a secret of it. Somebody who got into the web
# server could read our images with it, and those hold no secret either.
resource "azurerm_user_assigned_identity" "this" {
  name                = local.door
  resource_group_name = azurerm_resource_group.this.name
  location            = var.location
  tags                = var.tags
}

# ── where it may go ─────────────────────────────────────────────────────────────

# A visitor comes to it at Microsoft's own address, and none of this is asked. What it sends into
# our network, or out through it, passes here.
resource "azurerm_network_security_group" "this" {
  name                = local.door
  resource_group_name = var.resource_group_name
  location            = var.location
  tags                = var.tags

  security_rule {
    name                       = "nobody-comes-in"
    description                = "Nothing listens here."
    priority                   = 4096
    direction                  = "Inbound"
    access                     = "Deny"
    protocol                   = "*"
    source_address_prefix      = "*"
    source_port_range          = "*"
    destination_address_prefix = "*"
    destination_port_range     = "*"
  }

  security_rule {
    name                       = "the-gateway"
    description                = "The app. The console has a gateway of its own, which has no address in this network."
    priority                   = 100
    direction                  = "Outbound"
    access                     = "Allow"
    protocol                   = "Tcp"
    source_address_prefix      = "*"
    source_port_range          = "*"
    destination_address_prefix = var.gateway_address
    destination_port_range     = "443"
  }

  security_rule {
    name                       = "microsofts-sign-in"
    description                = "The sign-in in front asks it who somebody is."
    priority                   = 110
    direction                  = "Outbound"
    access                     = "Allow"
    protocol                   = "Tcp"
    source_address_prefix      = "*"
    source_port_range          = "*"
    destination_address_prefix = "AzureActiveDirectory"
    destination_port_range     = "443"
  }

  security_rule {
    name                       = "nowhere-else"
    description                = "Not the database, the control address or the machine, and nothing on the internet."
    priority                   = 4096
    direction                  = "Outbound"
    access                     = "Deny"
    protocol                   = "*"
    source_address_prefix      = "*"
    source_port_range          = "*"
    destination_address_prefix = "*"
    destination_port_range     = "*"
  }
}

resource "azurerm_subnet_network_security_group_association" "this" {
  subnet_id                 = var.subnet_id
  network_security_group_id = azurerm_network_security_group.this.id
}

# ── who takes it away ───────────────────────────────────────────────────────────

# The job that puts the environment to sleep (modules/power) runs with nobody watching. It may see
# a door and remove one, and can neither make nor change one. So a thief of that sign-in could close
# a door early, and that is all.
resource "azurerm_role_definition" "door" {
  name        = "${var.name_prefix} take a visitor's door away"
  scope       = azurerm_resource_group.this.id
  description = "See and remove a visitor's door of ${var.name_prefix}, and nothing else (tcm KAT-695 T-008)."

  permissions {
    actions = [
      "Microsoft.Web/sites/read",
      "Microsoft.Web/sites/delete",
      # It lets go of the network before it goes, or Azure keeps that part of it locked.
      "Microsoft.Web/sites/networkConfig/delete",
      "Microsoft.Web/certificates/read",
      "Microsoft.Web/certificates/delete",
      "Microsoft.Web/serverfarms/read",
      "Microsoft.Web/serverfarms/delete",
    ]
    not_actions  = []
    data_actions = []
  }

  assignable_scopes = [azurerm_resource_group.this.id]
}

resource "azurerm_role_assignment" "door" {
  for_each = var.taken_away_by

  scope              = azurerm_resource_group.this.id
  role_definition_id = azurerm_role_definition.door.role_definition_resource_id
  principal_id       = each.value
  principal_type     = "ServicePrincipal"
}

# The door's record comes and goes, so there is no record to name here, and the right is on the
# zone. It is about names that lead to an address. This environment has no other one: its gateway
# is in no DNS.
resource "azurerm_role_definition" "name" {
  name        = "${var.name_prefix} take a visitor's door's name away"
  scope       = var.resource_group_id
  description = "See and remove a name that leads to an address, and nothing else (tcm KAT-695 T-008)."

  permissions {
    actions = [
      "Microsoft.Network/dnszones/A/read",
      "Microsoft.Network/dnszones/A/delete",
    ]
    not_actions  = []
    data_actions = []
  }

  assignable_scopes = [var.resource_group_id]
}

resource "azurerm_role_assignment" "name" {
  for_each = var.zone_name == "" ? {} : var.taken_away_by

  scope              = var.zone_id
  role_definition_id = azurerm_role_definition.name.role_definition_resource_id
  principal_id       = each.value
  principal_type     = "ServicePrincipal"
}
