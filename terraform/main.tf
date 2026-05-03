################################################################################
# Root composition. Each module is intentionally small and composable.
################################################################################

locals {
  name_prefix = "${var.prefix}-${var.environment}"

  common_tags = merge(
    var.tags,
    {
      environment = var.environment
      region      = var.region
    },
  )
}

data "azurerm_client_config" "current" {}

resource "azurerm_resource_group" "platform" {
  name     = "rg-${local.name_prefix}-platform"
  location = var.region
  tags     = local.common_tags
}

resource "azurerm_resource_group" "perimeter" {
  name     = "rg-${local.name_prefix}-perimeter"
  location = var.region
  tags     = local.common_tags
}

resource "azurerm_resource_group" "security" {
  name     = "rg-${local.name_prefix}-security"
  location = var.region
  tags     = local.common_tags
}

################################################################################
# Network
################################################################################

module "network" {
  source = "./modules/network"

  name_prefix         = local.name_prefix
  resource_group_name = azurerm_resource_group.platform.name
  location            = azurerm_resource_group.platform.location
  vnet_address_space  = var.vnet_address_space
  tags                = local.common_tags
}

################################################################################
# Monitoring (must precede AKS so diagnostic settings can target the workspace)
################################################################################

module "monitoring" {
  source = "./modules/monitoring"

  name_prefix         = local.name_prefix
  resource_group_name = azurerm_resource_group.platform.name
  location            = azurerm_resource_group.platform.location
  retention_days      = var.log_retention_days
  tags                = local.common_tags
}

################################################################################
# Key Vault (with private endpoint + CMK key for AKS disk encryption)
################################################################################

module "key_vault" {
  source = "./modules/key_vault"

  name_prefix              = local.name_prefix
  resource_group_name      = azurerm_resource_group.platform.name
  location                 = azurerm_resource_group.platform.location
  tenant_id                = data.azurerm_client_config.current.tenant_id
  current_object_id        = data.azurerm_client_config.current.object_id
  private_endpoint_subnet  = module.network.subnet_ids["pe"]
  log_analytics_workspace  = module.monitoring.workspace_id
  tags                     = local.common_tags
}

################################################################################
# AKS
################################################################################

module "aks" {
  source = "./modules/aks"

  name_prefix              = local.name_prefix
  resource_group_name      = azurerm_resource_group.platform.name
  location                 = azurerm_resource_group.platform.location
  kubernetes_version       = var.kubernetes_version
  node_subnet_id           = module.network.subnet_ids["aks-nodes"]
  pod_subnet_id            = module.network.subnet_ids["aks-pods"]
  api_server_subnet_id     = module.network.subnet_ids["aks-api"]
  node_size_system         = var.node_size_system
  node_size_user           = var.node_size_user
  node_count_system        = var.node_count_system
  node_count_user_min      = var.node_count_user_min
  node_count_user_max      = var.node_count_user_max
  private_cluster_enabled  = var.private_cluster_enabled
  enable_defender          = var.enable_defender
  admin_group_object_ids   = var.admin_group_object_ids
  log_analytics_workspace  = module.monitoring.workspace_id
  disk_encryption_set_id   = module.key_vault.disk_encryption_set_id
  tags                     = local.common_tags

  depends_on = [module.key_vault]
}

################################################################################
# Application Gateway (WAF v2)
################################################################################

module "app_gateway" {
  source = "./modules/app_gateway"

  name_prefix         = local.name_prefix
  resource_group_name = azurerm_resource_group.perimeter.name
  location            = azurerm_resource_group.perimeter.location
  subnet_id           = module.network.subnet_ids["agw"]
  allowed_ip_ranges   = var.allowed_ip_ranges
  key_vault_id        = module.key_vault.id
  log_analytics_id    = module.monitoring.workspace_id
  tags                = local.common_tags

  depends_on = [module.key_vault]
}

################################################################################
# Azure Policy assignments (HIPAA HITRUST + NIST + custom)
################################################################################

module "policy" {
  source = "./modules/policy"

  name_prefix         = local.name_prefix
  resource_group_id   = azurerm_resource_group.platform.id
  location            = azurerm_resource_group.platform.location
  log_analytics_id    = module.monitoring.workspace_id
  tags                = local.common_tags
}
