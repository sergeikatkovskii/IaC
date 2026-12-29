# tcm KAT-695 T-002 (ARD-070 §3) — how Let's Encrypt gives a gateway its certificate without
# visiting it. It asks the DNS whether we hold a name, and cert-manager writes the answer:
#
#   it asks for    _acme-challenge.mcp.staging.katachi.io
#   that leads to  mcp.acme.staging.katachi.io        one CNAME, written once, never changed
#   which is in    the zone acme.staging.katachi.io   empty but for such answers
#
# A right to change the DNS of a zone is a right to take any name in it. So the right here is on
# a zone that has no name in it, and it writes one kind of record. Whoever stole it could have a
# certificate made for our two public names and what is below them, and send mail from an address
# under this zone. They couldn't move an address or any other name, or send mail as the domain
# itself: modules/mail asks for that.
#
# Production too: its certificate is there before a name leads to its gateway, and no port has
# to stay open to renew it.

locals {
  # The zone above: acme.staging.katachi.io is in staging.katachi.io.
  above        = join(".", slice(split(".", var.zone_name), 1, length(split(".", var.zone_name))))
  written_here = var.parent_zone_name == local.above

  # Each name is asked about on its own, both at once, so each has a place of its own to answer.
  proofs = { for key, host in var.hosts : key => {
    name  = trimsuffix("_acme-challenge.${host}", ".${local.above}")
    value = "${key}.${var.zone_name}"
  } }

  records = concat(
    [for server in sort(azurerm_dns_zone.proofs.name_servers) : { name = trimsuffix(var.zone_name, ".${local.above}"), type = "NS", value = trimsuffix(server, ".") }],
    [for proof in values(local.proofs) : { name = proof.name, type = "CNAME", value = proof.value }],
  )

  heading = (
    local.written_here
    ? "Written into the zone ${local.above}. Nothing to type."
    : "Type these where ${local.above}'s DNS is kept. A name is without the domain."
  )
}

resource "azurerm_dns_zone" "proofs" {
  name                = var.zone_name
  resource_group_name = var.resource_group_name
  tags                = var.tags
}

resource "azurerm_dns_ns_record" "proofs" {
  count = local.written_here ? 1 : 0

  name                = trimsuffix(var.zone_name, ".${local.above}")
  zone_name           = var.parent_zone_name
  resource_group_name = var.resource_group_name
  ttl                 = 3600
  records             = azurerm_dns_zone.proofs.name_servers
  tags                = var.tags
}

resource "azurerm_dns_cname_record" "proof" {
  for_each = local.written_here ? local.proofs : {}

  name                = each.value.name
  zone_name           = var.parent_zone_name
  resource_group_name = var.resource_group_name
  ttl                 = 3600
  record              = each.value.value
  tags                = var.tags
}

# cert-manager signs in as itself, with the cluster's own word for who it is, as Katachi's units
# do (modules/identities). There is no key.
resource "azurerm_user_assigned_identity" "cert_manager" {
  name                = "${var.name_prefix}-cert-manager"
  resource_group_name = var.resource_group_name
  location            = var.location
  tags                = var.tags
}

resource "azurerm_federated_identity_credential" "cert_manager" {
  name                      = "cert-manager-service-account"
  user_assigned_identity_id = azurerm_user_assigned_identity.cert_manager.id
  issuer                    = var.oidc_issuer_url
  subject                   = "system:serviceaccount:cert-manager:cert-manager"
  audience                  = ["api://AzureADTokenExchange"]
}

resource "azurerm_role_definition" "certificate_records" {
  name        = "${var.name_prefix} certificate records"
  scope       = var.resource_group_id
  description = "Write and remove the text records that prove a certificate, and nothing else (tcm KAT-695 T-002)."

  permissions {
    actions = [
      "Microsoft.Network/dnszones/read",
      "Microsoft.Network/dnszones/TXT/read",
      "Microsoft.Network/dnszones/TXT/write",
      "Microsoft.Network/dnszones/TXT/delete",
    ]
    not_actions  = []
    data_actions = []
  }

  assignable_scopes = [var.resource_group_id]
}

# In the small zone, and nowhere else. On the zone above, the same four rights could write the
# record that says who sends our mail.
resource "azurerm_role_assignment" "cert_manager" {
  scope              = azurerm_dns_zone.proofs.id
  role_definition_id = azurerm_role_definition.certificate_records.role_definition_resource_id
  principal_id       = azurerm_user_assigned_identity.cert_manager.principal_id
  principal_type     = "ServicePrincipal"
}
