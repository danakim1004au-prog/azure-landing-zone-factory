// ============================================================================
// Hub network module
// Deploys the shared "hub" of the hub-spoke topology:
//   - Hub virtual network with firewall / bastion / shared-services subnets
//   - Azure Firewall (Standard) + firewall policy with baseline rules
//   - Azure Bastion (Basic) for secure VM access without public IPs
//   - Diagnostic settings wired to the central Log Analytics workspace
// Scope: resource group (connectivity RG)
// ============================================================================

@description('Azure region for all hub resources.')
param location string

@description('Naming prefix, e.g. "lzf-prod".')
param prefix string

@description('Address space of the hub VNet, e.g. 10.0.0.0/22.')
param hubAddressSpace string

@description('AzureFirewallSubnet CIDR (minimum /26).')
param firewallSubnetCidr string

@description('AzureBastionSubnet CIDR (minimum /26).')
param bastionSubnetCidr string

@description('Shared services subnet CIDR (DNS forwarders, jump tooling, etc.).')
param sharedSubnetCidr string

@description('Deploy Azure Firewall. Disable to cut cost when only testing peering/NSGs.')
param deployFirewall bool = true

@description('Deploy Azure Bastion. Disable to cut cost.')
param deployBastion bool = true

@description('Resource ID of the central Log Analytics workspace for diagnostics.')
param logAnalyticsWorkspaceId string

@description('Tags applied to every hub resource.')
param tags object

// ----------------------------------------------------------------------------
// Hub virtual network
// ----------------------------------------------------------------------------
resource hubVnet 'Microsoft.Network/virtualNetworks@2023-11-01' = {
  name: 'vnet-${prefix}-hub'
  location: location
  tags: tags
  properties: {
    addressSpace: {
      addressPrefixes: [hubAddressSpace]
    }
    subnets: [
      {
        // Name is mandated by Azure Firewall
        name: 'AzureFirewallSubnet'
        properties: {
          addressPrefix: firewallSubnetCidr
        }
      }
      {
        // Name is mandated by Azure Bastion
        name: 'AzureBastionSubnet'
        properties: {
          addressPrefix: bastionSubnetCidr
        }
      }
      {
        name: 'snet-shared'
        properties: {
          addressPrefix: sharedSubnetCidr
        }
      }
    ]
  }
}

// ----------------------------------------------------------------------------
// Azure Firewall (Standard) + policy
// ----------------------------------------------------------------------------
resource firewallPip 'Microsoft.Network/publicIPAddresses@2023-11-01' = if (deployFirewall) {
  name: 'pip-${prefix}-afw'
  location: location
  tags: tags
  sku: {
    name: 'Standard'
  }
  properties: {
    publicIPAllocationMethod: 'Static'
  }
}

resource firewallPolicy 'Microsoft.Network/firewallPolicies@2023-11-01' = if (deployFirewall) {
  name: 'afwp-${prefix}'
  location: location
  tags: tags
  properties: {
    sku: {
      tier: 'Standard'
    }
    threatIntelMode: 'Alert'
  }
}

// Baseline rules: allow spoke-to-spoke east-west traffic and outbound web,
// everything else is implicitly denied by the firewall.
resource baselineRules 'Microsoft.Network/firewallPolicies/ruleCollectionGroups@2023-11-01' = if (deployFirewall) {
  parent: firewallPolicy
  name: 'rcg-baseline'
  properties: {
    priority: 200
    ruleCollections: [
      {
        ruleCollectionType: 'FirewallPolicyFilterRuleCollection'
        name: 'rc-network-allow'
        priority: 200
        action: {
          type: 'Allow'
        }
        rules: [
          {
            ruleType: 'NetworkRule'
            name: 'allow-spoke-to-spoke'
            ipProtocols: ['Any']
            sourceAddresses: ['10.0.0.0/8']
            destinationAddresses: ['10.0.0.0/8']
            destinationPorts: ['*']
          }
          {
            ruleType: 'NetworkRule'
            name: 'allow-dns'
            ipProtocols: ['UDP', 'TCP']
            sourceAddresses: ['10.0.0.0/8']
            destinationAddresses: ['*']
            destinationPorts: ['53']
          }
        ]
      }
      {
        ruleCollectionType: 'FirewallPolicyFilterRuleCollection'
        name: 'rc-application-allow'
        priority: 300
        action: {
          type: 'Allow'
        }
        rules: [
          {
            ruleType: 'ApplicationRule'
            name: 'allow-outbound-web'
            protocols: [
              { protocolType: 'Http', port: 80 }
              { protocolType: 'Https', port: 443 }
            ]
            sourceAddresses: ['10.0.0.0/8']
            targetFqdns: ['*']
          }
        ]
      }
    ]
  }
}

resource firewall 'Microsoft.Network/azureFirewalls@2023-11-01' = if (deployFirewall) {
  name: 'afw-${prefix}'
  location: location
  tags: tags
  dependsOn: [baselineRules]
  properties: {
    sku: {
      name: 'AZFW_VNet'
      tier: 'Standard'
    }
    firewallPolicy: {
      id: firewallPolicy.id
    }
    ipConfigurations: [
      {
        name: 'ipconfig'
        properties: {
          subnet: {
            id: '${hubVnet.id}/subnets/AzureFirewallSubnet'
          }
          publicIPAddress: {
            id: firewallPip.id
          }
        }
      }
    ]
  }
}

// Stream firewall logs to Log Analytics so KQL queries in /kql work out of the box
resource firewallDiagnostics 'Microsoft.Insights/diagnosticSettings@2021-05-01-preview' = if (deployFirewall) {
  name: 'diag-to-law'
  scope: firewall
  properties: {
    workspaceId: logAnalyticsWorkspaceId
    logs: [
      {
        categoryGroup: 'allLogs'
        enabled: true
      }
    ]
    metrics: [
      {
        category: 'AllMetrics'
        enabled: true
      }
    ]
  }
}

// ----------------------------------------------------------------------------
// Azure Bastion (Basic)
// ----------------------------------------------------------------------------
resource bastionPip 'Microsoft.Network/publicIPAddresses@2023-11-01' = if (deployBastion) {
  name: 'pip-${prefix}-bas'
  location: location
  tags: tags
  sku: {
    name: 'Standard'
  }
  properties: {
    publicIPAllocationMethod: 'Static'
  }
}

resource bastion 'Microsoft.Network/bastionHosts@2023-11-01' = if (deployBastion) {
  name: 'bas-${prefix}'
  location: location
  tags: tags
  sku: {
    name: 'Basic'
  }
  properties: {
    ipConfigurations: [
      {
        name: 'ipconfig'
        properties: {
          subnet: {
            id: '${hubVnet.id}/subnets/AzureBastionSubnet'
          }
          publicIPAddress: {
            id: bastionPip.id
          }
        }
      }
    ]
  }
}

// ----------------------------------------------------------------------------
// Outputs consumed by spoke deployments
// ----------------------------------------------------------------------------
output hubVnetId string = hubVnet.id
output hubVnetName string = hubVnet.name
output firewallPrivateIp string = deployFirewall ? firewall!.properties.ipConfigurations[0].properties.privateIPAddress : ''
