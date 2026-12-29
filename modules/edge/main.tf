# KAT-648 T-005 — the address Envoy Gateway answers on (T-007), and its DNS when the
# zone is ours to serve.
#
# tcm KAT-695 (ARD-070): only an environment that is on the internet has either. Staging's
# gateway answers inside its network (modules/network's gateway subnet), so it has no address
# here and no name that leads anywhere. Its zone stays, for the mail and the certificate.

resource "azurerm_public_ip" "gateway" {
  count = var.public ? 1 : 0

  name                = var.name
  resource_group_name = var.resource_group_name
  location            = var.location
  allocation_method   = "Static"
  sku                 = "Standard"
  tags                = var.tags
}

resource "azurerm_role_assignment" "cluster_network" {
  count = var.public ? 1 : 0

  scope                = azurerm_public_ip.gateway[0].id
  role_definition_name = "Network Contributor"
  principal_id         = var.cluster_principal_id
  principal_type       = "ServicePrincipal"
}

resource "azurerm_dns_zone" "this" {
  count = var.dns_zone_name == "" ? 0 : 1

  name                = var.dns_zone_name
  resource_group_name = var.resource_group_name
  tags                = var.tags
}

# The two public hosts. The operator console has a name and no record: it answers on a
# gateway with no address outside the cluster, reached through a tunnel (tcm KAT-679,
# ARD-067), and a record would only say that it exists.
locals {
  hosts = var.dns_zone_name == "" || !var.public ? {} : {
    app = var.app_host
    mcp = var.mcp_host
  }

  relative_names = {
    for k, host in local.hosts : k => (host == var.dns_zone_name ? "@" : trimsuffix(host, ".${var.dns_zone_name}"))
  }
}

# Alias records follow the address itself, so they cannot point at a stale one.
resource "azurerm_dns_a_record" "host" {
  for_each = local.relative_names

  name                = each.value
  zone_name           = azurerm_dns_zone.this[0].name
  resource_group_name = var.resource_group_name
  ttl                 = 300
  target_resource_id  = azurerm_public_ip.gateway[0].id
  tags                = var.tags
}
