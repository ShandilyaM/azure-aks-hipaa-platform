using '../main.bicep'

param prefix = 'shndlya'
param environment = 'dev'
param location = 'westus3'
param vnetAddressSpace = '10.50.0.0/16'

param tags = {
  project: 'azure-aks-hipaa-platform'
  environment: 'dev'
  owner: 'platform-eng'
  'cost-center': 'shared-services'
  'data-classification': 'phi-eligible'
  'managed-by': 'bicep'
}
