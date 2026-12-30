variable "name_prefix" {
  type = string
}

variable "resource_group_name" {
  type = string
}

variable "location" {
  type = string
}

variable "oidc_issuer_url" {
  type        = string
  description = "The cluster's OIDC issuer, which signs each service account's token."
}

variable "cluster_id" {
  type = string
}

variable "machine_id" {
  type        = string
  description = "The machine inside the network that a release's last part runs on (tcm KAT-688)."
}

variable "namespace" {
  type    = string
  default = "tcm-system"
}

variable "units" {
  type        = list(string)
  description = "The units that read the vault, each as its own service account. migrate and redis since KAT-648 T-003: the migration Job and Redis read their secrets through the CSI driver as themselves. Not the MCP host since KAT-654 T-008: a relay that holds nothing has no identity."
  default     = ["backend", "worker", "scheduler", "migrate", "redis"]
}

variable "first_boot_open" {
  type        = bool
  description = <<-EOT
    True only while first boot runs. Anything that can start a pod in the namespace
    can start it as any ServiceAccount there, and db-bootstrap's identity reads the
    database administrator's password. Its sign-in therefore exists only while this
    is true (KAT-648 §8 Q10).
  EOT
  default     = false
}

variable "github_repository" {
  type    = string
  default = "sergeikatkovskii/tcm"
}

variable "github_environment" {
  type        = string
  description = "The GitHub environment whose jobs sign in as the pipeline. A person starts them (KAT-648 §8 Q12), and only the branch main may use it."

  validation {
    condition     = contains(["staging", "production"], var.github_environment)
    error_message = "github_environment must be staging or production."
  }
}

variable "images_for" {
  type        = string
  description = "The other GitHub environment whose jobs may fetch this one's images, or none (tcm KAT-695 T-009)."
  default     = ""

  validation {
    condition     = var.images_for == "" || (var.images_for == "production" && var.github_environment == "staging")
    error_message = "Production takes the images that staging ran, and nobody takes production's."
  }
}

variable "tags" {
  type    = map(string)
  default = {}
}
