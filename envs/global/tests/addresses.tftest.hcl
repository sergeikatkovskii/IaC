# tcm KAT-695 T-003 (ARD-070 §4) — a mail for every public address that is made, so a mistake is
# known within minutes. The budget's mail would say it after days.
mock_provider "azurerm" {
  mock_data "azurerm_subscription" {
    defaults = {
      display_name = "AZ2-NonProd"
    }
  }
}

variables {
  subscription_id       = "00000000-0000-0000-0000-000000000000"
  subscription_name     = "AZ2-NonProd"
  operator_ip_ranges    = ["203.0.113.7"]
  state_account_name    = "katachitfstate"
  monthly_budget        = 150
  budget_contact_emails = ["ops@example.test", "second@example.test"]
}

run "an_address_that_is_made_is_a_mail" {
  command = plan

  assert {
    condition = { for name, alert in azurerm_monitor_activity_log_alert.public : name => one(alert.criteria).operation_name } == {
      "katachi-a-public-address"     = "Microsoft.Network/publicIPAddresses/write"
      "katachi-a-range-of-addresses" = "Microsoft.Network/publicIPPrefixes/write"
      "katachi-a-web-app"            = "Microsoft.Web/sites/write"
    }
    error_message = "The two things that make an address, and the one that is on the internet from its first minute: a visitor's door is a web app (tcm KAT-695 T-008)."
  }

  assert {
    condition     = alltrue([for alert in values(azurerm_monitor_activity_log_alert.public) : one(alert.criteria).category == "Administrative" && alert.enabled != false])
    error_message = "Azure writes who made what into the administrative part of its log."
  }
}

run "only_a_finished_one_counts" {
  command = plan

  assert {
    condition     = alltrue([for alert in values(azurerm_monitor_activity_log_alert.public) : one(alert.criteria).status == "Succeeded"])
    error_message = "Azure writes three lines for each: begun, accepted, done. One mail is enough."
  }
}

run "the_mail_goes_to_the_budgets_contacts" {
  command = plan

  override_resource {
    target          = azurerm_monitor_action_group.contacts
    override_during = plan
    values          = { id = "/subscriptions/00000000-0000-0000-0000-000000000000/resourceGroups/katachi-tfstate/providers/Microsoft.Insights/actionGroups/katachi-contacts" }
  }

  assert {
    condition     = toset([for r in azurerm_monitor_action_group.contacts.email_receiver : r.email_address]) == toset(["ops@example.test", "second@example.test"])
    error_message = "Whoever hears of the money hears of this."
  }

  assert {
    condition     = alltrue([for alert in values(azurerm_monitor_activity_log_alert.public) : [for a in alert.action : a.action_group_id] == [azurerm_monitor_action_group.contacts.id]])
    error_message = "Each alert mails them."
  }
}

run "it_watches_the_whole_subscription" {
  command = plan

  assert {
    condition     = alltrue([for alert in values(azurerm_monitor_activity_log_alert.public) : alert.scopes == toset(["/subscriptions/00000000-0000-0000-0000-000000000000"])])
    error_message = "An address in a group nobody thought of is the one to hear of. AKS makes its own in a group of its own."
  }

  assert {
    condition     = alltrue([for alert in values(azurerm_monitor_activity_log_alert.public) : one(alert.criteria).resource_group == null && one(alert.criteria).caller == null])
    error_message = "And nothing narrows it: not where, and not who."
  }
}
