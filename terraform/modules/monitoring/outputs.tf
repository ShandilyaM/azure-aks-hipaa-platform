output "workspace_id" {
  description = "Log Analytics workspace resource ID."
  value       = azurerm_log_analytics_workspace.main.id
}

output "workspace_customer_id" {
  description = "Workspace customer ID (used by agents)."
  value       = azurerm_log_analytics_workspace.main.workspace_id
}

output "appinsights_connection_string" {
  description = "Application Insights connection string (use this, not instrumentation key)."
  value       = azurerm_application_insights.main.connection_string
  sensitive   = true
}

output "action_group_id" {
  description = "Action group resource ID."
  value       = azurerm_monitor_action_group.main.id
}
