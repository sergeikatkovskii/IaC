# State for THIS environment only. It is in an account of its own, in its own subscription and
# tenant, so one env's apply can never touch staging's state. The key became katachi.tfstate with
# KAT-648 T-005, before anything had been applied under the old one.
#
# A backend block cannot use variables, so these values are literal and must match
# what `envs/global` created. Run that first.
#
# `use_azuread_auth` keeps a storage account key out of this file and out of the
# shell that runs Terraform: it authenticates as your `az login` identity instead, in the
# tenant where `az` stands (tcm's docs/runbooks/staging.md, step 0).
terraform {
  backend "azurerm" {
    resource_group_name  = "katachi-tfstate"
    storage_account_name = "katachitfstateprd" # AZ1-TCM's own: names are unique across Azure (free on 2026-11-07)
    container_name       = "tfstate"
    key                  = "production/katachi.tfstate"
    use_azuread_auth     = true
  }
}
