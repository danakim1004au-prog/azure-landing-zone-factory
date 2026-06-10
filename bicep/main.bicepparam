// Example parameters: two onboarded clients, full hub, demo VMs enabled.
// Pass the VM password and your alert email at deploy time:
//   az deployment sub create --location australiaeast \
//     --template-file bicep/main.bicep --parameters bicep/main.bicepparam \
//     --parameters alertEmail=you@example.com vmAdminPassword=<throwaway>
using 'main.bicep'

param location = 'australiaeast'
param prefix = 'lzf'
param alertEmail = 'replace-me@example.com'

param clients = [
  {
    name: 'contoso'
    addressSpace: '10.1.0.0/24'
    workloadSubnet: '10.1.0.0/25'
    dataSubnet: '10.1.0.128/25'
    deployVm: true
  }
  {
    name: 'fabrikam'
    addressSpace: '10.2.0.0/24'
    workloadSubnet: '10.2.0.0/25'
    dataSubnet: '10.2.0.128/25'
    deployVm: false
  }
]

param deployFirewall = true
param deployBastion = true
param budgetAmount = 50
param budgetStartDate = '2026-06-01'
param allowedLocations = ['australiaeast', 'australiasoutheast']
