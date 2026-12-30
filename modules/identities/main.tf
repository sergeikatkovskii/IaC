# KAT-648 T-005 — who signs in to Azure as what, and from where. No password and no
# client secret exists anywhere here: every sign-in is a federated token exchange.

locals {
  token_audience = "api://AzureADTokenExchange"
  identities     = toset(concat(var.units, ["db-bootstrap"]))
}

resource "azurerm_user_assigned_identity" "unit" {
  for_each = local.identities

  name                = "${var.name_prefix}-${each.key}"
  resource_group_name = var.resource_group_name
  location            = var.location
  tags                = var.tags
}

# Each unit signs in as exactly its own service account.
resource "azurerm_federated_identity_credential" "unit" {
  for_each = toset(var.units)

  name                      = "${each.key}-service-account"
  user_assigned_identity_id = azurerm_user_assigned_identity.unit[each.key].id
  issuer                    = var.oidc_issuer_url
  subject                   = "system:serviceaccount:${var.namespace}:${each.key}"
  audience                  = [local.token_audience]
}

resource "azurerm_federated_identity_credential" "db_bootstrap" {
  count = var.first_boot_open ? 1 : 0

  name                      = "db-bootstrap-service-account"
  user_assigned_identity_id = azurerm_user_assigned_identity.unit["db-bootstrap"].id
  issuer                    = var.oidc_issuer_url
  subject                   = "system:serviceaccount:${var.namespace}:db-bootstrap"
  audience                  = [local.token_audience]
}

# The pipeline: a GitHub job in this repository's environment of that name, and nothing
# else. A person starts it. Azure asks no more than that name, so GitHub is told which
# branch may use it (tcm docs/runbooks/staging.md, production.md).
resource "azurerm_user_assigned_identity" "pipeline" {
  name                = "${var.name_prefix}-pipeline"
  resource_group_name = var.resource_group_name
  location            = var.location
  tags                = var.tags
}

resource "azurerm_federated_identity_credential" "pipeline" {
  name                      = "github-${var.github_environment}"
  user_assigned_identity_id = azurerm_user_assigned_identity.pipeline.id
  issuer                    = "https://token.actions.githubusercontent.com"
  subject                   = "repo:${var.github_repository}:environment:${var.github_environment}"
  audience                  = [local.token_audience]
}

# tcm KAT-695 T-009: a release to production takes the images that staging ran. Each environment has a
# tenant of its own at Microsoft, and an identity can't be used in another one. So this environment
# keeps one for it, which a GitHub job in that other environment signs in as, and nobody else. All it
# may do is pull from the registry (modules/environment).
resource "azurerm_user_assigned_identity" "images_reader" {
  count = var.images_for == "" ? 0 : 1

  name                = "${var.name_prefix}-images-reader"
  resource_group_name = var.resource_group_name
  location            = var.location
  tags                = var.tags
}

resource "azurerm_federated_identity_credential" "images_reader" {
  count = length(azurerm_user_assigned_identity.images_reader)

  name                      = "github-${var.images_for}"
  user_assigned_identity_id = azurerm_user_assigned_identity.images_reader[0].id
  issuer                    = azurerm_federated_identity_credential.pipeline.issuer
  subject                   = "repo:${var.github_repository}:environment:${var.images_for}"
  audience                  = [local.token_audience]
}

# The pipeline's Azure roles, all of them. At cluster scope it may only fetch its
# sign-in configuration, and on the machine that a release's last part runs on it may only see
# whether that is awake (tcm KAT-688 T-005). Inside the cluster it holds the one release Role, which a
# person binds to this identity with setup.yml (tcm k8s/setup/<env>/release.yaml), and
# no Azure role: "AKS RBAC Writer" also reads every Secret in the namespace, and cannot
# write the custom kinds a release applies (routes, certificates, provider classes)
# without a custom role and preview ABAC conditions (KAT-648 T-005, ARD-059 §8).
locals {
  pipeline_roles = {
    cluster_user   = { scope = var.cluster_id, role = "Azure Kubernetes Service Cluster User Role" }
    machine_reader = { scope = var.machine_id, role = "Reader" }
  }
}

resource "azurerm_role_assignment" "pipeline" {
  for_each = local.pipeline_roles

  scope                = each.value.scope
  role_definition_name = each.value.role
  principal_id         = azurerm_user_assigned_identity.pipeline.principal_id
  principal_type       = "ServicePrincipal"
}
