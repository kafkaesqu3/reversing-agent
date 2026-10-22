<#
.SYNOPSIS
    Pre-flight for a dedicated reverse-engineering host: closes the Windows channels
    that send crashes, telemetry, samples or search text to Microsoft.
.DESCRIPTION
    Applies data\host-privacy-settings.json: error reporting, SmartScreen, telemetry,
    OneDrive sync, Recall/Copilot/activity history, search and ads, and network
    leakage (NCSI, LLMNR, mDNS, NetBIOS, Delivery Optimization peering). Idempotent.
    Does not touch Defender or Windows Update.

    Exit code: 0 clean, 1 on any failed setting (apply) or any drift (-Audit).
.PARAMETER Audit
    Report compliance only; writes nothing and does not need elevation.
.PARAMETER SettingsPath
    Alternate settings table.
.EXAMPLE
    .\tools\Initialize-REHost.ps1 -WhatIf
.EXAMPLE
    .\tools\Initialize-REHost.ps1 -Audit
.NOTES
    RUN ONLY ON A DEDICATED ANALYSIS HOST. Applying requires Administrator.
#>
[CmdletBinding(SupportsShouldProcess)]
param(
    [switch]$Audit,
    [string]$SettingsPath
)

Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'

foreach ($m in 'Common', 'HostPrivacy') {
    Import-Module (Join-Path $PSScriptRoot "..\src\ReAgent.$m.psm1") -Force
}

$writes = -not $Audit -and -not $WhatIfPreference
if ($writes -and -not (Test-Elevated)) {
    throw ('Applying host privacy settings requires an elevated PowerShell. ' +
        'Re-run as Administrator, or use -Audit / -WhatIf to inspect without changing anything.')
}

$results = @(Invoke-HostPrivacy -SettingsPath $SettingsPath -Audit:$Audit -WhatIf:$WhatIfPreference)

$bad = @($results | Where-Object { $_.Status -in 'Failed', 'Drift' })
foreach ($r in $results) {
    $level = if ($r.Status -in 'Failed', 'Drift') { 'WARN' } else { 'INFO' }
    $detail = if ($r.Error) { " - $($r.Error)" } else { " (found $($r.Found), expected $($r.Expected))" }
    Write-ReAgentLog -Level $level -Message "[$($r.Group)] $($r.Status): $($r.Label)$detail"
}
$summary = ($results | Group-Object Status | ForEach-Object { "$($_.Count) $($_.Name)" }) -join ', '
Write-ReAgentLog -Level INFO -Message "Host privacy: $summary."

exit $(if ($bad.Count -gt 0) { 1 } else { 0 })
