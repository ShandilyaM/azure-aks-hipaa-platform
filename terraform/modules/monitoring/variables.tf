variable "name_prefix" {
  description = "Prefix for resource names."
  type        = string
}

variable "resource_group_name" {
  description = "Resource group to create monitoring resources in."
  type        = string
}

variable "location" {
  description = "Azure region."
  type        = string
}

variable "retention_days" {
  description = "Log Analytics retention period in days."
  type        = number
  default     = 90
}

variable "alert_email" {
  description = "Email address for action group notifications."
  type        = string
  default     = "platform-oncall@example.com"
}

variable "tags" {
  description = "Tags applied to every resource."
  type        = map(string)
  default     = {}
}
