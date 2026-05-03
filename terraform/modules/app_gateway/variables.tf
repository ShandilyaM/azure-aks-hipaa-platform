variable "name_prefix" {
  description = "Prefix for resource names."
  type        = string
}

variable "resource_group_name" {
  description = "Resource group to create AGW in."
  type        = string
}

variable "location" {
  description = "Azure region."
  type        = string
}

variable "subnet_id" {
  description = "AGW subnet ID. Must be dedicated and at least /27."
  type        = string
}

variable "allowed_ip_ranges" {
  description = "CIDR ranges permitted to talk to the listener public IP."
  type        = list(string)
  default     = ["0.0.0.0/0"]
}

variable "key_vault_id" {
  description = "Key Vault to use for the listener TLS certificate."
  type        = string
}

variable "log_analytics_id" {
  description = "Log Analytics workspace ID for diagnostic settings."
  type        = string
}

variable "tags" {
  description = "Tags applied to every resource."
  type        = map(string)
  default     = {}
}
