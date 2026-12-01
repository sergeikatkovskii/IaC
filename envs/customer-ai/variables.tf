# Root variables. A placeholder is refused here, at the file that holds it, before any
# module sees it (this repository's second rule).

variable "subscription_id" {
  type        = string
  description = "Where the stand-in is made: given at run time from customer-ai.local.tfvars, never committed (this repository is public)."

  validation {
    condition     = !can(regex("REPLACE", var.subscription_id))
    error_message = "subscription_id is still a placeholder: give it in envs/customer-ai/customer-ai.local.tfvars (README.md)."
  }

  validation {
    condition     = can(regex("^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$", var.subscription_id))
    error_message = "subscription_id is a subscription GUID."
  }
}

variable "subscription_name" {
  type        = string
  description = "The subscription, by the name Azure gives it; checked against the one the provider is pointed at, so nothing is planned in another."
}

variable "location" {
  type    = string
  default = "centralus"
}

variable "resource_group_name" {
  type = string
}

variable "name" {
  type        = string
  description = "The stand-in resource's name and subdomain (modules/customer-ai)."
}

variable "allowed_ip_ranges" {
  type        = list(string)
  description = "The addresses the live check calls from, as bare IPs. Given in customer-ai.local.tfvars, never committed."

  validation {
    condition     = length(var.allowed_ip_ranges) > 0 && alltrue([for r in var.allowed_ip_ranges : !can(regex("REPLACE", upper(r)))])
    error_message = "allowed_ip_ranges is still a placeholder: name the address the live check runs from, in customer-ai.local.tfvars."
  }
}

variable "gpt_deployments" {
  type = map(object({
    version  = string
    capacity = number
  }))
}

variable "claude_deployments" {
  type = map(object({
    version  = string
    capacity = number
  }))
  default = {}
}

variable "anthropic_terms_accepted" {
  type        = bool
  description = "The founder's, in customer-ai.local.tfvars, once he has read Anthropic's commercial terms: a Claude deployment accepts them on apply."
  default     = false
}

variable "claude_organization" {
  type = object({
    name         = string
    country_code = string
    industry     = string
  })
  description = "Who buys Claude through the Marketplace. Given in customer-ai.local.tfvars."
  default = {
    name         = ""
    country_code = ""
    industry     = ""
  }
}
