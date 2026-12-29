# Production values. Committed on purpose: names, regions and sizes, not secrets.
# alert_webhook_url is passed as TF_VAR_alert_webhook_url.
#
# ⚠ Production is the founder's call once he has seen staging (KAT-648 §2). Every
# REPLACE is refused by `terraform plan`, and the sizes below are staging's until
# the production cutover decides them.

subscription_id     = "REPLACE-WITH-SUBSCRIPTION-GUID"
subscription_name   = "AZ1-TCM"
location            = "centralus"
resource_group_name = "katachi-production"

app_host      = "REPLACE-production-app-host"
mcp_host      = "REPLACE-production-mcp-host"
admin_host    = "REPLACE-production-admin-host"
dns_zone_name = ""

# tcm KAT-695 T-002 (ARD-070): a record proves the certificate, in a small zone that holds nothing
# else: acme. and the domain the addresses above are in. That domain's DNS is at GoDaddy, so
# `terraform output -raw acme_records` prints the six records to type there.
acme_zone_name = "REPLACE-acme.the-products-domain"

# tcm KAT-684 T-004: mail comes from donotreply@katachi.io, through Amazon's service (SES,
# Ohio): the founder's two answers of 2026-12-25. katachi.io is kept at GoDaddy, so no record
# is written: `terraform output -raw mail_records` prints them to type there. Amazon shows
# three CNAME records once the domain is made there: type their values here, all three (tcm
# docs/runbooks/mail.md). They are public, as any DNS record is.
mail_domain      = "katachi.io"
mail_dkim_values = []

operator_ip_ranges = ["REPLACE"]

first_boot_open = false

# The founder's shape (2026-11-07): B1ms, whose 35 user connections production's
# overlay sizes its pools for (tcm k8s/overlays/production); B2s (414) when load asks.
postgres_sku_name = "B_Standard_B1ms"

# The founder's shape (2026-11-07, "two reserved node"): two nodes, which he reserves for
# a year in the portal, and no third the reservation would not cover. Standard_E2as_v5
# since 2026-12-09, his choice too (tcm KAT-671 T-008: the malware scanner's signatures
# had no room on a D2as_v5): 48.67 USD a node a month reserved, against 93.44. The minor
# staging and the pipeline run.
kubernetes_version = "1.35"
cluster_sku_tier   = "Free"
node_vm_size       = "Standard_E2as_v5"
node_min_count     = 2
node_max_count     = 2

# 90 rather than staging's 30: an incident here is the one investigated weeks later.
log_retention_days = 90
# Ingestion stops for the day at 0.3 GB: at most about 25 USD a month.
log_daily_quota_gb = 0.3

# tcm KAT-661 T-004: the app's own logs — what the product's containers write to
# standard output — in a workspace of their own, on the Basic plan (0.615 USD per GB
# in centralus, 2026-11-24), with a daily cap of their own, so they can never stop the
# audit log above. Off: the founder's apply turns it on (docs/runbooks/app-logs.md in
# tcm). A cap of 0.5 GB a day is at most about 9.35 USD a month; the app writes tens of MB a day at 1,000
# people online.
collect_app_logs       = false
app_log_daily_quota_gb = 0.5

enable_sas_alert = true

alert_email_receivers = {
  oncall = "sergei.katkovskii@gmail.com"
}

skip_query_validation = true

# KAT-650 T-001: the plan's AI, gpt-6-luna on Global Standard (the founder's
# answers, 2026-11-08), at 250 thousand tokens a minute: the subscription's whole
# Tier 1 pool for gpt-6-luna.
# Microsoft's quota tier decides whether it can be deployed at all; the runbook
# reads it first (docs/runbooks/staging.md in tcm).
ai_capacity = 250
