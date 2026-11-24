variable "name" {
  type        = string
  description = "The app logs' own workspace."
}

variable "resource_group_name" {
  type = string
}

variable "location" {
  type = string
}

variable "cluster_id" {
  type        = string
  description = "The cluster whose containers' standard output is collected."
}

variable "namespaces" {
  type        = list(string)
  description = <<-EOT
    The namespaces whose containers' standard output is collected: the product's
    own. Not the gateway's, whose Envoy writes a line for every request, and not
    the platform's (cert-manager, kube-system), which are not ours to read daily.
  EOT
  default     = ["tcm-system"]

  validation {
    condition     = length(var.namespaces) > 0
    error_message = "Name at least one namespace: an empty list would collect every namespace's logs."
  }
}

variable "daily_quota_gb" {
  type        = number
  description = <<-EOT
    Collection stops for the day at this many GB, in this workspace only — never
    the one that holds the cluster's audit log and the storage alerts. The app
    writes a line only for a request that failed, was slow or changed something,
    and a repeated message once a minute (tcm KAT-661 T-002): tens of MB a day at
    1,000 people online. At the Basic plan's 0.615 USD per GB (centralus, the
    public price list, 2026-11-24), 0.5 GB a day is at most about 9.35 USD a month.
  EOT
  default     = 0.5

  validation {
    condition     = var.daily_quota_gb > 0
    error_message = "daily_quota_gb must be a positive cap; -1 (no cap) is refused."
  }
}

variable "alert_email_receivers" {
  type        = map(string)
  description = "name => email address. Told when the app logs stop for the day."
  default     = {}
}

variable "alert_webhook_url" {
  type        = string
  description = "Support-channel webhook. Real value belongs in the secret store, never in a committed tfvars."
  default     = ""
  sensitive   = true
}

variable "skip_query_validation" {
  type        = bool
  description = <<-EOT
    Azure checks an alert rule's query against the workspace's tables when the rule
    is created, and a new workspace has none of the app's rows yet. As the storage
    alerts do (modules/storage-detection), a first apply skips the check.
  EOT
  default     = true
}

variable "tags" {
  type    = map(string)
  default = {}
}
