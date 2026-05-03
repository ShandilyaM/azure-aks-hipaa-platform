using '../main.bicep'

param prefix = 'shndlya'
param environment = 'prod'
param location = 'westus3'
param vnetAddressSpace = '10.60.0.0/16'

param tags = {
  project: 'azure-aks-hipaa-platform'
  environment: 'prod'
  owner: 'platform-eng'
  'cost-center': 'shared-services'
  'data-classification': 'phi-eligible'
  'managed-by': 'bicep'
  'compliance-scope': 'hipaa-hitrust'
  'change-control': 'required'
}
