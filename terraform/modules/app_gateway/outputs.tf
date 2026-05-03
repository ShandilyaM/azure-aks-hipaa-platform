output "id" {
  description = "Application Gateway resource ID."
  value       = azurerm_application_gateway.main.id
}

output "name" {
  description = "Application Gateway name."
  value       = azurerm_application_gateway.main.name
}

output "public_ip_address" {
  description = "Frontend public IP."
  value       = azurerm_public_ip.agw.ip_address
}

output "identity_id" {
  description = "User-assigned identity ID for AGW."
  value       = azurerm_user_assigned_identity.agw.id
}

output "identity_principal_id" {
  description = "Principal ID of the AGW user-assigned identity."
  value       = azurerm_user_assigned_identity.agw.principal_id
}

output "waf_policy_id" {
  description = "WAF policy ID."
  value       = azurerm_web_application_firewall_policy.main.id
}
