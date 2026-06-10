// ============================================================================
// Landing Zone Factory — orchestrator
// Stamps out an MSP-style hub-spoke landing zone from a single client list:
//
//   rg-<prefix>-management    Log Analytics, DCR, alerts, action group
//   rg-<prefix>-connectivity  Hub VNet, Azure Firewall, Bastion
//   rg-<prefix>-<client>      Spoke VNet, NSG, UDR, peering, optional VM
//   subscription scope        Policy initiative + assignment, budget
//
// Onboarding a new client = adding one object to the `clients` parameter
// and re-running the deployment. Nothing else changes.
// Scope: subscription
// ============================================================================

targetScope = 'subscription'

@description('Azure region for all resources.')
param location string = 'australiaeast'

@description('Naming prefix for every resource, e.g. "lzf-prod".')
param prefix string = 'lzf'

@description('Email address for alerts and budget notifications.')
param alertEmail string

@description('''
Clients to onboard. Each entry stamps out a full spoke. Example:
{
  name: 'contoso'             // short, lowercase, used in resource names
  addressSpace: '10.1.0.0/24'
  workloadSubnet: '10.1.0.0/25'
  dataSubnet: '10.1.0.128/25'
  deployVm: true              // demo workload VM wired into monitoring
}
''')
param clients array

@description('Deploy Azure Firewall in the hub (~AUD 2.90/hr — main cost driver).')
param deployFirewall bool = true

@description('Deploy Azure Bastion in the hub (~AUD 0.29/hr).')
param deployBastion bool = true

@description('Admin username for demo workload VMs.')
param vmAdminUsername string = 'lzfadmin'

@description('Admin password for demo workload VMs.')
@secure()
param vmAdminPassword string = ''

@description('Monthly budget amount (subscription billing currency).')
param budgetAmount int = 50

@description('Budget start date — first day of the current month, e.g. 2026-06-01.')
param budgetStartDate string = '2026-06-01'

@description('Allowed regions for the policy guardrail.')
param allowedLocations array = ['australiaeast', 'australiasoutheast']

var tags = {
  project: 'azure-landing-zone-factory'
  managedBy: 'bicep'
  environment: prefix
}

// ----------------------------------------------------------------------------
// Resource groups
// ----------------------------------------------------------------------------
resource rgManagement 'Microsoft.Resources/resourceGroups@2024-03-01' = {
  name: 'rg-${prefix}-management'
  location: location
  tags: union(tags, { client: 'shared' })
}

resource rgConnectivity 'Microsoft.Resources/resourceGroups@2024-03-01' = {
  name: 'rg-${prefix}-connectivity'
  location: location
  tags: union(tags, { client: 'shared' })
}

resource rgClients 'Microsoft.Resources/resourceGroups@2024-03-01' = [
  for client in clients: {
    name: 'rg-${prefix}-${client.name}'
    location: location
    tags: union(tags, { client: client.name })
  }
]

// ----------------------------------------------------------------------------
// Monitoring baseline (deploy first — everything else sends diagnostics here)
// ----------------------------------------------------------------------------
module monitor 'modules/monitor.bicep' = {
  name: 'deploy-monitor'
  scope: rgManagement
  params: {
    location: location
    prefix: prefix
    alertEmail: alertEmail
    tags: tags
  }
}

// ----------------------------------------------------------------------------
// Hub network
// ----------------------------------------------------------------------------
module hub 'modules/hub.bicep' = {
  name: 'deploy-hub'
  scope: rgConnectivity
  params: {
    location: location
    prefix: prefix
    hubAddressSpace: '10.0.0.0/22'
    firewallSubnetCidr: '10.0.0.0/26'
    bastionSubnetCidr: '10.0.0.64/26'
    sharedSubnetCidr: '10.0.1.0/24'
    deployFirewall: deployFirewall
    deployBastion: deployBastion
    logAnalyticsWorkspaceId: monitor.outputs.workspaceId
    tags: tags
  }
}

// ----------------------------------------------------------------------------
// Client spokes — one per entry in `clients`
// ----------------------------------------------------------------------------
module spokes 'modules/spoke.bicep' = [
  for (client, i) in clients: {
    name: 'deploy-spoke-${client.name}'
    scope: rgClients[i]
    params: {
      location: location
      prefix: prefix
      clientName: client.name
      spokeAddressSpace: client.addressSpace
      workloadSubnetCidr: client.workloadSubnet
      dataSubnetCidr: client.dataSubnet
      hubVnetId: hub.outputs.hubVnetId
      firewallPrivateIp: hub.outputs.firewallPrivateIp
      logAnalyticsWorkspaceId: monitor.outputs.workspaceId
      tags: union(tags, { client: client.name })
    }
  }
]

// Return half of each peering, created in the hub resource group
module hubPeerings 'modules/hub-peering.bicep' = [
  for (client, i) in clients: {
    name: 'deploy-hub-peering-${client.name}'
    scope: rgConnectivity
    params: {
      hubVnetName: hub.outputs.hubVnetName
      clientName: client.name
      spokeVnetId: spokes[i].outputs.spokeVnetId
    }
  }
]

// ----------------------------------------------------------------------------
// Optional demo workload VMs (only when the client opts in AND a password set)
// ----------------------------------------------------------------------------
module workloadVms 'modules/workload-vm.bicep' = [
  for (client, i) in clients: if (client.deployVm && !empty(vmAdminPassword)) {
    name: 'deploy-vm-${client.name}'
    scope: rgClients[i]
    params: {
      location: location
      prefix: prefix
      clientName: client.name
      subnetId: spokes[i].outputs.workloadSubnetId
      dcrId: monitor.outputs.dcrId
      adminUsername: vmAdminUsername
      adminPassword: vmAdminPassword
      tags: union(tags, { client: client.name })
    }
  }
]

// ----------------------------------------------------------------------------
// Subscription-scope governance + cost guardrails
// ----------------------------------------------------------------------------
module policy 'modules/policy.bicep' = {
  name: 'deploy-policy'
  params: {
    prefix: prefix
    allowedLocations: allowedLocations
  }
}

module budget 'modules/budget.bicep' = {
  name: 'deploy-budget'
  params: {
    prefix: prefix
    amount: budgetAmount
    alertEmail: alertEmail
    startDate: budgetStartDate
  }
}

// ----------------------------------------------------------------------------
// Outputs — used by validation and teardown scripts
// ----------------------------------------------------------------------------
output workspaceName string = monitor.outputs.workspaceName
output hubVnetId string = hub.outputs.hubVnetId
output firewallPrivateIp string = hub.outputs.firewallPrivateIp
output clientResourceGroups array = [for (client, i) in clients: rgClients[i].name]
