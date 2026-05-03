variable "name_prefix" {
  description = "Prefix for resource names."
  type        = string
}

variable "resource_group_id" {
  description = "Resource group ID to scope assignments to."
  type        = string
}

variable "location" {
  description = "Azure region — required for managed-identity assignments (DeployIfNotExists policies)."
  type        = string
}

variable "log_analytics_id" {
  description = "Log Analytics workspace ID — used as a parameter for any DINE policies that target diagnostic settings."
  type        = string
}

variable "tags" {
  description = "Tags applied to every resource."
  type        = map(string)
  default     = {}
}
