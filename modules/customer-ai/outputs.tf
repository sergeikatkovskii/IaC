# Where the live check calls. No key is an output: the key leaves Azure only through
# envs/customer-ai/save-key.sh, into a file of the founder's (tcm KAT-667 T-005).

output "account_name" {
  value = azurerm_cognitive_account.this.name
}

output "endpoint" {
  description = "The resource's own address, what an Owner types into Katachi's Azure provider fields (tcm KAT-667 FR10)."
  value       = "https://${azurerm_cognitive_account.this.custom_subdomain_name}.services.ai.azure.com/"
}

output "openai_v1_url" {
  description = "Where GPT answers: Azure OpenAI's v1 API, called with the key."
  value       = "https://${azurerm_cognitive_account.this.custom_subdomain_name}.services.ai.azure.com/openai/v1/"
}

output "anthropic_url" {
  description = "Where Claude answers: Foundry's Anthropic API, called with the key."
  value       = "https://${azurerm_cognitive_account.this.custom_subdomain_name}.services.ai.azure.com/anthropic/"
}

output "gpt_deployment_names" {
  value = sort(keys(azurerm_cognitive_deployment.gpt))
}

output "claude_deployment_names" {
  value = sort(keys(azapi_resource.claude))
}
