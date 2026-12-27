// rg-budget.bicep
// Per-customer (per resource group) monthly budget with email warnings.
// Budgets WARN; they do not stop spending. Spending caps come from the free-trial
// spending limit or from your own teardown.

param name string

@description('Monthly amount in the billing currency of the subscription.')
param amount int

@description('First day of the current month, yyyy-MM-01. Must not be in the past month.')
param startDate string = utcNow('yyyy-MM-01')

param emails array

resource budget 'Microsoft.Consumption/budgets@2023-11-01' = {
  name: 'budget-${name}'
  properties: {
    category: 'Cost'
    amount: amount
    timeGrain: 'Monthly'
    timePeriod: {
      startDate: startDate
    }
    notifications: {
      actual50: {
        enabled: true
        operator: 'GreaterThanOrEqualTo'
        threshold: 50
        thresholdType: 'Actual'
        contactEmails: emails
      }
      actual90: {
        enabled: true
        operator: 'GreaterThanOrEqualTo'
        threshold: 90
        thresholdType: 'Actual'
        contactEmails: emails
      }
      forecast100: {
        enabled: true
        operator: 'GreaterThanOrEqualTo'
        threshold: 100
        thresholdType: 'Forecasted'
        contactEmails: emails
      }
    }
  }
}
