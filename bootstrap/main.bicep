// bootstrap/main.bicep  (SUBSCRIPTION scope)
// Run ONCE by a human Owner (from Azure Cloud Shell) via scripts/bootstrap.sh.
// Creates everything the GitHub workflows need before they can run on their own:
//   - resource groups (platform + one per customer app)
//   - private Bicep module registry (ACR)
//   - 11 GitHub deployment identities with OIDC federated credentials
//   - least-privilege role assignments + a custom "Bicep What-If Reader" role
//   - delete locks on two app resource groups (guardrail test)
//   - a subscription budget with email alerts
targetScope = 'subscription'

@description('Azure region for everything.')
param location string = 'uksouth'

@description('Short customer/test code used in every name, 3-5 lowercase letters/digits, e.g. tst')
@minLength(3)
@maxLength(5)
param code string

@description('GitHub organisation name, e.g. acme-hosting-sandbox')
param githubOrg string

@description('Numeric GitHub organisation ID (gh api orgs/<org> --jq .id)')
param githubOrgId string

@description('Map of repo name -> { id: "<numeric repo id>", immutable: true|false }. Built by bootstrap.sh from the GitHub API.')
param repos object

@description('Email for budget and alert notifications.')
param alertEmail string

@description('Monthly subscription budget (billing currency, e.g. 40 = GBP 40).')
param budgetAmount int = 40

param budgetStartDate string = '2026-12-01'

@description('Extra Web Starter apps, one short name each, e.g. ["shop"]. Read from bootstrap/starters.txt.')
param starters array = []

var tags = {
  environment: 'sandbox'
  managedBy: 'bicep'
  project: 'christmas-test'
  owner: alertEmail
}

var kitRepo = 'platform-bicep-kit'
var helloRepo = 'cust-${code}-hello'
var notesRepo = 'cust-${code}-notes'
var kumaRepo = 'cust-${code}-kuma'

var rgPlatform = 'rg-platform-shared-${code}'
var rgHello = 'rg-cust-${code}-hello-prod'
var rgNotes = 'rg-cust-${code}-notes-prod'
var rgKuma = 'rg-cust-${code}-kuma-prod'

// Builds the OIDC "sub" claim GitHub will present. Handles both the classic (name-only)
// format and the immutable format used by repos created after 15 July 2026.
func subjectFor(org string, orgId string, repo string, repoId string, immutable bool, suffix string) string =>
  immutable ? 'repo:${org}@${orgId}/${repo}@${repoId}:${suffix}' : 'repo:${org}/${repo}:${suffix}'


var fixedIdentities = [
  {
    name: 'id-gh-${kitRepo}-publish'
    repo: kitRepo
    target: 'publish'
    rg: rgPlatform
    acr: 'push'
    subject: subjectFor(githubOrg, githubOrgId, kitRepo, repos[kitRepo].id, repos[kitRepo].immutable, 'environment:publish')
  }
  {
    name: 'id-gh-${helloRepo}-plan'
    repo: helloRepo
    target: 'plan'
    rg: rgHello
    acr: 'pull'
    subject: subjectFor(githubOrg, githubOrgId, helloRepo, repos[helloRepo].id, repos[helloRepo].immutable, 'pull_request')
  }
  {
    name: 'id-gh-${helloRepo}-infra'
    repo: helloRepo
    target: 'infra'
    rg: rgHello
    acr: 'pull'
    subject: subjectFor(githubOrg, githubOrgId, helloRepo, repos[helloRepo].id, repos[helloRepo].immutable, 'environment:infra')
  }
  {
    name: 'id-gh-${helloRepo}-production'
    repo: helloRepo
    target: 'production'
    rg: rgHello
    acr: 'none'
    subject: subjectFor(githubOrg, githubOrgId, helloRepo, repos[helloRepo].id, repos[helloRepo].immutable, 'environment:production')
  }
  {
    name: 'id-gh-${notesRepo}-plan'
    repo: notesRepo
    target: 'plan'
    rg: rgNotes
    acr: 'pull'
    subject: subjectFor(githubOrg, githubOrgId, notesRepo, repos[notesRepo].id, repos[notesRepo].immutable, 'pull_request')
  }
  {
    name: 'id-gh-${notesRepo}-infra'
    repo: notesRepo
    target: 'infra'
    rg: rgNotes
    acr: 'pull'
    subject: subjectFor(githubOrg, githubOrgId, notesRepo, repos[notesRepo].id, repos[notesRepo].immutable, 'environment:infra')
  }
  {
    name: 'id-gh-${notesRepo}-staging'
    repo: notesRepo
    target: 'staging'
    rg: rgNotes
    acr: 'none'
    subject: subjectFor(githubOrg, githubOrgId, notesRepo, repos[notesRepo].id, repos[notesRepo].immutable, 'environment:staging')
  }
  {
    name: 'id-gh-${notesRepo}-production'
    repo: notesRepo
    target: 'production'
    rg: rgNotes
    acr: 'none'
    subject: subjectFor(githubOrg, githubOrgId, notesRepo, repos[notesRepo].id, repos[notesRepo].immutable, 'environment:production')
  }
  {
    name: 'id-gh-${kumaRepo}-plan'
    repo: kumaRepo
    target: 'plan'
    rg: rgKuma
    acr: 'pull'
    subject: subjectFor(githubOrg, githubOrgId, kumaRepo, repos[kumaRepo].id, repos[kumaRepo].immutable, 'pull_request')
  }
  {
    name: 'id-gh-${kumaRepo}-infra'
    repo: kumaRepo
    target: 'infra'
    rg: rgKuma
    acr: 'pull'
    subject: subjectFor(githubOrg, githubOrgId, kumaRepo, repos[kumaRepo].id, repos[kumaRepo].immutable, 'environment:infra')
  }
  {
    name: 'id-gh-${kumaRepo}-vm-ops'
    repo: kumaRepo
    target: 'vm-ops'
    rg: rgKuma
    acr: 'none'
    subject: subjectFor(githubOrg, githubOrgId, kumaRepo, repos[kumaRepo].id, repos[kumaRepo].immutable, 'environment:vm-ops')
  }
]

// Every extra Web Starter app gets the same three identities as hello.
var starterRepos = [for s in starters: 'cust-${code}-${s}']
var starterTargets = [
  { target: 'plan', acr: 'pull', suffix: 'pull_request' }
  { target: 'infra', acr: 'pull', suffix: 'environment:infra' }
  { target: 'production', acr: 'none', suffix: 'environment:production' }
]
var starterIdentities = flatten(map(starterRepos, repo => map(starterTargets, t => {
  name: 'id-gh-${repo}-${t.target}'
  repo: repo
  target: t.target
  rg: 'rg-${repo}-prod'
  acr: t.acr
  subject: subjectFor(githubOrg, githubOrgId, repo, repos[repo].id, repos[repo].immutable, t.suffix)
})))
var identities = concat(fixedIdentities, starterIdentities)

resource platformRg 'Microsoft.Resources/resourceGroups@2024-03-01' = {
  name: rgPlatform
  location: location
  tags: tags
}

resource appRgs 'Microsoft.Resources/resourceGroups@2024-03-01' = [for rg in concat([rgHello, rgNotes, rgKuma], map(starterRepos, repo => 'rg-${repo}-prod')): {
  name: rg
  location: location
  tags: union(tags, {
    customer: code
  })
}]

// Custom role: can read everything and run validate/what-if, but cannot change anything.
resource whatIfRole 'Microsoft.Authorization/roleDefinitions@2022-04-01' = {
  name: guid(subscription().id, 'bicep-what-if-reader')
  properties: {
    roleName: 'Bicep What-If Reader (${code})'
    description: 'Read resources and preview Bicep/ARM deployments. Used by pull-request checks.'
    type: 'CustomRole'
    assignableScopes: [
      subscription().id
    ]
    permissions: [
      {
        actions: [
          '*/read'
          'Microsoft.Resources/deployments/validate/action'
          'Microsoft.Resources/deployments/whatIf/action'
        ]
        notActions: []
      }
    ]
  }
}

module platform 'platform.bicep' = {
  name: 'platform'
  scope: platformRg
  params: {
    location: location
    code: code
    identities: identities
    tags: tags
  }
}

// identities[] index map: 1 hello-plan, 2 hello-infra, 4 notes-plan, 5 notes-infra, 8 kuma-plan, 9 kuma-infra
module helloAccess 'rg-access.bicep' = {
  name: 'access-hello'
  scope: resourceGroup(rgHello)
  dependsOn: [
    appRgs
  ]
  params: {
    planPrincipalId: platform.outputs.identityInfo[1].principalId
    infraPrincipalId: platform.outputs.identityInfo[2].principalId
    whatIfRoleId: whatIfRole.id
    addDeleteLock: true
  }
}

module notesAccess 'rg-access.bicep' = {
  name: 'access-notes'
  scope: resourceGroup(rgNotes)
  dependsOn: [
    appRgs
  ]
  params: {
    planPrincipalId: platform.outputs.identityInfo[4].principalId
    infraPrincipalId: platform.outputs.identityInfo[5].principalId
    whatIfRoleId: whatIfRole.id
    addDeleteLock: true
  }
}

// No delete lock on the VM resource group: a lock stops Azure Backup cleaning up old
// restore points, and backups start failing after about 18 days.
module kumaAccess 'rg-access.bicep' = {
  name: 'access-kuma'
  scope: resourceGroup(rgKuma)
  dependsOn: [
    appRgs
  ]
  params: {
    planPrincipalId: platform.outputs.identityInfo[8].principalId
    infraPrincipalId: platform.outputs.identityInfo[9].principalId
    whatIfRoleId: whatIfRole.id
    addDeleteLock: false
  }
}

// Extra Web Starter apps: their identities follow the 11 fixed ones, three per app.
module starterAccess 'rg-access.bicep' = [for (repo, i) in starterRepos: {
  name: 'access-${starters[i]}'
  scope: resourceGroup('rg-${repo}-prod')
  dependsOn: [
    appRgs
  ]
  params: {
    planPrincipalId: platform.outputs.identityInfo[length(fixedIdentities) + i * 3].principalId
    infraPrincipalId: platform.outputs.identityInfo[length(fixedIdentities) + i * 3 + 1].principalId
    whatIfRoleId: whatIfRole.id
    addDeleteLock: true
  }
}]

resource budget 'Microsoft.Consumption/budgets@2023-11-01' = {
  name: 'budget-sandbox-${code}'
  properties: {
    category: 'Cost'
    amount: budgetAmount
    timeGrain: 'Monthly'
    timePeriod: {
      startDate: budgetStartDate
    }
    notifications: {
      actual25: {
        enabled: true
        operator: 'GreaterThanOrEqualTo'
        threshold: 25
        thresholdType: 'Actual'
        contactEmails: [
          alertEmail
        ]
      }
      actual50: {
        enabled: true
        operator: 'GreaterThanOrEqualTo'
        threshold: 50
        thresholdType: 'Actual'
        contactEmails: [
          alertEmail
        ]
      }
      actual80: {
        enabled: true
        operator: 'GreaterThanOrEqualTo'
        threshold: 80
        thresholdType: 'Actual'
        contactEmails: [
          alertEmail
        ]
      }
      forecast100: {
        enabled: true
        operator: 'GreaterThanOrEqualTo'
        threshold: 100
        thresholdType: 'Forecasted'
        contactEmails: [
          alertEmail
        ]
      }
    }
  }
}

output acrName string = platform.outputs.acrName
output acrLoginServer string = platform.outputs.acrLoginServer
output identities array = platform.outputs.identityInfo
output tenantId string = tenant().tenantId
output subscriptionId string = subscription().subscriptionId
