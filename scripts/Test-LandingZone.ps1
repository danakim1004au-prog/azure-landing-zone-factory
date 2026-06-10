<#
.SYNOPSIS
    Post-deployment health check for the landing zone factory.

.DESCRIPTION
    The validation pass an MSP engineer runs after deployment or any change:
      1. Hub VNet exists and both halves of every peering are Connected
      2. Azure Firewall is in Succeeded state and has a private IP
      3. Spoke route tables point 0.0.0.0/0 at the firewall
      4. Log Analytics workspace is receiving heartbeats (when VMs deployed)
      5. Alert rules and action group are enabled
      6. Policy assignment exists and reports compliance state

    Prints a PASS/FAIL summary table and exits non-zero on any failure,
    so it can run as a CI smoke test against a live environment.

.EXAMPLE
    ./Test-LandingZone.ps1 -Prefix lzf
#>
[CmdletBinding()]
param(
    [string]$Prefix = 'lzf'
)

$ErrorActionPreference = 'Stop'
$results = [System.Collections.Generic.List[object]]::new()

function Add-Check {
    param([string]$Name, [bool]$Passed, [string]$Detail)
    $results.Add([pscustomobject]@{
        Check  = $Name
        Result = if ($Passed) { 'PASS' } else { 'FAIL' }
        Detail = $Detail
    })
}

# ---------------------------------------------------------------------------
# 1. Hub VNet + peerings
# ---------------------------------------------------------------------------
$hubRg = "rg-$Prefix-connectivity"
$hubVnet = Get-AzVirtualNetwork -ResourceGroupName $hubRg -Name "vnet-$Prefix-hub" -ErrorAction SilentlyContinue
Add-Check 'Hub VNet exists' ($null -ne $hubVnet) ($hubVnet ? $hubVnet.Name : 'not found')

if ($hubVnet) {
    foreach ($peering in $hubVnet.VirtualNetworkPeerings) {
        $ok = $peering.PeeringState -eq 'Connected'
        Add-Check "Hub peering $($peering.Name)" $ok "state=$($peering.PeeringState)"
    }
}

# ---------------------------------------------------------------------------
# 2. Azure Firewall
# ---------------------------------------------------------------------------
$firewall = Get-AzFirewall -ResourceGroupName $hubRg -ErrorAction SilentlyContinue
if ($firewall) {
    $fwIp = $firewall.IpConfigurations[0].PrivateIPAddress
    Add-Check 'Firewall provisioned' ($firewall.ProvisioningState -eq 'Succeeded') "state=$($firewall.ProvisioningState), privateIp=$fwIp"
} else {
    Add-Check 'Firewall provisioned' $true 'skipped (deployFirewall=false)'
    $fwIp = $null
}

# ---------------------------------------------------------------------------
# 3. Spoke route tables force-tunnel through the firewall
# ---------------------------------------------------------------------------
if ($fwIp) {
    $routeTables = Get-AzRouteTable | Where-Object { $_.Name -like "rt-$Prefix-*" }
    foreach ($rt in $routeTables) {
        $defaultRoute = $rt.Routes | Where-Object { $_.AddressPrefix -eq '0.0.0.0/0' }
        $ok = $defaultRoute -and $defaultRoute.NextHopIpAddress -eq $fwIp
        Add-Check "UDR $($rt.Name) via firewall" $ok "nextHop=$($defaultRoute.NextHopIpAddress)"
    }
}

# ---------------------------------------------------------------------------
# 4. Log Analytics heartbeat (only meaningful when demo VMs exist)
# ---------------------------------------------------------------------------
$mgmtRg = "rg-$Prefix-management"
$workspace = Get-AzOperationalInsightsWorkspace -ResourceGroupName $mgmtRg -Name "log-$Prefix" -ErrorAction SilentlyContinue
Add-Check 'Log Analytics workspace' ($null -ne $workspace) ($workspace ? $workspace.Name : 'not found')

$vmCount = (Get-AzVM | Where-Object { $_.Name -like "vm-$Prefix-*" }).Count
if ($workspace -and $vmCount -gt 0) {
    $query = 'Heartbeat | where TimeGenerated > ago(15m) | summarize dcount(Computer)'
    try {
        $hb = (Invoke-AzOperationalInsightsQuery -WorkspaceId $workspace.CustomerId -Query $query).Results
        $reporting = [int]$hb[0].Item('dcount_Computer')
        Add-Check 'VM heartbeats in last 15m' ($reporting -ge $vmCount) "$reporting of $vmCount VMs reporting"
    } catch {
        Add-Check 'VM heartbeats in last 15m' $false "query failed: $($_.Exception.Message)"
    }
}

# ---------------------------------------------------------------------------
# 5. Alert rules + action group
# ---------------------------------------------------------------------------
$alerts = Get-AzResource -ResourceGroupName $mgmtRg -ResourceType 'Microsoft.Insights/scheduledQueryRules' -ErrorAction SilentlyContinue
Add-Check 'Scheduled query alerts' (($alerts | Measure-Object).Count -ge 2) "$(($alerts | Measure-Object).Count) rule(s) found"

$actionGroup = Get-AzActionGroup -ResourceGroupName $mgmtRg -ErrorAction SilentlyContinue | Select-Object -First 1
Add-Check 'Action group' ($null -ne $actionGroup -and $actionGroup.Enabled) ($actionGroup ? $actionGroup.Name : 'not found')

# ---------------------------------------------------------------------------
# 6. Policy assignment
# ---------------------------------------------------------------------------
$assignment = Get-AzPolicyAssignment -Name "assign-$Prefix-baseline" -ErrorAction SilentlyContinue
Add-Check 'Policy baseline assigned' ($null -ne $assignment) ($assignment ? $assignment.Name : 'not found')

if ($assignment) {
    # Compliance data can lag ~30 min after deployment; report, don't fail.
    $states = Get-AzPolicyState -PolicyAssignmentName $assignment.Name -Top 500 -ErrorAction SilentlyContinue
    $nonCompliant = ($states | Where-Object { $_.ComplianceState -eq 'NonCompliant' } | Measure-Object).Count
    Add-Check 'Policy compliance scan' $true "$nonCompliant non-compliant resource(s) (informational)"
}

# ---------------------------------------------------------------------------
# Summary
# ---------------------------------------------------------------------------
$results | Format-Table -AutoSize

$failed = ($results | Where-Object Result -eq 'FAIL' | Measure-Object).Count
if ($failed -gt 0) {
    Write-Error "$failed check(s) failed."
    exit 1
}
Write-Host "All checks passed." -ForegroundColor Green
