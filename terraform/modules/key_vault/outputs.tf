output "id" {
  description = "Key Vault resource ID."
  value       = azurerm_key_vault.main.id
}

output "name" {
  description = "Key Vault name."
  value       = azurerm_key_vault.main.name
}

output "vault_uri" {
  description = "Key Vault DNS URI."
  value       = azurerm_key_vault.main.vault_uri
}

output "disk_encryption_set_id" {
  description = "Resource ID of the Disk Encryption Set used by AKS."
  value       = azurerm_disk_encryption_set.aks.id
}

output "cmk_key_id" {
  description = "Versioned ID of the AKS CMK."
  value       = azurerm_key_vault_key.aks_cmk.id
}
