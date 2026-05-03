variable "prefix" {
  description = "Short prefix for resource names. 3-8 lowercase alphanumeric. e.g. 'shndlya'."
  type        = string
  default     = "shndlya"

  validation {
    condition     = can(regex("^[a-z0-9]{3,8}$", var.prefix))
    error_message = "prefix must be 3-8 lowercase alphanumeric characters."
  }
}

variable "environment" {
  description = "Environment name (dev|stage|prod). Drives sizing + retention defaults."
  type        = string
  default     = "dev"

  validation {
    condition     = contains(["dev", "stage", "prod"], var.environment)
    error_message = "environment must be one of: dev, stage, prod."
  }
}

variable "region" {
  description = "Primary Azure region."
  type        = string
  default     = "westus3"
}

variable "secondary_region" {
  description = "Paired Azure region used for DR (Log Analytics replication, paired-region failover)."
  type        = string
  default     = "westus2"
}

variable "kubernetes_version" {
  description = "AKS minor version. Patch is selected automatically."
  type        = string
  default     = "1.30"
}

variable "node_size_system" {
  description = "VM size for the system node pool (CriticalAddonsOnly)."
  type        = string
  default     = "Standard_D2s_v5"
}

variable "node_size_user" {
  description = "VM size for the workload node pool."
  type        = string
  default     = "Standard_D4s_v5"
}

variable "node_count_system" {
  description = "System node pool count. 2 minimum for HA."
  type        = number
  default     = 2
}

variable "node_count_user_min" {
  description = "User node pool minimum (autoscaler)."
  type        = number
  default     = 2
}

variable "node_count_user_max" {
  description = "User node pool maximum (autoscaler)."
  type        = number
  default     = 6
}

variable "log_retention_days" {
  description = "Log Analytics retention. HIPAA expects ~6 years for auditable events; archive tier is recommended past 90 days."
  type        = number
  default     = 90

  validation {
    condition     = var.log_retention_days >= 30 && var.log_retention_days <= 730
    error_message = "log_retention_days must be between 30 and 730. Use archive tier for longer."
  }
}

variable "allowed_ip_ranges" {
  description = "CIDR ranges permitted to talk to the Application Gateway public listener. Restrict tightly in prod."
  type        = list(string)
  default     = ["0.0.0.0/0"]
}

variable "admin_group_object_ids" {
  description = "Azure AD group object IDs whose members get cluster-admin via AAD RBAC."
  type        = list(string)
  default     = []
}

variable "private_cluster_enabled" {
  description = "When true, the AKS API server is only reachable via the VNet/private endpoint."
  type        = bool
  default     = true
}

variable "enable_defender" {
  description = "Enable Microsoft Defender for Containers. Adds ~$7/vCPU/month."
  type        = bool
  default     = true
}

variable "vnet_address_space" {
  description = "VNet address space (CIDR)."
  type        = string
  default     = "10.50.0.0/16"
}

variable "tags" {
  description = "Tags applied to every resource. data-classification is consumed by Azure Policy."
  type        = map(string)
  default = {
    project             = "azure-aks-hipaa-platform"
    owner               = "platform-eng"
    cost-center         = "shared-services"
    data-classification = "phi-eligible"
    managed-by          = "terraform"
    repo                = "github.com/ShandilyaM/azure-aks-hipaa-platform"
  }
}
