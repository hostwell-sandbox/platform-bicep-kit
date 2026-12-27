// action-group.bicep
// Who gets told when an alert fires. Email only for the sandbox.

param name string

@description('Up to 12 characters, shown in SMS/email subject lines.')
@maxLength(12)
param shortName string

param emails array

param tags object = {}

resource ag 'Microsoft.Insights/actionGroups@2023-01-01' = {
  name: 'ag-${name}'
  location: 'global'
  tags: tags
  properties: {
    groupShortName: shortName
    enabled: true
    emailReceivers: [for (e, i) in emails: {
      name: 'email-${i}'
      emailAddress: e
      useCommonAlertSchema: true
    }]
  }
}

output id string = ag.id
