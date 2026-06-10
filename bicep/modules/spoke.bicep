// ============================================================================
// Spoke (client) network module
// One spoke is stamped out per onboarded client:
//   - Spoke VNet with workload + data subnets
//   - Baseline NSG (deny-by-default inbound from internet)
//   - Route table forcing 0.0.0.0/0 through the hub Azure Firewall
//   - One-way peering spoke -> hub (hub -> spoke is created by hub-peering.bicep)
//   - NSG flow diagnostics to the central Log Analytics workspace
// Scope: resource group (per-client spoke RG)
// ============================================================================

@description('Azure region for all spoke resources.')
param location string

@description('Naming prefix, e.g. "lzf-prod".')
param prefix string

@description('Short client name used in resource names, e.g. "contoso".')
param clientName string

@description('Address space of the spoke VNet, e.g. 10.1.0.0/24.')
param spokeAddressSpace string

@description('Workload subnet CIDR.')
param workloadSubnetCidr string

@description('Data subnet CIDR.')
param dataSubnetCidr string

@description('Resource ID of the hub VNet to peer with.')
param hubVnetId string

@description('Private IP of the hub Azure Firewall. Empty string skips forced tunnelling.')
param firewallPrivateIp string

@description('Resource ID of the central Log Analytics workspace for diagnostics.')
param logAnalyticsWorkspaceId string

@description('Tags applied to every spoke resource.')
param tags object

var routeThroughFirewall = !empty(firewallPrivateIp)

// ----------------------------------------------------------------------------
// Baseline NSG: deny inbound from internet, allow intra-VNet and Azure LB probes
// ----------------------------------------------------------------------------
resource nsg 'Microsoft.Network/networkSecurityGroups@2023-11-01' = {
  name: 'nsg-${prefix}-${clientName}'
  location: location
  tags: tags
  properties: {
    securityRules: [
      {
        name: 'Allow-Vnet-Inbound'
        properties: {
          priority: 100
          direction: 'Inbound'
          access: 'Allow'
          protocol: '*'
          sourceAddressPrefix: 'VirtualNetwork'
          sourcePortRange: '*'
          destinationAddressPrefix: 'VirtualNetwork'
          destinationPortRange: '*'
        }
      }
      {
        name: 'Allow-Bastion-RDP-SSH'
        properties: {
          priority: 110
          direction: 'Inbound'
          access: 'Allow'
          protocol: 'Tcp'
          // Bastion lives in the hub; its subnet is part of VirtualNetwork after
          // peering, but we keep an explicit rule so intent survives audits.
          sourceAddressPrefix: 'VirtualNetwork'
          sourcePortRange: '*'
          destinationAddressPrefix: '*'
          destinationPortRanges: ['22', '3389']
        }
      }
      {
        name: 'Deny-Internet-Inbound'
        properties: {
          priority: 4000
          direction: 'Inbound'
          access: 'Deny'
          protocol: '*'
          sourceAddressPrefix: 'Internet'
          sourcePortRange: '*'
          destinationAddressPrefix: '*'
          destinationPortRange: '*'
        }
      }
    ]
  }
}

// ----------------------------------------------------------------------------
// Route table: force all egress through the hub firewall (when deployed)
// ----------------------------------------------------------------------------
resource routeTable 'Microsoft.Network/routeTables@2023-11-01' = if (routeThroughFirewall) {
  name: 'rt-${prefix}-${clientName}'
  location: location
  tags: tags
  properties: {
    routes: [
      {
        name: 'default-via-firewall'
        properties: {
          addressPrefix: '0.0.0.0/0'
          nextHopType: 'VirtualAppliance'
          nextHopIpAddress: firewallPrivateIp
        }
      }
    ]
  }
}

// ----------------------------------------------------------------------------
// Spoke virtual network
// ----------------------------------------------------------------------------
resource spokeVnet 'Microsoft.Network/virtualNetworks@2023-11-01' = {
  name: 'vnet-${prefix}-${clientName}'
  location: location
  tags: tags
  properties: {
    addressSpace: {
      addressPrefixes: [spokeAddressSpace]
    }
    subnets: [
      {
        name: 'snet-workload'
        properties: {
          addressPrefix: workloadSubnetCidr
          networkSecurityGroup: {
            id: nsg.id
          }
          routeTable: routeThroughFirewall ? { id: routeTable.id } : null
        }
      }
      {
        name: 'snet-data'
        properties: {
          addressPrefix: dataSubnetCidr
          networkSecurityGroup: {
            id: nsg.id
          }
          routeTable: routeThroughFirewall ? { id: routeTable.id } : null
        }
      }
    ]
  }
}

// ----------------------------------------------------------------------------
// Peering: spoke -> hub (return peering is created in the hub RG)
// ----------------------------------------------------------------------------
resource spokeToHub 'Microsoft.Network/virtualNetworks/virtualNetworkPeerings@2023-11-01' = {
  parent: spokeVnet
  name: 'peer-to-hub'
  properties: {
    remoteVirtualNetwork: {
      id: hubVnetId
    }
    allowVirtualNetworkAccess: true
    allowForwardedTraffic: true
    allowGatewayTransit: false
    useRemoteGateways: false
  }
}

// ----------------------------------------------------------------------------
// NSG diagnostics to Log Analytics
// ----------------------------------------------------------------------------
resource nsgDiagnostics 'Microsoft.Insights/diagnosticSettings@2021-05-01-preview' = {
  name: 'diag-to-law'
  scope: nsg
  properties: {
    workspaceId: logAnalyticsWorkspaceId
    logs: [
      {
        categoryGroup: 'allLogs'
        enabled: true
      }
    ]
  }
}

output spokeVnetId string = spokeVnet.id
output spokeVnetName string = spokeVnet.name
output workloadSubnetId string = '${spokeVnet.id}/subnets/snet-workload'
