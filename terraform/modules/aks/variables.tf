variable "name_prefix" {
  description = "Prefix for resource names."
  type        = string
}

variable "resource_group_name" {
  description = "Resource group to create AKS in."
  type        = string
}

variable "location" {
  description = "Azure region."
  type        = string
}

variable "kubernetes_version" {
  description = "Minor Kubernetes version (e.g. 1.30)."
  type        = string
}

variable "node_subnet_id" {
  description = "Subnet for AKS node IPs."
  type        = string
}

variable "pod_subnet_id" {
  description = "Subnet for AKS pod IPs (Azure CNI overlay disabled when this is set)."
  type        = string
}

variable "api_server_subnet_id" {
  description = "Optional API server VNet integration subnet (private endpoint replacement)."
  type        = string
  default     = null
}

variable "node_size_system" {
  description = "VM SKU for system node pool."
  type        = string
}

variable "node_size_user" {
  description = "VM SKU for user node pool."
  type        = string
}

variable "node_count_system" {
  description = "System node pool count."
  type        = number
}

variable "node_count_user_min" {
  description = "User node pool minimum (autoscaler)."
  type        = number
}

variable "node_count_user_max" {
  description = "User node pool maximum (autoscaler)."
  type        = number
}

variable "private_cluster_enabled" {
  description = "Enable private cluster mode."
  type        = bool
  default     = true
}

variable "enable_defender" {
  description = "Enable Microsoft Defender for Containers."
  type        = bool
  default     = true
}

variable "admin_group_object_ids" {
  description = "AAD group object IDs that will be granted Cluster Admin via AAD RBAC."
  type        = list(string)
  default     = []
}

variable "log_analytics_workspace" {
  description = "Log Analytics workspace ID for diagnostic settings + Container Insights."
  type        = string
}

variable "disk_encryption_set_id" {
  description = "Disk Encryption Set ID for CMK encryption of OS+data disks."
  type        = string
}

variable "tags" {
  description = "Tags applied to every resource."
  type        = map(string)
  default     = {}
}
