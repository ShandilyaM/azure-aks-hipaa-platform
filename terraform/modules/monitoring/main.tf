################################################################################
# Log Analytics + Application Insights + action group + scheduled query alerts.
################################################################################

resource "azurerm_log_analytics_workspace" "main" {
  name                = "log-${var.name_prefix}"
  resource_group_name = var.resource_group_name
  location            = var.location
  sku                 = "PerGB2018"
  retention_in_days   = var.retention_days
  daily_quota_gb      = -1 # No cap. Set in prod once you have steady-state ingest data.
  tags                = var.tags
}

resource "azurerm_log_analytics_solution" "container_insights" {
  solution_name         = "ContainerInsights"
  location              = var.location
  resource_group_name   = var.resource_group_name
  workspace_resource_id = azurerm_log_analytics_workspace.main.id
  workspace_name        = azurerm_log_analytics_workspace.main.name

  plan {
    publisher = "Microsoft"
    product   = "OMSGallery/ContainerInsights"
  }

  tags = var.tags
}

resource "azurerm_application_insights" "main" {
  name                = "appi-${var.name_prefix}"
  resource_group_name = var.resource_group_name
  location            = var.location
  workspace_id        = azurerm_log_analytics_workspace.main.id
  application_type    = "web"
  retention_in_days   = var.retention_days
  tags                = var.tags
}

################################################################################
# Action group — email + (placeholder) webhook for paging.
################################################################################

resource "azurerm_monitor_action_group" "main" {
  name                = "ag-${var.name_prefix}-platform"
  resource_group_name = var.resource_group_name
  short_name          = "platform"
  tags                = var.tags

  email_receiver {
    name                    = "oncall-email"
    email_address           = var.alert_email
    use_common_alert_schema = true
  }
}

################################################################################
# Scheduled query alerts. Each maps to a HIPAA control:
# - Failed-auth spike → 164.308(a)(1)(ii)(D) Information system activity review
# - Pod restart storm → 164.308(a)(7) Contingency plan availability
# - WAF block burst   → 164.312(e)(1) Transmission security
################################################################################

resource "azurerm_monitor_scheduled_query_rules_alert_v2" "failed_auth_spike" {
  name                = "alert-failed-auth-spike-${var.name_prefix}"
  resource_group_name = var.resource_group_name
  location            = var.location
  description         = "More than 10 K8s API auth failures in 5 minutes — possible credential spray or stolen token."
  severity            = 2
  enabled             = true

  scopes = [azurerm_log_analytics_workspace.main.id]

  evaluation_frequency = "PT5M"
  window_duration      = "PT5M"
  auto_mitigation_enabled = true

  criteria {
    query                   = <<-KQL
      AKSAudit
      | where Verb in ("get","list","watch","create","update","delete")
      | where ResponseStatus has "Forbidden" or ResponseStatus has "Unauthorized"
      | summarize count() by bin(TimeGenerated, 1m), User_Username
    KQL
    time_aggregation_method = "Count"
    threshold               = 10
    operator                = "GreaterThan"
    failing_periods {
      minimum_failing_periods_to_trigger_alert = 1
      number_of_evaluation_periods             = 1
    }
  }

  action {
    action_groups = [azurerm_monitor_action_group.main.id]
  }

  tags = var.tags
}

resource "azurerm_monitor_scheduled_query_rules_alert_v2" "pod_restart_storm" {
  name                = "alert-pod-restart-storm-${var.name_prefix}"
  resource_group_name = var.resource_group_name
  location            = var.location
  description         = "More than 5 pod restarts in 10 minutes for the same pod — likely crashloop or OOMKill cascade."
  severity            = 2
  enabled             = true

  scopes = [azurerm_log_analytics_workspace.main.id]

  evaluation_frequency = "PT5M"
  window_duration      = "PT10M"
  auto_mitigation_enabled = true

  criteria {
    query                   = <<-KQL
      KubePodInventory
      | where PodRestartCount > 5
      | summarize max(PodRestartCount) by Name, Namespace, bin(TimeGenerated, 5m)
    KQL
    time_aggregation_method = "Count"
    threshold               = 1
    operator                = "GreaterThanOrEqual"
    failing_periods {
      minimum_failing_periods_to_trigger_alert = 1
      number_of_evaluation_periods             = 1
    }
  }

  action {
    action_groups = [azurerm_monitor_action_group.main.id]
  }

  tags = var.tags
}

resource "azurerm_monitor_scheduled_query_rules_alert_v2" "waf_block_burst" {
  name                = "alert-waf-blocks-${var.name_prefix}"
  resource_group_name = var.resource_group_name
  location            = var.location
  description         = "More than 50 WAF block actions in 5 minutes — sustained attack or misbehaving client."
  severity            = 3
  enabled             = true

  scopes = [azurerm_log_analytics_workspace.main.id]

  evaluation_frequency = "PT5M"
  window_duration      = "PT5M"
  auto_mitigation_enabled = true

  criteria {
    query                   = <<-KQL
      AzureDiagnostics
      | where ResourceType == "APPLICATIONGATEWAYS"
      | where Category == "ApplicationGatewayFirewallLog"
      | where action_s == "Blocked"
      | summarize count() by bin(TimeGenerated, 1m), clientIp_s
    KQL
    time_aggregation_method = "Count"
    threshold               = 50
    operator                = "GreaterThan"
    failing_periods {
      minimum_failing_periods_to_trigger_alert = 1
      number_of_evaluation_periods             = 1
    }
  }

  action {
    action_groups = [azurerm_monitor_action_group.main.id]
  }

  tags = var.tags
}
