# What tcm needs. IaC/scripts/overlay_values.py turns these into
# tcm/k8s/overlays/<env>/environment.env, so no identifier is typed twice.

output "subscription_id" {
  value = data.azurerm_client_config.current.subscription_id
}

output "tenant_id" {
  value = data.azurerm_client_config.current.tenant_id
}

output "resource_group_name" {
  value = azurerm_resource_group.this.name
}

output "registry_login_server" {
  value = module.registry.login_server
}

# Who may pull, by name: held by each root's tests (tcm KAT-684 AC4).
output "registry_puller_names" {
  value = module.registry.puller_names
}

output "key_vault_name" {
  description = "The app vault, which the units read."
  value       = module.vault_app.name
}

output "admin_key_vault_name" {
  description = "The admin vault, which only db-bootstrap reads."
  value       = module.vault_admin.name
}

output "unit_client_ids" {
  value = module.identities.unit_client_ids
}

output "pipeline_client_id" {
  value = module.identities.pipeline_client_id
}

output "pipeline_principal_id" {
  description = "The pipeline's object id: setup.yml binds the release Role to it (KAT-648 T-005)."
  value       = module.identities.pipeline_principal_id
}

# tcm KAT-695 T-009: whom a release to production signs in as to fetch this environment's images
# (IMAGES_READER_CLIENT_ID). Null on production.
output "images_reader_client_id" {
  value = module.identities.images_reader_client_id
}

output "images_reader_principal_ids" {
  value = module.identities.images_reader_principal_ids
}

output "cluster_name" {
  value = module.cluster.name
}

output "cluster_resource_group" {
  value = azurerm_resource_group.this.name
}

output "oidc_issuer_url" {
  value = module.cluster.oidc_issuer_url
}

output "pod_cidr" {
  description = "TRUSTED_PROXY_CIDR: the gateway's pods live in this range (KAT-S9)."
  value       = module.cluster.pod_cidr
}

output "database_cidr" {
  description = "DATABASE_CIDR: the subnet that holds only the database (tcm KAT-695 T-006)."
  value       = module.network.database_cidr
}

output "gateway_ip_name" {
  value = module.edge.ip_name
}

output "gateway_ip_resource_group" {
  value = module.edge.ip_resource_group
}

output "gateway_ip_address" {
  value = module.edge.ip_address
}

# tcm KAT-695 T-001: a gateway inside the network (GATEWAY_ADDRESS, GATEWAY_SUBNET). Null where the
# gateway is on the internet, so that environment's file names neither.
output "gateway_address" {
  value = module.network.gateway_address
}

output "gateway_subnet_name" {
  value = module.network.gateway_subnet_name
}

# tcm KAT-695 T-008: a visitor's door (DOOR, DOOR_SITE). Null on production, which has none.
output "door" {
  value = one(module.door[*].name)
}

output "door_site" {
  value = one(module.door[*].site_name)
}

output "door_taken_away_by" {
  description = "Who takes it away after its last day, held by staging's tests."
  value       = one(module.door[*].taken_away_by)
}

output "dns_name_servers" {
  value = module.edge.name_servers
}

# tcm KAT-695 T-002: the certificate's proof (ACME_ZONE, CERT_MANAGER_CLIENT_ID).
output "acme_zone_name" {
  value = module.acme.zone_name
}

output "cert_manager_client_id" {
  value = module.acme.client_id
}

output "acme_records" {
  description = "What leads from our names to the certificates' zone, to read: `terraform output -raw acme_records`."
  value       = module.acme.records_to_read
}

output "app_host" {
  value = var.app_host
}

output "mcp_host" {
  value = var.mcp_host
}

output "admin_host" {
  description = "Where the operator console answers, through a tunnel (tcm KAT-679). It is on no public record."
  value       = var.admin_host
}

output "postgres_fqdn" {
  value = module.database.fqdn
}

output "postgres_max_user_connections" {
  value = module.database.max_user_connections
}

output "postgres_admin_login" {
  value = module.database.admin_login
}

output "postgres_admin_secret_name" {
  value = module.database.admin_secret_name
}

output "storage_account_name" {
  value = module.storage.name
}

output "storage_container_name" {
  value = module.storage.container_name
}

# KAT-418 T-003: the account's blob address, STORAGE_ACCOUNT_URL in tcm's environment.env.
output "storage_blob_endpoint" {
  value = module.storage.blob_endpoint
}

# KAT-650 T-001: where the backend calls the plan's AI, and the deployment it calls.
output "ai_foundry_url" {
  value = module.foundry.url
}

output "ai_model_default" {
  value = module.foundry.default_model
}

output "ai_deployment_capacity" {
  value = var.ai_capacity
}

output "log_workspace_id" {
  value = module.logs.workspace_id
}

output "query_anonymous_success" {
  value = module.storage_detection.query_anonymous_success
}

output "query_container_list" {
  value = module.storage_detection.query_container_list
}

output "query_sas_used" {
  value = module.storage_detection.query_sas_used
}

# tcm KAT-684 T-004: what the product needs to send mail; null where it can't be sent yet.
output "smtp_host" {
  value = one(module.mail[*].smtp_host)
}

output "mail_from" {
  value = one(module.mail[*].mail_from)
}

output "mail_records" {
  description = "Amazon's records for the mail domain, to read: `terraform output -raw mail_records`."
  value       = one(module.mail[*].records_to_read)
}

output "mail_written_here" {
  value = one(module.mail[*].written_here)
}

# tcm KAT-688 T-002: how a command on the Mac finds its way to the cluster (WAY_IN_*).
output "way_in_machine" {
  value = module.way_in.machine_name
}

output "way_in_network" {
  value = module.network.vnet_name
}

output "way_in_bastion" {
  value = module.way_in.bastion_name
}

output "way_in_admin_object_ids" {
  description = "Who may open the way in, held by each root's tests."
  value       = module.way_in.admin_object_ids
}

output "way_in_may_run" {
  description = "Which of GitHub's jobs run on that machine, held by each root's tests."
  value       = module.way_in.may_run
}

output "postgres_server_name" {
  value = module.database.name
}

output "power_client_id" {
  description = "What staging-power.yml signs in as; null where nothing turns the environment off."
  value       = one(module.power[*].client_id)
}
