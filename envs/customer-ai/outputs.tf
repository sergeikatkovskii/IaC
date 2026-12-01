# What the live check needs to call the stand-in, and save-key.sh to find its key.
# The key itself is never an output.

output "subscription_name" {
  value = var.subscription_name
}

output "resource_group_name" {
  value = azurerm_resource_group.this.name
}

output "account_name" {
  value = module.customer_ai.account_name
}

output "endpoint" {
  value = module.customer_ai.endpoint
}

output "openai_v1_url" {
  value = module.customer_ai.openai_v1_url
}

output "anthropic_url" {
  value = module.customer_ai.anthropic_url
}

output "gpt_deployment_names" {
  value = module.customer_ai.gpt_deployment_names
}

output "claude_deployment_names" {
  value = module.customer_ai.claude_deployment_names
}
