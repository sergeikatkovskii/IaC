# Staging values. Committed on purpose: names, regions and sizes, not secrets. The
# one secret here, alert_webhook_url, is passed as TF_VAR_alert_webhook_url.
#
# ⚠ This repository is PUBLIC. Two values are never committed, and stay REPLACE here,
# refused by `terraform plan` until they are given: they come from
# envs/staging/staging.local.tfvars, which .gitignore keeps on the founder's machine
# (docs/runbooks/staging.md in tcm writes it):
#   subscription_id      read from Azure by the subscription's name (AZ2-NonProd, as
#                        Azure names it; az's cache may say AZ2), never typed;
#                        subscription_name below is checked against it
#   operator_ip_ranges   the address he runs Terraform and writes the vault's values from,
#                        as a bare IP: Azure Storage refuses a /31 or /32 range
#
# KAT-648 §8 Q2, answered 2026-11-06: staging.katachi.io and mcp.staging.katachi.io, in a
# zone of their own, staging.katachi.io, which the founder delegates from GoDaddy once,
# with four NS records, after the first apply (terraform output dns_name_servers).
# admin.staging.katachi.io is the operator console's name, and no record names it: the
# console has no public address, and is opened through a tunnel (tcm KAT-679, ARD-067).
# ansible/inventories/staging holds the same three.

subscription_id     = "REPLACE-WITH-SUBSCRIPTION-GUID"
subscription_name   = "AZ2-NonProd"
location            = "centralus"
resource_group_name = "katachi-staging"

app_host      = "staging.katachi.io"
mcp_host      = "mcp.staging.katachi.io"
admin_host    = "admin.staging.katachi.io"
dns_zone_name = "staging.katachi.io"

# tcm KAT-695 T-002 (ARD-070): Let's Encrypt can't visit staging, so a record proves the
# certificate, in this small zone. Terraform writes what leads to it into the zone above.
acme_zone_name = "acme.staging.katachi.io"

# tcm KAT-684 T-004: Amazon's service (SES, Ohio) sends the mail, the founder's decision of
# 2026-12-25, from donotreply@ this domain. It is the zone above, so Terraform writes the
# records. Amazon shows three CNAME records once the domain is made there: type their
# values here, all three (tcm docs/runbooks/mail.md). They are public, as any DNS record is.
# Without them nothing can be sent, and first boot makes no operator.
mail_domain      = "staging.katachi.io"
mail_dkim_values = []

operator_ip_ranges = ["REPLACE"]

# True only while first boot runs, then false and applied again (KAT-648 §8 Q10).
first_boot_open = false

# KAT-648 §8 Q3, Azure's managed PostgreSQL 15. B1ms at the founder's early shape
# (2026-11-07): its 35 user connections hold staging's pools, which its overlay sizes
# for them (tcm k8s/overlays/staging); B2s (414) when customers come.
postgres_sku_name = "B_Standard_B1ms"

# The minor that the practice runs proved the manifests on (1.37.4, tcm
# backend/scripts/kat695_closed_staging_pass.py) and the pipeline's kubectl matches; AKS
# keeps the patch current (KAT-648 T-005). Azure supports 1.37 until October 2027.
kubernetes_version = "1.37"
cluster_sku_tier   = "Free"
# The founder's early shape (2026-11-07): one node, which staging's overlay is sized to
# fit; two or three when customers come. An E2as_v5 since 2026-12-09, his choice too (tcm
# KAT-671 T-008): the malware scanner holds about 1.1 GiB of signatures, and a D2as_v5
# had no room for them.
node_vm_size   = "Standard_E2as_v5"
node_min_count = 1
node_max_count = 1

log_retention_days = 30
# The early shape: ingestion stops for the day at 0.2 GB, at most about 17 USD a month.
# The cluster sends only its audit log's changes, so a quiet staging stays well under.
log_daily_quota_gb = 0.2

# tcm KAT-661 T-004: the app's own logs — what the product's containers write to
# standard output — in a workspace of their own, on the Basic plan (0.615 USD per GB
# in centralus, 2026-11-24), with a daily cap of their own, so they can never stop the
# audit log above. Off: the founder's apply turns it on (docs/runbooks/app-logs.md in
# tcm). A cap of 0.1 GB a day is at most about 1.87 USD a month; the app writes tens of MB a day at 1,000
# people online.
collect_app_logs       = false
app_log_daily_quota_gb = 0.1

# KAT-417's alerts, unchanged.
enable_sas_alert = true

alert_email_receivers = {
  oncall = "sergei.katkovskii@gmail.com"
}

skip_query_validation = true

# KAT-648 T-005: staging is turned off on a schedule and on demand (the founder,
# 2026-11-07): tcm's staging-power.yml, signed in as modules/power's identity.
power_schedule = true

# KAT-650 T-001: the plan's AI, gpt-6-luna on Global Standard (the founder's
# answers, 2026-11-08), at 50 thousand tokens a minute: a few calls a minute,
# enough to test on.
# Microsoft's quota tier decides whether it can be deployed at all; the runbook
# reads it first (docs/runbooks/staging.md in tcm).
ai_capacity = 50
