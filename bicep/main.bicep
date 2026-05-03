// =============================================================================
// Root Bicep — composes the network module. Mirrors the Terraform root, scoped
// to the network layer only.
// =============================================================================

targetScope = 'resourceGroup'

@description('Short prefix for resource names (3-8 lowercase alphanumeric).')
@minLength(3)
@maxLength(8)
param prefix string

@description('Environment name (dev|stage|prod).')
@allowed([
  'dev'
  'stage'
  'prod'
])
param environment string

@description('Azure region.')
param location string = resourceGroup().location

@description('VNet address space (CIDR).')
param vnetAddressSpace string = '10.50.0.0/16'

@description('Tags applied to every resource.')
param tags object = {
  project: 'azure-aks-hipaa-platform'
  'managed-by': 'bicep'
  'data-classification': 'phi-eligible'
}

var namePrefix = '${prefix}-${environment}'

// -----------------------------------------------------------------------------
// Network module
// -----------------------------------------------------------------------------

module network 'network.bicep' = {
  name: 'network-${namePrefix}'
  params: {
    namePrefix: namePrefix
    location: location
    vnetAddressSpace: vnetAddressSpace
    tags: tags
  }
}

output vnetId string = network.outputs.vnetId
output vnetName string = network.outputs.vnetName
output subnetIds object = network.outputs.subnetIds
