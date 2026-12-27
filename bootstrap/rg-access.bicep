// rg-access.bicep (resource group scope: one customer app resource group)
// Gives the app's GitHub identities exactly what they need on THIS resource group:
//   plan  -> custom "Bicep What-If Reader" (read + validate + what-if, cannot change anything)
//   infra -> Contributor (create/update resources) + Role Based Access Control Administrator
//            CONSTRAINED by a condition so it can only hand out Website Contributor,
//            Virtual Machine Contributor or Reader - never Owner/Contributor/User Access Admin.

param planPrincipalId string
param infraPrincipalId string
param whatIfRoleId string

@description('Put a CanNotDelete lock on the resource group.')
param addDeleteLock bool = false

var contributor = 'b24988ac-6180-42a0-ab88-20f7382dd24c'
var rbacAdmin = 'f58310d9-a9f6-439a-9e8d-f62e7b41a168'

// Roles the infra identity is allowed to grant (Website Contributor, VM Contributor, Reader)
var allowed = 'de139f84-1756-47ae-9be6-808fbbe84772, 9980e02c-c2be-4d73-94e8-173b1dc7cf3c, acdd72a7-3385-48ef-bd42-f606fba81ae7'
var condition = '((!(ActionMatches{\'Microsoft.Authorization/roleAssignments/write\'})) OR (@Request[Microsoft.Authorization/roleAssignments:RoleDefinitionId] ForAnyOfAnyValues:GuidEquals {${allowed}})) AND ((!(ActionMatches{\'Microsoft.Authorization/roleAssignments/delete\'})) OR (@Resource[Microsoft.Authorization/roleAssignments:RoleDefinitionId] ForAnyOfAnyValues:GuidEquals {${allowed}}))'

resource planRole 'Microsoft.Authorization/roleAssignments@2022-04-01' = {
  name: guid(resourceGroup().id, planPrincipalId, whatIfRoleId)
  properties: {
    principalId: planPrincipalId
    roleDefinitionId: whatIfRoleId
    principalType: 'ServicePrincipal'
  }
}

resource infraContributor 'Microsoft.Authorization/roleAssignments@2022-04-01' = {
  name: guid(resourceGroup().id, infraPrincipalId, contributor)
  properties: {
    principalId: infraPrincipalId
    roleDefinitionId: subscriptionResourceId('Microsoft.Authorization/roleDefinitions', contributor)
    principalType: 'ServicePrincipal'
  }
}

resource infraRbacAdmin 'Microsoft.Authorization/roleAssignments@2022-04-01' = {
  name: guid(resourceGroup().id, infraPrincipalId, rbacAdmin)
  properties: {
    principalId: infraPrincipalId
    roleDefinitionId: subscriptionResourceId('Microsoft.Authorization/roleDefinitions', rbacAdmin)
    principalType: 'ServicePrincipal'
    description: 'May only assign Website Contributor, Virtual Machine Contributor or Reader'
    conditionVersion: '2.0'
    condition: condition
  }
}

resource lock 'Microsoft.Authorization/locks@2020-05-01' = if (addDeleteLock) {
  name: 'lock-cannot-delete'
  properties: {
    level: 'CanNotDelete'
    notes: 'Guardrail test: deployments and identities cannot delete this resource group or its resources.'
  }
}
