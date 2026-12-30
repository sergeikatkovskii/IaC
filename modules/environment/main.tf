# KAT-648 T-005 — one environment: everything ARD-059 says Terraform creates. The
# env roots call this once with their own values, so staging and production differ
# by tfvars and never by an edited copy.

data "azurerm_client_config" "current" {}

# KAT-648 T-005: the subscription the provider was pointed at. Its id is given at run
# time and never committed (IaC is public); its name is committed, and checked.
data "azurerm_subscription" "current" {}

locals {
  prefix = "katachi-${var.environment}"
  short  = var.environment == "production" ? "prd" : "stg"

  # tcm KAT-695 (ARD-070), the founder on 2026-12-28: staging is "not reacheable for the enternet".
  # The name decides which of the two an environment is. It's no setting, because one wrong word
  # in a tfvars file would then put staging on the internet, or take production off it.
  public = var.environment == "production"

  # Where the gateway answers, whichever address that is.
  gateway_address = local.public ? module.edge.ip_address : module.network.gateway_address

  tags = merge({
    product     = "katachi"
    environment = var.environment
    managed-by  = "terraform"
  }, var.tags)

  # Every unit that reads the app vault, each as its own identity. KAT-648 T-003
  # added the migration Job and Redis, which the CSI driver fetches for as well.
  # Not the MCP host since KAT-654 T-008: it is a relay that holds nothing, with no
  # identity at all (tcm's backend/tests/test_mcp_edge.py and test_secret_names.py).
  app_units = ["backend", "worker", "scheduler", "migrate", "redis"]

  # KAT-418 T-003 (feature §8 Q7): the units whose code does storage work, and so the
  # only ones holding the storage role on the container. The worker runs no storage
  # job; tcm's test_the_worker_runs_no_storage_job (KAT-418 T-004) fails the day one
  # is added, and its message points here. The MCP host left with KAT-654 T-008:
  # attach_evidence runs in the backend, and the host's code reaches no storage.
  storage_units = ["backend", "scheduler"]

  # KAT-650 T-001: the units whose code makes a platform AI call, and so the only ones
  # holding the Foundry role. Only the backend's does; tcm's
  # test_only_the_backend_makes_a_platform_ai_call (KAT-650 T-002) fails the day another
  # unit's code reaches the platform AI client, and its message points here.
  ai_units = ["backend"]

  cluster_admins = length(var.cluster_admin_object_ids) > 0 ? toset(var.cluster_admin_object_ids) : toset([data.azurerm_client_config.current.object_id])

  # tcm KAT-688 §8 Q1 (the founder, 2026-12-26: "only me for now"): nobody is named, so it is
  # whoever runs the apply.
  way_in_admins = length(var.way_in_admin_object_ids) > 0 ? var.way_in_admin_object_ids : [data.azurerm_client_config.current.object_id]
}

# The registry, the vaults, the storage account and the server need names unique
# across all of Azure.
resource "random_string" "suffix" {
  length  = 5
  upper   = false
  special = false
}

resource "azurerm_resource_group" "this" {
  name     = var.resource_group_name
  location = var.location
  tags     = local.tags

  lifecycle {
    precondition {
      condition     = data.azurerm_subscription.current.display_name == var.subscription_name
      error_message = "The provider is pointed at the subscription \"${data.azurerm_subscription.current.display_name}\", and ${var.environment} lives in \"${var.subscription_name}\". Nothing was planned."
    }
  }
}

module "network" {
  source = "../network"

  name_prefix         = local.prefix
  resource_group_name = azurerm_resource_group.this.name
  location            = var.location
  public_gateway      = local.public
  public_address      = module.edge.ip_address
  pod_cidr            = module.cluster.pod_cidr
  tags                = local.tags
}

module "logs" {
  source = "../logs"

  name                = "${local.prefix}-logs"
  resource_group_name = azurerm_resource_group.this.name
  location            = var.location
  retention_in_days   = var.log_retention_days
  daily_quota_gb      = var.log_daily_quota_gb
  tags                = local.tags
}

module "cluster" {
  source = "../cluster"

  name                       = "${local.prefix}-aks"
  resource_group_name        = azurerm_resource_group.this.name
  location                   = var.location
  dns_prefix                 = local.prefix
  tenant_id                  = data.azurerm_client_config.current.tenant_id
  kubernetes_version         = var.kubernetes_version
  sku_tier                   = var.cluster_sku_tier
  node_vm_size               = var.node_vm_size
  node_min_count             = var.node_min_count
  node_max_count             = var.node_max_count
  vnet_id                    = module.network.vnet_id
  node_subnet_id             = module.network.aks_subnet_id
  log_analytics_workspace_id = module.logs.workspace_id
  container_log_workspace_id = var.collect_app_logs ? module.app_logs[0].workspace_id : null
  tags                       = local.tags
}

# tcm KAT-661 T-004: the app's own logs, in a workspace of their own with a cap of
# their own, so they can never spend the audit log's. Only when asked.
module "app_logs" {
  source = "../app-logs"
  count  = var.collect_app_logs ? 1 : 0

  name                  = "${local.prefix}-app-logs"
  resource_group_name   = azurerm_resource_group.this.name
  location              = var.location
  cluster_id            = module.cluster.id
  daily_quota_gb        = var.app_log_daily_quota_gb
  alert_email_receivers = var.alert_email_receivers
  alert_webhook_url     = var.alert_webhook_url
  skip_query_validation = var.skip_query_validation
  tags                  = local.tags
}

# A person administers the cluster (KAT-648 §8 Q10): installs the platform, makes
# the namespace and grants the rights the units hold.
resource "azurerm_role_assignment" "cluster_admin" {
  for_each = local.cluster_admins

  scope                = module.cluster.id
  role_definition_name = "Azure Kubernetes Service RBAC Cluster Admin"
  principal_id         = each.value
}

module "identities" {
  source = "../identities"

  name_prefix         = local.prefix
  resource_group_name = azurerm_resource_group.this.name
  location            = var.location
  oidc_issuer_url     = module.cluster.oidc_issuer_url
  cluster_id          = module.cluster.id
  machine_id          = module.way_in.machine_id
  units               = local.app_units
  first_boot_open     = var.first_boot_open
  github_repository   = var.github_repository
  github_environment  = var.environment
  # Production builds nothing: it takes the images that staging ran (tcm KAT-684 T-006).
  images_for = local.public ? "" : "production"
  tags       = local.tags
}

module "registry" {
  source = "../registry"

  name                = "katachi${local.short}${random_string.suffix.result}"
  resource_group_name = azurerm_resource_group.this.name
  location            = var.location
  sku                 = var.registry_sku
  pull_principal_ids = merge(
    { kubelet = module.cluster.kubelet_object_id },
    # tcm KAT-695 T-008: it runs the image that serves the app's pages.
    { for door in module.door : "a-visitors-door" => door.principal_id },
    # tcm KAT-695 T-009: the copy, by digest, into production's own.
    { for id in module.identities.images_reader_principal_ids : "productions-release" => id },
  )
  push_principal_ids = { pipeline = module.identities.pipeline_principal_id }
  tags               = local.tags
}

# Two vaults (KAT-648 T-005): the units read the app vault, and only db-bootstrap
# reads the admin vault, which holds the database administrator's password.
module "vault_app" {
  source = "../vault"

  name                = "kat-${local.short}-app-${random_string.suffix.result}"
  resource_group_name = azurerm_resource_group.this.name
  location            = var.location
  tenant_id           = data.azurerm_client_config.current.tenant_id
  allowed_subnet_ids  = [module.network.aks_subnet_id]
  operator_ip_ranges  = var.operator_ip_ranges
  # db-bootstrap too (KAT-648 T-004): first boot makes the role database-url names.
  # Its federated credential exists only while first_boot_open, so that read does too.
  reader_principal_ids = merge(
    { for u in local.app_units : u => module.identities.unit_principal_ids[u] },
    { "db-bootstrap" = module.identities.unit_principal_ids["db-bootstrap"] },
  )
  writer_principal_ids = { operator = data.azurerm_client_config.current.object_id }
  tags                 = local.tags
}

module "vault_admin" {
  source = "../vault"

  name                 = "kat-${local.short}-adm-${random_string.suffix.result}"
  resource_group_name  = azurerm_resource_group.this.name
  location             = var.location
  tenant_id            = data.azurerm_client_config.current.tenant_id
  allowed_subnet_ids   = [module.network.aks_subnet_id]
  operator_ip_ranges   = var.operator_ip_ranges
  reader_principal_ids = { "db-bootstrap" = module.identities.unit_principal_ids["db-bootstrap"] }
  writer_principal_ids = { operator = data.azurerm_client_config.current.object_id }
  tags                 = local.tags
}

module "database" {
  source = "../database"

  name                   = "${local.prefix}-pg-${random_string.suffix.result}"
  resource_group_name    = azurerm_resource_group.this.name
  location               = var.location
  sku_name               = var.postgres_sku_name
  delegated_subnet_id    = module.network.postgres_subnet_id
  private_dns_zone_id    = module.network.postgres_private_dns_zone_id
  admin_vault_id         = module.vault_admin.id
  admin_password_version = var.postgres_admin_password_version
  tags                   = local.tags
}

module "storage" {
  source = "../storage"

  name                = "katachi${local.short}data${random_string.suffix.result}"
  resource_group_name = azurerm_resource_group.this.name
  resource_group_id   = azurerm_resource_group.this.id
  location            = var.location
  allowed_subnet_ids  = [module.network.aks_subnet_id]
  operator_ip_ranges  = var.operator_ip_ranges
  data_principal_ids  = { for u in local.storage_units : u => module.identities.unit_principal_ids[u] }
  tags                = local.tags
}

# KAT-650 T-001 — the plan's AI (tcm ARD-024 rule 1). The founder's answers to §8 on
# 2026-11-08: GPT first, gpt-6-luna, Global Standard. Keyless, and default-deny but for
# the node subnet, which reaches it by its service endpoint (modules/network).
module "foundry" {
  source = "../foundry"

  name                    = "kat-${local.short}-ai-${random_string.suffix.result}"
  resource_group_name     = azurerm_resource_group.this.name
  location                = var.location
  allowed_subnet_ids      = [module.network.aks_subnet_id]
  deployments             = { (var.ai_model) = { version = var.ai_model_version, capacity = var.ai_capacity } }
  default_model           = var.ai_model
  inference_principal_ids = { for u in local.ai_units : u => module.identities.unit_principal_ids[u] }
  tags                    = local.tags
}

module "edge" {
  source = "../edge"

  name                 = "${local.prefix}-gateway"
  resource_group_name  = azurerm_resource_group.this.name
  location             = var.location
  public               = local.public
  app_host             = var.app_host
  mcp_host             = var.mcp_host
  dns_zone_name        = var.dns_zone_name
  cluster_principal_id = module.cluster.principal_id
  tags                 = local.tags
}

# tcm KAT-688 T-002: the one way to the cluster's control address, which isn't on the internet.
# A release's part in the cluster runs there too (T-005).
module "way_in" {
  source = "../way-in"

  name_prefix           = local.prefix
  resource_group_name   = azurerm_resource_group.this.name
  resource_group_id     = azurerm_resource_group.this.id
  location              = var.location
  subnet_id             = module.network.way_in_subnet_id
  bastion_subnet_prefix = module.network.bastion_subnet_prefix
  cluster_subnet_prefix = module.network.aks_subnet_prefix
  gateway_address       = local.gateway_address
  public_gateway        = local.public
  control_address       = module.cluster.private_fqdn
  admin_object_ids      = local.way_in_admins
  github_repository     = var.github_repository
  may_run               = var.way_in_may_run
  tags                  = local.tags
}

# tcm KAT-695 T-008 (ARD-070 §8): an investor uses staging through a web app that Microsoft runs, with
# its sign-in in front, on the days that the founder names. A command makes it, and this is what it
# needs. Production has none: whoever visits it comes from the internet.
module "door" {
  source = "../door"
  count  = local.public ? 0 : 1

  name_prefix         = local.prefix
  suffix              = random_string.suffix.result
  resource_group_name = azurerm_resource_group.this.name
  resource_group_id   = azurerm_resource_group.this.id
  location            = var.location
  subnet_id           = module.network.door_subnet_id
  gateway_address     = local.gateway_address
  zone_name           = module.edge.zone_name
  zone_id             = module.edge.zone_id
  taken_away_by       = { for power in module.power : "night" => power.principal_id }
  tags                = local.tags
}

module "storage_detection" {
  source = "../storage-detection"

  environment         = var.environment
  resource_group_name = azurerm_resource_group.this.name
  location            = var.location
  storage_account_id  = module.storage.id

  create_workspace           = false
  log_analytics_workspace_id = module.logs.workspace_id
  log_retention_days         = var.log_retention_days

  enable_sas_alert      = var.enable_sas_alert
  alert_email_receivers = var.alert_email_receivers
  alert_webhook_url     = var.alert_webhook_url
  skip_query_validation = var.skip_query_validation
}

# tcm KAT-684 T-004: mail through Amazon's service, from a domain of its own. Its records
# go into the zone above when that is the mail domain, and are printed when it is not, so
# an environment whose DNS is elsewhere sends mail too.
module "mail" {
  source = "../mail"
  count  = var.mail_domain == "" ? 0 : 1

  domain              = var.mail_domain
  dkim_values         = var.mail_dkim_values
  zone_name           = module.edge.zone_name
  resource_group_name = azurerm_resource_group.this.name
  tags                = local.tags
}

# tcm KAT-695 T-002 (ARD-070 §3): the gateway's certificate is proved by a record, in a small zone
# that holds nothing else, and never by a visit.
module "acme" {
  source = "../acme"

  name_prefix         = local.prefix
  resource_group_name = azurerm_resource_group.this.name
  resource_group_id   = azurerm_resource_group.this.id
  location            = var.location
  zone_name           = var.acme_zone_name
  parent_zone_name    = module.edge.zone_name
  oidc_issuer_url     = module.cluster.oidc_issuer_url
  tags                = local.tags

  hosts = {
    app = var.app_host
    mcp = var.mcp_host
  }
}

# KAT-648 T-005: staging off on a schedule and on demand (tcm .github/workflows/
# staging-power.yml), signed in as an identity that may only read, start and stop, and remove
# a Bastion and a visitor's door (module.door gives it the right to that).
module "power" {
  source = "../power"
  count  = var.power_schedule ? 1 : 0

  name_prefix         = local.prefix
  resource_group_name = azurerm_resource_group.this.name
  resource_group_id   = azurerm_resource_group.this.id
  location            = var.location
  cluster_id          = module.cluster.id
  server_id           = module.database.id
  machine_id          = module.way_in.machine_id
  github_repository   = var.github_repository
  github_environment  = var.environment
  tags                = local.tags
}
