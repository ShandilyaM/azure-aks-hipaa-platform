################################################################################
# AKS cluster:
# - Managed identity (no service principal credentials)
# - Azure AD RBAC; local accounts disabled
# - Workload Identity + OIDC issuer
# - Calico network policy
# - Private cluster (configurable)
# - System + user node pools, separate, system tainted CriticalAddonsOnly
# - Encryption host on, CMK disk encryption set
# - Defender for Containers
# - Diagnostic settings to Log Analytics
################################################################################

resource "azurerm_user_assigned_identity" "aks" {
  name                = "id-${var.name_prefix}-aks"
  resource_group_name = var.resource_group_name
  location            = var.location
  tags                = var.tags
}

resource "azurerm_kubernetes_cluster" "main" {
  name                = "aks-${var.name_prefix}"
  resource_group_name = var.resource_group_name
  location            = var.location
  dns_prefix          = "aks-${var.name_prefix}"
  kubernetes_version  = var.kubernetes_version
  sku_tier            = "Standard" # Uptime SLA — required for prod-grade workloads.

  node_resource_group = "rg-${var.name_prefix}-aks-nodes"

  private_cluster_enabled             = var.private_cluster_enabled
  private_cluster_public_fqdn_enabled = false
  local_account_disabled              = true
  azure_policy_enabled                = true
  oidc_issuer_enabled                 = true
  workload_identity_enabled           = true
  image_cleaner_enabled               = true
  image_cleaner_interval_hours        = 48
  run_command_enabled                 = false # Disable for prod, enable temporarily for break-glass.
  role_based_access_control_enabled   = true

  identity {
    type         = "UserAssigned"
    identity_ids = [azurerm_user_assigned_identity.aks.id]
  }

  azure_active_directory_role_based_access_control {
    tenant_id              = data.azurerm_client_config.current.tenant_id
    admin_group_object_ids = var.admin_group_object_ids
    azure_rbac_enabled     = true
  }

  default_node_pool {
    name                         = "system"
    vm_size                      = var.node_size_system
    node_count                   = var.node_count_system
    vnet_subnet_id               = var.node_subnet_id
    pod_subnet_id                = var.pod_subnet_id
    only_critical_addons_enabled = true
    os_disk_type                 = "Ephemeral"
    os_sku                       = "AzureLinux"
    type                         = "VirtualMachineScaleSets"
    zones                        = ["1", "2", "3"]
    auto_scaling_enabled         = true
    min_count                    = var.node_count_system
    max_count                    = var.node_count_system + 1
    max_pods                     = 60
    host_encryption_enabled      = true
    node_labels = {
      "nodepool-type" = "system"
      "tier"          = "system"
    }
    upgrade_settings {
      max_surge = "33%"
    }
    tags = var.tags
  }

  network_profile {
    network_plugin      = "azure"
    network_plugin_mode = "overlay"
    network_policy      = "calico"
    network_dataplane   = "azure"
    load_balancer_sku   = "standard"
    outbound_type       = "loadBalancer"
    service_cidr        = "172.16.0.0/16"
    dns_service_ip      = "172.16.0.10"
    pod_cidr            = "172.17.0.0/16"
  }

  api_server_access_profile {
    authorized_ip_ranges = var.private_cluster_enabled ? null : ["0.0.0.0/0"]
  }

  oms_agent {
    log_analytics_workspace_id      = var.log_analytics_workspace
    msi_auth_for_monitoring_enabled = true
  }

  microsoft_defender {
    log_analytics_workspace_id = var.enable_defender ? var.log_analytics_workspace : null
  }

  key_vault_secrets_provider {
    secret_rotation_enabled  = true
    secret_rotation_interval = "5m"
  }

  storage_profile {
    blob_driver_enabled         = true
    disk_driver_enabled         = true
    file_driver_enabled         = true
    snapshot_controller_enabled = true
  }

  auto_scaler_profile {
    balance_similar_node_groups      = true
    expander                         = "least-waste"
    max_graceful_termination_sec     = "600"
    scale_down_delay_after_add       = "10m"
    scale_down_unneeded              = "10m"
    scale_down_unready               = "20m"
    scale_down_utilization_threshold = "0.5"
  }

  maintenance_window_auto_upgrade {
    frequency   = "Weekly"
    interval    = 1
    duration    = 4
    day_of_week = "Sunday"
    start_time  = "02:00"
    utc_offset  = "+00:00"
  }

  maintenance_window_node_os {
    frequency   = "Weekly"
    interval    = 1
    duration    = 4
    day_of_week = "Saturday"
    start_time  = "02:00"
    utc_offset  = "+00:00"
  }

  disk_encryption_set_id = var.disk_encryption_set_id

  tags = var.tags

  lifecycle {
    ignore_changes = [
      # node_count is managed by the cluster autoscaler after creation
      default_node_pool[0].node_count,
      microsoft_defender,
    ]
  }
}

data "azurerm_client_config" "current" {}

################################################################################
# User node pool — workloads run here. CriticalAddonsOnly toleration excludes
# system pods. Spot variant could be added with priority="Spot".
################################################################################

resource "azurerm_kubernetes_cluster_node_pool" "user" {
  name                  = "user"
  kubernetes_cluster_id = azurerm_kubernetes_cluster.main.id
  vm_size               = var.node_size_user
  vnet_subnet_id        = var.node_subnet_id
  pod_subnet_id         = var.pod_subnet_id
  os_disk_type          = "Ephemeral"
  os_sku                = "AzureLinux"
  zones                 = ["1", "2", "3"]
  auto_scaling_enabled  = true
  min_count             = var.node_count_user_min
  max_count             = var.node_count_user_max
  max_pods              = 60
  host_encryption_enabled = true
  mode                  = "User"

  node_labels = {
    "nodepool-type" = "user"
    "tier"          = "workload"
  }

  upgrade_settings {
    max_surge = "33%"
  }

  tags = var.tags

  lifecycle {
    ignore_changes = [node_count]
  }
}

################################################################################
# Diagnostic settings — capture all audit log categories. These categories drive
# every HIPAA audit-control requirement.
################################################################################

resource "azurerm_monitor_diagnostic_setting" "aks" {
  name                       = "diag-aks-${var.name_prefix}"
  target_resource_id         = azurerm_kubernetes_cluster.main.id
  log_analytics_workspace_id = var.log_analytics_workspace

  enabled_log {
    category = "kube-apiserver"
  }
  enabled_log {
    category = "kube-audit"
  }
  enabled_log {
    category = "kube-audit-admin"
  }
  enabled_log {
    category = "kube-controller-manager"
  }
  enabled_log {
    category = "kube-scheduler"
  }
  enabled_log {
    category = "cluster-autoscaler"
  }
  enabled_log {
    category = "guard"
  }

  metric {
    category = "AllMetrics"
    enabled  = true
  }
}

################################################################################
# Role assignments needed for AKS managed identity to operate.
################################################################################

resource "azurerm_role_assignment" "aks_network_contributor" {
  scope                = var.node_subnet_id
  role_definition_name = "Network Contributor"
  principal_id         = azurerm_user_assigned_identity.aks.principal_id
}

resource "azurerm_role_assignment" "aks_pod_subnet_network_contributor" {
  scope                = var.pod_subnet_id
  role_definition_name = "Network Contributor"
  principal_id         = azurerm_user_assigned_identity.aks.principal_id
}
