# Everything tcm needs, read by IaC/scripts/overlay_values.py to write
# tcm/k8s/overlays/production/environment.env. No identifier is typed twice.

output "subscription_id" {
  value = module.katachi.subscription_id
}

output "tenant_id" {
  value = module.katachi.tenant_id
}

output "resource_group_name" {
  value = module.katachi.resource_group_name
}

output "registry_login_server" {
  value = module.katachi.registry_login_server
}

output "key_vault_name" {
  value = module.katachi.key_vault_name
}

output "admin_key_vault_name" {
  value = module.katachi.admin_key_vault_name
}

output "unit_client_ids" {
  value = module.katachi.unit_client_ids
}

output "pipeline_client_id" {
  value = module.katachi.pipeline_client_id
}

output "pipeline_principal_id" {
  description = "The pipeline's object id: setup.yml binds the release Role to it (KAT-648 T-005)."
  value       = module.katachi.pipeline_principal_id
}

# tcm KAT-695 T-009: IMAGES_READER_CLIENT_ID in tcm's environment.env. Null on production.
output "images_reader_client_id" {
  description = "Whom a release to production signs in as, here, to fetch the images that staging ran."
  value       = module.katachi.images_reader_client_id
}

output "cluster_name" {
  value = module.katachi.cluster_name
}

output "cluster_resource_group" {
  value = module.katachi.cluster_resource_group
}

output "oidc_issuer_url" {
  value = module.katachi.oidc_issuer_url
}

output "pod_cidr" {
  value = module.katachi.pod_cidr
}

output "database_cidr" {
  value = module.katachi.database_cidr
}

output "gateway_ip_name" {
  value = module.katachi.gateway_ip_name
}

output "gateway_ip_resource_group" {
  value = module.katachi.gateway_ip_resource_group
}

output "gateway_ip_address" {
  value = module.katachi.gateway_ip_address
}

output "gateway_address" {
  description = "Where the gateway answers inside the network (tcm KAT-695). Null where it is on the internet."
  value       = module.katachi.gateway_address
}

output "gateway_subnet_name" {
  description = "The part of the network that address is in. Null with it."
  value       = module.katachi.gateway_subnet_name
}

# tcm KAT-695 T-008: DOOR and DOOR_SITE in tcm's environment.env. Null on production, which has none.
output "door" {
  description = "A visitor's door: the group it is made in, its identity, and its part of the network, by one name."
  value       = module.katachi.door
}

output "door_site" {
  description = "What its web app is called while there is one."
  value       = module.katachi.door_site
}

output "dns_name_servers" {
  value = module.katachi.dns_name_servers
}

# tcm KAT-695 T-002: ACME_ZONE and CERT_MANAGER_CLIENT_ID in tcm's environment.env.
output "acme_zone_name" {
  value = module.katachi.acme_zone_name
}

output "cert_manager_client_id" {
  value = module.katachi.cert_manager_client_id
}

output "acme_records" {
  description = "What leads from our names to the certificates' zone, to read: `terraform output -raw acme_records`."
  value       = module.katachi.acme_records
}

output "app_host" {
  value = module.katachi.app_host
}

output "mcp_host" {
  value = module.katachi.mcp_host
}

output "admin_host" {
  value = module.katachi.admin_host
}

output "postgres_fqdn" {
  value = module.katachi.postgres_fqdn
}

output "postgres_max_user_connections" {
  value = module.katachi.postgres_max_user_connections
}

output "postgres_admin_login" {
  value = module.katachi.postgres_admin_login
}

output "postgres_admin_secret_name" {
  value = module.katachi.postgres_admin_secret_name
}

output "storage_account_name" {
  value = module.katachi.storage_account_name
}

output "storage_container_name" {
  value = module.katachi.storage_container_name
}

output "storage_blob_endpoint" {
  value = module.katachi.storage_blob_endpoint
}

# KAT-650 T-001: AI_FOUNDRY_URL and AI_MODEL_DEFAULT in tcm's environment.env.
output "ai_foundry_url" {
  value = module.katachi.ai_foundry_url
}

output "ai_model_default" {
  value = module.katachi.ai_model_default
}

output "ai_deployment_capacity" {
  value = module.katachi.ai_deployment_capacity
}

output "log_workspace_id" {
  value = module.katachi.log_workspace_id
}

output "query_anonymous_success" {
  value = module.katachi.query_anonymous_success
}

output "query_container_list" {
  value = module.katachi.query_container_list
}

output "query_sas_used" {
  value = module.katachi.query_sas_used
}

output "smtp_host" {
  value = module.katachi.smtp_host
}

output "mail_from" {
  value = module.katachi.mail_from
}

output "mail_records" {
  description = "Amazon's records for the mail domain, to read: `terraform output -raw mail_records`."
  value       = module.katachi.mail_records
}

# tcm KAT-688 T-002: WAY_IN_MACHINE, WAY_IN_NETWORK and WAY_IN_BASTION in tcm's environment.env.
output "way_in_machine" {
  value = module.katachi.way_in_machine
}

output "way_in_network" {
  value = module.katachi.way_in_network
}

output "way_in_bastion" {
  value = module.katachi.way_in_bastion
}

output "way_in_admin_object_ids" {
  description = "Who may open the way to the cluster."
  value       = module.katachi.way_in_admin_object_ids
}

output "postgres_server_name" {
  value = module.katachi.postgres_server_name
}

output "power_client_id" {
  value = module.katachi.power_client_id
}
