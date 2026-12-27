# KAT-648 T-005 — the network: one virtual network, a subnet for the nodes and a
# delegated subnet for the database, which has no public address (ARD-059 §7).

resource "azurerm_virtual_network" "this" {
  name                = "${var.name_prefix}-vnet"
  resource_group_name = var.resource_group_name
  location            = var.location
  address_space       = var.address_space
  tags                = var.tags
}

# The vault, the storage account and the Foundry resource (KAT-650 T-001) are default-deny
# and admit this subnet by its service endpoints, so the nodes reach them and nothing else
# on the internet does.
resource "azurerm_subnet" "aks" {
  name                 = "aks-nodes"
  resource_group_name  = var.resource_group_name
  virtual_network_name = azurerm_virtual_network.this.name
  address_prefixes     = [var.aks_subnet_prefix]

  service_endpoint {
    service = "Microsoft.KeyVault"
  }

  service_endpoint {
    service = "Microsoft.Storage"
  }

  service_endpoint {
    service = "Microsoft.CognitiveServices"
  }
}

resource "azurerm_subnet" "postgres" {
  name                 = "postgres"
  resource_group_name  = var.resource_group_name
  virtual_network_name = azurerm_virtual_network.this.name
  address_prefixes     = [var.postgres_subnet_prefix]

  delegation {
    name = "postgres-flexible-server"

    service_delegation {
      name    = "Microsoft.DBforPostgreSQL/flexibleServers"
      actions = ["Microsoft.Network/virtualNetworks/subnets/join/action"]
    }
  }
}

# tcm KAT-688 T-002: the way in to a cluster with no public address. A command makes Azure's
# Bastion in the first of these for each visit, and it leads to the machine in the second
# (modules/way-in). Azure sets the first one's name and its smallest size, and lets nothing
# else live there.
resource "azurerm_subnet" "bastion" {
  name                 = "AzureBastionSubnet"
  resource_group_name  = var.resource_group_name
  virtual_network_name = azurerm_virtual_network.this.name
  address_prefixes     = [var.bastion_subnet_prefix]
}

# The machine goes out without an address of its own, for its updates and Azure's sign-in. A
# new network's subnets have no way out by themselves, so this one says it. Where it may go is
# modules/way-in's: its rules are bound to this subnet.
resource "azurerm_subnet" "way_in" {
  name                            = "${var.name_prefix}-way-in"
  resource_group_name             = var.resource_group_name
  virtual_network_name            = azurerm_virtual_network.this.name
  address_prefixes                = [var.way_in_subnet_prefix]
  default_outbound_access_enabled = true
}

resource "azurerm_private_dns_zone" "postgres" {
  name                = "${var.name_prefix}.private.postgres.database.azure.com"
  resource_group_name = var.resource_group_name
  tags                = var.tags
}

resource "azurerm_private_dns_zone_virtual_network_link" "postgres" {
  name                 = "${var.name_prefix}-postgres"
  private_dns_zone_id  = azurerm_private_dns_zone.postgres.id
  virtual_network_id   = azurerm_virtual_network.this.id
  registration_enabled = false
  tags                 = var.tags
}
