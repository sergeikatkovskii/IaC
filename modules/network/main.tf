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

# tcm KAT-695 T-003 (ARD-070 §4): who may come to the cluster's machines, line by line. AKS keeps
# a firewall of its own on them and opens it for every address that somebody asks for, by mistake
# too. It never touches this one. So on staging a public address would lead nowhere, and on
# production a second one would.
#
# It is about what comes in. What goes out stays as AKS needs it. The first three lines are what
# Microsoft asks for around a cluster of this kind, whose pods have a range of their own. A gateway
# is named by its address and not by the machine behind it, because Azure's load balancer hands
# the packet on with the address still on it.
locals {
  # Azure keeps a range's first four addresses for itself, so the gateway's is the next.
  private_gateway = var.public_gateway ? null : cidrhost(var.gateway_subnet_prefix, 4)

  nodes_let_in = concat(
    [
      { priority = 100, name = "nodes-to-nodes", from = var.aks_subnet_prefix, to = var.aks_subnet_prefix, ports = [] },
      { priority = 110, name = "nodes-to-pods", from = var.aks_subnet_prefix, to = var.pod_cidr, ports = [] },
      { priority = 120, name = "pods-to-pods", from = var.pod_cidr, to = var.pod_cidr, ports = [] },
      { priority = 200, name = "the-machine-to-the-control-address", from = var.way_in_subnet_prefix, to = var.aks_subnet_prefix, ports = ["443"] },
    ],
    var.public_gateway ? [] : [
      { priority = 210, name = "the-machine-to-the-gateway", from = var.way_in_subnet_prefix, to = local.private_gateway, ports = ["80", "443"] },
      { priority = 220, name = "a-visitors-door-to-the-gateway", from = var.door_subnet_prefix, to = local.private_gateway, ports = ["443"] },
    ],
    [
      { priority = 300, name = "azures-health-checks", from = "AzureLoadBalancer", to = "*", ports = [] },
    ],
    var.public_gateway ? [
      { priority = 400, name = "the-internet-to-the-gateway", from = "Internet", to = var.public_address, ports = ["80", "443"] },
    ] : [],
  )
}

resource "azurerm_network_security_group" "nodes" {
  name                = "${var.name_prefix}-nodes"
  resource_group_name = var.resource_group_name
  location            = var.location
  tags                = var.tags

  dynamic "security_rule" {
    for_each = local.nodes_let_in

    content {
      name                       = security_rule.value.name
      priority                   = security_rule.value.priority
      direction                  = "Inbound"
      access                     = "Allow"
      protocol                   = length(security_rule.value.ports) == 0 ? "*" : "Tcp"
      source_address_prefix      = security_rule.value.from
      source_port_range          = "*"
      destination_address_prefix = security_rule.value.to
      destination_port_range     = length(security_rule.value.ports) == 0 ? "*" : null
      destination_port_ranges    = length(security_rule.value.ports) == 0 ? null : security_rule.value.ports
    }
  }

  security_rule {
    name                       = "nobody-else"
    description                = "Azure's own rules would let in every part of the network."
    priority                   = 4096
    direction                  = "Inbound"
    access                     = "Deny"
    protocol                   = "*"
    source_address_prefix      = "*"
    source_port_range          = "*"
    destination_address_prefix = "*"
    destination_port_range     = "*"
  }
}

resource "azurerm_subnet_network_security_group_association" "nodes" {
  subnet_id                 = azurerm_subnet.aks.id
  network_security_group_id = azurerm_network_security_group.nodes.id
}

# tcm KAT-695 T-001 (ARD-070): where the gateway has no public address, it answers here. Azure's
# load balancer takes one address of this subnet and nothing else lives in it, so no machine of
# the cluster can ever be given that address, and a firewall's rule can name it.
resource "azurerm_subnet" "gateway" {
  count = var.public_gateway ? 0 : 1

  name                 = "${var.name_prefix}-gateway"
  resource_group_name  = var.resource_group_name
  virtual_network_name = azurerm_virtual_network.this.name
  address_prefixes     = [var.gateway_subnet_prefix]
}

# tcm KAT-695 T-008 (ARD-070 §8): a visitor's door is a web app that Microsoft runs. For as long as
# there is one it reaches into this network from here, and nothing else ever lives here. Where it
# may go is modules/door's: its rules are bound to this subnet.
resource "azurerm_subnet" "door" {
  count = var.public_gateway ? 0 : 1

  name                            = "${var.name_prefix}-door"
  resource_group_name             = var.resource_group_name
  virtual_network_name            = azurerm_virtual_network.this.name
  address_prefixes                = [var.door_subnet_prefix]
  default_outbound_access_enabled = true

  delegation {
    name = "web-app"

    service_delegation {
      name    = "Microsoft.Web/serverFarms"
      actions = ["Microsoft.Network/virtualNetworks/subnets/action"]
    }
  }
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
