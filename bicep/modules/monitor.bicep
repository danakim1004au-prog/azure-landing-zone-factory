// ============================================================================
// Monitoring baseline module
// Central observability for every client landing zone:
//   - Log Analytics workspace (single pane of glass for the MSP)
//   - Action group emailing the MSP service desk
//   - Data collection rule (Linux perf + syslog via Azure Monitor Agent)
//   - Scheduled query alerts: VM heartbeat lost, sustained high CPU
//   - Activity log alert: NSG create/update/delete (change detection)
// Scope: resource group (management RG)
// ============================================================================

@description('Azure region for regional monitoring resources.')
param location string

@description('Naming prefix, e.g. "lzf-prod".')
param prefix string

@description('Email address that receives every alert (MSP service desk).')
param alertEmail string

@description('Log retention in days. 30 keeps the sandbox in the cheaper band.')
param retentionInDays int = 30

@description('Tags applied to every monitoring resource.')
param tags object

// ----------------------------------------------------------------------------
// Log Analytics workspace
// ----------------------------------------------------------------------------
resource workspace 'Microsoft.OperationalInsights/workspaces@2023-09-01' = {
  name: 'log-${prefix}'
  location: location
  tags: tags
  properties: {
    sku: {
      name: 'PerGB2018'
    }
    retentionInDays: retentionInDays
    features: {
      enableLogAccessUsingOnlyResourcePermissions: true
    }
  }
}

// ----------------------------------------------------------------------------
// Action group: email the service desk
// ----------------------------------------------------------------------------
resource actionGroup 'Microsoft.Insights/actionGroups@2023-01-01' = {
  name: 'ag-${prefix}-servicedesk'
  location: 'Global'
  tags: tags
  properties: {
    groupShortName: 'svcdesk'
    enabled: true
    emailReceivers: [
      {
        name: 'service-desk'
        emailAddress: alertEmail
        useCommonAlertSchema: true
      }
    ]
  }
}

// ----------------------------------------------------------------------------
// Data collection rule for Linux VMs (Azure Monitor Agent)
// ----------------------------------------------------------------------------
resource dcr 'Microsoft.Insights/dataCollectionRules@2023-03-11' = {
  name: 'dcr-${prefix}-linux'
  location: location
  tags: tags
  properties: {
    dataSources: {
      performanceCounters: [
        {
          name: 'perfCounters'
          streams: ['Microsoft-Perf']
          samplingFrequencyInSeconds: 60
          counterSpecifiers: [
            'Processor(*)\\% Processor Time'
            'Memory(*)\\% Used Memory'
            'Logical Disk(*)\\% Used Space'
            'Network(*)\\Total Bytes Transmitted'
            'Network(*)\\Total Bytes Received'
          ]
        }
      ]
      syslog: [
        {
          name: 'syslogBase'
          streams: ['Microsoft-Syslog']
          facilityNames: ['auth', 'authpriv', 'daemon', 'syslog']
          logLevels: ['Warning', 'Error', 'Critical', 'Alert', 'Emergency']
        }
      ]
    }
    destinations: {
      logAnalytics: [
        {
          name: 'centralWorkspace'
          workspaceResourceId: workspace.id
        }
      ]
    }
    dataFlows: [
      {
        streams: ['Microsoft-Perf', 'Microsoft-Syslog']
        destinations: ['centralWorkspace']
      }
    ]
  }
}

// ----------------------------------------------------------------------------
// Alert: VM heartbeat lost (classic MSP "server down" ticket)
// ----------------------------------------------------------------------------
resource heartbeatAlert 'Microsoft.Insights/scheduledQueryRules@2023-03-15-preview' = {
  name: 'alert-${prefix}-vm-heartbeat-lost'
  location: location
  tags: tags
  properties: {
    displayName: 'VM heartbeat lost'
    description: 'Fires when any VM reporting to the central workspace has not sent a heartbeat for 10 minutes.'
    severity: 1
    enabled: true
    scopes: [workspace.id]
    evaluationFrequency: 'PT5M'
    windowSize: 'PT10M'
    criteria: {
      allOf: [
        {
          query: '''
            Heartbeat
            | summarize LastHeartbeat = max(TimeGenerated) by Computer
            | where LastHeartbeat < ago(10m)
          '''
          timeAggregation: 'Count'
          operator: 'GreaterThan'
          threshold: 0
          failingPeriods: {
            numberOfEvaluationPeriods: 1
            minFailingPeriodsToAlert: 1
          }
        }
      ]
    }
    autoMitigate: true
    actions: {
      actionGroups: [actionGroup.id]
    }
  }
}

// ----------------------------------------------------------------------------
// Alert: sustained high CPU (capacity / runaway process)
// ----------------------------------------------------------------------------
resource cpuAlert 'Microsoft.Insights/scheduledQueryRules@2023-03-15-preview' = {
  name: 'alert-${prefix}-vm-high-cpu'
  location: location
  tags: tags
  properties: {
    displayName: 'VM sustained high CPU'
    description: 'Fires when average CPU across a 15 minute window exceeds 90% for any VM.'
    severity: 2
    enabled: true
    scopes: [workspace.id]
    evaluationFrequency: 'PT5M'
    windowSize: 'PT15M'
    criteria: {
      allOf: [
        {
          query: '''
            Perf
            | where ObjectName == "Processor" and CounterName == "% Processor Time"
            | summarize AvgCpu = avg(CounterValue) by Computer
            | where AvgCpu > 90
          '''
          timeAggregation: 'Count'
          operator: 'GreaterThan'
          threshold: 0
          failingPeriods: {
            numberOfEvaluationPeriods: 1
            minFailingPeriodsToAlert: 1
          }
        }
      ]
    }
    autoMitigate: true
    actions: {
      actionGroups: [actionGroup.id]
    }
  }
}

// ----------------------------------------------------------------------------
// Activity log alert: NSG changes anywhere in the subscription
// ----------------------------------------------------------------------------
resource nsgChangeAlert 'Microsoft.Insights/activityLogAlerts@2020-10-01' = {
  name: 'alert-${prefix}-nsg-change'
  location: 'Global'
  tags: tags
  properties: {
    enabled: true
    scopes: [subscription().id]
    condition: {
      allOf: [
        {
          field: 'category'
          equals: 'Administrative'
        }
        {
          field: 'operationName'
          equals: 'Microsoft.Network/networkSecurityGroups/write'
        }
      ]
    }
    actions: {
      actionGroups: [
        {
          actionGroupId: actionGroup.id
        }
      ]
    }
    description: 'Detects creation or modification of any NSG — unexpected changes are a common cause of client outages.'
  }
}

output workspaceId string = workspace.id
output workspaceName string = workspace.name
output dcrId string = dcr.id
output actionGroupId string = actionGroup.id
