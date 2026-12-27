// availability-test.bicep
// Application Insights "standard" availability test: Microsoft pings a URL from several
// regions and alerts if it fails. Used to watch the watcher (Uptime Kuma) from outside.

param name string

param location string = resourceGroup().location

param appInsightsId string

param url string

@description('Seconds between tests: 300, 600 or 900.')
@allowed([
  300
  600
  900
])
param frequency int = 900

param actionGroupId string

param tags object = {}

var hiddenLink = {
  'hidden-link:${appInsightsId}': 'Resource'
}

resource test 'Microsoft.Insights/webtests@2022-06-15' = {
  name: 'webtest-${name}'
  location: location
  tags: union(tags, hiddenLink)
  kind: 'standard'
  properties: {
    SyntheticMonitorId: 'webtest-${name}'
    Name: 'Availability ${name}'
    Enabled: true
    Frequency: frequency
    Timeout: 30
    Kind: 'standard'
    RetryEnabled: true
    Locations: [
      {
        Id: 'emea-gb-db3-azr' // UK South
      }
      {
        Id: 'emea-nl-ams-azr' // West Europe
      }
      {
        Id: 'us-va-ash-azr' // East US
      }
    ]
    Request: {
      RequestUrl: url
      HttpVerb: 'GET'
      ParseDependentRequests: false
    }
    ValidationRules: {
      ExpectedHttpStatusCode: 200
      SSLCheck: true
      SSLCertRemainingLifetimeCheck: 7
    }
  }
}

resource alert 'Microsoft.Insights/metricAlerts@2018-03-01' = {
  name: 'alert-availability-${name}'
  location: 'global'
  tags: tags
  properties: {
    severity: 1
    enabled: true
    scopes: [
      test.id
      appInsightsId
    ]
    evaluationFrequency: 'PT5M'
    windowSize: 'PT15M'
    criteria: {
      'odata.type': 'Microsoft.Azure.Monitor.WebtestLocationAvailabilityCriteria'
      webTestId: test.id
      componentId: appInsightsId
      failedLocationCount: 2
    }
    actions: [
      {
        actionGroupId: actionGroupId
      }
    ]
  }
}
