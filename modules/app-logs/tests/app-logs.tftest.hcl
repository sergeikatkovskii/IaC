# tcm KAT-661 T-004 — the app's own logs, each property watched failing first.
mock_provider "azurerm" {}

variables {
  name                  = "katachi-test-app-logs"
  resource_group_name   = "katachi-test"
  location              = "centralus"
  cluster_id            = "/subscriptions/00000000-0000-0000-0000-000000000000/resourceGroups/katachi-test/providers/Microsoft.ContainerService/managedClusters/aks"
  alert_email_receivers = { oncall = "ops@example.test" }
}

run "a_workspace_of_their_own_with_a_cap_of_its_own" {
  command = plan

  assert {
    condition     = azurerm_log_analytics_workspace.app.daily_quota_gb == 0.5
    error_message = "The app logs' workspace has its own daily cap."
  }

  assert {
    condition     = azurerm_log_analytics_workspace.app.local_authentication_enabled == false
    error_message = "Shared-key ingestion must be off: the add-on writes as the cluster's identity."
  }

  assert {
    condition     = azurerm_log_analytics_workspace.app.retention_in_days == 30 && azurerm_log_analytics_workspace.app.sku == "PerGB2018"
    error_message = "Thirty days on the pay-as-you-go tier, as long as a Basic table answers queries."
  }
}

run "the_containers_table_is_on_the_basic_plan" {
  command = plan

  assert {
    condition     = azurerm_log_analytics_workspace.app.tags["ingestion-plan"] == azurerm_log_analytics_workspace_table.container_logs.plan
    error_message = "The workspace says its table's plan: scripts/price.py prices its cap by that tag."
  }

  assert {
    condition     = azurerm_log_analytics_workspace_table.container_logs.name == "ContainerLogV2" && azurerm_log_analytics_workspace_table.container_logs.plan == "Basic"
    error_message = "ContainerLogV2 goes on the Basic plan: a quarter of Analytics' price, for rows read during an incident."
  }
}

run "only_the_products_standard_output_is_collected" {
  command = plan

  assert {
    condition     = azurerm_monitor_data_collection_rule.container_logs.data_flow[0].streams == tolist(["Microsoft-ContainerLogV2"])
    error_message = "One stream: the containers' standard output. Inventory, events and counters land in Analytics tables at the higher price."
  }

  assert {
    condition     = azurerm_monitor_data_collection_rule.container_logs.data_sources[0].extension[0].streams == tolist(["Microsoft-ContainerLogV2"])
    error_message = "The add-on is asked for that one stream and no other."
  }

  assert {
    condition     = jsondecode(azurerm_monitor_data_collection_rule.container_logs.data_sources[0].extension[0].extension_json).dataCollectionSettings.namespaceFilteringMode == "Include" && jsondecode(azurerm_monitor_data_collection_rule.container_logs.data_sources[0].extension[0].extension_json).dataCollectionSettings.namespaces == ["tcm-system"]
    error_message = "Only the product's namespace: the gateway writes a line per request, and the platform's logs are not ours."
  }

  assert {
    condition     = azurerm_monitor_data_collection_rule_association.cluster.target_resource_id == var.cluster_id && azurerm_monitor_data_collection_rule_association.cluster.name == "ContainerInsightsExtension"
    error_message = "The rule is associated with the cluster, under the name the monitoring add-on looks for."
  }
}

run "an_empty_namespace_list_is_refused" {
  command = plan

  variables {
    namespaces = []
  }

  expect_failures = [var.namespaces]
}

run "an_uncapped_workspace_is_refused" {
  command = plan

  variables {
    daily_quota_gb = -1
  }

  expect_failures = [var.daily_quota_gb]
}

run "somebody_is_told_when_the_cap_is_reached_and_when_it_does_not_hold" {
  command = plan

  assert {
    condition     = strcontains(azurerm_monitor_scheduled_query_rules_alert_v2.capped.criteria[0].query, "OverQuota") && azurerm_monitor_scheduled_query_rules_alert_v2.capped.evaluation_frequency == "PT15M"
    error_message = "The cap reached is told, by Microsoft's own query, every fifteen minutes."
  }

  assert {
    condition     = strcontains(azurerm_monitor_scheduled_query_rules_alert_v2.over_cap.criteria[0].query, "ContainerLogV2") && azurerm_monitor_scheduled_query_rules_alert_v2.over_cap.criteria[0].threshold == 500 && azurerm_monitor_scheduled_query_rules_alert_v2.over_cap.window_duration == "P1D"
    error_message = "More than the cap in a day is told: the cap has at times not held."
  }

  assert {
    condition     = length(azurerm_monitor_action_group.app_logs.email_receiver) == 1
    error_message = "The on-call address is told."
  }
}

run "an_alert_nobody_receives_is_refused" {
  command = plan

  variables {
    alert_email_receivers = {}
  }

  expect_failures = [azurerm_monitor_action_group.app_logs]
}
