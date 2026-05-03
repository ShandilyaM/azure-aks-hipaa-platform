################################################################################
# Key Vault — RBAC mode (no access policies), purge protection on, soft delete
# at 90 days, public network access disabled, private endpoint only.
################################################################################

resource "random_string" "suffix" {
  length  = 5
  upper   = false
  numeric = true
  special = false
}

resource "azurerm_key_vault" "main" {
  name                = substr("kv-${var.name_prefix}-${random_string.suffix.result}", 0, 24)
  resource_group_name = var.resource_group_name
  location            = var.location
  tenant_id           = var.tenant_id

  sku_name = "premium" # Premium = HSM-backed keys; required for FIPS 140-2 Level 3.

  enable_rbac_authorization     = true
  purge_protection_enabled      = true
  soft_delete_retention_days    = 90
  public_network_access_enabled = false

  network_acls {
    default_action = "Deny"
    bypass         = "AzureServices" # Allows Defender + Key Vault-AGW integration
    ip_rules       = []
  }

  tags = var.tags
}

################################################################################
# RBAC role assignments. The deployer needs officer scope to seed secrets/keys.
################################################################################

resource "azurerm_role_assignment" "deployer_admin" {
  scope                = azurerm_key_vault.main.id
  role_definition_name = "Key Vault Administrator"
  principal_id         = var.current_object_id
}

################################################################################
# CMK key for AKS disk encryption + Disk Encryption Set
################################################################################

resource "azurerm_key_vault_key" "aks_cmk" {
  name         = "aks-disk-encryption"
  key_vault_id = azurerm_key_vault.main.id
  key_type     = "RSA-HSM"
  key_size     = 4096

  key_opts = [
    "decrypt",
    "encrypt",
    "sign",
    "unwrapKey",
    "verify",
    "wrapKey",
  ]

  rotation_policy {
    automatic {
      time_before_expiry = "P30D"
    }
    expire_after         = "P1Y"
    notify_before_expiry = "P29D"
  }

  depends_on = [azurerm_role_assignment.deployer_admin]
}

resource "azurerm_user_assigned_identity" "des" {
  name                = "id-${var.name_prefix}-des"
  resource_group_name = var.resource_group_name
  location            = var.location
  tags                = var.tags
}

resource "azurerm_role_assignment" "des_kv_crypto" {
  scope                = azurerm_key_vault.main.id
  role_definition_name = "Key Vault Crypto Service Encryption User"
  principal_id         = azurerm_user_assigned_identity.des.principal_id
}

resource "azurerm_disk_encryption_set" "aks" {
  name                = "des-${var.name_prefix}-aks"
  resource_group_name = var.resource_group_name
  location            = var.location
  key_vault_key_id    = azurerm_key_vault_key.aks_cmk.id

  identity {
    type         = "UserAssigned"
    identity_ids = [azurerm_user_assigned_identity.des.id]
  }

  encryption_type           = "EncryptionAtRestWithCustomerKey"
  auto_key_rotation_enabled = true
  tags                      = var.tags

  depends_on = [azurerm_role_assignment.des_kv_crypto]
}

################################################################################
# Private endpoint
################################################################################

resource "azurerm_private_dns_zone" "kv" {
  name                = "privatelink.vaultcore.azure.net"
  resource_group_name = var.resource_group_name
  tags                = var.tags
}

resource "azurerm_private_endpoint" "kv" {
  name                = "pe-${var.name_prefix}-kv"
  resource_group_name = var.resource_group_name
  location            = var.location
  subnet_id           = var.private_endpoint_subnet

  private_service_connection {
    name                           = "psc-kv"
    private_connection_resource_id = azurerm_key_vault.main.id
    is_manual_connection           = false
    subresource_names              = ["vault"]
  }

  private_dns_zone_group {
    name                 = "kv-dns-zone-group"
    private_dns_zone_ids = [azurerm_private_dns_zone.kv.id]
  }

  tags = var.tags
}

################################################################################
# Diagnostic settings — every Key Vault data-plane access is auditable.
################################################################################

resource "azurerm_monitor_diagnostic_setting" "kv" {
  name                       = "diag-kv-${var.name_prefix}"
  target_resource_id         = azurerm_key_vault.main.id
  log_analytics_workspace_id = var.log_analytics_workspace

  enabled_log {
    category = "AuditEvent"
  }

  enabled_log {
    category = "AzurePolicyEvaluationDetails"
  }

  metric {
    category = "AllMetrics"
    enabled  = true
  }
}

################################################################################
# Seed example secrets used by the sample workload's SecretProviderClass.
################################################################################

resource "azurerm_key_vault_secret" "db_connection_string" {
  name         = "patient-lookup-db-connection"
  value        = "Server=tcp:example.database.windows.net,1433;Database=patientdb;Encrypt=true;"
  key_vault_id = azurerm_key_vault.main.id
  content_type = "text/plain"

  depends_on = [azurerm_role_assignment.deployer_admin]
}

resource "azurerm_key_vault_secret" "api_signing_key" {
  name         = "patient-lookup-api-signing-key"
  value        = "REPLACE_ME_WITH_REAL_KEY"
  key_vault_id = azurerm_key_vault.main.id
  content_type = "text/plain"

  depends_on = [azurerm_role_assignment.deployer_admin]
}
