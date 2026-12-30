# State for THIS environment only. It is in an account of its own, in its own subscription and
# tenant, so one env's apply can never touch production's state. The key became katachi.tfstate with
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
    storage_account_name = "katachitfstate"
    container_name       = "tfstate"
    key                  = "staging/katachi.tfstate"
    use_azuread_auth     = true
  }
}
