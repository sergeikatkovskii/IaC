# One environment's values. envs/staging and envs/production set these from their
# own terraform.tfvars; nothing else about the two differs.

variable "environment" {
  type        = string
  description = "KAT-S10's ENVIRONMENT: a development cluster is staging."

  validation {
    condition     = contains(["staging", "production"], var.environment)
    error_message = "environment must be staging or production (KAT-S10)."
  }
}

variable "subscription_name" {
  type        = string
  description = "The subscription this environment lives in, by its name (KAT-648 §8 Q1: staging AZ2-NonProd, production AZ1-TCM, as Azure names them). Nothing is planned in any other."
}

variable "location" {
  type        = string
  description = "Azure region (KAT-648 §8 Q1; centralus recommended)."
  default     = "centralus"
}

variable "resource_group_name" {
  type = string
}

variable "app_host" {
  type        = string
  description = "The product's address (KAT-648 §8 Q2)."

  validation {
    condition     = !can(regex("(^|[/_.-])REPLACE([/_.-]|$)", var.app_host))
    error_message = "app_host is still a placeholder: the address is the founder's answer to KAT-648 §8 Q2."
  }
}

variable "mcp_host" {
  type        = string
  description = "The MCP host's address (KAT-648 §8 Q2)."

  validation {
    condition     = !can(regex("(^|[/_.-])REPLACE([/_.-]|$)", var.mcp_host))
    error_message = "mcp_host is still a placeholder: the address is the founder's answer to KAT-648 §8 Q2."
  }
}

variable "admin_host" {
  type        = string
  description = "The operator console's name (KAT-648 §8 Q2). No DNS record, public listener or public certificate names it (tcm KAT-679, ARD-067): it reaches environment.env as ADMIN_HOST and nothing else."

  validation {
    condition     = !can(regex("(^|[/_.-])REPLACE([/_.-]|$)", var.admin_host))
    error_message = "admin_host is still a placeholder: the address is the founder's answer to KAT-648 §8 Q2."
  }

  validation {
    condition     = !contains([lower(var.app_host), lower(var.mcp_host)], lower(var.admin_host))
    error_message = "admin_host must be a name of its own: the app's and the MCP host are public, and the operator console is not."
  }
}

variable "dns_zone_name" {
  type        = string
  description = "A zone this subscription serves, or empty when DNS is managed elsewhere."
  default     = ""
}

# tcm KAT-695 T-002 (ARD-070 §3).
variable "acme_zone_name" {
  type        = string
  description = "The small zone that proves the gateway's certificate, one step below the hosts' domain, e.g. acme.staging.katachi.io. It holds nothing else (modules/acme)."
}

# tcm KAT-684 T-004 (the founder, 2026-12-25): Amazon's service sends the mail.
variable "mail_domain" {
  type        = string
  description = "The domain mail comes from, wherever its DNS is kept. Empty makes no mail, and then first boot makes no operator: it mails each one their link."
  default     = ""
}

variable "mail_dkim_values" {
  type        = list(string)
  description = "The values of the three CNAME records Amazon shows for mail_domain, or none while it doesn't know the domain yet (modules/mail)."
  default     = []
}

variable "operator_ip_ranges" {
  type        = list(string)
  description = "Addresses a person writes the vault's values and runs Terraform from."

  validation {
    condition     = alltrue([for r in var.operator_ip_ranges : !can(regex("REPLACE", upper(r)))])
    error_message = "operator_ip_ranges still holds a REPLACE placeholder."
  }
}

variable "first_boot_open" {
  type        = bool
  description = "True only while first boot runs; db-bootstrap can sign in only then (KAT-648 §8 Q10)."
  default     = false
}

variable "postgres_sku_name" {
  type        = string
  description = "KAT-648 §8 Q3: at least B2s, because B1ms's 35 user connections cannot hold the pools."
  default     = "B_Standard_B2s"
}

variable "postgres_admin_password_version" {
  type        = number
  description = "Raise by one to rotate the database administrator's password."
  default     = 1
}

variable "cluster_sku_tier" {
  type    = string
  default = "Free"
}

variable "kubernetes_version" {
  type        = string
  description = "The Kubernetes minor (\"1.35\"), or null for AKS's default. The patch channel keeps it current; a minor moves with minikube's profile and the pipeline's kubectl (KAT-648 T-005)."
  default     = null
}

variable "node_vm_size" {
  type    = string
  default = "Standard_E2as_v5"
}

variable "node_min_count" {
  type    = number
  default = 2

  # Production keeps two, so a node's upgrade or failure does not take it down.
  # Staging may start on one: the founder's early shape (KAT-648 T-005, 2026-11-07).
  validation {
    condition     = var.node_min_count >= (var.environment == "production" ? 2 : 1)
    error_message = "Production runs on two nodes at least, so a node's upgrade or failure does not take the product down."
  }
}

variable "node_max_count" {
  type    = number
  default = 3
}

variable "cluster_admin_object_ids" {
  type        = list(string)
  description = "Who administers the cluster: runs the platform playbook and grants rights. Empty: whoever runs the apply."
  default     = []
}

variable "way_in_admin_object_ids" {
  type        = list(string)
  description = "Who may sign in to the machine that leads to the cluster's control address, and so open the operator console (tcm KAT-688). Empty: whoever runs the apply. A name here is the founder's call."
  default     = []
}

variable "way_in_may_run" {
  type        = list(string)
  description = "Which workflows of the repository run their part in the cluster on that machine, and from which branch: `deploy.yml@refs/heads/*`. A star for the branch is any branch."
}

variable "registry_sku" {
  type    = string
  default = "Basic"
}

variable "github_repository" {
  type    = string
  default = "sergeikatkovskii/tcm"
}

variable "log_retention_days" {
  type    = number
  default = 30
}

variable "log_daily_quota_gb" {
  type    = number
  default = 1
}

# ── the app's own logs (tcm KAT-661 T-004) ─────────────────────────────────────

variable "collect_app_logs" {
  type        = bool
  description = <<-EOT
    Collect what the product's containers write to standard output, into a
    workspace of its own with a cap of its own (modules/app-logs), so app logs can
    never switch off the audit log. Off until the founder turns it on: with it off
    the cluster runs no monitoring add-on and nothing here is billed.
  EOT
  default     = false
}

variable "app_log_daily_quota_gb" {
  type        = number
  description = "The app logs' own daily cap, in GB. At the Basic plan's 0.615 USD per GB (centralus, 2026-11-24), each 0.1 GB a day is at most about 1.87 USD a month."
  default     = 0.5
}

# ── storage-detection (KAT-417), unchanged in meaning ─────────────────────────

variable "enable_sas_alert" {
  type    = bool
  default = true
}

variable "alert_email_receivers" {
  type        = map(string)
  description = "name => email address."
  default     = {}
}

variable "alert_webhook_url" {
  type        = string
  description = "Support-channel webhook. Pass via TF_VAR_alert_webhook_url, never a committed file."
  default     = ""
  sensitive   = true
}

variable "skip_query_validation" {
  type    = bool
  default = true
}

variable "tags" {
  type    = map(string)
  default = {}
}

# tcm KAT-684 T-006: production builds nothing. Its pipeline copies the images staging ran,
# so it may pull from staging's registry, its one right there. The id is production's own
# output pipeline_principal_id: production is applied first, and then staging once more.
variable "registry_reader_principal_ids" {
  type        = map(string)
  description = "name => object id of an identity outside this environment that may pull its images. Staging's holds production's pipeline; production's stays empty. Given in staging.local.tfvars, never committed."
  default     = {}

  validation {
    condition     = length(var.registry_reader_principal_ids) == 0 || var.environment == "staging"
    error_message = "Nobody outside production reads production's registry."
  }

  validation {
    condition     = length(setintersection(keys(var.registry_reader_principal_ids), ["kubelet", "a-visitors-door"])) == 0
    error_message = "kubelet and a-visitors-door are this environment's own names in the list of who may pull: give the reader another."
  }

  validation {
    condition     = alltrue([for id in values(var.registry_reader_principal_ids) : can(regex("^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$", id))])
    error_message = "A reader is named by its object id: production's output pipeline_principal_id."
  }
}

variable "power_schedule" {
  type        = bool
  description = "KAT-648 T-005: staging is turned off on a schedule and on demand, by a sign-in that may only read, start and stop its cluster, database and way in, and remove a Bastion (modules/power). Never production."
  default     = false

  validation {
    condition     = !var.power_schedule || var.environment == "staging"
    error_message = "Only staging is turned off by a job nobody approves; production stays up."
  }
}

# KAT-650 T-001: the plan's AI. The model is the founder's choice (§8 Q2, 2026-11-08), and
# nothing in the product chooses one (FR1). The capacity is each environment's.
variable "ai_model" {
  type        = string
  description = "The model the plan's AI runs on; its deployment is named after it."
  default     = "gpt-6-luna"
}

variable "ai_model_version" {
  type        = string
  description = "The model's pinned version (Microsoft Learn: gpt-6-luna 2026-09-22, Global Standard in centralus)."
  default     = "2026-09-22"
}

variable "ai_capacity" {
  type        = number
  description = "The deployment's capacity in thousands of tokens a minute, drawn from the subscription's quota for the model (KAT-650 FR10). It costs nothing."

  validation {
    condition     = var.ai_capacity >= 1 && floor(var.ai_capacity) == var.ai_capacity
    error_message = "ai_capacity is a whole number of thousands of tokens a minute, at least 1."
  }
}
