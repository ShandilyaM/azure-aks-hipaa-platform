variable "name_prefix" {
  description = "Prefix for resource names."
  type        = string
}

variable "resource_group_name" {
  description = "Resource group to create resources in."
  type        = string
}

variable "location" {
  description = "Azure region."
  type        = string
}

variable "tenant_id" {
  description = "Azure AD tenant ID."
  type        = string
}

variable "current_object_id" {
  description = "Object ID of the principal running Terraform — granted secrets/keys officer roles for bootstrap."
  type        = string
}

variable "private_endpoint_subnet" {
  description = "Subnet ID for the Key Vault private endpoint."
  type        = string
}

variable "log_analytics_workspace" {
  description = "Log Analytics workspace ID for diagnostic settings."
  type        = string
}

variable "tags" {
  description = "Tags applied to every resource."
  type        = map(string)
  default     = {}
}
