# tcm KAT-684 T-004 — mail through Amazon's service (SES), the founder's decision of
# 2026-12-25: Azure's own ends on 30 September 2028, and may refuse a new account.
#
# Nothing of Amazon's is made here. A person makes the domain, its sender and the sender's
# password in Amazon's console (tcm docs/runbooks/mail.md), so no key of an Amazon account
# is ever on a computer or in the state. What is here is the DNS that lets Amazon send in
# our name: written where the mail domain is a zone this subscription serves (staging), and
# printed for a person to type where it is not (production's is at GoDaddy).
#
# None of the records is at the domain itself. The one that says who may send its mail
# lives there, and at katachi.io it belongs to the mailboxes people read: it is not touched.

locals {
  # A mail that comes back goes to this name, and nothing else may use it: Amazon asks for
  # a name that neither sends nor receives, with exactly one MX record.
  bounce = "bounce"

  ready        = length(var.dkim_values) == 3
  written_here = var.zone_name == var.domain

  # Amazon shows a name and a value for each of its three keys. Both start with the same
  # token, so the value is typed and the name follows from it.
  dkim = { for value in var.dkim_values : "${split(".", value)[0]}._domainkey" => value }

  bounce_exchange = "feedback-smtp.${var.region}.amazonses.com"
  bounce_spf      = "v=spf1 include:amazonses.com ~all"

  # Nobody else sends in the name of a zone that is ours alone. At a domain kept elsewhere
  # this record judges everybody's mail, the founder's own too: refusing starts there only
  # when the founder says so.
  #
  # The last two words are tcm KAT-695's. Without them whoever may write a text record at a name
  # below the domain speaks for the domain itself, and cert-manager may write some there
  # (modules/acme). Amazon signs our mail as the domain itself, so ours passes.
  dmarc = "v=DMARC1; p=${local.written_here ? "reject" : "none"}; adkim=s; aspf=s"

  records = concat(
    [for value in var.dkim_values : { name = "${split(".", value)[0]}._domainkey", type = "CNAME", value = value, priority = tonumber(null) }],
    [
      { name = local.bounce, type = "MX", value = local.bounce_exchange, priority = 10 },
      { name = local.bounce, type = "TXT", value = local.bounce_spf, priority = tonumber(null) },
    ],
  )

  heading = (
    !local.ready
    ? "Amazon's three values are not typed yet, so it can't send from ${var.domain}: make the domain there, and put them in mail_dkim_values (tcm docs/runbooks/mail.md)."
    : local.written_here
    ? "Written into the zone ${var.domain}. Nothing to type."
    : "Type these where ${var.domain}'s DNS is kept. A name is without the domain."
  )

  # One line to a record: its name, its type, its value.
  lines = concat(
    [for r in local.records : format("%-44s %-6s %s%s", r.name, r.type, r.value, r.priority == null ? "" : "   (priority ${r.priority})")],
    [format("%-44s %-6s %s%s", "_dmarc", "TXT", local.dmarc, local.written_here ? "" : "   (only if ${var.domain} has no _dmarc record yet)")],
  )
}

resource "azurerm_dns_cname_record" "dkim" {
  for_each = local.written_here ? local.dkim : {}

  name                = each.key
  zone_name           = var.zone_name
  resource_group_name = var.resource_group_name
  ttl                 = 3600
  record              = each.value
  tags                = var.tags
}

resource "azurerm_dns_mx_record" "bounce" {
  count = local.written_here ? 1 : 0

  name                = local.bounce
  zone_name           = var.zone_name
  resource_group_name = var.resource_group_name
  ttl                 = 3600
  tags                = var.tags

  record {
    preference = 10
    exchange   = local.bounce_exchange
  }
}

resource "azurerm_dns_txt_record" "bounce" {
  count = local.written_here ? 1 : 0

  name                = local.bounce
  zone_name           = var.zone_name
  resource_group_name = var.resource_group_name
  ttl                 = 3600
  tags                = var.tags

  record {
    value = local.bounce_spf
  }
}

resource "azurerm_dns_txt_record" "dmarc" {
  count = local.written_here ? 1 : 0

  name                = "_dmarc"
  zone_name           = var.zone_name
  resource_group_name = var.resource_group_name
  ttl                 = 3600
  tags                = var.tags

  record {
    value = local.dmarc
  }
}
