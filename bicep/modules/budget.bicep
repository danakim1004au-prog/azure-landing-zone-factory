// ============================================================================
// Cost guardrail module
// Subscription-level budget with escalating email notifications. MSPs live
// and die by cost control — a runaway client workload should page the
// service desk long before it shows up on the monthly invoice.
// Scope: subscription
// ============================================================================

targetScope = 'subscription'

@description('Naming prefix, e.g. "lzf-prod".')
param prefix string

@description('Monthly budget amount in the subscription billing currency.')
param amount int = 50

@description('Email address notified when thresholds are crossed.')
param alertEmail string

@description('Budget start date — must be the first day of a month, e.g. 2026-06-01.')
param startDate string

resource budget 'Microsoft.Consumption/budgets@2023-11-01' = {
  name: 'budget-${prefix}-monthly'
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
        operator: 'GreaterThan'
        threshold: 50
        contactEmails: [alertEmail]
        thresholdType: 'Actual'
      }
      actual80: {
        enabled: true
        operator: 'GreaterThan'
        threshold: 80
        contactEmails: [alertEmail]
        thresholdType: 'Actual'
      }
      forecast100: {
        enabled: true
        operator: 'GreaterThan'
        threshold: 100
        contactEmails: [alertEmail]
        thresholdType: 'Forecasted'
      }
    }
  }
}
