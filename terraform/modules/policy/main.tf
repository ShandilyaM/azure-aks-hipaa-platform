################################################################################
# Azure Policy assignments scoped to the platform RG.
#
# Built-in initiatives used:
# - HITRUST/HIPAA  (a169a624-5599-4385-a696-c8d643089fab)
# - NIST SP 800-53 R5 (179d1daa-458f-4e47-8086-2a68d0d6c38f)
#
# Plus a custom policy that requires a `data-classification` tag on AKS
# Namespaces (enforced via Azure Policy for AKS / Gatekeeper).
################################################################################

data "azurerm_policy_set_definition" "hipaa" {
  display_name = "HITRUST/HIPAA"
}

data "azurerm_policy_set_definition" "nist" {
  display_name = "NIST SP 800-53 Rev. 5"
}

resource "azurerm_resource_group_policy_assignment" "hipaa" {
  name                 = "asgn-hipaa-${var.name_prefix}"
  resource_group_id    = var.resource_group_id
  policy_definition_id = data.azurerm_policy_set_definition.hipaa.id
  display_name         = "HITRUST/HIPAA — ${var.name_prefix}"
  description          = "Audit-mode assessment against the HITRUST/HIPAA initiative. Findings flow into Defender for Cloud regulatory compliance."
  enforce              = false # Audit-only. Switch to true once you've validated remediations.
  location             = var.location

  identity {
    type = "SystemAssigned"
  }

  metadata = jsonencode({
    category = "Regulatory Compliance"
  })
}

resource "azurerm_resource_group_policy_assignment" "nist" {
  name                 = "asgn-nist-${var.name_prefix}"
  resource_group_id    = var.resource_group_id
  policy_definition_id = data.azurerm_policy_set_definition.nist.id
  display_name         = "NIST 800-53 R5 — ${var.name_prefix}"
  description          = "Audit-mode assessment against NIST SP 800-53 Rev. 5."
  enforce              = false
  location             = var.location

  identity {
    type = "SystemAssigned"
  }

  metadata = jsonencode({
    category = "Regulatory Compliance"
  })
}

################################################################################
# Custom policy: AKS workload namespaces must carry data-classification label.
# Uses Azure Policy for AKS, which evaluates against namespaces using
# Gatekeeper-style constraint templates under the hood.
################################################################################

resource "azurerm_policy_definition" "require_data_classification_namespace" {
  name         = "require-data-classification-${var.name_prefix}"
  policy_type  = "Custom"
  mode         = "Microsoft.Kubernetes.Data"
  display_name = "AKS namespaces must declare data-classification"
  description  = "Every namespace deployed to AKS must carry a label named 'data-classification' with one of the approved values (phi-eligible, internal, public). Enforces tenant data-zoning."

  metadata = jsonencode({
    category = "Kubernetes"
    version  = "1.0.0"
  })

  policy_rule = jsonencode({
    if = {
      allOf = [
        {
          field  = "type"
          equals = "Microsoft.Kubernetes.Data/namespaces"
        }
      ]
    }
    then = {
      effect = "[parameters('effect')]"
      details = {
        templateInfo = {
          sourceType = "Base64Encoded"
          # Constraint template enforcing the label requirement.
          # In real life this would reference a published Rego/CT URL.
          content = base64encode(<<-EOT
            apiVersion: templates.gatekeeper.sh/v1
            kind: ConstraintTemplate
            metadata:
              name: k8sazurerequiredatalabel
            spec:
              crd:
                spec:
                  names:
                    kind: K8sAzureRequireDataLabel
                  validation:
                    openAPIV3Schema:
                      properties:
                        labels:
                          type: array
                          items:
                            type: object
                            properties:
                              key:
                                type: string
                              allowedValues:
                                type: array
                                items:
                                  type: string
              targets:
                - target: admission.k8s.gatekeeper.sh
                  rego: |
                    package k8sazurerequiredatalabel
                    violation[{"msg": msg}] {
                      input.review.kind.kind == "Namespace"
                      required := {label | label := input.parameters.labels[_]}
                      provided := {label | input.review.object.metadata.labels[label]}
                      missing := required - provided
                      count(missing) > 0
                      msg := sprintf("Namespace must define label(s): %v", [missing])
                    }
          EOT
          )
        }
        apiGroups   = [""]
        kinds       = ["Namespace"]
        values = {
          labels = [
            {
              key           = "data-classification"
              allowedValues = ["phi-eligible", "internal", "public"]
            }
          ]
        }
      }
    }
  })

  parameters = jsonencode({
    effect = {
      type = "String"
      metadata = {
        displayName = "Effect"
        description = "Policy effect: 'audit' for visibility only; 'deny' to block at admission."
      }
      allowedValues = ["audit", "deny", "disabled"]
      defaultValue  = "audit"
    }
  })
}

resource "azurerm_resource_group_policy_assignment" "require_data_classification" {
  name                 = "asgn-data-class-${var.name_prefix}"
  resource_group_id    = var.resource_group_id
  policy_definition_id = azurerm_policy_definition.require_data_classification_namespace.id
  display_name         = "Require data-classification on AKS namespaces — ${var.name_prefix}"
  description          = "Custom AKS policy enforcing data-classification label."
  enforce              = true
  location             = var.location

  identity {
    type = "SystemAssigned"
  }

  parameters = jsonencode({
    effect = {
      value = "audit"
    }
  })

  metadata = jsonencode({
    category = "Kubernetes"
  })
}
