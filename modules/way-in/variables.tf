variable "name_prefix" {
  type = string
}

variable "resource_group_name" {
  type = string
}

variable "resource_group_id" {
  type        = string
  description = "The environment's group: a Bastion has to be in the same one as its network."
}

variable "location" {
  type = string
}

variable "subnet_id" {
  type        = string
  description = "The machine's subnet. Its rules are bound to it, so nothing else goes in there."
}

variable "bastion_subnet_prefix" {
  type        = string
  description = "Where Azure's Bastion is: the only place the machine takes a connection from."
}

variable "cluster_subnet_prefix" {
  type        = string
  description = "Where the cluster's control address is."
}

variable "gateway_address" {
  type        = string
  description = "Where our own gateway answers. A release asks whether it leads from plain HTTP to HTTPS (tcm's deploy/edge_checks.sh)."
}

variable "public_gateway" {
  type        = bool
  description = "False where the gateway has no public address. Then a connection through the machine may lead to it too, or nobody could open the app (tcm KAT-695)."
}

variable "control_address" {
  type        = string
  description = "The cluster's private name. A connection through the machine leads there."

  validation {
    condition     = can(regex("^[a-z0-9.-]+\\.privatelink\\.[a-z0-9]+\\.azmk8s\\.io$", var.control_address))
    error_message = "control_address is the cluster's private name (…privatelink.<region>.azmk8s.io). A public one would lead back out of the network."
  }
}

variable "admin_object_ids" {
  type        = list(string)
  description = "Who may sign in: they are this machine's administrators, and each opens the way to where it leads."

  validation {
    condition     = length(var.admin_object_ids) > 0
    error_message = "Somebody has to be able to sign in, or there is no way to the cluster at all."
  }
}

variable "github_repository" {
  type        = string
  description = "The repository whose releases run here, as owner/name."

  validation {
    condition     = can(regex("^[A-Za-z0-9-]+/[A-Za-z0-9._-]+$", var.github_repository))
    error_message = "github_repository is owner/name, as in its address after github.com/."
  }
}

variable "may_run" {
  type        = list(string)
  description = "The workflows whose jobs run here, each with the branch it has to come from: `deploy.yml@refs/heads/main`. A star for the branch is any branch."

  validation {
    condition     = length(var.may_run) > 0
    error_message = "A machine that takes no release leaves no way to make one."
  }

  validation {
    condition     = alltrue([for one in var.may_run : can(regex("^[A-Za-z0-9._-]+\\.yml@refs/heads/([A-Za-z0-9._/-]+|\\*)$", one))])
    error_message = "Each is a workflow's file and a branch: deploy.yml@refs/heads/main, or deploy.yml@refs/heads/* for any."
  }
}

variable "tags" {
  type    = map(string)
  default = {}
}
