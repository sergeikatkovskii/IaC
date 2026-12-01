# tcm KAT-667 T-009 — the committed values are placeholders where this public repository
# must hold none, and a placeholder fails rather than plans clean (this repository's
# second rule). Reads the committed terraform.tfvars as it stands.
mock_provider "azurerm" {
  mock_data "azurerm_subscription" {
    defaults = {
      display_name = "AZ2-NonProd"
    }
  }

  # Shaped as Azure's, because the provider still validates what a mock answers.
  mock_resource "azurerm_cognitive_account" {
    override_during = plan
    defaults = {
      id = "/subscriptions/00000000-0000-0000-0000-000000000000/resourceGroups/katachi-customer-ai/providers/Microsoft.CognitiveServices/accounts/katachi-customer-ai-01"
    }
  }
}

mock_provider "azapi" {}

run "the_committed_values_cannot_be_applied" {
  command = plan

  expect_failures = [
    var.subscription_id,
    var.allowed_ip_ranges,
  ]
}

run "the_committed_shape_is_one_gpt_model_and_no_claude" {
  command = plan

  variables {
    subscription_id   = "00000000-0000-0000-0000-000000000000"
    allowed_ip_ranges = ["203.0.113.7"]
  }

  assert {
    condition     = length(module.customer_ai.gpt_deployment_names) == 1 && contains(module.customer_ai.gpt_deployment_names, "gpt-6-luna")
    error_message = "The committed shape deploys the one GPT model the plan's AI also uses."
  }

  assert {
    condition     = length(module.customer_ai.claude_deployment_names) == 0 && var.anthropic_terms_accepted == false
    error_message = "Nothing committed accepts Anthropic's terms: Claude is the founder's choice, in his local file."
  }

  assert {
    condition     = azurerm_resource_group.this.name == "katachi-customer-ai" && azurerm_resource_group.this.tags["purpose"] == "tcm-kat667-live-check"
    error_message = "The stand-in has a resource group of its own, labelled for what it is for, so it is destroyed whole."
  }

  assert {
    condition     = output.endpoint == "https://katachi-customer-ai-01.services.ai.azure.com/"
    error_message = "The endpoint the live check types is the stand-in's own."
  }
}

run "another_subscription_plans_nothing" {
  command = plan

  variables {
    subscription_id   = "00000000-0000-0000-0000-000000000000"
    allowed_ip_ranges = ["203.0.113.7"]
    subscription_name = "AZ1-TCM"
  }

  expect_failures = [azurerm_resource_group.this]
}
