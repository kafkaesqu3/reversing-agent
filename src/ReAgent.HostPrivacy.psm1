Set-StrictMode -Version Latest

$Script:RequiredField = @{
    registry         = @('path', 'name', 'value')
    registryChildren = @('path', 'childFilter', 'name', 'value')
    service          = @('name')
    task             = @('taskPath', 'name')
}

# --- Thin system wrappers. Tests mock these; nothing else touches the host. ---

function Test-Elevated {
    $id = [Security.Principal.WindowsIdentity]::GetCurrent()
    ([Security.Principal.WindowsPrincipal]$id).IsInRole(
        [Security.Principal.WindowsBuiltInRole]::Administrator)
}

function Get-RegValue {
    param([string]$Path, [string]$Name)
    $item = Get-ItemProperty -LiteralPath $Path -Name $Name -ErrorAction SilentlyContinue
    if ($null -eq $item) { return $null }
    $prop = $item.PSObject.Properties[$Name]
    if ($prop) { return $prop.Value }
    return $null
}

function Write-RegValue {
    param([string]$Path, [string]$Name, [int]$Value)
    if (-not (Test-Path -LiteralPath $Path)) { $null = New-Item -Path $Path -Force }
    $null = New-ItemProperty -LiteralPath $Path -Name $Name -Value $Value `
        -PropertyType DWord -Force
}

function Get-RegSubkeyPath {
    param([string]$Path, [string]$Filter)
    if (-not (Test-Path -LiteralPath $Path)) { return @() }
    @(Get-ChildItem -LiteralPath $Path | Where-Object { $_.PSChildName -like $Filter } |
            ForEach-Object { Join-Path $Path $_.PSChildName })
}

function Get-HostServiceStartMode {
    param([string]$Name)
    $svc = Get-CimInstance -ClassName Win32_Service -Filter "Name='$Name'" `
        -ErrorAction SilentlyContinue
    if ($null -eq $svc) { return $null }
    return [string]$svc.StartMode
}

function Disable-HostService {
    param([string]$Name)
    Set-Service -Name $Name -StartupType Disabled
    if ((Get-Service -Name $Name).Status -ne 'Stopped') { Stop-Service -Name $Name -Force }
}

function Get-HostTaskEnabled {
    param([string]$TaskPath, [string]$Name)
    $task = Get-ScheduledTask -TaskPath $TaskPath -TaskName $Name -ErrorAction SilentlyContinue
    if ($null -eq $task) { return $null }
    return [bool]$task.Settings.Enabled
}

function Disable-HostTask {
    param([string]$TaskPath, [string]$Name)
    $null = Disable-ScheduledTask -TaskPath $TaskPath -TaskName $Name
}

# --- Table handling ---

function Import-HostPrivacySetting {
    <#
    .SYNOPSIS
        Loads and validates the declarative privacy-settings table.
    .PARAMETER Path
        JSON table. Defaults to data\host-privacy-settings.json in the repo.
    .EXAMPLE
        Import-HostPrivacySetting
    #>
    [CmdletBinding()]
    param([string]$Path)

    if (-not $Path) { $Path = Join-Path $PSScriptRoot '..\data\host-privacy-settings.json' }
    if (-not (Test-Path -LiteralPath $Path)) {
        throw "Host privacy settings table not found at '$Path'."
    }
    $settings = @((Get-Content -LiteralPath $Path -Raw | ConvertFrom-Json).settings)
    $seen = @{}
    foreach ($s in $settings) {
        $type = if ($s.PSObject.Properties['type']) { $s.type } else { '' }
        if (-not $Script:RequiredField.ContainsKey($type)) {
            throw "Unknown setting type '$type' in '$Path'. Valid: $($Script:RequiredField.Keys -join ', ')."
        }
        foreach ($f in $Script:RequiredField[$type]) {
            if (-not $s.PSObject.Properties[$f]) {
                throw "Setting of type '$type' in '$Path' is missing required field '$f'."
            }
        }
        $label = Get-SettingLabel -Setting $s
        if ($seen.ContainsKey($label)) { throw "Duplicate setting '$label' in '$Path'." }
        $seen[$label] = $true
    }
    return $settings
}

function Get-SettingLabel {
    [CmdletBinding()]
    param([Parameter(Mandatory)]$Setting)
    switch ($Setting.type) {
        'service' { return "service:$($Setting.name)" }
        'task' { return "task:$($Setting.taskPath)$($Setting.name)" }
        'registryChildren' { return "$($Setting.path)\$($Setting.childFilter)\$($Setting.name)" }
        default { return "$($Setting.path)\$($Setting.name)" }
    }
}

function Expand-HostPrivacySetting {
    # registryChildren entries become one registry entry per matching subkey, so
    # adapters added since the last run are covered.
    [CmdletBinding()]
    param([Parameter(Mandatory)][array]$Setting)
    foreach ($s in $Setting) {
        if ($s.type -ne 'registryChildren') { $s; continue }
        foreach ($child in @(Get-RegSubkeyPath -Path $s.path -Filter $s.childFilter)) {
            [pscustomobject]@{ group = $s.group; type = 'registry'; path = $child
                name = $s.name; value = $s.value }
        }
    }
}

# --- State inspection and change ---

function Get-SettingState {
    [CmdletBinding()]
    param([Parameter(Mandatory)]$Setting)
    switch ($Setting.type) {
        'registry' {
            $found = Get-RegValue -Path $Setting.path -Name $Setting.name
            $ok = ($null -ne $found) -and ("$found" -eq "$($Setting.value)")
            return [pscustomobject]@{ Compliant = $ok; Expected = $Setting.value
                Found = $(if ($null -eq $found) { '<unset>' } else { $found }) }
        }
        'service' {
            $mode = Get-HostServiceStartMode -Name $Setting.name
            $ok = ($null -eq $mode) -or ($mode -eq 'Disabled')
            return [pscustomobject]@{ Compliant = $ok; Expected = 'Disabled'
                Found = $(if ($null -eq $mode) { '<absent>' } else { $mode }) }
        }
        'task' {
            $on = Get-HostTaskEnabled -TaskPath $Setting.taskPath -Name $Setting.name
            $ok = ($null -eq $on) -or (-not $on)
            return [pscustomobject]@{ Compliant = $ok; Expected = 'Disabled'
                Found = $(if ($null -eq $on) { '<absent>' } elseif ($on) { 'Enabled' } else { 'Disabled' }) }
        }
    }
}

function Set-SettingState {
    [CmdletBinding()]
    [Diagnostics.CodeAnalysis.SuppressMessageAttribute(
        'PSUseShouldProcessForStateChangingFunctions', '',
        Justification = 'Only called by Invoke-HostPrivacy after its own ShouldProcess check.')]
    param([Parameter(Mandatory)]$Setting)
    switch ($Setting.type) {
        'registry' { Write-RegValue -Path $Setting.path -Name $Setting.name -Value $Setting.value }
        'service' { Disable-HostService -Name $Setting.name }
        'task' { Disable-HostTask -TaskPath $Setting.taskPath -Name $Setting.name }
    }
}

function New-HostPrivacyResult {
    [CmdletBinding()]
    [Diagnostics.CodeAnalysis.SuppressMessageAttribute(
        'PSUseShouldProcessForStateChangingFunctions', '',
        Justification = 'Pure factory; builds an object and changes nothing.')]
    param($Setting, [string]$Status, $State, [string]$ErrorMessage = '')
    [pscustomobject]@{
        Group    = $Setting.group
        Label    = Get-SettingLabel -Setting $Setting
        Status   = $Status
        Expected = if ($State) { $State.Expected } else { '' }
        Found    = if ($State) { $State.Found } else { '' }
        Error    = $ErrorMessage
    }
}

function Invoke-HostPrivacy {
    <#
    .SYNOPSIS
        Applies (or audits) the host privacy settings and returns one result per setting.
    .DESCRIPTION
        Idempotent. Status is Applied, AlreadySet, WouldApply (-WhatIf) or Failed when
        applying; Compliant or Drift with -Audit, which writes nothing. A failing
        setting is recorded and the run continues. After each write the state is read
        back, so a value Windows silently ignores is reported as Failed.
    .PARAMETER SettingsPath
        Alternate settings table.
    .PARAMETER Audit
        Report only.
    .EXAMPLE
        Invoke-HostPrivacy -Audit
    #>
    [CmdletBinding(SupportsShouldProcess)]
    param([string]$SettingsPath, [switch]$Audit)

    $settings = @(Expand-HostPrivacySetting -Setting @(Import-HostPrivacySetting -Path $SettingsPath))
    foreach ($s in $settings) {
        $state = $null
        try {
            $state = Get-SettingState -Setting $s
            if ($Audit) {
                New-HostPrivacyResult $s $(if ($state.Compliant) { 'Compliant' } else { 'Drift' }) $state
                continue
            }
            if ($state.Compliant) { New-HostPrivacyResult $s 'AlreadySet' $state; continue }
            if (-not $PSCmdlet.ShouldProcess((Get-SettingLabel -Setting $s), 'Apply privacy setting')) {
                New-HostPrivacyResult $s 'WouldApply' $state
                continue
            }
            Set-SettingState -Setting $s
            $after = Get-SettingState -Setting $s
            if (-not $after.Compliant) {
                throw "Value did not take effect (found '$($after.Found)', expected '$($after.Expected)')."
            }
            New-HostPrivacyResult $s 'Applied' $after
        } catch {
            New-HostPrivacyResult $s 'Failed' $state $_.Exception.Message
        }
    }
}

function Test-HostPrivacyCompliant {
    [CmdletBinding()]
    param([string]$SettingsPath)
    $bad = @(Invoke-HostPrivacy -SettingsPath $SettingsPath -Audit |
            Where-Object { $_.Status -ne 'Compliant' })
    return ($bad.Count -eq 0)
}

function Assert-HostPrivacyApplied {
    <#
    .SYNOPSIS
        Throws when any setting in the results failed to apply.
    .PARAMETER Result
        Output of Invoke-HostPrivacy.
    .EXAMPLE
        Assert-HostPrivacyApplied -Result $results
    #>
    [CmdletBinding()]
    param([Parameter(Mandatory)][AllowEmptyCollection()][array]$Result)
    $failed = @($Result | Where-Object { $_.Status -eq 'Failed' })
    if ($failed.Count -gt 0) {
        $lines = $failed | ForEach-Object { "  $($_.Label): $($_.Error)" }
        throw ("$($failed.Count) host privacy setting(s) failed to apply:`n" +
            ($lines -join "`n") + "`nRe-run elevated; see tools\Initialize-REHost.ps1 -Audit.")
    }
}

Export-ModuleMember -Function Test-Elevated, Import-HostPrivacySetting, Invoke-HostPrivacy, `
    Test-HostPrivacyCompliant, Assert-HostPrivacyApplied
