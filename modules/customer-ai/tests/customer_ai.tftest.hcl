# tcm KAT-667 T-009 — a stand-in for an organization's own AI resource: it answers a key
# and only the addresses named, deploys GPT, and deploys Claude only once Anthropic's
# terms are accepted by a person.
mock_provider "azurerm" {
  # The account's id is Azure's to give. It is given at plan, shaped as Azure's, so the
  # deployments that name it can be read: the provider still validates a mock's answer.
  mock_resource "azurerm_cognitive_account" {
    override_during = plan
    defaults = {
      id = "/subscriptions/00000000-0000-0000-0000-000000000000/resourceGroups/katachi-test/providers/Microsoft.CognitiveServices/accounts/kat-test-customer-ai"
    }
  }
}

mock_provider "azapi" {}

variables {
  name                = "kat-test-customer-ai"
  resource_group_name = "katachi-test"
  location            = "centralus"
  allowed_ip_ranges   = ["203.0.113.7"]
  gpt_deployments = {
    "gpt-6-luna" = { version = "2026-09-22", capacity = 10 }
  }
}

run "the_account_answers_a_key_and_only_the_addresses_named" {
  command = plan

  assert {
    condition     = azurerm_cognitive_account.this.kind == "AIServices" && azurerm_cognitive_account.this.sku_name == "S0"
    error_message = "A Foundry resource (kind AIServices) on the standard tier, which bills only for what it serves."
  }

  assert {
    condition     = azurerm_cognitive_account.this.local_auth_enabled == true
    error_message = "An organization's own resource answers its own key: that is what tcm KAT-667 T-005 checks. Only Katachi's resource (modules/foundry) holds none."
  }

  assert {
    condition     = azurerm_cognitive_account.this.network_acls[0].default_action == "Deny" && azurerm_cognitive_account.this.network_acls[0].bypass == "None"
    error_message = "Nothing answers by default: a key alone must not open the bill to the internet."
  }

  assert {
    condition     = toset(azurerm_cognitive_account.this.network_acls[0].ip_rules) == toset(["203.0.113.7"])
    error_message = "Exactly the addresses named answer."
  }

  assert {
    condition     = azurerm_cognitive_account.this.outbound_network_access_restricted == true && length(azurerm_cognitive_account.this.fqdns) == 0
    error_message = "The resource itself calls nothing out."
  }

  assert {
    condition     = azurerm_cognitive_account.this.project_management_enabled == true
    error_message = "Project management is on from the start, so turning Claude on later changes nothing on the account."
  }
}

run "each_gpt_model_is_a_deployment_named_after_it" {
  command = plan

  assert {
    condition     = length(azurerm_cognitive_deployment.gpt) == 1
    error_message = "One deployment per GPT model given."
  }

  assert {
    condition = (
      azurerm_cognitive_deployment.gpt["gpt-6-luna"].model[0].format == "OpenAI" &&
      azurerm_cognitive_deployment.gpt["gpt-6-luna"].model[0].name == "gpt-6-luna" &&
      azurerm_cognitive_deployment.gpt["gpt-6-luna"].model[0].version == "2026-09-22"
    )
    error_message = "The deployment is the model it is named after, at the version given."
  }

  assert {
    condition = (
      azurerm_cognitive_deployment.gpt["gpt-6-luna"].sku[0].name == "GlobalStandard" &&
      azurerm_cognitive_deployment.gpt["gpt-6-luna"].sku[0].capacity == 10
    )
    error_message = "Global Standard is pay-per-token: no monthly fee, and the capacity given."
  }
}

run "no_claude_unless_asked" {
  command = plan

  assert {
    condition     = length(azapi_resource.claude) == 0 && length(azurerm_cognitive_account_project.claude) == 0
    error_message = "By default nothing of Claude is made: no deployment, no project, no terms accepted."
  }

  assert {
    condition     = length(output.claude_deployment_names) == 0
    error_message = "No Claude deployment is reported when none is made."
  }
}

run "claude_waits_for_the_terms" {
  command = plan

  variables {
    claude_deployments  = { "claude-sonnet-4-6" = { version = "1", capacity = 10 } }
    claude_organization = { name = "Example Org", country_code = "US", industry = "technology" }
  }

  expect_failures = [var.claude_deployments]
}

run "claude_names_its_buyer" {
  command = plan

  variables {
    claude_deployments       = { "claude-sonnet-4-6" = { version = "1", capacity = 10 } }
    anthropic_terms_accepted = true
  }

  expect_failures = [var.claude_deployments]
}

run "one_claude_deployment_at_most" {
  command = plan

  variables {
    claude_deployments = {
      "claude-sonnet-4-6" = { version = "1", capacity = 10 }
      "claude-haiku-4-5"  = { version = "1", capacity = 10 }
    }
    anthropic_terms_accepted = true
    claude_organization      = { name = "Example Org", country_code = "US", industry = "technology" }
  }

  expect_failures = [var.claude_deployments]
}

run "claude_once_the_terms_are_accepted" {
  command = plan

  variables {
    claude_deployments       = { "claude-sonnet-4-6" = { version = "1", capacity = 10 } }
    anthropic_terms_accepted = true
    claude_organization      = { name = "Example Org", country_code = "US", industry = "technology" }
  }

  assert {
    condition     = length(azurerm_cognitive_account_project.claude) == 1
    error_message = "A Claude deployment is made under a project, as Microsoft's sample makes it."
  }

  assert {
    condition     = azapi_resource.claude["claude-sonnet-4-6"].type == "Microsoft.CognitiveServices/accounts/deployments@2025-10-01-preview"
    error_message = "The deployment is the account's child, at the API version Microsoft's sample uses."
  }

  assert {
    condition = (
      azapi_resource.claude["claude-sonnet-4-6"].body.properties.model.format == "Anthropic" &&
      azapi_resource.claude["claude-sonnet-4-6"].body.properties.model.name == "claude-sonnet-4-6" &&
      azapi_resource.claude["claude-sonnet-4-6"].body.properties.model.version == "1"
    )
    error_message = "The deployment is the Claude model it is named after, from Anthropic."
  }

  assert {
    condition = (
      azapi_resource.claude["claude-sonnet-4-6"].body.properties.modelProviderData.organizationName == "Example Org" &&
      azapi_resource.claude["claude-sonnet-4-6"].body.properties.modelProviderData.countryCode == "US" &&
      azapi_resource.claude["claude-sonnet-4-6"].body.properties.modelProviderData.industry == "technology"
    )
    error_message = "Anthropic is told who buys, from the variables, never a default."
  }

  assert {
    condition = (
      azapi_resource.claude["claude-sonnet-4-6"].body.sku.name == "GlobalStandard" &&
      azapi_resource.claude["claude-sonnet-4-6"].body.sku.capacity == 10
    )
    error_message = "Pay-per-token, at the capacity given."
  }
}

run "an_account_no_address_may_reach_is_refused" {
  command = plan

  variables {
    allowed_ip_ranges = []
  }

  expect_failures = [var.allowed_ip_ranges]
}

run "the_addresses_are_the_accounts_own" {
  command = plan

  assert {
    condition     = output.endpoint == "https://kat-test-customer-ai.services.ai.azure.com/"
    error_message = "The endpoint is the account's own subdomain."
  }

  assert {
    condition     = output.openai_v1_url == "https://kat-test-customer-ai.services.ai.azure.com/openai/v1/"
    error_message = "GPT answers at Azure OpenAI's v1 API, under the account's own address."
  }

  assert {
    condition     = output.anthropic_url == "https://kat-test-customer-ai.services.ai.azure.com/anthropic/"
    error_message = "Claude answers at Foundry's Anthropic API, under the account's own address."
  }
}
