// ============================================================================
// Hub-side peering module
// Creates the hub -> spoke half of the VNet peering. Deployed once per client
// into the connectivity (hub) resource group, because a peering resource must
// live in the same resource group as its parent VNet.
// ============================================================================

@description('Name of the hub VNet (must exist in this resource group).')
param hubVnetName string

@description('Short client name used in the peering name.')
param clientName string

@description('Resource ID of the spoke VNet to peer with.')
param spokeVnetId string

resource hubVnet 'Microsoft.Network/virtualNetworks@2023-11-01' existing = {
  name: hubVnetName
}

resource hubToSpoke 'Microsoft.Network/virtualNetworks/virtualNetworkPeerings@2023-11-01' = {
  parent: hubVnet
  name: 'peer-to-${clientName}'
  properties: {
    remoteVirtualNetwork: {
      id: spokeVnetId
    }
    allowVirtualNetworkAccess: true
    allowForwardedTraffic: true
    allowGatewayTransit: false
    useRemoteGateways: false
  }
}
