// sql-free.bicep
// Logical SQL server (Entra ID-only sign-in, no SQL passwords) + one database on the
// Azure SQL Database FREE OFFER (100,000 vCore-seconds + 32 GB per month, auto-pauses).

@description('Server name (global DNS name): <name>.database.windows.net')
param serverName string

param databaseName string

param location string = resourceGroup().location

@description('Entra ID admin login name shown in the portal (your email/UPN).')
param entraAdminLogin string

@description('Entra ID object ID of the admin user or group.')
param entraAdminObjectId string

@allowed([
  'User'
  'Group'
  'Application'
])
param entraAdminType string = 'User'

@description('Let any Azure service (incl. App Service) reach the server. Sandbox only; production uses private endpoints.')
param allowAzureServices bool = true

@description('Optional public IP of your workstation for the portal query editor / sqlcmd. Empty = none.')
param clientIp string = ''

@description('Max vCores the serverless DB may scale to (free offer allows up to 4).')
@allowed([
  1
  2
  4
])
param maxVCores int = 2

@description('AutoPause = never bill (DB sleeps until next month when the free amount runs out). BillOverUsage = keep running and bill.')
@allowed([
  'AutoPause'
  'BillOverUsage'
])
param freeLimitExhaustionBehavior string = 'AutoPause'

param tags object = {}

resource server 'Microsoft.Sql/servers@2023-08-01' = {
  name: serverName
  location: location
  tags: tags
  properties: {
    minimalTlsVersion: '1.2'
    publicNetworkAccess: 'Enabled'
    administrators: {
      administratorType: 'ActiveDirectory'
      azureADOnlyAuthentication: true
      login: entraAdminLogin
      sid: entraAdminObjectId
      principalType: entraAdminType
      tenantId: subscription().tenantId
    }
  }
}

resource allowAzure 'Microsoft.Sql/servers/firewallRules@2023-08-01' = if (allowAzureServices) {
  parent: server
  name: 'AllowAllWindowsAzureIps'
  properties: {
    startIpAddress: '0.0.0.0'
    endIpAddress: '0.0.0.0'
  }
}

resource allowClient 'Microsoft.Sql/servers/firewallRules@2023-08-01' = if (!empty(clientIp)) {
  parent: server
  name: 'AllowAdminWorkstation'
  properties: {
    startIpAddress: clientIp
    endIpAddress: clientIp
  }
}

resource db 'Microsoft.Sql/servers/databases@2023-08-01' = {
  parent: server
  name: databaseName
  location: location
  tags: tags
  sku: {
    name: 'GP_S_Gen5_${maxVCores}'
    tier: 'GeneralPurpose'
    family: 'Gen5'
    capacity: maxVCores
  }
  properties: {
    useFreeLimit: true
    freeLimitExhaustionBehavior: freeLimitExhaustionBehavior
    minCapacity: json('0.5')
    maxSizeBytes: 34359738368 // 32 GB, the free-offer data limit
    requestedBackupStorageRedundancy: 'Local'
    zoneRedundant: false
  }
}

output serverFqdn string = server.properties.fullyQualifiedDomainName
output serverName string = server.name
output databaseName string = db.name
output databaseId string = db.id
