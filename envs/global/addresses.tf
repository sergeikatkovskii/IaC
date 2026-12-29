# tcm KAT-695 T-003 (ARD-070 §4) — a mail for every public address that is made in this
# subscription. Staging is for us alone, and one wrong line of a manifest is enough to ask Azure
# for an address. It stops nobody. It says within minutes what the budget's mail would say after
# days, and it costs nothing.
#
# A web app has no such address of its own, and is on the internet all the same. So there's a mail
# for each one that is made or changed, too (T-008).
#
# Some mails are expected: each visit through the way in makes an address for its Bastion (tcm
# KAT-688), so does the first apply of an environment, and a visitor's door is a web app. A policy
# that forbids public addresses can't be used, because of the first of these and of the cluster's
# own way out.

locals {
  makes_an_address = {
    "katachi-a-public-address"     = "Microsoft.Network/publicIPAddresses/write"
    "katachi-a-range-of-addresses" = "Microsoft.Network/publicIPPrefixes/write"
    "katachi-a-web-app"            = "Microsoft.Web/sites/write"
  }
}

resource "azurerm_monitor_action_group" "contacts" {
  name                = "katachi-contacts"
  resource_group_name = azurerm_resource_group.shared.name
  short_name          = "katachi"

  dynamic "email_receiver" {
    for_each = toset(var.budget_contact_emails)

    content {
      name                    = "contact-${index(var.budget_contact_emails, email_receiver.value) + 1}"
      email_address           = email_receiver.value
      use_common_alert_schema = true
    }
  }
}

resource "azurerm_monitor_activity_log_alert" "public" {
  for_each = local.makes_an_address

  name                = each.key
  resource_group_name = azurerm_resource_group.shared.name
  location            = "global"
  scopes              = ["/subscriptions/${var.subscription_id}"]
  description         = "Something public was made or changed. If it was no visit, no door and no apply of yours, look at who did it (tcm docs/runbooks/the-way-in.md)."

  criteria {
    category       = "Administrative"
    operation_name = each.value
    status         = "Succeeded"
  }

  action {
    action_group_id = azurerm_monitor_action_group.contacts.id
  }
}
