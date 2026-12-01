# tcm KAT-667 T-009 — a stand-in for an organization's OWN Azure AI resource, the thing
# KAT-667 T-005 calls with the organization's key: GPT through Azure OpenAI's v1 API,
# and Claude through Foundry's Anthropic API. It is the opposite of modules/foundry on
# purpose. That module is Katachi's own AI and holds no key; this one exists to be
# called with one, as a customer's is.
#
# It is not part of any environment. envs/customer-ai holds it in a state of its own,
# so it is applied for a live check and destroyed after.

resource "azurerm_cognitive_account" "this" {
  name                = var.name
  resource_group_name = var.resource_group_name
  location            = var.location
  kind                = "AIServices"
  sku_name            = "S0"

  custom_subdomain_name = var.name

  # The point of this resource: an organization's own resource answers its own key
  # (tcm KAT-667 FR10). Katachi's own resource never does (modules/foundry).
  local_auth_enabled = true

  # A Claude deployment needs a project on the account (Microsoft's sample,
  # Azure-Samples/claude), and a project needs project management on. It is on
  # whether or not Claude is deployed, so turning Claude on later changes nothing here.
  project_management_enabled = true

  identity {
    type = "SystemAssigned"
  }

  # Public, as a customer's usually is, but only the addresses named answer: the key is
  # not the only guard on a bill.
  public_network_access_enabled = true

  # A completion needs no outbound call from the resource itself.
  outbound_network_access_restricted = true
  fqdns                              = []

  network_acls {
    default_action = "Deny"
    bypass         = "None"
    ip_rules       = var.allowed_ip_ranges
  }

  tags = var.tags
}

# Each GPT model, named after itself, as modules/foundry names Katachi's. Global
# Standard is pay-per-token: a deployment costs nothing until it is called, and its
# capacity is a rate limit drawn from the subscription's quota for the model, the same
# quota Katachi's own deployment draws on.
resource "azurerm_cognitive_deployment" "gpt" {
  for_each = var.gpt_deployments

  name                 = each.key
  cognitive_account_id = azurerm_cognitive_account.this.id

  model {
    format  = "OpenAI"
    name    = each.key
    version = each.value.version
  }

  sku {
    name     = "GlobalStandard"
    capacity = each.value.capacity
  }

  version_upgrade_option = "OnceCurrentVersionExpired"
}

# The project a Claude deployment is made under (Microsoft's sample). Made only when
# Claude is.
resource "azurerm_cognitive_account_project" "claude" {
  count = length(var.claude_deployments) > 0 ? 1 : 0

  name                 = "${var.name}-claude"
  cognitive_account_id = azurerm_cognitive_account.this.id
  location             = var.location

  identity {
    type = "SystemAssigned"
  }

  tags = var.tags
}

# Claude, through the Marketplace. Applying this accepts Anthropic's terms in the
# organization's name, which is why variables.tf refuses it until
# anthropic_terms_accepted is true. The shape is Microsoft's sample's: azapi, because
# azurerm 5.12.0 cannot set modelProviderData (issue 31140), and no schema validation,
# because azapi's schema does not list modelProviderData yet. A Mexico-billed
# subscription probably cannot buy it (tcm KAT-650 §8: the Marketplace sells Claude in
# Microsoft-managed countries only); the apply will say.
resource "azapi_resource" "claude" {
  for_each = var.claude_deployments

  type                      = "Microsoft.CognitiveServices/accounts/deployments@2025-10-01-preview"
  name                      = each.key
  parent_id                 = azurerm_cognitive_account.this.id
  schema_validation_enabled = false

  body = {
    sku = {
      name     = "GlobalStandard"
      capacity = each.value.capacity
    }
    properties = {
      model = {
        format  = "Anthropic"
        name    = each.key
        version = each.value.version
      }
      modelProviderData = {
        organizationName = var.claude_organization.name
        countryCode      = var.claude_organization.country_code
        industry         = var.claude_organization.industry
      }
      # Microsoft's sample's values. This is a stand-in, not the plan's AI, so it
      # follows the sample rather than modules/foundry's pinned-version rule.
      versionUpgradeOption = "OnceNewDefaultVersionAvailable"
      raiPolicyName        = "Microsoft.DefaultV2"
    }
  }

  response_export_values = ["name"]

  # Foundry refuses a second deployment made while another is still being made on the
  # same account (Microsoft's sample chains its own for that reason): Claude waits for
  # the GPT deployments and the project.
  depends_on = [
    azurerm_cognitive_account_project.claude,
    azurerm_cognitive_deployment.gpt,
  ]
}
