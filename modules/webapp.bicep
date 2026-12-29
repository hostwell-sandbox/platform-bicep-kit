// webapp.bicep
// Linux web app with the platform's security baseline, optional staging slot, and logs to Log Analytics.
// Baseline: HTTPS only, TLS 1.2+, FTP off, basic (publish-profile) auth off so deployments must
// use Entra ID / OIDC, health check on, platform logs shipped to the customer's workspace.

@description('Site name (global DNS name): <name>.azurewebsites.net')
param name string

param location string = resourceGroup().location

@description('Resource ID of the App Service plan')
param planId string

@description('Runtime stack, e.g. NODE|24-lts or DOTNETCORE|10.0')
param linuxFxVersion string

@description('Startup command. Empty = platform default.')
param appCommandLine string = ''

@description('Path the platform pings to decide if an instance is healthy.')
param healthCheckPath string = '/health'

@description('Always On keeps the app loaded. Not available on F1.')
param alwaysOn bool = true

@description('Extra app settings as an object: { KEY: "value" }')
param appSettings object = {}

@description('Application Insights connection string (empty = skip).')
param appInsightsConnectionString string = ''

@description('Optional user-assigned managed identity resource ID (used e.g. for SQL access).')
param userAssignedIdentityId string = ''

@description('Create a "staging" deployment slot (needs S1/P0v3 or above).')
param createStagingSlot bool = false

@description('App setting names that stay with the slot during a swap ("sticky").')
param stickySettingNames array = []

@description('Log Analytics workspace ID for diagnostic logs (empty = skip).')
param workspaceId string = ''

param tags object = {}

var identityBlock = empty(userAssignedIdentityId)
  ? {
      type: 'SystemAssigned'
    }
  : {
      type: 'SystemAssigned, UserAssigned'
      userAssignedIdentities: {
        '${userAssignedIdentityId}': {}
      }
    }

var baseSettings = empty(appInsightsConnectionString)
  ? {}
  : {
      APPLICATIONINSIGHTS_CONNECTION_STRING: appInsightsConnectionString
      ApplicationInsightsAgent_EXTENSION_VERSION: '~3'
    }

// Settings that are the same in production and staging
var commonSettings = union(baseSettings, appSettings, {
  // We deploy pre-built zips, so no server-side build is needed.
  SCM_DO_BUILD_DURING_DEPLOYMENT: 'false'
  // Warm the staging slot on this path before a swap completes.
  WEBSITE_SWAP_WARMUP_PING_PATH: healthCheckPath
  WEBSITE_SWAP_WARMUP_PING_STATUSES: '200'
})

var prodSettings = [for k in items(union(commonSettings, { SLOT_NAME: 'production' })): {
  name: k.key
  value: string(k.value)
}]

var stagingSettings = [for k in items(union(commonSettings, { SLOT_NAME: 'staging' })): {
  name: k.key
  value: string(k.value)
}]

var siteConfigBase = {
  linuxFxVersion: linuxFxVersion
  appCommandLine: appCommandLine
  alwaysOn: alwaysOn
  healthCheckPath: healthCheckPath
  ftpsState: 'Disabled'
  minTlsVersion: '1.2'
  scmMinTlsVersion: '1.2'
  http20Enabled: true
  use32BitWorkerProcess: false
}

resource site 'Microsoft.Web/sites@2024-04-01' = {
  name: name
  location: location
  tags: union(tags, { kitModule: 'webapp@v0.2.0' })
  kind: 'app,linux'
  identity: identityBlock
  properties: {
    serverFarmId: planId
    httpsOnly: true
    clientAffinityEnabled: false
    publicNetworkAccess: 'Enabled'
    siteConfig: union(siteConfigBase, {
      appSettings: prodSettings
    })
  }
}

// Turn off FTP and "publish profile" (basic auth) deployment. Forces RBAC/OIDC deployments.
resource ftpPolicy 'Microsoft.Web/sites/basicPublishingCredentialsPolicies@2024-04-01' = {
  parent: site
  name: 'ftp'
  properties: {
    allow: false
  }
}

resource scmPolicy 'Microsoft.Web/sites/basicPublishingCredentialsPolicies@2024-04-01' = {
  parent: site
  name: 'scm'
  properties: {
    allow: false
  }
}

resource slot 'Microsoft.Web/sites/slots@2024-04-01' = if (createStagingSlot) {
  parent: site
  name: 'staging'
  location: location
  tags: tags
  kind: 'app,linux'
  identity: identityBlock
  properties: {
    serverFarmId: planId
    httpsOnly: true
    clientAffinityEnabled: false
    siteConfig: union(siteConfigBase, {
      appSettings: stagingSettings
    })
  }
}

resource slotFtpPolicy 'Microsoft.Web/sites/slots/basicPublishingCredentialsPolicies@2024-04-01' = if (createStagingSlot) {
  parent: slot
  name: 'ftp'
  properties: {
    allow: false
  }
}

resource slotScmPolicy 'Microsoft.Web/sites/slots/basicPublishingCredentialsPolicies@2024-04-01' = if (createStagingSlot) {
  parent: slot
  name: 'scm'
  properties: {
    allow: false
  }
}

// Sticky settings: SLOT_NAME always sticks so each slot knows who it is.
resource slotConfigNames 'Microsoft.Web/sites/config@2024-04-01' = if (createStagingSlot) {
  parent: site
  name: 'slotConfigNames'
  properties: {
    appSettingNames: union([
      'SLOT_NAME'
    ], stickySettingNames)
  }
}

resource diag 'Microsoft.Insights/diagnosticSettings@2021-05-01-preview' = if (!empty(workspaceId)) {
  name: 'to-log-analytics'
  scope: site
  properties: {
    workspaceId: workspaceId
    logs: [
      {
        category: 'AppServiceHTTPLogs'
        enabled: true
      }
      {
        category: 'AppServiceConsoleLogs'
        enabled: true
      }
      {
        category: 'AppServiceAppLogs'
        enabled: true
      }
      {
        category: 'AppServicePlatformLogs'
        enabled: true
      }
    ]
    metrics: [
      {
        category: 'AllMetrics'
        enabled: true
      }
    ]
  }
}

output id string = site.id
output name string = site.name
output defaultHostName string = site.properties.defaultHostName
output stagingHostName string = createStagingSlot ? slot!.properties.defaultHostName : ''
output principalId string = site.identity.principalId
