// ============================================================================
// Governance module — Azure Policy
// Defines two custom policies, bundles them with built-ins into a single
// "MSP client baseline" initiative, and assigns it at subscription scope.
//   Custom 1: audit NICs that have a public IP attached (Bastion-only access)
//   Custom 2: audit storage accounts that allow public blob access
//   Built-in: allowed locations (deny), require 'client' tag on RGs (deny)
// Scope: subscription
// ============================================================================

targetScope = 'subscription'

@description('Naming prefix, e.g. "lzf-prod".')
param prefix string

@description('Regions resources may be deployed to (data residency guardrail).')
param allowedLocations array

@description('Tag that must exist on every client resource group.')
param requiredRgTag string = 'client'

// Built-in policy definition IDs
var builtinAllowedLocations = tenantResourceId('Microsoft.Authorization/policyDefinitions', 'e56962a6-4747-49cd-b67b-bf8b01975c4c')
var builtinRequireTagOnRgs = tenantResourceId('Microsoft.Authorization/policyDefinitions', '96670d01-0a4d-4649-9c89-2d3abc0a5025')

// ----------------------------------------------------------------------------
// Custom policy: audit NICs with public IPs
// ----------------------------------------------------------------------------
resource auditNicPublicIp 'Microsoft.Authorization/policyDefinitions@2023-04-01' = {
  name: 'audit-nic-public-ip'
  properties: {
    displayName: 'Audit network interfaces with public IP addresses'
    description: 'Client workloads must be reached through the hub Bastion/Firewall. A public IP on a NIC bypasses the hub and is flagged as non-compliant.'
    policyType: 'Custom'
    mode: 'Indexed'
    metadata: {
      category: 'Network'
    }
    policyRule: {
      if: {
        allOf: [
          {
            field: 'type'
            equals: 'Microsoft.Network/networkInterfaces'
          }
          {
            field: 'Microsoft.Network/networkInterfaces/ipconfigurations[*].publicIpAddress.id'
            exists: true
          }
        ]
      }
      then: {
        effect: 'audit'
      }
    }
  }
}

// ----------------------------------------------------------------------------
// Custom policy: audit storage accounts allowing public blob access
// ----------------------------------------------------------------------------
resource auditStoragePublicBlob 'Microsoft.Authorization/policyDefinitions@2023-04-01' = {
  name: 'audit-storage-public-blob'
  properties: {
    displayName: 'Audit storage accounts that allow public blob access'
    description: 'Public blob access has caused real-world client data leaks. Flag any storage account where allowBlobPublicAccess is not disabled.'
    policyType: 'Custom'
    mode: 'Indexed'
    metadata: {
      category: 'Storage'
    }
    policyRule: {
      if: {
        allOf: [
          {
            field: 'type'
            equals: 'Microsoft.Storage/storageAccounts'
          }
          {
            field: 'Microsoft.Storage/storageAccounts/allowBlobPublicAccess'
            notEquals: false
          }
        ]
      }
      then: {
        effect: 'audit'
      }
    }
  }
}

// ----------------------------------------------------------------------------
// Initiative: MSP client baseline
// ----------------------------------------------------------------------------
resource baselineInitiative 'Microsoft.Authorization/policySetDefinitions@2023-04-01' = {
  name: 'initiative-${prefix}-msp-baseline'
  properties: {
    displayName: 'MSP client landing zone baseline'
    description: 'Guardrails every onboarded client inherits: data residency, mandatory ownership tagging, no direct public exposure.'
    policyType: 'Custom'
    metadata: {
      category: 'MSP Baseline'
    }
    policyDefinitions: [
      {
        policyDefinitionReferenceId: 'allowed-locations'
        policyDefinitionId: builtinAllowedLocations
        parameters: {
          listOfAllowedLocations: {
            value: allowedLocations
          }
        }
      }
      {
        policyDefinitionReferenceId: 'require-client-tag-on-rgs'
        policyDefinitionId: builtinRequireTagOnRgs
        parameters: {
          tagName: {
            value: requiredRgTag
          }
        }
      }
      {
        policyDefinitionReferenceId: 'audit-nic-public-ip'
        policyDefinitionId: auditNicPublicIp.id
      }
      {
        policyDefinitionReferenceId: 'audit-storage-public-blob'
        policyDefinitionId: auditStoragePublicBlob.id
      }
    ]
  }
}

// ----------------------------------------------------------------------------
// Assignment at subscription scope
// ----------------------------------------------------------------------------
resource baselineAssignment 'Microsoft.Authorization/policyAssignments@2024-04-01' = {
  name: 'assign-${prefix}-baseline'
  properties: {
    displayName: 'MSP client baseline (${prefix})'
    policyDefinitionId: baselineInitiative.id
    enforcementMode: 'Default'
    description: 'Applies the MSP landing zone guardrails to the whole subscription.'
  }
}

output initiativeId string = baselineInitiative.id
output assignmentId string = baselineAssignment.id
