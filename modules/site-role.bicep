// site-role.bicep
// Grants a role to a principal (e.g. a GitHub deploy identity) on ONE web app or ONE slot.
// Resource-scoped roles are the project standard: a leaked staging token can't touch production.

param siteName string

@description('Slot name, or empty for the production site itself.')
param slotName string = ''

param principalId string

@description('Role definition GUID. Default: Website Contributor.')
param roleDefinitionGuid string = 'de139f84-1756-47ae-9be6-808fbbe84772'

resource site 'Microsoft.Web/sites@2024-04-01' existing = {
  name: siteName
}

resource slot 'Microsoft.Web/sites/slots@2024-04-01' existing = if (!empty(slotName)) {
  parent: site
  name: empty(slotName) ? 'none' : slotName
}

var roleId = subscriptionResourceId('Microsoft.Authorization/roleDefinitions', roleDefinitionGuid)

resource onSite 'Microsoft.Authorization/roleAssignments@2022-04-01' = if (empty(slotName)) {
  name: guid(site.id, principalId, roleDefinitionGuid)
  scope: site
  properties: {
    principalId: principalId
    roleDefinitionId: roleId
    principalType: 'ServicePrincipal'
  }
}

resource onSlot 'Microsoft.Authorization/roleAssignments@2022-04-01' = if (!empty(slotName)) {
  name: guid(site.id, slotName, principalId, roleDefinitionGuid)
  scope: slot
  properties: {
    principalId: principalId
    roleDefinitionId: roleId
    principalType: 'ServicePrincipal'
  }
}
