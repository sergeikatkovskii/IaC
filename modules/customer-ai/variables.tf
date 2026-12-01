variable "name" {
  type        = string
  description = "The resource's name, which is also its custom subdomain: unique across Azure, 2-64 lowercase letters, digits and hyphens."

  validation {
    condition     = can(regex("^[a-z0-9][a-z0-9-]{0,62}[a-z0-9]$", var.name))
    error_message = "A Foundry resource name is 2-64 lowercase letters, digits and hyphens, and starts and ends with a letter or digit."
  }
}

variable "resource_group_name" {
  type = string
}

variable "location" {
  type = string
}

variable "allowed_ip_ranges" {
  type        = list(string)
  description = "The addresses that may call the resource: where the live check runs from (the founder's machine; add staging's outbound address to check from there). The key is not the only guard."

  validation {
    condition     = length(var.allowed_ip_ranges) > 0
    error_message = "Name at least one address. A resource that takes a key and answers everyone is a bill anyone holding the key can run up."
  }
}

variable "gpt_deployments" {
  type = map(object({
    version  = string
    capacity = number
  }))
  description = "GPT model name => its pinned version and its capacity in thousands of tokens a minute. Each deployment is named after its model, as an organization's own would be."

  validation {
    condition     = length(var.gpt_deployments) > 0
    error_message = "At least one GPT model is deployed: the live check calls one (tcm KAT-667 T-005)."
  }

  validation {
    condition     = alltrue([for d in values(var.gpt_deployments) : d.capacity >= 1 && floor(d.capacity) == d.capacity])
    error_message = "A capacity is a whole number of thousands of tokens a minute, at least 1."
  }

  validation {
    condition     = alltrue([for name in keys(var.gpt_deployments) : can(regex("^[a-z0-9][a-z0-9.-]*$", name))])
    error_message = "A deployment is named after its model, which is lowercase letters, digits, dots and hyphens."
  }
}

variable "claude_deployments" {
  type = map(object({
    version  = string
    capacity = number
  }))
  description = "Claude model name, as Foundry's catalog names it => its version and its capacity. Empty: no Claude. At most one, because Foundry refuses two deployments made at once on one account, and the live check calls one."
  default     = {}

  validation {
    condition     = length(var.claude_deployments) <= 1
    error_message = "At most one Claude deployment: Foundry refuses two made at once on one account, and one is enough for the live check."
  }

  validation {
    condition     = alltrue([for d in values(var.claude_deployments) : d.capacity >= 1 && floor(d.capacity) == d.capacity])
    error_message = "A capacity is a whole number of thousands of tokens a minute, at least 1."
  }

  validation {
    condition     = alltrue([for name in keys(var.claude_deployments) : can(regex("^claude-[a-z0-9.-]+$", name))])
    error_message = "A Claude deployment is named after its model, as Foundry's catalog names it: claude- then lowercase letters, digits, dots and hyphens."
  }

  # Applying a Claude deployment accepts Anthropic's Marketplace terms in the
  # organization's name (Microsoft's sample says so in its first lines). That is a
  # person's decision, never a default.
  validation {
    condition     = length(var.claude_deployments) == 0 || var.anthropic_terms_accepted
    error_message = "A Claude deployment accepts Anthropic's Marketplace terms in your organization's name. Read https://www.anthropic.com/legal/commercial-terms, then set anthropic_terms_accepted = true."
  }

  validation {
    condition = length(var.claude_deployments) == 0 || (
      length(trimspace(var.claude_organization.name)) > 0 &&
      can(regex("^[A-Z]{2}$", var.claude_organization.country_code)) &&
      length(trimspace(var.claude_organization.industry)) > 0
    )
    error_message = "A Claude deployment tells Anthropic who is buying: claude_organization needs the organization's name, its two-letter country code and its industry."
  }
}

variable "anthropic_terms_accepted" {
  type        = bool
  description = "True only once the founder has read Anthropic's commercial terms and accepts them for his organization: a Claude deployment accepts them on apply."
  default     = false
}

variable "claude_organization" {
  type = object({
    name         = string
    country_code = string
    industry     = string
  })
  description = "Who buys Claude through the Marketplace (Anthropic's modelProviderData). Given in the local tfvars: this repository is public."
  default = {
    name         = ""
    country_code = ""
    industry     = ""
  }
}

variable "tags" {
  type    = map(string)
  default = {}
}
