terraform {
  required_version = ">= 1.11"

  required_providers {
    azurerm = {
      source  = "hashicorp/azurerm"
      version = "~> 5.12.0"
    }
    # tcm KAT-667 T-009: only for Claude's deployment (modules/customer-ai/versions.tf).
    azapi = {
      source  = "azure/azapi"
      version = "~> 2.14.0"
    }
  }
}

provider "azurerm" {
  features {}
  subscription_id = var.subscription_id
  # As the environments do: a storage data plane is reached with Entra, never a key.
  storage_use_azuread = true
}

provider "azapi" {
  subscription_id = var.subscription_id
}
