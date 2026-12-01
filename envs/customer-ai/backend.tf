# State for THIS stand-in only, in the same account and container as the environments
# and under its own key, so applying or destroying it can never touch theirs.
#
# A backend block cannot use variables, so these values are literal and must match
# what `envs/global` created. `use_azuread_auth` signs in as your `az login` identity,
# so no storage key is read.
terraform {
  backend "azurerm" {
    resource_group_name  = "katachi-tfstate"
    storage_account_name = "katachitfstate"
    container_name       = "tfstate"
    key                  = "customer-ai/katachi.tfstate"
    use_azuread_auth     = true
  }
}
