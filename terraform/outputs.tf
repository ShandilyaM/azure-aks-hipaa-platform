output "resource_group_name" {
  description = "Name of the platform resource group."
  value       = azurerm_resource_group.platform.name
}

output "aks_cluster_name" {
  description = "AKS cluster name."
  value       = module.aks.cluster_name
}

output "aks_get_credentials_hint" {
  description = "Copy-paste command to fetch kubeconfig."
  value       = "az aks get-credentials --resource-group ${azurerm_resource_group.platform.name} --name ${module.aks.cluster_name} --overwrite-existing"
}

output "aks_oidc_issuer_url" {
  description = "OIDC issuer URL — required when configuring federated identity credentials for Workload Identity."
  value       = module.aks.oidc_issuer_url
}

output "key_vault_uri" {
  description = "Key Vault DNS URI (used by SecretProviderClass)."
  value       = module.key_vault.vault_uri
}

output "key_vault_name" {
  description = "Key Vault resource name."
  value       = module.key_vault.name
}

output "app_gateway_public_ip" {
  description = "Public IP of the Application Gateway."
  value       = module.app_gateway.public_ip_address
}

output "log_analytics_workspace_id" {
  description = "Log Analytics workspace resource ID."
  value       = module.monitoring.workspace_id
}

output "vnet_id" {
  description = "Platform VNet resource ID."
  value       = module.network.vnet_id
}
