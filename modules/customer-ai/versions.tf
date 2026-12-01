# A module declares the providers it needs and never configures one (see
# modules/storage-detection/versions.tf). Each constraint admits patches only, so
# a new minor arrives as a reviewed edit, never on its own (ARD-059 §2).
terraform {
  required_version = ">= 1.11"

  required_providers {
    azurerm = {
      source  = "hashicorp/azurerm"
      version = "~> 5.12.0"
    }
    # tcm KAT-667 T-009: a Claude deployment needs Anthropic's `modelProviderData`,
    # which azurerm 5.12.0 cannot set (issue 31140); Microsoft's own sample
    # (Azure-Samples/claude) makes it with azapi. 2.14.0 was the newest release a week
    # old on 2026-11-30 (published 2026-11-17).
    azapi = {
      source  = "azure/azapi"
      version = "~> 2.14.0"
    }
  }
}
