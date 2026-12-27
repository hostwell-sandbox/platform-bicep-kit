// metric-alert.bicep
// One generic metric alert. Reused for web 5xx, health check status, VM CPU, VM availability.

param name string

param targetResourceId string

@description('e.g. Microsoft.Web/sites or Microsoft.Compute/virtualMachines')
param metricNamespace string

@description('e.g. Http5xx, HealthCheckStatus, Percentage CPU, VmAvailabilityMetric')
param metricName string

@allowed([
  'GreaterThan'
  'GreaterThanOrEqual'
  'LessThan'
  'LessThanOrEqual'
])
param operator string = 'GreaterThan'

param threshold int

@allowed([
  'Average'
  'Minimum'
  'Maximum'
  'Total'
  'Count'
])
param aggregation string = 'Total'

@description('0 = critical ... 4 = verbose')
@minValue(0)
@maxValue(4)
param severity int = 2

@description('How often the rule is evaluated (ISO 8601).')
param evaluationFrequency string = 'PT5M'

@description('Look-back window (ISO 8601).')
param windowSize string = 'PT15M'

param actionGroupId string

param tags object = {}

resource alert 'Microsoft.Insights/metricAlerts@2018-03-01' = {
  name: name
  location: 'global'
  tags: tags
  properties: {
    severity: severity
    enabled: true
    scopes: [
      targetResourceId
    ]
    evaluationFrequency: evaluationFrequency
    windowSize: windowSize
    autoMitigate: true
    criteria: {
      'odata.type': 'Microsoft.Azure.Monitor.SingleResourceMultipleMetricCriteria'
      allOf: [
        {
          name: 'c1'
          criterionType: 'StaticThresholdCriterion'
          metricNamespace: metricNamespace
          metricName: metricName
          operator: operator
          threshold: threshold
          timeAggregation: aggregation
        }
      ]
    }
    actions: [
      {
        actionGroupId: actionGroupId
      }
    ]
  }
}
