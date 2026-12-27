// platform.bicep (resource group scope: rg-platform-shared-<code>)
// Shared platform pieces: the private Bicep module registry (ACR) and the GitHub
// deployment identities (user-assigned managed identities + OIDC federated credentials).

param location string
param code string
param identities array
param tags object

// Container registry used as a PRIVATE BICEP MODULE REGISTRY (br:<acr>.azurecr.io/bicep/modules/<name>:<version>)
// Standard tier is included free for 12 months in the Azure free account.
resource acr 'Microsoft.ContainerRegistry/registries@2023-07-01' = {
  name: take('acrplat${code}${uniqueString(subscription().id)}', 50)
  location: location
  tags: tags
  sku: {
    name: 'Standard'
  }
  properties: {
    adminUserEnabled: false // no shared passwords: access is Entra ID + RBAC only
    publicNetworkAccess: 'Enabled'
  }
}

resource ids 'Microsoft.ManagedIdentity/userAssignedIdentities@2023-01-31' = [for i in identities: {
  name: i.name
  location: location
  tags: union(tags, {
    repo: i.repo
    target: i.target
  })
}]

// One federated credential per identity: "trust tokens from THIS repo + THIS environment (or PRs)".
@batchSize(1)
resource fics 'Microsoft.ManagedIdentity/userAssignedIdentities/federatedIdentityCredentials@2023-01-31' = [for (i, n) in identities: {
  parent: ids[n]
  name: 'github-${i.target}'
  properties: {
    issuer: 'https://token.actions.githubusercontent.com'
    subject: i.subject
    audiences: [
      'api://AzureADTokenExchange'
    ]
  }
}]

var acrPull = '7f951dda-4ed3-4680-a7ca-43fe172d538d'
var acrPush = '8311e382-0749-4cb8-b61a-304f252e45ec'

// plan + infra identities can PULL modules; the kit publisher can PUSH them.
resource acrRoles 'Microsoft.Authorization/roleAssignments@2022-04-01' = [for (i, n) in identities: if (i.acr != 'none') {
  name: guid(acr.id, i.name, i.acr)
  scope: acr
  properties: {
    principalId: ids[n].properties.principalId
    roleDefinitionId: subscriptionResourceId('Microsoft.Authorization/roleDefinitions', i.acr == 'push' ? acrPush : acrPull)
    principalType: 'ServicePrincipal'
  }
}]

output acrName string = acr.name
output acrLoginServer string = acr.properties.loginServer
output identityInfo array = [for (i, n) in identities: {
  name: i.name
  repo: i.repo
  target: i.target
  rg: i.rg
  clientId: ids[n].properties.clientId
  principalId: ids[n].properties.principalId
  subject: i.subject
}]
