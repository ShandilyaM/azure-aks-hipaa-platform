// =============================================================================
// Network module — Bicep
// VNet + subnets (AGW, AKS nodes, AKS pods, AKS API, private endpoints, jumpbox)
// NSGs with deny-by-default baselines + the AGW v2 mandatory GatewayManager rule.
// =============================================================================

@description('Resource name prefix, e.g. shndlya-dev.')
param namePrefix string

@description('Azure region.')
param location string

@description('VNet address space.')
param vnetAddressSpace string = '10.50.0.0/16'

@description('Tags applied to every resource.')
param tags object = {}

// -----------------------------------------------------------------------------
// NSGs
// -----------------------------------------------------------------------------

resource nsgAgw 'Microsoft.Network/networkSecurityGroups@2023-11-01' = {
  name: 'nsg-${namePrefix}-agw'
  location: location
  tags: tags
  properties: {
    securityRules: [
      {
        name: 'Allow-AGW-Mgmt'
        properties: {
          priority: 100
          direction: 'Inbound'
          access: 'Allow'
          protocol: 'Tcp'
          sourcePortRange: '*'
          destinationPortRange: '65200-65535'
          sourceAddressPrefix: 'GatewayManager'
          destinationAddressPrefix: '*'
        }
      }
      {
        name: 'Allow-Internet-HTTPS'
        properties: {
          priority: 110
          direction: 'Inbound'
          access: 'Allow'
          protocol: 'Tcp'
          sourcePortRange: '*'
          destinationPortRange: '443'
          sourceAddressPrefix: 'Internet'
          destinationAddressPrefix: '*'
        }
      }
      {
        name: 'Allow-AzureLB'
        properties: {
          priority: 120
          direction: 'Inbound'
          access: 'Allow'
          protocol: '*'
          sourcePortRange: '*'
          destinationPortRange: '*'
          sourceAddressPrefix: 'AzureLoadBalancer'
          destinationAddressPrefix: '*'
        }
      }
      {
        name: 'Deny-All-Other-Inbound'
        properties: {
          priority: 4096
          direction: 'Inbound'
          access: 'Deny'
          protocol: '*'
          sourcePortRange: '*'
          destinationPortRange: '*'
          sourceAddressPrefix: '*'
          destinationAddressPrefix: '*'
        }
      }
    ]
  }
}

resource nsgAksNodes 'Microsoft.Network/networkSecurityGroups@2023-11-01' = {
  name: 'nsg-${namePrefix}-aks-nodes'
  location: location
  tags: tags
  properties: {
    securityRules: [
      {
        name: 'Allow-VNet-Inbound'
        properties: {
          priority: 100
          direction: 'Inbound'
          access: 'Allow'
          protocol: '*'
          sourcePortRange: '*'
          destinationPortRange: '*'
          sourceAddressPrefix: 'VirtualNetwork'
          destinationAddressPrefix: 'VirtualNetwork'
        }
      }
      {
        name: 'Deny-Internet-Inbound'
        properties: {
          priority: 4096
          direction: 'Inbound'
          access: 'Deny'
          protocol: '*'
          sourcePortRange: '*'
          destinationPortRange: '*'
          sourceAddressPrefix: 'Internet'
          destinationAddressPrefix: '*'
        }
      }
    ]
  }
}

resource nsgPe 'Microsoft.Network/networkSecurityGroups@2023-11-01' = {
  name: 'nsg-${namePrefix}-pe'
  location: location
  tags: tags
  properties: {
    securityRules: [
      {
        name: 'Allow-VNet-PrivateEndpoint'
        properties: {
          priority: 100
          direction: 'Inbound'
          access: 'Allow'
          protocol: 'Tcp'
          sourcePortRange: '*'
          destinationPortRange: '443'
          sourceAddressPrefix: 'VirtualNetwork'
          destinationAddressPrefix: '*'
        }
      }
      {
        name: 'Deny-All-Other-Inbound'
        properties: {
          priority: 4096
          direction: 'Inbound'
          access: 'Deny'
          protocol: '*'
          sourcePortRange: '*'
          destinationPortRange: '*'
          sourceAddressPrefix: '*'
          destinationAddressPrefix: '*'
        }
      }
    ]
  }
}

// -----------------------------------------------------------------------------
// Route table for AKS nodes (placeholder for hub-routed egress).
// -----------------------------------------------------------------------------

resource rtAks 'Microsoft.Network/routeTables@2023-11-01' = {
  name: 'rt-${namePrefix}-aks'
  location: location
  tags: tags
  properties: {
    disableBgpRoutePropagation: false
    routes: []
  }
}

// -----------------------------------------------------------------------------
// VNet + subnets
// -----------------------------------------------------------------------------

resource vnet 'Microsoft.Network/virtualNetworks@2023-11-01' = {
  name: 'vnet-${namePrefix}'
  location: location
  tags: tags
  properties: {
    addressSpace: {
      addressPrefixes: [
        vnetAddressSpace
      ]
    }
    subnets: [
      {
        name: 'snet-agw'
        properties: {
          addressPrefix: cidrSubnet(vnetAddressSpace, 24, 1)
          networkSecurityGroup: {
            id: nsgAgw.id
          }
          serviceEndpoints: [
            {
              service: 'Microsoft.KeyVault'
            }
          ]
          privateEndpointNetworkPolicies: 'Enabled'
        }
      }
      {
        name: 'snet-aks-api'
        properties: {
          addressPrefix: cidrSubnet(vnetAddressSpace, 24, 3)
          privateEndpointNetworkPolicies: 'Enabled'
        }
      }
      {
        name: 'snet-pe'
        properties: {
          addressPrefix: cidrSubnet(vnetAddressSpace, 24, 4)
          networkSecurityGroup: {
            id: nsgPe.id
          }
          privateEndpointNetworkPolicies: 'Enabled'
        }
      }
      {
        name: 'snet-jumpbox'
        properties: {
          addressPrefix: cidrSubnet(vnetAddressSpace, 24, 5)
        }
      }
      {
        name: 'snet-aks-nodes'
        properties: {
          addressPrefix: cidrSubnet(vnetAddressSpace, 22, 2)
          networkSecurityGroup: {
            id: nsgAksNodes.id
          }
          routeTable: {
            id: rtAks.id
          }
          serviceEndpoints: [
            {
              service: 'Microsoft.KeyVault'
            }
            {
              service: 'Microsoft.Storage'
            }
          ]
        }
      }
      {
        name: 'snet-aks-pods'
        properties: {
          addressPrefix: cidrSubnet(vnetAddressSpace, 22, 4)
          delegations: [
            {
              name: 'aks-delegation'
              properties: {
                serviceName: 'Microsoft.ContainerService/managedClusters'
              }
            }
          ]
        }
      }
    ]
  }
}

// -----------------------------------------------------------------------------
// Outputs
// -----------------------------------------------------------------------------

output vnetId string = vnet.id
output vnetName string = vnet.name
output subnetIds object = {
  agw: '${vnet.id}/subnets/snet-agw'
  'aks-api': '${vnet.id}/subnets/snet-aks-api'
  pe: '${vnet.id}/subnets/snet-pe'
  jumpbox: '${vnet.id}/subnets/snet-jumpbox'
  'aks-nodes': '${vnet.id}/subnets/snet-aks-nodes'
  'aks-pods': '${vnet.id}/subnets/snet-aks-pods'
}
