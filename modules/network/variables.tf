variable "name_prefix" {
  type        = string
  description = "Prefix for every name in this module, such as katachi-staging."
}

variable "resource_group_name" {
  type        = string
  description = "Resource group the network lives in."
}

variable "location" {
  type        = string
  description = "Azure region."
}

variable "address_space" {
  type        = list(string)
  description = "The virtual network. It must not overlap the cluster's pod or service ranges."
  default     = ["10.40.0.0/16"]
}

variable "aks_subnet_prefix" {
  type        = string
  description = "The nodes' subnet. With Azure CNI overlay only nodes take addresses here; pods take theirs from the pod range."
  default     = "10.40.0.0/22"
}

variable "postgres_subnet_prefix" {
  type        = string
  description = "The database's subnet, delegated to PostgreSQL Flexible Server."
  default     = "10.40.8.0/24"
}

variable "bastion_subnet_prefix" {
  type        = string
  description = "Azure's Bastion, while there is one (tcm KAT-688). /26 is the smallest Azure takes."
  default     = "10.40.9.0/26"
}

variable "way_in_subnet_prefix" {
  type        = string
  description = "The one machine that Bastion leads to (tcm KAT-688)."
  default     = "10.40.9.64/28"
}

# No default: an environment says which it is, or it isn't planned (tcm KAT-695).
variable "public_gateway" {
  type        = bool
  description = "Whether the gateway answers on the internet. Where it doesn't, it gets a subnet of its own here."
}

variable "public_address" {
  type        = string
  description = "The public gateway's address (modules/edge). The internet reaches this one, and no other (tcm KAT-695). Empty where the gateway is private."
  default     = ""

  validation {
    condition     = !var.public_gateway || var.public_address != ""
    error_message = "A public gateway has an address, and the rule that lets the internet in names it."
  }
}

variable "pod_cidr" {
  type        = string
  description = "The pods' own range, which is no part of this network (modules/cluster). A packet between two pods keeps it, so the rules name it."
}

variable "gateway_subnet_prefix" {
  type        = string
  description = "The private gateway's subnet (tcm KAT-695). Its address is the first that Azure lets anybody use, the fourth of the range."
  default     = "10.40.9.80/28"
}

variable "door_subnet_prefix" {
  type        = string
  description = "What a visitor's door is lent of this network, where the gateway is private (tcm KAT-695 T-008). /28 is the smallest a web app takes."
  default     = "10.40.9.96/28"
}

variable "tags" {
  type    = map(string)
  default = {}
}
