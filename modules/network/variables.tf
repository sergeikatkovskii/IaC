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

variable "tags" {
  type    = map(string)
  default = {}
}
