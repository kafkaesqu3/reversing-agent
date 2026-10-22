BeforeAll {
    Import-Module "$PSScriptRoot/../src/ReAgent.HostPrivacy.psm1" -Force

    function Write-TestTable {
        param([object[]]$Settings)
        $path = Join-Path $TestDrive 'settings.json'
        @{ settings = $Settings } | ConvertTo-Json -Depth 5 | Set-Content -LiteralPath $path
        return $path
    }

    $Script:RegSetting = @{ group = 'G'; type = 'registry'; path = 'HKLM:\X\Y'; name = 'N'; value = 1 }
    $Script:SvcSetting = @{ group = 'G'; type = 'service'; name = 'Svc' }
    $Script:TaskSetting = @{ group = 'G'; type = 'task'; taskPath = '\T\'; name = 'Tk' }
}

Describe 'Import-HostPrivacySetting' {
    It 'loads the shipped table with no duplicates or missing fields' {
        { Import-HostPrivacySetting } | Should -Not -Throw
        @(Import-HostPrivacySetting).Count | Should -BeGreaterThan 20
    }

    It 'rejects an unknown type' {
        $p = Write-TestTable @(@{ group = 'G'; type = 'bogus' })
        { Import-HostPrivacySetting -Path $p } | Should -Throw "*Unknown setting type 'bogus'*"
    }

    It 'rejects a registry entry missing its value' {
        $p = Write-TestTable @(@{ group = 'G'; type = 'registry'; path = 'HKLM:\X'; name = 'N' })
        { Import-HostPrivacySetting -Path $p } | Should -Throw "*missing required field 'value'*"
    }

    It 'rejects duplicate settings' {
        $p = Write-TestTable @($Script:RegSetting, $Script:RegSetting)
        { Import-HostPrivacySetting -Path $p } | Should -Throw '*Duplicate setting*'
    }

    It 'fails clearly when the table is missing' {
        { Import-HostPrivacySetting -Path (Join-Path $TestDrive 'nope.json') } |
            Should -Throw '*not found*'
    }

    It 'includes the error-reporting settings' {
        $labels = @(Import-HostPrivacySetting | Where-Object { $_.group -eq 'ErrorReporting' })
        $labels.Name | Should -Contain 'WerSvc'
        ($labels | Where-Object { $_.name -eq 'Disabled' }).Count | Should -BeGreaterOrEqual 1
    }
}

Describe 'Invoke-HostPrivacy' {
    BeforeEach {
        $Script:Table = Write-TestTable @($Script:RegSetting, $Script:SvcSetting, $Script:TaskSetting)
        $Script:RegNow = $null
        Mock -ModuleName ReAgent.HostPrivacy Get-RegValue { $Script:RegNow }
        Mock -ModuleName ReAgent.HostPrivacy Write-RegValue { $Script:RegNow = $Value }
        $Script:SvcMode = 'Automatic'
        $Script:TaskOn = $true
        Mock -ModuleName ReAgent.HostPrivacy Get-HostServiceStartMode { $Script:SvcMode }
        Mock -ModuleName ReAgent.HostPrivacy Disable-HostService { $Script:SvcMode = 'Disabled' }
        Mock -ModuleName ReAgent.HostPrivacy Get-HostTaskEnabled { $Script:TaskOn }
        Mock -ModuleName ReAgent.HostPrivacy Disable-HostTask { $Script:TaskOn = $false }
    }

    It 'reports Drift in audit mode and writes nothing' {
        $r = @(Invoke-HostPrivacy -SettingsPath $Script:Table -Audit)
        ($r.Status | Sort-Object -Unique) | Should -Be 'Drift'
        Should -Invoke -ModuleName ReAgent.HostPrivacy Write-RegValue -Times 0
        Should -Invoke -ModuleName ReAgent.HostPrivacy Disable-HostService -Times 0
        Should -Invoke -ModuleName ReAgent.HostPrivacy Disable-HostTask -Times 0
    }

    It 'reports Compliant in audit mode when the host already matches' {
        $Script:RegNow = 1
        Mock -ModuleName ReAgent.HostPrivacy Get-HostServiceStartMode { 'Disabled' }
        Mock -ModuleName ReAgent.HostPrivacy Get-HostTaskEnabled { $false }
        $r = @(Invoke-HostPrivacy -SettingsPath $Script:Table -Audit)
        ($r.Status | Sort-Object -Unique) | Should -Be 'Compliant'
    }

    It 'treats an absent service and task as compliant' {
        Mock -ModuleName ReAgent.HostPrivacy Get-HostServiceStartMode { $null }
        Mock -ModuleName ReAgent.HostPrivacy Get-HostTaskEnabled { $null }
        $r = @(Invoke-HostPrivacy -SettingsPath $Script:Table -Audit |
                Where-Object { $_.Label -notlike '*X*' })
        ($r.Status | Sort-Object -Unique) | Should -Be 'Compliant'
    }

    It 'applies a drifted registry value, then reports AlreadySet on the second run' {
        Mock -ModuleName ReAgent.HostPrivacy Get-HostServiceStartMode { 'Disabled' }
        Mock -ModuleName ReAgent.HostPrivacy Get-HostTaskEnabled { $false }
        $first = @(Invoke-HostPrivacy -SettingsPath $Script:Table)
        ($first | Where-Object { $_.Label -like '*X*' }).Status | Should -Be 'Applied'
        $second = @(Invoke-HostPrivacy -SettingsPath $Script:Table)
        ($second.Status | Sort-Object -Unique) | Should -Be 'AlreadySet'
    }

    It 'does not write under -WhatIf' {
        $r = @(Invoke-HostPrivacy -SettingsPath $Script:Table -WhatIf)
        ($r.Status | Sort-Object -Unique) | Should -Be 'WouldApply'
        Should -Invoke -ModuleName ReAgent.HostPrivacy Write-RegValue -Times 0
    }

    It 'records Failed with context and keeps going when a write throws' {
        Mock -ModuleName ReAgent.HostPrivacy Write-RegValue { throw 'access denied' }
        $r = @(Invoke-HostPrivacy -SettingsPath $Script:Table)
        $reg = $r | Where-Object { $_.Label -like '*X*' }
        $reg.Status | Should -Be 'Failed'
        $reg.Error | Should -BeLike '*access denied*'
        ($r | Where-Object { $_.Label -eq 'service:Svc' }).Status | Should -Be 'Applied'
    }

    It 'reports Failed when a written value does not stick' {
        Mock -ModuleName ReAgent.HostPrivacy Write-RegValue {}
        $r = @(Invoke-HostPrivacy -SettingsPath $Script:Table)
        $reg = $r | Where-Object { $_.Label -like '*X*' }
        $reg.Status | Should -Be 'Failed'
        $reg.Error | Should -BeLike '*did not take effect*'
    }

    It 'expands registryChildren to one entry per matching subkey' {
        $p = Write-TestTable @(@{ group = 'G'; type = 'registryChildren'; path = 'HKLM:\NB'
                childFilter = 'Tcpip_*'; name = 'NetbiosOptions'; value = 2 })
        Mock -ModuleName ReAgent.HostPrivacy Get-RegSubkeyPath { @('HKLM:\NB\Tcpip_A', 'HKLM:\NB\Tcpip_B') }
        $r = @(Invoke-HostPrivacy -SettingsPath $p -Audit)
        $r.Count | Should -Be 2
        $r[0].Label | Should -BeLike '*Tcpip_A*'
    }
}

Describe 'Test-HostPrivacyCompliant' {
    It 'is false when anything drifts' {
        $p = Write-TestTable @($Script:RegSetting)
        Mock -ModuleName ReAgent.HostPrivacy Get-RegValue { 0 }
        Test-HostPrivacyCompliant -SettingsPath $p | Should -BeFalse
    }

    It 'is true when everything matches' {
        $p = Write-TestTable @($Script:RegSetting)
        Mock -ModuleName ReAgent.HostPrivacy Get-RegValue { 1 }
        Test-HostPrivacyCompliant -SettingsPath $p | Should -BeTrue
    }
}

Describe 'Assert-HostPrivacyApplied' {
    It 'throws naming each failed setting' {
        $r = @([pscustomobject]@{ Status = 'Failed'; Label = 'a\b'; Error = 'boom' },
            [pscustomobject]@{ Status = 'Applied'; Label = 'c'; Error = '' })
        { Assert-HostPrivacyApplied -Result $r } | Should -Throw '*a\b: boom*'
    }

    It 'passes when nothing failed' {
        { Assert-HostPrivacyApplied -Result @([pscustomobject]@{ Status = 'Applied' }) } |
            Should -Not -Throw
    }
}
