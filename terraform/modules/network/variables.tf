variable "name_prefix" {
  description = "Prefix for resource names, e.g. 'shndlya-dev'."
  type        = string
}

variable "resource_group_name" {
  description = "Resource group to create network resources in."
  type        = string
}

variable "location" {
  description = "Azure region."
  type        = string
}

variable "vnet_address_space" {
  description = "VNet CIDR."
  type        = string
  default     = "10.50.0.0/16"
}

variable "tags" {
  description = "Tags applied to every resource."
  type        = map(string)
  default     = {}
}
