################################################################################
# Application Gateway WAF v2 with OWASP 3.2 in Prevention mode.
# Backend pool is empty here — the AGIC controller will populate it from K8s
# Ingress objects at runtime.
################################################################################

resource "azurerm_user_assigned_identity" "agw" {
  name                = "id-${var.name_prefix}-agw"
  resource_group_name = var.resource_group_name
  location            = var.location
  tags                = var.tags
}

resource "azurerm_role_assignment" "agw_kv_secrets_user" {
  scope                = var.key_vault_id
  role_definition_name = "Key Vault Secrets User"
  principal_id         = azurerm_user_assigned_identity.agw.principal_id
}

resource "azurerm_role_assignment" "agw_kv_certificates_user" {
  scope                = var.key_vault_id
  role_definition_name = "Key Vault Certificate User"
  principal_id         = azurerm_user_assigned_identity.agw.principal_id
}

resource "azurerm_public_ip" "agw" {
  name                = "pip-${var.name_prefix}-agw"
  resource_group_name = var.resource_group_name
  location            = var.location
  allocation_method   = "Static"
  sku                 = "Standard"
  zones               = ["1", "2", "3"]
  tags                = var.tags
}

################################################################################
# WAF policy. OWASP 3.2 + Bot Manager 1.0, Prevention mode, IP allow list.
################################################################################

resource "azurerm_web_application_firewall_policy" "main" {
  name                = "wafpol-${var.name_prefix}"
  resource_group_name = var.resource_group_name
  location            = var.location
  tags                = var.tags

  policy_settings {
    enabled                     = true
    mode                        = "Prevention"
    request_body_check          = true
    file_upload_limit_in_mb     = 100
    max_request_body_size_in_kb = 128
  }

  managed_rules {
    managed_rule_set {
      type    = "OWASP"
      version = "3.2"
    }

    managed_rule_set {
      type    = "Microsoft_BotManagerRuleSet"
      version = "1.0"
    }
  }

  dynamic "custom_rules" {
    for_each = (length(var.allowed_ip_ranges) > 0 && !contains(var.allowed_ip_ranges, "0.0.0.0/0")) ? [1] : []
    content {
      name      = "RestrictByIP"
      priority  = 100
      rule_type = "MatchRule"
      action    = "Block"

      match_conditions {
        match_variables {
          variable_name = "RemoteAddr"
        }
        operator           = "IPMatch"
        negation_condition = true
        match_values       = var.allowed_ip_ranges
      }
    }
  }
}

################################################################################
# Self-signed cert for the demo listener. In production, replace with a
# Key Vault Certificate referenced via `key_vault_secret_id` (auto-renew).
################################################################################

resource "tls_private_key" "demo" {
  algorithm = "RSA"
  rsa_bits  = 2048
}

resource "tls_self_signed_cert" "demo" {
  private_key_pem = tls_private_key.demo.private_key_pem

  subject {
    common_name  = "demo.${var.name_prefix}.example.com"
    organization = "Shandilya M Reference"
  }

  validity_period_hours = 8760 # 1 year
  early_renewal_hours   = 720  # 30 days

  allowed_uses = [
    "key_encipherment",
    "digital_signature",
    "server_auth",
  ]
}

# AGW expects PFX (PKCS#12). For the reference architecture we upload the
# self-signed cert + key to Key Vault as a Certificate, then point AGW at it
# via key_vault_secret_id — which is the production-shaped pattern.
resource "azurerm_key_vault_certificate" "agw_listener" {
  name         = "agw-listener-cert"
  key_vault_id = var.key_vault_id

  certificate_policy {
    issuer_parameters {
      name = "Self"
    }

    key_properties {
      exportable = true
      key_size   = 2048
      key_type   = "RSA"
      reuse_key  = true
    }

    secret_properties {
      content_type = "application/x-pkcs12"
    }

    x509_certificate_properties {
      key_usage = [
        "cRLSign",
        "dataEncipherment",
        "digitalSignature",
        "keyAgreement",
        "keyCertSign",
        "keyEncipherment",
      ]
      subject            = "CN=demo.${var.name_prefix}.example.com"
      validity_in_months = 12

      subject_alternative_names {
        dns_names = ["demo.${var.name_prefix}.example.com"]
      }
    }
  }

  depends_on = [azurerm_role_assignment.agw_kv_certificates_user]
}

################################################################################
# Application Gateway
################################################################################

resource "azurerm_application_gateway" "main" {
  name                = "agw-${var.name_prefix}"
  resource_group_name = var.resource_group_name
  location            = var.location
  enable_http2        = true
  tags                = var.tags
  zones               = ["1", "2", "3"]

  sku {
    name = "WAF_v2"
    tier = "WAF_v2"
  }

  autoscale_configuration {
    min_capacity = 2
    max_capacity = 10
  }

  identity {
    type         = "UserAssigned"
    identity_ids = [azurerm_user_assigned_identity.agw.id]
  }

  gateway_ip_configuration {
    name      = "agw-ip-config"
    subnet_id = var.subnet_id
  }

  frontend_port {
    name = "port-443"
    port = 443
  }

  frontend_port {
    name = "port-80"
    port = 80
  }

  frontend_ip_configuration {
    name                 = "agw-feip"
    public_ip_address_id = azurerm_public_ip.agw.id
  }

  # Placeholder backend pool — AGIC will manage real backends from K8s.
  backend_address_pool {
    name = "default-backend-pool"
  }

  backend_http_settings {
    name                                = "default-http-settings"
    cookie_based_affinity               = "Disabled"
    port                                = 80
    protocol                            = "Http"
    request_timeout                     = 30
    probe_name                          = "default-probe"
    pick_host_name_from_backend_address = true
  }

  probe {
    name                                      = "default-probe"
    protocol                                  = "Http"
    path                                      = "/healthz"
    interval                                  = 30
    timeout                                   = 30
    unhealthy_threshold                       = 3
    pick_host_name_from_backend_http_settings = true
    match {
      status_code = ["200-399"]
    }
  }

  http_listener {
    name                           = "listener-http"
    frontend_ip_configuration_name = "agw-feip"
    frontend_port_name             = "port-80"
    protocol                       = "Http"
  }

  redirect_configuration {
    name                 = "http-to-https"
    redirect_type        = "Permanent"
    target_listener_name = "listener-https"
    include_path         = true
    include_query_string = true
  }

  request_routing_rule {
    name                        = "rule-http-redirect"
    priority                    = 90
    rule_type                   = "Basic"
    http_listener_name          = "listener-http"
    redirect_configuration_name = "http-to-https"
  }

  http_listener {
    name                           = "listener-https"
    frontend_ip_configuration_name = "agw-feip"
    frontend_port_name             = "port-443"
    protocol                       = "Https"
    ssl_certificate_name           = "agw-listener-cert"
  }

  ssl_certificate {
    name                = "agw-listener-cert"
    key_vault_secret_id = azurerm_key_vault_certificate.agw_listener.secret_id
  }

  ssl_policy {
    policy_type          = "Predefined"
    policy_name          = "AppGwSslPolicy20220101"
    min_protocol_version = "TLSv1_2"
  }

  request_routing_rule {
    name                       = "rule-https"
    priority                   = 100
    rule_type                  = "Basic"
    http_listener_name         = "listener-https"
    backend_address_pool_name  = "default-backend-pool"
    backend_http_settings_name = "default-http-settings"
  }

  firewall_policy_id = azurerm_web_application_firewall_policy.main.id

  lifecycle {
    # AGIC mutates these at runtime; ignore drift to prevent flapping.
    ignore_changes = [
      backend_address_pool,
      backend_http_settings,
      http_listener,
      probe,
      request_routing_rule,
      url_path_map,
      redirect_configuration,
      tags["managed-by-k8s-ingress"],
    ]
  }

  depends_on = [
    azurerm_role_assignment.agw_kv_certificates_user,
    azurerm_role_assignment.agw_kv_secrets_user,
    azurerm_key_vault_certificate.agw_listener,
  ]
}

################################################################################
# Diagnostic settings
################################################################################

resource "azurerm_monitor_diagnostic_setting" "agw" {
  name                       = "diag-agw-${var.name_prefix}"
  target_resource_id         = azurerm_application_gateway.main.id
  log_analytics_workspace_id = var.log_analytics_id

  enabled_log {
    category = "ApplicationGatewayAccessLog"
  }
  enabled_log {
    category = "ApplicationGatewayPerformanceLog"
  }
  enabled_log {
    category = "ApplicationGatewayFirewallLog"
  }

  metric {
    category = "AllMetrics"
    enabled  = true
  }
}
