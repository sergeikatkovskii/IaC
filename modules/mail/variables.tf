variable "domain" {
  type        = string
  description = "The domain mail comes from: staging's own zone, and katachi.io for production (tcm KAT-684 §8 Q1)."
}

variable "region" {
  type        = string
  description = "Amazon's region that sends the mail: Ohio, the nearest to the cluster. Each region has its own sender, password and permission to send."
  default     = "us-east-2"
}

variable "dkim_values" {
  type        = list(string)
  description = "The values of the three CNAME records Amazon shows for the domain, or none while it doesn't know the domain yet. Public: anybody can read them in the DNS."
  default     = []

  validation {
    condition     = contains([0, 3], length(var.dkim_values)) && length(distinct(var.dkim_values)) == length(var.dkim_values)
    error_message = "Amazon gives three different values: type all three, or none while the domain isn't made there."
  }

  validation {
    condition     = alltrue([for v in var.dkim_values : can(regex("^[a-z0-9]+\\.([a-z0-9-]+\\.)+amazonses\\.com$", v))])
    error_message = "Type each record's value, which ends in amazonses.com, and not its name, which holds _domainkey."
  }
}

variable "zone_name" {
  type        = string
  description = "The DNS zone served here, or empty (modules/edge's zone_name). The records are written only when it is the mail domain itself."
  default     = ""
}

variable "resource_group_name" {
  type        = string
  description = "The zone's resource group."
}

variable "sender" {
  type        = string
  description = "The one sender's name, before the @. Amazon's user may send as nobody else (tcm docs/runbooks/mail.md)."
  default     = "donotreply"
}

variable "tags" {
  type    = map(string)
  default = {}
}
