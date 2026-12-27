// monitoring.bicep
// One Log Analytics workspace + one workspace-based Application Insights per customer app.
// A per-app workspace keeps each customer's logs in their own resource group (isolation,
// simple deletion for UK GDPR erasure, clean per-customer cost reporting).

@description('Base name, e.g. cust-tst-hello-prod')
param name string

param location string = resourceGroup().location

@description('Days to keep logs. 30 is the free retention period for Log Analytics.')
@minValue(30)
@maxValue(730)
param retentionInDays int = 30

@description('Hard daily ingestion cap in GB. Stops a chatty app burning credit. -1 = no cap.')
param dailyQuotaGb int = 1

param tags object = {}

resource workspace 'Microsoft.OperationalInsights/workspaces@2023-09-01' = {
  name: 'log-${name}'
  location: location
  tags: tags
  properties: {
    sku: {
      name: 'PerGB2018'
    }
    retentionInDays: retentionInDays
    workspaceCapping: {
      dailyQuotaGb: dailyQuotaGb
    }
    features: {
      enableLogAccessUsingOnlyResourcePermissions: true
    }
  }
}

resource appInsights 'Microsoft.Insights/components@2020-02-02' = {
  name: 'appi-${name}'
  location: location
  kind: 'web'
  tags: tags
  properties: {
    Application_Type: 'web'
    WorkspaceResourceId: workspace.id
    IngestionMode: 'LogAnalytics'
    DisableLocalAuth: false
  }
}

output workspaceId string = workspace.id
output workspaceName string = workspace.name
output appInsightsId string = appInsights.id
output appInsightsName string = appInsights.name
output appInsightsConnectionString string = appInsights.properties.ConnectionString
