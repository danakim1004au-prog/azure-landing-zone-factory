// ============================================================================
// Azure Lighthouse — delegated resource management (standalone template)
// This is THE mechanism MSPs use to manage customer subscriptions from their
// own tenant without sharing credentials. Deployed BY THE CUSTOMER into their
// subscription; the authorizations grant the MSP tenant's groups scoped roles.
//
// Standalone on purpose: it needs a second tenant (the MSP tenant) to
// demonstrate end-to-end, so it is not called from main.bicep. Deploy with:
//   az deployment sub create --location australiaeast \
//     --template-file bicep/lighthouse.bicep \
//     --parameters managedByTenantId=<MSP tenant GUID> \
//                  mspOperatorsGroupId=<object id of MSP "Operators" group>
// Scope: subscription (customer's)
// ============================================================================

targetScope = 'subscription'

@description('Display name of the MSP offer shown in the customer portal.')
param offerName string = 'Landing Zone Factory - Managed Operations'

@description('Description of what the MSP is allowed to do.')
param offerDescription string = 'L1/L2 cloud operations: monitoring, incident response, and change management for the client landing zone.'

@description('Entra tenant ID of the MSP (the managing tenant).')
param managedByTenantId string

@description('Object ID of the MSP security group that operates client environments.')
param mspOperatorsGroupId string

@description('Display name of that group (shown in the customer portal).')
param mspOperatorsGroupName string = 'LZF Operators'

// Built-in role definition IDs (GUID only, not full resource IDs, per the
// Lighthouse authorization schema)
var contributorRole = 'b24988ac-6180-42a0-ab88-20f7382dd24c'
var readerRole = 'acdd72a7-3385-48ef-bd42-f606fba81ae7'
var supportRequestContributor = 'cfd33db0-3dd1-45e3-aa9d-cdbdf3b6f24e'

resource registrationDefinition 'Microsoft.ManagedServices/registrationDefinitions@2022-10-01' = {
  name: guid(offerName, managedByTenantId)
  properties: {
    registrationDefinitionName: offerName
    description: offerDescription
    managedByTenantId: managedByTenantId
    authorizations: [
      {
        // Day-to-day operations: deploy, restart, configure
        principalId: mspOperatorsGroupId
        principalIdDisplayName: mspOperatorsGroupName
        roleDefinitionId: contributorRole
      }
      {
        // Read everything for diagnostics even if Contributor is later revoked
        principalId: mspOperatorsGroupId
        principalIdDisplayName: mspOperatorsGroupName
        roleDefinitionId: readerRole
      }
      {
        // Raise Microsoft support tickets on the customer's behalf
        principalId: mspOperatorsGroupId
        principalIdDisplayName: mspOperatorsGroupName
        roleDefinitionId: supportRequestContributor
      }
    ]
  }
}

resource registrationAssignment 'Microsoft.ManagedServices/registrationAssignments@2022-10-01' = {
  name: guid(registrationDefinition.id)
  properties: {
    registrationDefinitionId: registrationDefinition.id
  }
}

output registrationDefinitionId string = registrationDefinition.id
