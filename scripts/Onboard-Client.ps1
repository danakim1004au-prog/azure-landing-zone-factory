<#
.SYNOPSIS
    Onboards a new client into the landing zone factory.

.DESCRIPTION
    The "factory" workflow an MSP engineer runs when a new customer signs:
    validates the requested address space does not overlap any existing
    spoke, then re-runs the subscription deployment with the client appended.

    Runs in Azure Cloud Shell (PowerShell) or any host with the Az module.

.EXAMPLE
    ./Onboard-Client.ps1 -ClientName tailwind -AddressSpace 10.3.0.0/24 `
        -AlertEmail ops@example.com

.NOTES
    Requires: Az.Resources, Az.Network. Run Connect-AzAccount first.
#>
[CmdletBinding(SupportsShouldProcess)]
[Diagnostics.CodeAnalysis.SuppressMessageAttribute(
    'PSAvoidUsingConvertToSecureStringWithPlainText', '',
    Justification = 'Generates a random throwaway placeholder secure string; only used when -DeployVm is not set, in which case main.bicep never creates a VM with it.')]
param(
    [Parameter(Mandatory)]
    [ValidatePattern('^[a-z0-9]{3,12}$')]
    [string]$ClientName,

    [Parameter(Mandatory)]
    [ValidatePattern('^\d{1,3}(\.\d{1,3}){3}/\d{1,2}$')]
    [string]$AddressSpace,

    [Parameter(Mandatory)]
    [string]$AlertEmail,

    [string]$Prefix = 'lzf',
    [string]$Location = 'australiaeast',
    [switch]$DeployVm
)

$ErrorActionPreference = 'Stop'

# ---------------------------------------------------------------------------
# 1. Guard: address space must not overlap an existing VNet
# ---------------------------------------------------------------------------
Write-Host "==> Checking for address space overlap with existing VNets..."
$requestedNet = [System.Net.IPNetwork]::Parse($AddressSpace)

$existing = Get-AzVirtualNetwork | Where-Object { $_.Name -like "vnet-$Prefix-*" }
foreach ($vnet in $existing) {
    foreach ($cidr in $vnet.AddressSpace.AddressPrefixes) {
        $existingNet = [System.Net.IPNetwork]::Parse($cidr)
        if ($requestedNet.Overlap($existingNet)) {
            throw "Requested space $AddressSpace overlaps $cidr on $($vnet.Name). Pick a free /24."
        }
    }
}
Write-Host "    No overlap found."

# ---------------------------------------------------------------------------
# 2. Derive subnets: split the /24 into two /25s
# ---------------------------------------------------------------------------
$baseOctets = $AddressSpace.Split('/')[0].Split('.')
$workloadSubnet = "$($baseOctets[0]).$($baseOctets[1]).$($baseOctets[2]).0/25"
$dataSubnet = "$($baseOctets[0]).$($baseOctets[1]).$($baseOctets[2]).128/25"

# ---------------------------------------------------------------------------
# 3. Build the full client list: existing spokes + the new client
# ---------------------------------------------------------------------------
Write-Host "==> Discovering already-onboarded clients..."
$clients = @()
foreach ($vnet in $existing | Where-Object { $_.Name -ne "vnet-$Prefix-hub" }) {
    $name = $vnet.Name -replace "^vnet-$Prefix-", ''
    $space = $vnet.AddressSpace.AddressPrefixes[0]
    $oct = $space.Split('/')[0].Split('.')
    $clients += @{
        name           = $name
        addressSpace   = $space
        workloadSubnet = "$($oct[0]).$($oct[1]).$($oct[2]).0/25"
        dataSubnet     = "$($oct[0]).$($oct[1]).$($oct[2]).128/25"
        deployVm       = $false   # never recreate VMs for existing clients
    }
    Write-Host "    Existing client: $name ($space)"
}

$clients += @{
    name           = $ClientName
    addressSpace   = $AddressSpace
    workloadSubnet = $workloadSubnet
    dataSubnet     = $dataSubnet
    deployVm       = [bool]$DeployVm
}
Write-Host "    New client:      $ClientName ($AddressSpace)"

# ---------------------------------------------------------------------------
# 4. Deploy (idempotent — existing spokes are no-ops)
# ---------------------------------------------------------------------------
$vmPassword = if ($DeployVm) {
    Read-Host -AsSecureString -Prompt 'Throwaway admin password for the demo VM'
} else {
    (ConvertTo-SecureString -String ([guid]::NewGuid().ToString() + 'aA1!') -AsPlainText -Force)
}

$templateFile = Join-Path $PSScriptRoot '..' 'bicep' 'main.bicep'

if ($PSCmdlet.ShouldProcess("subscription", "Onboard client '$ClientName'")) {
    New-AzSubscriptionDeployment `
        -Name "lzf-onboard-$ClientName-$(Get-Date -Format yyyyMMddHHmmss)" `
        -Location $Location `
        -TemplateFile $templateFile `
        -TemplateParameterObject @{
            location        = $Location
            prefix          = $Prefix
            alertEmail      = $AlertEmail
            clients         = $clients
        } `
        -vmAdminPassword $vmPassword

    Write-Host "==> Client '$ClientName' onboarded. Spoke RG: rg-$Prefix-$ClientName"
}
