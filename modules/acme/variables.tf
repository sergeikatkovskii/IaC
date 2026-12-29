variable "name_prefix" {
  type        = string
  description = "e.g. katachi-staging."
}

variable "resource_group_name" {
  type        = string
  description = "The environment's group, which the issuer of certificates names (CLUSTER_RESOURCE_GROUP)."
}

variable "resource_group_id" {
  type        = string
  description = "The same group, where the role can be given."
}

variable "location" {
  type = string
}

variable "zone_name" {
  type        = string
  description = "The small zone, one step below the domain of the hosts: acme.staging.katachi.io. It holds nothing but proofs."

  validation {
    condition     = can(regex("^([a-z0-9]([a-z0-9-]*[a-z0-9])?\\.){2,}[a-z]{2,}$", var.zone_name))
    error_message = "The certificates' zone is a name such as acme.staging.katachi.io, in small letters. A REPLACE is still a placeholder: it follows from the addresses, the founder's answer to KAT-648 §8 Q2."
  }
}

variable "parent_zone_name" {
  type        = string
  description = "The zone this subscription serves (modules/edge's zone_name), or empty. The records are written only when it is the one above zone_name."
  default     = ""
}

variable "hosts" {
  type        = map(string)
  description = "The names on the public certificate. Each key is that name's own place in the small zone."

  validation {
    condition = alltrue([for host in values(var.hosts) :
      endswith(".${host}", ".${join(".", slice(split(".", var.zone_name), 1, length(split(".", var.zone_name))))}")
    ])
    error_message = "Each host has to be in the domain right above the certificates' zone: that is where the record that leads to its proof is written."
  }

  validation {
    condition     = !anytrue([for host in values(var.hosts) : endswith(".${host}", ".${var.zone_name}")])
    error_message = "The certificates' zone may hold no name of ours: whoever writes proofs into it could take that name."
  }
}

variable "oidc_issuer_url" {
  type        = string
  description = "The cluster whose cert-manager may sign in (modules/cluster)."
}

variable "tags" {
  type    = map(string)
  default = {}
}
