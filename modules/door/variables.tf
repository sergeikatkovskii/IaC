variable "name_prefix" {
  type        = string
  description = "e.g. katachi-staging."
}

variable "suffix" {
  type        = string
  description = "What makes a name one that nobody else has. A web app's is taken once in all of Azure."
}

variable "resource_group_name" {
  type        = string
  description = "The environment's group, where its network is. The door has a group of its own, made here."
}

variable "resource_group_id" {
  type        = string
  description = "The same group, where the right over the name can be given."
}

variable "location" {
  type = string
}

variable "subnet_id" {
  type        = string
  description = "The part of the network that is lent to the web app (modules/network)."
}

variable "gateway_address" {
  type        = string
  description = "Where the environment's gateway answers, inside the network."
}

variable "zone_name" {
  type        = string
  description = "The zone served here that has the app's name in it (modules/edge). Empty where the DNS is kept elsewhere: then there is no right to give on it, and the command makes no door."
}

variable "zone_id" {
  type        = string
  description = "The same zone. Null where there is none."
}

variable "taken_away_by" {
  type        = map(string)
  description = "name => the object id of whoever puts this environment to sleep. Empty where nothing does."
}

variable "tags" {
  type    = map(string)
  default = {}
}
