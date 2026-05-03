output "hipaa_assignment_id" {
  description = "HIPAA HITRUST policy assignment ID."
  value       = azurerm_resource_group_policy_assignment.hipaa.id
}

output "nist_assignment_id" {
  description = "NIST 800-53 policy assignment ID."
  value       = azurerm_resource_group_policy_assignment.nist.id
}

output "data_classification_assignment_id" {
  description = "Custom data-classification policy assignment ID."
  value       = azurerm_resource_group_policy_assignment.require_data_classification.id
}
