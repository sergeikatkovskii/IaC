# tcm KAT-661 T-004 — the app's own logs: what its containers write to standard
# output, collected where it can never switch off the audit log.
#
# Why a workspace of its own. A workspace's daily cap stops ALL collection into it
# for the rest of the day, and the environment's one workspace (modules/logs) holds
# the cluster's audit log and the storage alerts' rows (KAT-417). App logs sent
# there could spend its cap, and the next attack would land in a workspace that had
# stopped listening. Here they spend only their own.
#
# Why the Basic plan. The app's rows are read during an incident, rarely and by a
# person, which is what Basic is priced for: 0.615 USD per GB to collect against
# Analytics' 2.76, and 0.00615 USD per GB a query scans (centralus, the public price
# list, 2026-11-24). Auxiliary is cheaper still, at 0.06 USD per GB, but no daily cap
# applies to an Auxiliary table, and a cap of their own is what the founder asked for
# (tcm KAT-661 §8 Q4).
#
# Why only the containers' standard output. Container insights can also send
# inventory, events and performance counters, into Analytics tables at the higher
# price; none of them is what this is for. And only from the product's namespace.
#
# The collection follows Microsoft's own Terraform for Container insights with
# managed identity (microsoft/Docker-Provider, scripts/onboarding/aks/
# onboarding-msi-terraform): the cluster's monitoring add-on (modules/cluster,
# oms_agent) and this rule, associated with the cluster under the name the add-on
# looks for.

locals {
  # The one table's plan, which the workspace also says (its ingestion-plan tag).
  plan = "Basic"
}

resource "azurerm_log_analytics_workspace" "app" {
  name                = var.name
  resource_group_name = var.resource_group_name
  location            = var.location
  sku                 = "PerGB2018"
  retention_in_days   = 30
  daily_quota_gb      = var.daily_quota_gb

  # The add-on writes as the cluster's identity; a shared key is one more secret
  # to leak.
  local_authentication_enabled = false

  # Which plan this workspace's billable rows land on — its one table's, below — so
  # scripts/price.py prices the cap at Basic's price, not Analytics'.
  tags = merge(var.tags, { "ingestion-plan" = local.plan })
}

resource "azurerm_log_analytics_workspace_table" "container_logs" {
  name         = "ContainerLogV2"
  workspace_id = azurerm_log_analytics_workspace.app.id
  plan         = local.plan
}

resource "azurerm_monitor_data_collection_rule" "container_logs" {
  name                = "${var.name}-containers"
  resource_group_name = var.resource_group_name
  location            = var.location
  description         = "The product's containers' standard output, to the app logs' own workspace (tcm KAT-661 T-004)."

  destinations {
    log_analytics {
      workspace_resource_id = azurerm_log_analytics_workspace.app.id
      name                  = "app-logs"
    }
  }

  data_flow {
    streams      = ["Microsoft-ContainerLogV2"]
    destinations = ["app-logs"]
  }

  data_sources {
    extension {
      name           = "ContainerInsightsExtension"
      extension_name = "ContainerInsights"
      streams        = ["Microsoft-ContainerLogV2"]
      extension_json = jsonencode({
        dataCollectionSettings = {
          interval               = "1m"
          namespaceFilteringMode = "Include"
          namespaces             = var.namespaces
          enableContainerLogV2   = true
        }
      })
    }
  }

  tags = var.tags

  depends_on = [azurerm_log_analytics_workspace_table.container_logs]
}

resource "azurerm_monitor_data_collection_rule_association" "cluster" {
  name                    = "ContainerInsightsExtension"
  target_resource_id      = var.cluster_id
  data_collection_rule_id = azurerm_monitor_data_collection_rule.container_logs.id
  description             = "The cluster's container logs, by tcm KAT-661 T-004's rule. Deleting this association stops their collection."
}

# ── Who is told ────────────────────────────────────────────────────────────────

resource "azurerm_monitor_action_group" "app_logs" {
  name                = "${var.name}-told"
  resource_group_name = var.resource_group_name
  short_name          = "katapplogs"

  dynamic "email_receiver" {
    for_each = var.alert_email_receivers
    content {
      name                    = email_receiver.key
      email_address           = email_receiver.value
      use_common_alert_schema = true
    }
  }

  dynamic "webhook_receiver" {
    for_each = var.alert_webhook_url != "" ? [var.alert_webhook_url] : []
    content {
      name                    = "support-channel"
      service_uri             = webhook_receiver.value
      use_common_alert_schema = true
    }
  }

  tags = var.tags

  lifecycle {
    precondition {
      # As the storage alerts' (modules/storage-detection): an action group with no
      # receivers applies cleanly and tells nobody.
      condition     = length(var.alert_email_receivers) > 0 || var.alert_webhook_url != ""
      error_message = "Set at least one of alert_email_receivers or alert_webhook_url — an action group with no receivers notifies nobody."
    }
  }
}

# ── The day's cap was reached: the app's logs stop until tomorrow ──────────────
# Microsoft's own rule for a daily cap (Learn, "Set daily cap on Log Analytics
# workspace"). Every fifteen minutes, the cheapest frequency (0.50 USD a month):
# collection has stopped for the day either way, and the person told needs to know
# that day, not that minute.

resource "azurerm_monitor_scheduled_query_rules_alert_v2" "capped" {
  name                = "${var.name}-capped"
  resource_group_name = var.resource_group_name
  location            = var.location

  description = "The app's logs reached their daily cap and are not collected until it resets; the audit log is in another workspace and unaffected. See tcm docs/runbooks/app-logs.md."
  severity    = 2
  enabled     = true

  scopes               = [azurerm_log_analytics_workspace.app.id]
  evaluation_frequency = "PT15M"
  window_duration      = "PT15M"

  criteria {
    query                   = <<-KQL
      _LogOperation
      | where Category =~ "Ingestion"
      | where Detail contains "OverQuota"
    KQL
    time_aggregation_method = "Count"
    threshold               = 0
    operator                = "GreaterThan"

    failing_periods {
      minimum_failing_periods_to_trigger_alert = 1
      number_of_evaluation_periods             = 1
    }
  }

  skip_query_validation = var.skip_query_validation

  action {
    action_groups = [azurerm_monitor_action_group.app_logs.id]
  }

  tags = var.tags
}

# ── The cap did not hold: more came in than the cap allows ─────────────────────
# Microsoft says a workspace's daily cap has at times not triggered although more
# than it was collected (Learn, "Set daily cap", since late 2024), so the cap is
# not the only thing between a noisy release and the bill. The day's volume of the
# app's table, from the workspace's own free Usage table, checked every hour. Also
# 0.50 USD a month.

resource "azurerm_monitor_scheduled_query_rules_alert_v2" "over_cap" {
  name                = "${var.name}-over-cap"
  resource_group_name = var.resource_group_name
  location            = var.location

  description = "More of the app's logs came in over the last day than their daily cap allows: the cap did not hold. See tcm docs/runbooks/app-logs.md."
  severity    = 2
  enabled     = true

  scopes               = [azurerm_log_analytics_workspace.app.id]
  evaluation_frequency = "PT1H"
  window_duration      = "P1D"

  criteria {
    query                   = <<-KQL
      Usage
      | where DataType == "ContainerLogV2"
      | summarize mb = sum(Quantity)
    KQL
    time_aggregation_method = "Total"
    metric_measure_column   = "mb"
    # Usage counts megabytes, a thousand to the gigabyte.
    threshold = var.daily_quota_gb * 1000
    operator  = "GreaterThan"

    failing_periods {
      minimum_failing_periods_to_trigger_alert = 1
      number_of_evaluation_periods             = 1
    }
  }

  skip_query_validation = var.skip_query_validation

  action {
    action_groups = [azurerm_monitor_action_group.app_logs.id]
  }

  tags = var.tags
}
