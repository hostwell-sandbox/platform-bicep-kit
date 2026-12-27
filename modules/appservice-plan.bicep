// appservice-plan.bicep
// Linux App Service plan. The plan is the "server" you pay for; apps on it share its CPU/RAM.

@description('Plan name, e.g. asp-cust-tst-hello-prod')
param name string

param location string = resourceGroup().location

@description('F1 (free), B1 (Web Starter), S1 (fallback with slots), P0v3 (Web Pro).')
@allowed([
  'F1'
  'B1'
  'B2'
  'S1'
  'P0v3'
  'P1v3'
])
param skuName string = 'B1'

@description('Number of instances (workers). 1 for the sandbox.')
@minValue(1)
@maxValue(3)
param capacity int = 1

param tags object = {}

var tierMap = {
  F1: 'Free'
  B1: 'Basic'
  B2: 'Basic'
  S1: 'Standard'
  P0v3: 'Premium0V3'
  P1v3: 'PremiumV3'
}

resource plan 'Microsoft.Web/serverfarms@2024-04-01' = {
  name: name
  location: location
  tags: tags
  kind: 'linux'
  sku: {
    name: skuName
    tier: tierMap[skuName]
    capacity: capacity
  }
  properties: {
    reserved: true // true = Linux
  }
}

output id string = plan.id
output name string = plan.name
output supportsSlots bool = contains([
  'S1'
  'P0v3'
  'P1v3'
], skuName)
output supportsAlwaysOn bool = skuName != 'F1'
