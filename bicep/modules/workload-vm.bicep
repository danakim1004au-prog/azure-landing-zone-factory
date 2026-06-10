// ============================================================================
// Optional workload VM module
// A small Ubuntu VM per client so the monitoring baseline has something real
// to watch: heartbeat, perf counters and syslog flow into Log Analytics via
// the Azure Monitor Agent + DCR association. No public IP — access is via
// the hub Bastion only.
// Scope: resource group (per-client spoke RG)
// ============================================================================

@description('Azure region for the VM.')
param location string

@description('Naming prefix, e.g. "lzf-prod".')
param prefix string

@description('Short client name used in resource names.')
param clientName string

@description('Resource ID of the spoke workload subnet.')
param subnetId string

@description('Resource ID of the data collection rule to associate.')
param dcrId string

@description('Local admin username.')
param adminUsername string

@description('Local admin password (use a throwaway value — the sandbox is torn down same-day).')
@secure()
param adminPassword string

@description('VM size. B2ats_v2 is burstable and cheap for a demo workload.')
param vmSize string = 'Standard_B2ats_v2'

@description('Tags applied to every VM resource.')
param tags object

var vmName = 'vm-${prefix}-${clientName}'

resource nic 'Microsoft.Network/networkInterfaces@2023-11-01' = {
  name: 'nic-${vmName}'
  location: location
  tags: tags
  properties: {
    ipConfigurations: [
      {
        name: 'ipconfig'
        properties: {
          subnet: {
            id: subnetId
          }
          privateIPAllocationMethod: 'Dynamic'
          // Deliberately no public IP: Bastion-only access is the pattern
          // the Azure Policy assignment audits for.
        }
      }
    ]
  }
}

resource vm 'Microsoft.Compute/virtualMachines@2024-03-01' = {
  name: vmName
  location: location
  tags: tags
  identity: {
    // System-assigned identity is required by the Azure Monitor Agent
    type: 'SystemAssigned'
  }
  properties: {
    hardwareProfile: {
      vmSize: vmSize
    }
    osProfile: {
      computerName: take(replace(vmName, '-', ''), 15)
      adminUsername: adminUsername
      adminPassword: adminPassword
      linuxConfiguration: {
        disablePasswordAuthentication: false
      }
    }
    storageProfile: {
      imageReference: {
        publisher: 'Canonical'
        offer: 'ubuntu-24_04-lts'
        sku: 'server'
        version: 'latest'
      }
      osDisk: {
        createOption: 'FromImage'
        managedDisk: {
          storageAccountType: 'StandardSSD_LRS'
        }
      }
    }
    networkProfile: {
      networkInterfaces: [
        {
          id: nic.id
        }
      ]
    }
  }
}

// Azure Monitor Agent extension
resource ama 'Microsoft.Compute/virtualMachines/extensions@2024-03-01' = {
  parent: vm
  name: 'AzureMonitorLinuxAgent'
  location: location
  properties: {
    publisher: 'Microsoft.Azure.Monitor'
    type: 'AzureMonitorLinuxAgent'
    typeHandlerVersion: '1.0'
    autoUpgradeMinorVersion: true
    enableAutomaticUpgrade: true
  }
}

// Bind the VM to the central data collection rule
resource dcrAssociation 'Microsoft.Insights/dataCollectionRuleAssociations@2023-03-11' = {
  name: 'dcra-${vmName}'
  scope: vm
  properties: {
    dataCollectionRuleId: dcrId
    description: 'Streams perf counters and syslog to the central MSP workspace.'
  }
}

output vmId string = vm.id
output vmName string = vm.name
output privateIp string = nic.properties.ipConfigurations[0].properties.privateIPAddress
