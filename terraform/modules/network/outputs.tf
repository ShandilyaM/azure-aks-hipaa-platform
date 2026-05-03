output "vnet_id" {
  description = "Resource ID of the platform VNet."
  value       = azurerm_virtual_network.main.id
}

output "vnet_name" {
  description = "Name of the platform VNet."
  value       = azurerm_virtual_network.main.name
}

output "subnet_ids" {
  description = "Map of subnet name -> resource ID."
  value       = { for k, s in azurerm_subnet.main : k => s.id }
}
