# tcm KAT-667 T-009 — a stand-in for an organization's own Azure AI resource, for
# KAT-667 T-005's live check. Not an environment: no cluster, no vault, no database, and
# nothing in staging or production reads it. Apply it for the check and destroy it
# after (README.md). It is the founder's to apply, as every resource is.

locals {
  tags = {
    purpose = "tcm-kat667-live-check"
  }
}

data "azurerm_subscription" "current" {}

resource "azurerm_resource_group" "this" {
  name     = var.resource_group_name
  location = var.location
  tags     = local.tags

  lifecycle {
    precondition {
      condition     = data.azurerm_subscription.current.display_name == var.subscription_name
      error_message = "The provider is pointed at the subscription \"${data.azurerm_subscription.current.display_name}\", and the stand-in lives in \"${var.subscription_name}\". Nothing was planned."
    }
  }
}

module "customer_ai" {
  source = "../../modules/customer-ai"

  name                = var.name
  resource_group_name = azurerm_resource_group.this.name
  location            = var.location
  allowed_ip_ranges   = var.allowed_ip_ranges

  gpt_deployments          = var.gpt_deployments
  claude_deployments       = var.claude_deployments
  anthropic_terms_accepted = var.anthropic_terms_accepted
  claude_organization      = var.claude_organization

  tags = local.tags
}
