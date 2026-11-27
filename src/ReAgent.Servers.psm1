Set-StrictMode -Version Latest

# Depends on functions exported by sibling modules, which Install-REAgent.ps1
# imports into the session before this one: Write-ReAgentLog (Common),
# Invoke-CommandLine (Discovery), Get-SymbolPathValue (Symbols).

$Script:ValidServerStatus = @('installed', 'skipped', 'not-installed', 'failed')

function New-ServerResult {
    <#
    .SYNOPSIS
        Builds the per-server record that Phase 4 and the manifest both consume.
    .DESCRIPTION
        Every server produces one of these whatever happens, so a failure is
        always as visible in the manifest as a success.
    .PARAMETER Server
        The server's config entry.
    .PARAMETER Status
        One of installed, skipped, not-installed, failed.
    .PARAMETER Reason
        Why, for any status other than installed.
    .PARAMETER Version
        The version actually installed, where that is discoverable.
    .PARAMETER Command
        Resolved launch command, for stdio servers.
    .PARAMETER Details
        Kind-specific install facts the manifest records (e.g. a self-test result).
    .EXAMPLE
        New-ServerResult -Server $s -Status 'installed' -Version '0.2.5'
    #>
    [CmdletBinding()]
    # A pure factory: builds and returns a record, touches nothing else.
    [Diagnostics.CodeAnalysis.SuppressMessageAttribute(
        'PSUseShouldProcessForStateChangingFunctions', '')]
    param(
        [Parameter(Mandatory)][object]$Server,
        [Parameter(Mandatory)][string]$Status,
        [string]$Reason = '',
        [string]$Version = '',
        [object]$Command = $null,
        [hashtable]$Details = $null
    )
    if ($Script:ValidServerStatus -notcontains $Status) {
        throw ("Invalid server status '$Status'. Expected one of: " +
            ($Script:ValidServerStatus -join ', '))
    }

    [PSCustomObject]@{
        Name      = $Server.name
        Kind      = $Server.kind
        Enabled   = [bool]$Server.enabled
        Transport = $Server.transport
        Bind      = $Server.bind
        Port      = $Server.port
        Path      = if ($Server.PSObject.Properties.Name -contains 'path') { $Server.path } else { '' }
        Auth      = $Server.auth
        Installed = ($Status -eq 'installed' -or $Status -eq 'skipped')
        Status    = $Status
        Reason    = $Reason
        Version   = $Version
        Command   = $Command
        Details   = $Details
    }
}

function Get-VenvPython {
    <#
    .SYNOPSIS
        Returns the interpreter path inside a virtual environment.
    .PARAMETER VenvPath
        The venv root directory.
    .EXAMPLE
        Get-VenvPython -VenvPath 'C:\re\mcp\venvs\mcp-windbg'
    #>
    [CmdletBinding()]
    param([Parameter(Mandatory)][string]$VenvPath)
    return (Join-Path $VenvPath 'Scripts\python.exe')
}

function Get-VenvPackageVersion {
    <#
    .SYNOPSIS
        Returns the installed version of a package inside a venv, or $null.
    .DESCRIPTION
        Read from importlib.metadata, NOT from the MCP handshake: pyghidra-mcp
        reports its mcp library version in serverInfo, not its own.
    .PARAMETER VenvPath
        The venv root directory.
    .PARAMETER Package
        Distribution name.
    .EXAMPLE
        Get-VenvPackageVersion -VenvPath $v -Package 'pyghidra-mcp'
    #>
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)][string]$VenvPath,
        [Parameter(Mandatory)][string]$Package
    )

    $python = Get-VenvPython -VenvPath $VenvPath
    if (-not (Test-Path -LiteralPath $python)) { return $null }
    try {
        $code = "import importlib.metadata as m; print(m.version('$Package'))"
        $out = Invoke-CommandLine -FilePath $python -Arguments @('-c', $code)
        $text = (@($out) -join '').Trim()
        if ($text -match '^\d+\.\d+') { return $text }
        return $null
    } catch {
        return $null
    }
}

function Install-VenvPackage {
    <#
    .SYNOPSIS
        Creates a dedicated venv and installs one pinned package into it.
    .DESCRIPTION
        uv is used for both creation and install: it is what the upstream docs
        recommend, it pins cleanly, and it is far faster than venv + pip. Each
        server gets its own venv; nothing is ever shared, and the system Python
        is never modified.

        Idempotent: an existing venv already carrying the pinned version is left
        alone rather than reinstalled.
    .PARAMETER VenvPath
        Where the venv lives.
    .PARAMETER Package
        Distribution name.
    .PARAMETER Pin
        Exact version to install.
    .PARAMETER UvPath
        Path to uv.exe.
    .EXAMPLE
        Install-VenvPackage -VenvPath $v -Package 'mcp-windbg' -Pin '1.2.1' -UvPath $uv
    #>
    [CmdletBinding(SupportsShouldProcess)]
    param(
        [Parameter(Mandatory)][string]$VenvPath,
        [Parameter(Mandatory)][string]$Package,
        [Parameter(Mandatory)][string]$Pin,
        [Parameter(Mandatory)][string]$UvPath
    )

    $current = Get-VenvPackageVersion -VenvPath $VenvPath -Package $Package
    if ($current -eq $Pin) {
        Write-ReAgentLog -Level INFO -Message "$Package $Pin already present in '$VenvPath'."
        return $current
    }

    if (-not $PSCmdlet.ShouldProcess($VenvPath, "Install $Package==$Pin")) { return $current }

    # Windows PowerShell 5.1 treats uv's progress on stderr as errors under Stop.
    if (-not (Test-Path -LiteralPath (Get-VenvPython -VenvPath $VenvPath))) {
        Write-ReAgentLog -Level INFO -Message "Creating venv at '$VenvPath'."
        $null = Invoke-CommandLine -FilePath $UvPath -Arguments @('venv', '--quiet', $VenvPath)
    }

    Write-ReAgentLog -Level INFO -Message "Installing $Package==$Pin into '$VenvPath'."
    $null = Invoke-CommandLine -FilePath $UvPath -Arguments @(
        'pip', 'install', '--quiet', '--python', (Get-VenvPython -VenvPath $VenvPath), "$Package==$Pin")

    return (Get-VenvPackageVersion -VenvPath $VenvPath -Package $Package)
}

function Write-ServerLauncher {
    <#
    .SYNOPSIS
        Writes a .cmd launcher that sets environment variables then runs a server.
    .DESCRIPTION
        A Windows scheduled task action cannot carry environment variables, and
        pyghidra-mcp will not start without GHIDRA_INSTALL_DIR. A tiny launcher
        script is the least surprising way to bridge that, and it also gives the
        operator something runnable by hand when a server misbehaves.

        Written only when its content differs. It is derived state, but its
        timestamp is not: Restart-StaleServerTask compares it against the task's
        last run, so rewriting an identical file would restart the server on
        every single run.
    .PARAMETER Path
        Destination .cmd file.
    .PARAMETER Executable
        Program to run.
    .PARAMETER Arguments
        Arguments, already split.
    .PARAMETER Environment
        Environment variables to set first.
    .EXAMPLE
        Write-ServerLauncher -Path $p -Executable $exe -Arguments $a -Environment $e
    #>
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)][string]$Path,
        [Parameter(Mandatory)][string]$Executable,
        [string[]]$Arguments = @(),
        [hashtable]$Environment = @{}
    )

    $lines = @('@echo off',
        'REM Generated by Install-REAgent.ps1 - do not edit; it is rewritten every run.')
    foreach ($k in ($Environment.Keys | Sort-Object)) {
        $lines += "set `"$k=$($Environment[$k])`""
    }
    $quoted = $Arguments | ForEach-Object { if ($_ -match '\s') { "`"$_`"" } else { $_ } }
    $lines += ('"' + $Executable + '" ' + ($quoted -join ' ')).TrimEnd()

    $null = Write-FileIfChanged -Path $Path -Text ($lines -join "`r`n")
    return $Path
}

function Get-ServerVenvPath {
    <#
    .SYNOPSIS
        Returns the dedicated venv directory for a server. Never shared.
    .PARAMETER Config
        The parsed configuration object.
    .PARAMETER Name
        Server name.
    .EXAMPLE
        Get-ServerVenvPath -Config $cfg -Name 'mcp-windbg'
    #>
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)][object]$Config,
        [Parameter(Mandatory)][string]$Name
    )
    return (Join-Path $Config.paths.toolRoot "mcp\venvs\$Name")
}

function Invoke-ChromaPrewarm {
    <#
    .SYNOPSIS
        Downloads chromadb's embedding model ahead of first use. Best-effort.
    .DESCRIPTION
        pyghidra-mcp indexes through chromadb, which fetches an ~80 MB
        all-MiniLM-L6-v2 ONNX model into %USERPROFILE%\.cache\chroma the first
        time it embeds anything. Left to happen on demand, the operator's first
        real tool call stalls on a silent download that looks exactly like a
        hang. Never fails the phase: a slow first call beats a failed install.
    .PARAMETER VenvPath
        The pyghidra-mcp venv.
    .EXAMPLE
        Invoke-ChromaPrewarm -VenvPath $v
    #>
    [CmdletBinding()]
    param([Parameter(Mandatory)][string]$VenvPath)

    $python = Get-VenvPython -VenvPath $VenvPath
    $code = 'from chromadb.utils.embedding_functions.onnx_mini_lm_l6_v2 ' +
    'import ONNXMiniLM_L6_V2; ONNXMiniLM_L6_V2()([chr(119)])'
    Write-ReAgentLog -Level INFO -Message 'Pre-warming the chromadb embedding model (~80 MB).'
    try {
        $null = Invoke-CommandLine -FilePath $python -Arguments @('-c', $code)
    } catch {
        Write-ReAgentLog -Level WARN -Message (
            "chromadb pre-warm failed: $($_.Exception.Message). The model will " +
            'download on the first pyghidra-mcp tool call instead, which will look slow.')
    }
}

function Get-ScheduledTaskActionText {
    <#
    .SYNOPSIS
        Returns a registered task's action as text, or $null. Exists as a mock seam.
    .PARAMETER Name
        Task name.
    .EXAMPLE
        Get-ScheduledTaskActionText -Name 'ReLab-pyghidra-mcp'
    #>
    [CmdletBinding()]
    param([Parameter(Mandatory)][string]$Name)

    try {
        $task = Get-ScheduledTask -TaskName $Name -ErrorAction Stop
        return (@($task.Actions | ForEach-Object { "$($_.Execute) $($_.Arguments)" }) -join ';').Trim()
    } catch {
        return $null
    }
}

function Register-ServerScheduledTask {
    <#
    .SYNOPSIS
        Registers a logon task that keeps an HTTP MCP server listening.
    .DESCRIPTION
        Claude Code spawns stdio servers on demand but cannot start an HTTP one,
        so pyghidra-mcp needs an owner. Registered for the invoking user at
        logon, running the generated launcher so the server's environment is set.

        Idempotent: the existing action is compared first and the task is only
        rewritten when it differs.
    .PARAMETER Name
        Task name.
    .PARAMETER LauncherPath
        The .cmd to run.
    .EXAMPLE
        Register-ServerScheduledTask -Name 'ReLab-pyghidra-mcp' -LauncherPath $p
    #>
    [CmdletBinding(SupportsShouldProcess)]
    param(
        [Parameter(Mandatory)][string]$Name,
        [Parameter(Mandatory)][string]$LauncherPath
    )

    $wanted = "$LauncherPath".Trim()
    $current = Get-ScheduledTaskActionText -Name $Name
    if ($current -and $current -eq $wanted) {
        Write-ReAgentLog -Level INFO -Message "Scheduled task '$Name' is already current."
        return $false
    }

    if (-not $PSCmdlet.ShouldProcess($Name, 'Register logon scheduled task')) { return $false }

    Write-ReAgentLog -Level INFO -Message "Registering logon scheduled task '$Name'."
    $action = New-ScheduledTaskAction -Execute $LauncherPath
    $trigger = New-ScheduledTaskTrigger -AtLogOn
    $settings = New-ScheduledTaskSettingsSet -AllowStartIfOnBatteries `
        -DontStopIfGoingOnBatteries -ExecutionTimeLimit ([TimeSpan]::Zero)
    $null = Register-ScheduledTask -TaskName $Name -Action $action -Trigger $trigger `
        -Settings $settings -Force
    return $true
}

function Get-WindbgLaunchCommand {
    <#
    .SYNOPSIS
        Builds mcp-windbg's launch command from the config and the inventory.
    .DESCRIPTION
        Shared by the installer and by the manifest replay that -VerifyOnly uses,
        so a verification run probes exactly the command Claude Code will run.
        mcp-windbg is the only venv-stdio server; if a second one appears this
        needs to become a per-server lookup rather than a single builder.
    .PARAMETER Config
        The parsed configuration object.
    .PARAMETER Inventory
        The host inventory, for the resolved cdb path.
    .EXAMPLE
        Get-WindbgLaunchCommand -Config $cfg -Inventory $inv
    #>
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)][object]$Config,
        [Parameter(Mandatory)][object]$Inventory
    )

    if (-not $Inventory.Cdb) { return $null }

    $venv = Get-ServerVenvPath -Config $Config -Name 'mcp-windbg'
    $symbolPath = Get-SymbolPathValue -CacheDir $Config.paths.symbolCache `
        -Server $Config.symbols.server

    return [PSCustomObject]@{
        Executable = Get-VenvPython -VenvPath $venv
        Arguments  = @('-m', 'mcp_windbg',
            '--cdb-path', $Inventory.Cdb,
            '--symbols-path', $symbolPath)
        Env        = @{ _NT_SYMBOL_PATH = $symbolPath }
    }
}

function Get-ScheduledTaskRunState {
    <#
    .SYNOPSIS
        Returns a task's State and LastRunTime, or $null when it does not exist.
    .DESCRIPTION
        A mock seam, like Get-ScheduledTaskActionText: it is the only part of
        the restart decision that touches the host.
    .PARAMETER Name
        Task name.
    .EXAMPLE
        Get-ScheduledTaskRunState -Name 'ReLab-pyghidra-mcp'
    #>
    [CmdletBinding()]
    param([Parameter(Mandatory)][string]$Name)

    try {
        $task = Get-ScheduledTask -TaskName $Name -ErrorAction Stop
        $info = $task | Get-ScheduledTaskInfo -ErrorAction Stop
        return [PSCustomObject]@{ State = "$($task.State)"; LastRunTime = $info.LastRunTime }
    } catch {
        return $null
    }
}

function Test-ServerRestartNeeded {
    <#
    .SYNOPSIS
        Decides whether a task-owned server is running the current launcher.
    .DESCRIPTION
        Registering the task compares only its action - the launcher path, which
        never changes - so a rewritten launcher leaves the running server on its
        old command line until the next logon. That is how pyghidra-mcp came to
        serve an empty project: the process started at 19:04 and the launcher
        naming the test binary was written at 19:47.

        Comparing the task's last run against the launcher's write time catches
        that directly. A task that is not running needs starting whatever the
        times say; a task that does not exist is not this function's problem.
    .PARAMETER RunState
        From Get-ScheduledTaskRunState, or $null when the task is absent.
    .PARAMETER LauncherWriteTime
        Last write time of the generated launcher.
    .EXAMPLE
        Test-ServerRestartNeeded -RunState $s -LauncherWriteTime $t
    #>
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)][AllowNull()][object]$RunState,
        [Parameter(Mandatory)][datetime]$LauncherWriteTime
    )

    if (-not $RunState) { return $false }
    if ($RunState.State -ne 'Running') { return $true }
    if (-not $RunState.LastRunTime) { return $true }
    return ($RunState.LastRunTime -lt $LauncherWriteTime)
}

function Test-TcpPortOpen {
    <#
    .SYNOPSIS
        Reports whether something is listening on a loopback port.
    .DESCRIPTION
        A mock seam. Deliberately a bare TCP connect rather than an MCP
        handshake: this answers "has the process finished starting", and the
        handshake is what the verification phase is for.
    .PARAMETER Bind
        Address to connect to.
    .PARAMETER Port
        Port to connect to.
    .EXAMPLE
        Test-TcpPortOpen -Bind '127.0.0.1' -Port 8762
    #>
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)][string]$Bind,
        [Parameter(Mandatory)][int]$Port
    )

    $client = New-Object System.Net.Sockets.TcpClient
    try {
        $client.Connect($Bind, $Port)
        return $client.Connected
    } catch {
        return $false
    } finally {
        $client.Close()
    }
}

function Wait-ServerListening {
    <#
    .SYNOPSIS
        Waits for a restarted server to start listening, up to a timeout.
    .DESCRIPTION
        pyghidra-mcp imports and analyses its input binaries before it binds the
        port, which takes minutes on a cold project. Without this the
        verification phase probes a server the install phase restarted seconds
        earlier and reports it unreachable - blaming the server for the
        installer's own timing.

        Returns $false on timeout rather than throwing: a slow server is a
        degraded run, and verification will describe it better than an
        exception would.
    .PARAMETER Bind
        Address the server listens on.
    .PARAMETER Port
        Port the server listens on.
    .PARAMETER TimeoutSeconds
        How long to wait in total.
    .PARAMETER PollSeconds
        Delay between attempts.
    .EXAMPLE
        Wait-ServerListening -Bind '127.0.0.1' -Port 8762 -TimeoutSeconds 300
    #>
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)][string]$Bind,
        [Parameter(Mandatory)][int]$Port,
        [int]$TimeoutSeconds = 300,
        [int]$PollSeconds = 3
    )

    $deadline = (Get-Date).AddSeconds($TimeoutSeconds)
    do {
        if (Test-TcpPortOpen -Bind $Bind -Port $Port) { return $true }
        Start-Sleep -Seconds $PollSeconds
    } while ((Get-Date) -lt $deadline)

    return (Test-TcpPortOpen -Bind $Bind -Port $Port)
}

function Get-ProcessIdByPath {
    <#
    .SYNOPSIS
        Returns the ids of running processes started from an exact executable path.
    .DESCRIPTION
        A mock seam. Matching on the full path rather than the process name is
        deliberate: it reaches this install's server and nothing else that
        happens to share a name.
    .PARAMETER Path
        Full path to the executable.
    .EXAMPLE
        Get-ProcessIdByPath -Path 'C:\re\mcp\venvs\pyghidra-mcp\Scripts\pyghidra-mcp.exe'
    #>
    [CmdletBinding()]
    param([Parameter(Mandatory)][string]$Path)

    try {
        return @(Get-CimInstance Win32_Process -Filter 'ExecutablePath IS NOT NULL' |
                Where-Object { $_.ExecutablePath -eq $Path } |
                ForEach-Object { [int]$_.ProcessId })
    } catch {
        return @()
    }
}

function Stop-ProcessByPath {
    <#
    .SYNOPSIS
        Stops every process running a given executable, returning how many.
    .PARAMETER Path
        Full path to the executable.
    .EXAMPLE
        Stop-ProcessByPath -Path $exe
    #>
    [CmdletBinding(SupportsShouldProcess)]
    param([Parameter(Mandatory)][string]$Path)

    $stopped = 0
    foreach ($processId in @(Get-ProcessIdByPath -Path $Path)) {
        if (-not $PSCmdlet.ShouldProcess("pid $processId", "Stop '$Path'")) { continue }
        try {
            Stop-ProcessById -Id $processId
            $stopped++
        } catch {
            Write-ReAgentLog -Level WARN -Message (
                "Could not stop pid $processId running '$Path': $($_.Exception.Message)")
        }
    }
    return $stopped
}

function Stop-ProcessById {
    <#
    .SYNOPSIS
        Stops one process by id. A mock seam, so tests never kill anything.
    .PARAMETER Id
        Process id.
    .EXAMPLE
        Stop-ProcessById -Id 4792
    #>
    [CmdletBinding(SupportsShouldProcess)]
    param([Parameter(Mandatory)][int]$Id)

    if (-not $PSCmdlet.ShouldProcess("pid $Id", 'Stop process')) { return }
    Stop-Process -Id $Id -Force -ErrorAction Stop
}

function Restart-StaleServerTask {
    <#
    .SYNOPSIS
        Restarts a task-owned server when it is not running the current launcher.
    .DESCRIPTION
        Stop-ScheduledTask only reaches instances the task started in this
        session, so a server left running from an earlier logon survives it -
        and then holds the Ghidra project lock, killing the replacement with
        'LockException: Unable to lock project'. The executable is therefore
        stopped by path as well.
    .PARAMETER Name
        Task name.
    .PARAMETER LauncherPath
        The generated launcher the task runs.
    .PARAMETER ExecutablePath
        The server executable the launcher runs, stopped before restarting.
    .EXAMPLE
        Restart-StaleServerTask -Name 'ReLab-pyghidra-mcp' -LauncherPath $p -ExecutablePath $exe
    #>
    [CmdletBinding(SupportsShouldProcess)]
    param(
        [Parameter(Mandatory)][string]$Name,
        [Parameter(Mandatory)][string]$LauncherPath,
        [Parameter(Mandatory)][string]$ExecutablePath
    )

    $written = (Get-Item -LiteralPath $LauncherPath).LastWriteTime
    if (-not (Test-ServerRestartNeeded -RunState (Get-ScheduledTaskRunState -Name $Name) `
                -LauncherWriteTime $written)) {
        return $false
    }
    if (-not $PSCmdlet.ShouldProcess($Name, 'Restart the server task')) { return $false }

    Write-ReAgentLog -Level INFO -Message (
        "Restarting '$Name': it is not running the current launcher.")
    Stop-ScheduledTask -TaskName $Name -ErrorAction SilentlyContinue
    $stopped = Stop-ProcessByPath -Path $ExecutablePath -Confirm:$false
    if ($stopped -gt 0) {
        Write-ReAgentLog -Level INFO -Message (
            "Stopped $stopped orphaned process(es) still holding '$ExecutablePath'.")
    }
    Start-ScheduledTask -TaskName $Name
    return $true
}

function Install-VenvStdioServer {
    <#
    .SYNOPSIS
        Installs a stdio MCP server into its own venv and resolves its launch command.
    .DESCRIPTION
        Claude Code starts these on demand, so there is no lifecycle to own.
        Currently mcp-windbg; its cdb path and symbol path are resolved here
        rather than trusted to auto-detection, because the WinDbg MSIX package
        that ships cdb.exe is not on PATH.
    .PARAMETER Server
        The server's config entry.
    .PARAMETER Config
        The parsed configuration object.
    .PARAMETER Inventory
        The host inventory.
    .EXAMPLE
        Install-VenvStdioServer -Server $s -Config $cfg -Inventory $inv
    #>
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)][object]$Server,
        [Parameter(Mandatory)][object]$Config,
        [Parameter(Mandatory)][object]$Inventory
    )

    if (-not $Inventory.Cdb) {
        return New-ServerResult -Server $Server -Status 'not-installed' -Reason (
            'cdb.exe was not found. Install WinDbg from the Microsoft Store, then re-run.')
    }

    $venv = Get-ServerVenvPath -Config $Config -Name $Server.name
    $version = Install-VenvPackage -VenvPath $venv -Package $Server.source.package `
        -Pin $Server.source.pin -UvPath $Inventory.Uv

    # mcp-windbg has no live-process tool, so its tier-1 check needs a dump on
    # disk. The server is installed and usable without one; only verification
    # suffers, so a failure here warns rather than failing the install.
    try {
        $null = New-TestCrashDump -CdbPath $Inventory.Cdb `
            -OutputPath (Join-Path $Config.paths.toolRoot 'scratch\test.dmp')
    } catch {
        Write-ReAgentLog -Level WARN -Message (
            "Could not create the verification dump: $($_.Exception.Message) " +
            'mcp-windbg is installed; its tier-1 check will report not-testable.')
    }

    $command = Get-WindbgLaunchCommand -Config $Config -Inventory $Inventory

    return New-ServerResult -Server $Server -Status 'installed' -Version $version `
        -Command $command
}

function Install-VenvHttpServer {
    <#
    .SYNOPSIS
        Installs an HTTP MCP server into its own venv and gives it a lifecycle.
    .DESCRIPTION
        Currently pyghidra-mcp. It runs over streamable-http rather than stdio
        because under stdio its symbol setup prints to stdout - which IS the MCP
        channel - and the analysis dies while the handshake still succeeds.

        HTTP means nothing spawns it on demand, so a logon scheduled task owns
        it, driven by a generated launcher that carries GHIDRA_INSTALL_DIR.
    .PARAMETER Server
        The server's config entry.
    .PARAMETER Config
        The parsed configuration object.
    .PARAMETER Inventory
        The host inventory.
    .EXAMPLE
        Install-VenvHttpServer -Server $s -Config $cfg -Inventory $inv
    #>
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)][object]$Server,
        [Parameter(Mandatory)][object]$Config,
        [Parameter(Mandatory)][object]$Inventory
    )

    if (-not $Inventory.GhidraRoot) {
        return New-ServerResult -Server $Server -Status 'not-installed' -Reason (
            'Ghidra was not found, and pyghidra-mcp cannot run without it.')
    }

    $venv = Get-ServerVenvPath -Config $Config -Name $Server.name
    $version = Install-VenvPackage -VenvPath $venv -Package $Server.source.package `
        -Pin $Server.source.pin -UvPath $Inventory.Uv

    Invoke-ChromaPrewarm -VenvPath $venv

    $projectPath = Join-Path $Config.paths.agentRoot 'cases\ghidra'
    $exe = Join-Path $venv 'Scripts\pyghidra-mcp.exe'
    $serverArgs = @(
        '--transport', 'streamable-http',
        '--host', $Server.bind,
        '--port', "$($Server.port)",
        '--project-path', $projectPath,
        '--project-name', 're-lab')

    # pyghidra-mcp imports and analyses its positional input paths at startup.
    # Without one the project is empty, list_project_binaries returns nothing,
    # and the tier-1 check has nothing to decompile.
    $hasTestBinary = $Config.PSObject.Properties.Name -contains 'testBinary'
    if ($hasTestBinary -and $Config.testBinary -and
        (Test-Path -LiteralPath $Config.testBinary)) {
        $serverArgs += $Config.testBinary
    }

    $launcher = Write-ServerLauncher `
        -Path (Join-Path $Config.paths.toolRoot "mcp\launch-$($Server.name).cmd") `
        -Executable $exe -Arguments $serverArgs `
        -Environment @{ GHIDRA_INSTALL_DIR = $Inventory.GhidraRoot }

    $null = Register-ServerScheduledTask -Name $Server.scheduledTask -LauncherPath $launcher

    # Registering compares the task's action - the launcher path - which never
    # changes, so a rewritten launcher would otherwise not reach the running
    # server until the next logon.
    if (Restart-StaleServerTask -Name $Server.scheduledTask -LauncherPath $launcher `
            -ExecutablePath $exe) {
        # It imports and analyses its binaries before binding the port, so
        # verification would otherwise probe a server this phase just stopped.
        if (-not (Wait-ServerListening -Bind $Server.bind -Port $Server.port)) {
            Write-ReAgentLog -Level WARN -Message (
                "'$($Server.name)' has not started listening on $($Server.bind):" +
                "$($Server.port) yet. Its live check will report not-testable; " +
                're-run with -VerifyOnly once it is up.')
        }
    }

    $command = [PSCustomObject]@{
        Executable = $exe
        Arguments  = $serverArgs
        Env        = @{ GHIDRA_INSTALL_DIR = $Inventory.GhidraRoot }
        Launcher   = $launcher
    }

    return New-ServerResult -Server $Server -Status 'installed' -Version $version `
        -Command $command
}

function Install-LibGhidraExtension {
    <#
    .SYNOPSIS
        Installs the built LibGhidraHost extension into a Ghidra distribution.
    .DESCRIPTION
        The extension MUST be the one built against this host (spec SQ6): a
        prebuilt release zip declares whatever Ghidra its author had, and
        Ghidra matches that string exactly. The version is re-asserted here as
        well as at build time, because the two happen at different moments and
        a release zip could be substituted between them.

        Writing only on change keeps a steady-state run from touching the
        Ghidra tree that pyghidra-mcp also runs against.

        Not called from production code yet: ghidrasql ships disabled because
        its launcher has no --ghidra connection-mode flag wiring it to this
        extension. This function is staged for that pending work.
    .PARAMETER ExtensionZip
        The zip produced by tools\Build-LibGhidraExtension.ps1.
    .PARAMETER GhidraRoot
        The Ghidra distribution root.
    .OUTPUTS
        [bool] True when the extension was written, false when already current.
    .EXAMPLE
        Install-LibGhidraExtension -ExtensionZip $zip -GhidraRoot $root
    #>
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)][string]$ExtensionZip,
        [Parameter(Mandatory)][string]$GhidraRoot
    )

    $expected = Get-GhidraVersion -GhidraRoot $GhidraRoot
    # Dot-sourcing does not open a new scope: the tool script's own
    # $GhidraRoot param would otherwise bind over this function's $GhidraRoot
    # with $null, since it is not passed. Passing it through explicitly makes
    # that collision a no-op self-reassignment instead of a silent clobber.
    . "$PSScriptRoot\..\tools\Build-LibGhidraExtension.ps1" -GhidraRoot $GhidraRoot -DotSourceOnly
    Assert-StampedExtensionVersion -ZipPath $ExtensionZip -ExpectedVersion $expected | Out-Null

    $target = Join-Path (Join-Path $GhidraRoot 'Ghidra\Extensions') 'LibGhidraHost'
    $marker = Join-Path $target 'extension.properties'
    $hashFile = Join-Path $target '.re-agent-source-sha256'
    $sourceHash = (Get-FileHash -LiteralPath $ExtensionZip -Algorithm SHA256).Hash
    if ((Test-Path -LiteralPath $marker) -and (Test-Path -LiteralPath $hashFile) -and
        (Get-Content -LiteralPath $hashFile -Raw).Trim() -eq $sourceHash) {
        return $false
    }

    if (Test-Path -LiteralPath $target) {
        Remove-Item -LiteralPath $target -Recurse -Force
    }
    Add-Type -AssemblyName System.IO.Compression.FileSystem
    # ExtractToDirectory has no (source, dest, overwrite) overload on .NET
    # Framework - only (source, dest) and (source, dest, Encoding) - and a
    # trailing $true there miscasts as Encoding. $target is already removed
    # above, so no overwrite is needed.
    [IO.Compression.ZipFile]::ExtractToDirectory(
        $ExtensionZip, (Join-Path $GhidraRoot 'Ghidra\Extensions'))
    Set-Content -LiteralPath $hashFile -Value $sourceHash -Encoding Ascii
    return $true
}

function Resolve-LibGhidraExtensionZip {
    <#
    .SYNOPSIS
        Finds the most recently built LibGhidraHost extension zip.
    .DESCRIPTION
        The build is a maintainer-only, network-requiring step
        (tools\Build-LibGhidraExtension.ps1) that writes into .vendor-cache,
        which is git-ignored (spec SQ6: never installed from a pinned release
        zip). Install-NativeSseServer looks here rather than taking a config
        path, because the artifact is host-specific and re-built on demand,
        not a pinned asset with a hash to check against.
    .PARAMETER VendorCacheRoot
        The repo's .vendor-cache directory.
    .OUTPUTS
        [string] Full path to the newest zip, or $null if none was ever built.
    .EXAMPLE
        Resolve-LibGhidraExtensionZip -VendorCacheRoot (Join-Path $PSScriptRoot '..\.vendor-cache')
    #>
    [CmdletBinding()]
    param([Parameter(Mandatory)][string]$VendorCacheRoot)

    $dist = Join-Path $VendorCacheRoot 'libghidra\ghidra-extension\dist'
    if (-not (Test-Path -LiteralPath $dist)) { return $null }
    $zip = Get-ChildItem -LiteralPath $dist -Filter '*.zip' -File |
        Sort-Object LastWriteTime -Descending | Select-Object -First 1
    if ($null -eq $zip) { return $null }
    return $zip.FullName
}

function Initialize-GhidraProjectDependency {
    <#
    .SYNOPSIS
        Ensures a ghidrasql-style server's project directory and Ghidra extension exist.
    .DESCRIPTION
        Split out of Install-NativeSseServer to keep that function's cyclomatic
        complexity within this repo's limit. ghidrasql --project needs its
        directory to exist before first run, and its --ghidra connection mode
        needs the LibGhidraHost extension installed into the host's Ghidra.
    .PARAMETER Server
        One entry from the config's mcpServers[]. Must carry projectRoot.
    .PARAMETER Inventory
        Host inventory from Get-HostInventory.
    .OUTPUTS
        [string] A not-installed reason when no Ghidra was found on this host or the
        extension was never built, or $null when the project directory and extension
        are ready.
    .EXAMPLE
        Initialize-GhidraProjectDependency -Server $srv -Inventory $inv
    #>
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)][object]$Server,
        [Parameter(Mandatory)][object]$Inventory
    )

    if (-not $Inventory.GhidraRoot) {
        return ('No Ghidra installation was found on this host, so the LibGhidraHost ' +
            'extension cannot be installed.')
    }
    if (-not (Test-Path -LiteralPath $Server.projectRoot)) {
        New-Item -ItemType Directory -Path $Server.projectRoot -Force | Out-Null
    }
    $vendorCache = Join-Path $PSScriptRoot '..\.vendor-cache'
    $extZip = Resolve-LibGhidraExtensionZip -VendorCacheRoot $vendorCache
    if (-not $extZip) {
        return ('LibGhidraHost extension not built on this host. Run ' +
            'tools\Build-LibGhidraExtension.ps1 first (maintainer path, needs Gradle).')
    }
    Install-LibGhidraExtension -ExtensionZip $extZip -GhidraRoot $Inventory.GhidraRoot | Out-Null
    return $null
}

function Invoke-GhidrasqlBootstrap {
    <#
    .SYNOPSIS
        Imports and analyzes ghidrasql's bootstrap binary into its project, once.
    .DESCRIPTION
        A freshly-provisioned ghidrasql project starts with no imported program,
        and every *_query tool then fails 'no current program' until one exists
        (Task 10 Step 9, live). A one-shot run with --binary and no --readonly
        (so Ghidra's own default shutdown=save applies) imports, analyzes, and
        saves the program to the project on disk - confirmed live by re-querying
        the same project from a fresh process afterward.

        The marker is .bootstrapped under projectRoot, written by this function
        itself only after a successful run - not <projectName>.gpr, which Ghidra
        writes the moment the project is *created*, before the import ever runs.
        Gating on .gpr would treat an import killed partway (analysis OOM, an
        interrupted install) as already done: the next install pass would never
        retry it, and --program would keep pointing at a program that was never
        actually saved.
    .PARAMETER ExePath
        Path to the extracted ghidrasql.exe.
    .PARAMETER Server
        One entry from the config's mcpServers[]. Must carry projectRoot,
        projectName and bootstrap.binary.
    .PARAMETER Inventory
        Host inventory from Get-HostInventory.
    .EXAMPLE
        Invoke-GhidrasqlBootstrap -ExePath $exe.FullName -Server $srv -Inventory $inv
    #>
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)][string]$ExePath,
        [Parameter(Mandatory)][object]$Server,
        [Parameter(Mandatory)][object]$Inventory
    )

    $marker = Join-Path $Server.projectRoot '.bootstrapped'
    if (Test-Path -LiteralPath $marker) { return }

    Write-ReAgentLog -Level INFO -Message (
        "Bootstrapping '$($Server.name)': importing and analyzing " +
        "'$($Server.bootstrap.binary)'. This runs headless Ghidra analysis and can take " +
        'several minutes with no further progress output.')
    $output = @(& $ExePath --ghidra $Inventory.GhidraRoot --project $Server.projectRoot `
            --project-name $Server.projectName --binary $Server.bootstrap.binary `
            --list-project-programs 2>&1)
    if ($LASTEXITCODE -ne 0) {
        throw ("Bootstrapping '$($Server.name)' failed (exit $LASTEXITCODE): could not " +
            "import '$($Server.bootstrap.binary)' into its project.`n" + ($output -join "`n"))
    }
    Set-Content -LiteralPath $marker -Value $Server.bootstrap.programName -Encoding Ascii
}

function Invoke-GhidrasqlBootstrapIfNeeded {
    <#
    .SYNOPSIS
        Runs Invoke-GhidrasqlBootstrap for a bootstrap-configured server, else does nothing.
    .DESCRIPTION
        Split out of Install-NativeSseServer to keep that function's cyclomatic
        complexity within this repo's limit, the same way Initialize-GhidraProjectDependency
        was. Most native-sse servers, including ghidrasql without a bootstrap entry,
        carry no bootstrap binary to import.
    .PARAMETER ExePath
        Path to the extracted server executable.
    .PARAMETER Server
        One entry from the config's mcpServers[].
    .PARAMETER Inventory
        Host inventory from Get-HostInventory.
    .EXAMPLE
        Invoke-GhidrasqlBootstrapIfNeeded -ExePath $exe.FullName -Server $srv -Inventory $inv
    #>
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)][string]$ExePath,
        [Parameter(Mandatory)][object]$Server,
        [Parameter(Mandatory)][object]$Inventory
    )

    if ($Server.PSObject.Properties.Name -contains 'bootstrap') {
        Invoke-GhidrasqlBootstrap -ExePath $ExePath -Server $Server -Inventory $Inventory
    }
}

function Get-GhidraProjectLaunchArgument {
    <#
    .SYNOPSIS
        Builds the --ghidra/--project/--project-name/--program arguments for ghidrasql.
    .DESCRIPTION
        Split out of Get-NativeSseLaunchArgument to keep that function's cyclomatic
        complexity within this repo's limit. Live verification (Task 10 Step 9) found
        ghidrasql's headless mode needs --project-name as a separate required flag
        from --project, and reopening an already-imported program needs --program
        naming it explicitly - otherwise every query fails 'no current program'.
    .PARAMETER Server
        One entry from the config's mcpServers[]. Must carry projectRoot and projectName.
    .PARAMETER Inventory
        Host inventory from Get-HostInventory.
    .OUTPUTS
        [string[]] The --ghidra/--project/--project-name[/--program] arguments, in order.
    .EXAMPLE
        Get-GhidraProjectLaunchArgument -Server $srv -Inventory $inv
    #>
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)][object]$Server,
        [Parameter(Mandatory)][object]$Inventory
    )

    if (-not $Inventory.GhidraRoot) {
        throw ("Cannot launch '$($Server.name)': no Ghidra installation was found on " +
            'this host.')
    }
    $projectArgs = @('--ghidra', "$($Inventory.GhidraRoot)", '--project', "$($Server.projectRoot)",
        '--project-name', "$($Server.projectName)")
    if ($Server.PSObject.Properties.Name -contains 'bootstrap') {
        $projectArgs += @('--program', "$($Server.bootstrap.programName)")
    }
    return $projectArgs
}

function Get-NativeSseLaunchArgument {
    <#
    .SYNOPSIS
        Builds the launcher argument list for a native-sse server.
    .DESCRIPTION
        pdbsql binds ONE PDB per process, taken as a positional argument at
        launch, so the PDB belongs in the launcher rather than in a fan-out of
        one server per PDB (spec SQ7). It also defaults to a RANDOM port in
        9000-9999, so the port is always passed explicitly - ports are
        allocated statically from config.

        ghidrasql carries --readonly instead. That flag, not the tool
        classification, is what actually makes its single *_query tool
        read-only; check Q0 verifies it survived into the launcher.
    .PARAMETER Server
        One entry from the config's mcpServers[].
    .PARAMETER Config
        The parsed configuration object.
    .PARAMETER Inventory
        Host inventory from Get-HostInventory. Supplies GhidraRoot for --ghidra,
        which is host-detected and therefore not present in Config.
    .OUTPUTS
        [string[]] Arguments, in launcher order.
    .EXAMPLE
        Get-NativeSseLaunchArgument -Server $srv -Config $cfg -Inventory $inv
    #>
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)][object]$Server,
        [Parameter(Mandatory)][object]$Config,
        [Parameter(Mandatory)][object]$Inventory
    )

    $launchArgs = @()
    if ($Server.PSObject.Properties.Name -contains 'pdb') {
        $root = $Config.paths.symbolCache
        $module = "$($Server.pdb.module)"
        $pdb = Resolve-PdbPath -SymbolRoot $root -Module $module
        if (-not $pdb) {
            throw ("Cannot launch '$($Server.name)': PDB module '$module' does not resolve " +
                "to a file under '$root'. Warm the symbol cache first.")
        }
        $launchArgs += $pdb
        if ($Server.pdb.PSObject.Properties.Name -contains 'warmTables') {
            $launchArgs += @('--warm-tables', (@($Server.pdb.warmTables) -join ','))
        }
    }
    if ($Server.PSObject.Properties.Name -contains 'readonly' -and $Server.readonly) {
        $launchArgs += '--readonly'
    }
    if ($Server.PSObject.Properties.Name -contains 'projectRoot') {
        $launchArgs += Get-GhidraProjectLaunchArgument -Server $Server -Inventory $Inventory
    }
    $launchArgs += @('--mcp', "$($Server.port)")
    if ($Server.PSObject.Properties.Name -contains 'bind') {
        $launchArgs += @('--bind', "$($Server.bind)")
    }
    return $launchArgs
}

function Update-NativeSseRelease {
    <#
    .SYNOPSIS
        Extracts a verified release zip unless that exact zip is already installed.
    .DESCRIPTION
        The SHA-256 of the last zip extracted is recorded beside the install.
        When it matches and the exe is present, nothing is stopped or written,
        so a healthy server keeps running through a re-run. Otherwise the
        running exe is stopped by path first - it holds its own file open, so
        Expand-Archive -Force would fail with access-denied against it - and
        any extract error is terminating: Expand-Archive reports a locked file
        as a non-terminating error, which would otherwise leave a half-replaced
        release reported as installed. The hash is recorded only after a clean
        extract.
    .PARAMETER Name
        The server name, which is also the exe's base name.
    .PARAMETER Zip
        Path to the hash-verified release zip.
    .PARAMETER InstallDir
        The server's install directory, which must exist.
    .EXAMPLE
        Update-NativeSseRelease -Name pdbsql -Zip $zip -InstallDir 'C:\re\mcp\pdbsql'
    #>
    [CmdletBinding(SupportsShouldProcess)]
    param(
        [Parameter(Mandatory)][string]$Name,
        [Parameter(Mandatory)][string]$Zip,
        [Parameter(Mandatory)][string]$InstallDir
    )

    $marker = Join-Path $InstallDir '.release-sha256'
    $hash = (Get-FileHash -LiteralPath $Zip -Algorithm SHA256).Hash
    $exe = Get-ChildItem -LiteralPath $InstallDir -Filter "$Name.exe" -Recurse -File |
        Select-Object -First 1
    $recorded = if (Test-Path -LiteralPath $marker) {
        (Get-Content -LiteralPath $marker -Raw).Trim()
    }
    if ($exe -and $recorded -eq $hash) { return }
    if (-not $PSCmdlet.ShouldProcess($InstallDir, "Extract '$Zip'")) { return }

    if ($exe) { $null = Stop-ProcessByPath -Path $exe.FullName -Confirm:$false }
    # -ErrorVariable, not -ErrorAction Stop: the locked-file error comes from a
    # Remove-Item inside the Archive module, which the caller's preference does
    # not reliably reach.
    $extractErrors = $null
    try {
        Expand-Archive -LiteralPath $Zip -DestinationPath $InstallDir -Force `
            -ErrorAction SilentlyContinue -ErrorVariable extractErrors
    } catch {
        $extractErrors = @($_)
    }
    if ($extractErrors) {
        throw ("Extracting '$Zip' into '$InstallDir' failed: $($extractErrors[0]) " +
            "Close anything holding files there (a running $Name.exe) and re-run.")
    }
    Set-Content -LiteralPath $marker -Value $hash -Encoding ASCII
}

function Install-NativeSseServer {
    <#
    .SYNOPSIS
        Installs a pinned native binary that serves MCP over SSE.
    .DESCRIPTION
        Extracts a hash-verified release zip, writes the launcher only when its
        content differs (HANDOFF defect 7 - its timestamp drives the restart
        decision), and registers the logon Scheduled Task. Claude Code cannot
        spawn a long-running HTTP server, which is the same constraint that
        produced L10 for pyghidra-mcp.

        Update-NativeSseRelease leaves a current release - and the server running
        it - untouched, and stops the server only when new bytes must land over
        its exe. Registering compares only the task's
        action - the launcher path - which never changes, so a rewritten
        launcher would otherwise not reach the running server until the next
        logon; Restart-StaleServerTask and Wait-ServerListening after
        registration close that gap the same way Install-VenvHttpServer does.
    .PARAMETER Server
        One entry from the config's mcpServers[].
    .PARAMETER Config
        The parsed configuration object.
    .PARAMETER Inventory
        Host inventory from Get-HostInventory.
    .OUTPUTS
        [PSCustomObject] A server result from New-ServerResult.
    .EXAMPLE
        Install-NativeSseServer -Server $srv -Config $cfg -Inventory $inv
    #>
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)][object]$Server,
        [Parameter(Mandatory)][object]$Config,
        [Parameter(Mandatory)][object]$Inventory
    )

    $installDir = Join-Path (Join-Path $Config.paths.toolRoot 'mcp') $Server.name
    $null = New-Item -ItemType Directory -Path $installDir -Force

    if ($Server.PSObject.Properties.Name -contains 'projectRoot') {
        $reason = Initialize-GhidraProjectDependency -Server $Server -Inventory $Inventory
        if ($reason) {
            return New-ServerResult -Server $Server -Status 'not-installed' -Reason $reason
        }
    }

    $zip = @((Get-VerifiedRelease -Server $Server -Config $Config).Values)[0]
    Update-NativeSseRelease -Name $Server.name -Zip $zip -InstallDir $installDir

    $exe = Get-ChildItem -LiteralPath $installDir -Filter "$($Server.name).exe" -Recurse -File |
        Select-Object -First 1
    if ($null -eq $exe) {
        return New-ServerResult -Server $Server -Status 'failed' -Reason (
            "The release archive contained no $($Server.name).exe.")
    }
    Invoke-GhidrasqlBootstrapIfNeeded -ExePath $exe.FullName -Server $Server -Inventory $Inventory

    $launcher = Join-Path $installDir "launch-$($Server.name).cmd"
    Write-ServerLauncher -Path $launcher -Executable $exe.FullName `
        -Arguments (Get-NativeSseLaunchArgument -Server $Server -Config $Config `
            -Inventory $Inventory) | Out-Null
    Register-ServerScheduledTask -Name $Server.scheduledTask -LauncherPath $launcher | Out-Null

    if (Restart-StaleServerTask -Name $Server.scheduledTask -LauncherPath $launcher `
            -ExecutablePath $exe.FullName) {
        if (-not (Wait-ServerListening -Bind $Server.bind -Port $Server.port)) {
            Write-ReAgentLog -Level WARN -Message (
                "'$($Server.name)' has not started listening on $($Server.bind):" +
                "$($Server.port) yet. Its live check will report not-testable; " +
                're-run with -VerifyOnly once it is up.')
        }
    }

    return New-ServerResult -Server $Server -Status 'installed' -Version $Server.source.pin
}

function Get-NativeCliRoot {
    <#
    .SYNOPSIS
        Returns where a native-cli-stdio server's pinned release is expanded.
    .DESCRIPTION
        One directory per pin, so an upgrade never overwrites the binaries a
        running server holds open, and the manifest can name the live one.
    .PARAMETER Server
        The server's config entry.
    .PARAMETER Config
        The parsed configuration object.
    .EXAMPLE
        Get-NativeCliRoot -Server $s -Config $cfg   # C:\re\kuna\v1.808
    #>
    [CmdletBinding()]
    param([Parameter(Mandatory)][object]$Server, [Parameter(Mandatory)][object]$Config)
    $base = Join-Path $Config.paths.toolRoot $Server.name
    return (Join-Path $base $Server.source.pin)
}

function Get-NativeCliLaunchCommand {
    <#
    .SYNOPSIS
        Builds the Kuna wrapper's launch command (Kuna spec section 5.3).
    .DESCRIPTION
        Shared by the installer, the manifest replay and the live probe, so all
        three run exactly the command the clients will run. Configuration travels
        as arguments; KUNA_SPECS is also set because kuna.exe reads it.
    .PARAMETER Server
        The server's config entry.
    .PARAMETER Config
        The parsed configuration object.
    .EXAMPLE
        Get-NativeCliLaunchCommand -Server $s -Config $cfg
    #>
    [CmdletBinding()]
    param([Parameter(Mandatory)][object]$Server, [Parameter(Mandatory)][object]$Config)
    $root = Get-NativeCliRoot -Server $Server -Config $Config
    $specs = Join-Path $root 'specs'
    $venv = Get-ServerVenvPath -Config $Config -Name $Server.name
    $a = @('-m', 'kuna_mcp', '--kuna', (Join-Path $root 'kuna.exe'), '--specs', $specs,
        '--expect-version', ($Server.source.pin -replace '^v', ''))
    foreach ($r in @($Server.allowRoots)) { $a += @('--allow-root', $r) }
    foreach ($f in @($Server.allowFiles)) { $a += @('--allow-file', $f) }
    $a += @('--cases-root', (Join-Path $Config.paths.agentRoot 'cases'),
        '--jobs', "$($Server.jobs)", '--timeout', "$($Server.callTimeoutSeconds)",
        '--max-bytes', "$($Server.maxResponseBytes)")
    return [PSCustomObject]@{
        Executable = Get-VenvPython -VenvPath $venv
        Arguments  = $a
        Env        = @{ KUNA_SPECS = $specs }
    }
}

function Get-BuildReviewLaunchCommand {
    <#
    .SYNOPSIS
        Builds the launch command for the published build report reader.
    .PARAMETER Server
        The server's config entry.
    .PARAMETER Config
        The parsed configuration object.
    #>
    [CmdletBinding()]
    param([Parameter(Mandatory)][object]$Server, [Parameter(Mandatory)][object]$Config)

    $root = Join-Path $Config.paths.toolRoot "mcp\$($Server.name)"
    $venv = Get-ServerVenvPath -Config $Config -Name $Server.name
    return [PSCustomObject]@{
        Executable = Get-VenvPython -VenvPath $venv
        Arguments  = @((Join-Path $root 'server.py'), '--store', (Join-Path $root 'published'))
        Env        = @{}
    }
}

function Get-StdioLaunchCommand {
    <#
    .SYNOPSIS
        Returns a stdio server's launch command, dispatching on its kind.
    .DESCRIPTION
        The one place verification, the manifest replay and the catalog refresh
        learn how to start a stdio server. Returns $null for a non-stdio kind, or
        for mcp-windbg when no inventory is available to locate cdb.exe.
    .PARAMETER Server
        The server's config entry.
    .PARAMETER Config
        The parsed configuration object.
    .PARAMETER Inventory
        The host inventory. May be $null.
    .EXAMPLE
        Get-StdioLaunchCommand -Server $s -Config $cfg -Inventory $inv
    #>
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)][object]$Server,
        [Parameter(Mandatory)][object]$Config,
        [AllowNull()][object]$Inventory = $null
    )
    $kind = ''
    if ($Server.PSObject.Properties.Name -contains 'kind') { $kind = "$($Server.kind)" }
    switch ($kind) {
        'venv-stdio' {
            if (-not $Inventory) { return $null }
            return Get-WindbgLaunchCommand -Config $Config -Inventory $Inventory
        }
        'native-cli-stdio' { return Get-NativeCliLaunchCommand -Server $Server -Config $Config }
        'build-review-stdio' { return Get-BuildReviewLaunchCommand -Server $Server -Config $Config }
        default { return $null }
    }
}

function Test-NativeCliVersion {
    <#
    .SYNOPSIS
        True when the expanded kuna.exe reports the pinned version.
    .DESCRIPTION
        The expansion's idempotency check, and the guard against a pin edited
        without a re-install. kuna --version prints exactly 'kuna 1.808'.
    .PARAMETER Server
        The server's config entry.
    .PARAMETER Root
        The pinned release directory.
    .EXAMPLE
        Test-NativeCliVersion -Server $s -Root 'C:\re\kuna\v1.808'
    #>
    [CmdletBinding()]
    param([Parameter(Mandatory)][object]$Server, [Parameter(Mandatory)][string]$Root)
    $exe = Join-Path $Root 'kuna.exe'
    if (-not (Test-Path -LiteralPath $exe)) { return $false }
    try {
        $out = Invoke-CommandLine -FilePath $exe -Arguments @('--version')
    } catch {
        return $false
    }
    return ((@($out) -join '').Trim() -eq "kuna $($Server.source.pin -replace '^v', '')")
}

function Get-InboxTarPath {
    <#
    .SYNOPSIS
        Returns the in-box bsdtar, never whatever tar.exe is first on PATH.
    .DESCRIPTION
        Git for Windows puts GNU tar on PATH, and GNU tar reads 'C:' in 'C:\...'
        as a remote host name, so the archive silently fails to expand. Measured
        on this lab host (Kuna spec section 3.6).
    .EXAMPLE
        Get-InboxTarPath
    #>
    [CmdletBinding()]
    param()
    return (Join-Path $env:SystemRoot 'System32\tar.exe')
}

function Expand-NativeCliRelease {
    <#
    .SYNOPSIS
        Expands verified release archives into the pinned root, all or nothing.
    .DESCRIPTION
        Everything lands in '<Root>.partial' first and is renamed into place only
        after every archive expanded, so a half-expanded tree never looks
        installed. A zip with one top-level directory is flattened into the root;
        a .tar.gz is expanded with the in-box tar. Any failure removes the
        staging directory and rethrows.
    .PARAMETER Server
        The server's config entry.
    .PARAMETER Assets
        Asset file name to verified path, from Get-VerifiedRelease.
    .PARAMETER Root
        The pinned release directory to create.
    .EXAMPLE
        Expand-NativeCliRelease -Server $s -Assets $assets -Root 'C:\re\kuna\v1.808'
    #>
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)][object]$Server,
        [Parameter(Mandatory)][hashtable]$Assets,
        [Parameter(Mandatory)][string]$Root
    )
    $stage = "$Root.partial"
    if (Test-Path -LiteralPath $stage) { Remove-Item -LiteralPath $stage -Recurse -Force }
    $null = New-Item -ItemType Directory -Path $stage -Force
    try {
        foreach ($name in $Assets.Keys) {
            Expand-NativeCliAsset -Name $name -Path $Assets[$name] -Destination $stage
        }
    } catch {
        Remove-Item -LiteralPath $stage -Recurse -Force -ErrorAction SilentlyContinue
        throw
    }
    if (Test-Path -LiteralPath $Root) { Remove-Item -LiteralPath $Root -Recurse -Force }
    Rename-Item -LiteralPath $stage -NewName (Split-Path -Leaf $Root)
    Write-ReAgentLog -Level INFO -Message "Expanded $($Server.name) $($Server.source.pin) to '$Root'."
    return $Root
}

function Expand-NativeCliAsset {
    <#
    .SYNOPSIS
        Expands one release archive into a staging directory.
    .PARAMETER Name
        The asset file name; its extension selects the method.
    .PARAMETER Path
        The verified archive.
    .PARAMETER Destination
        The staging directory.
    .EXAMPLE
        Expand-NativeCliAsset -Name 'kuna-v1.808-specs.tar.gz' -Path $p -Destination $stage
    #>
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)][string]$Name,
        [Parameter(Mandatory)][string]$Path,
        [Parameter(Mandatory)][string]$Destination
    )
    if ($Name -like '*.zip') {
        $tmp = Join-Path $Destination '_zip'
        Expand-Archive -LiteralPath $Path -DestinationPath $tmp -Force
        $top = @(Get-ChildItem -LiteralPath $tmp -Directory)
        if ($top.Count -ne 1) { throw "Expected one top-level directory in '$Name'." }
        Get-ChildItem -LiteralPath $top[0].FullName | Move-Item -Destination $Destination -Force
        Remove-Item -LiteralPath $tmp -Recurse -Force
    } elseif ($Name -like '*.tar.gz') {
        $null = Invoke-CommandLine -FilePath (Get-InboxTarPath) `
            -Arguments @('-xzf', $Path, '-C', $Destination)
    } else {
        throw "Do not know how to expand asset '$Name'."
    }
}

function Get-WrapperVenvState {
    <#
    .SYNOPSIS
        Reports whether a wrapper venv already holds this repo's wrapper and lock.
    .DESCRIPTION
        Current means the installed wrapper version equals pyproject.toml's and
        the lock file's hash equals the marker written by the last install. Either
        changing forces a reinstall; neither changing makes a re-run a no-op.
    .PARAMETER Server
        The server's config entry (wrapper.path, wrapper.lock).
    .PARAMETER Config
        The parsed configuration object.
    .PARAMETER RepoRoot
        The repository root the wrapper paths are relative to.
    .EXAMPLE
        Get-WrapperVenvState -Server $s -Config $cfg -RepoRoot $repo
    #>
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)][object]$Server,
        [Parameter(Mandatory)][object]$Config,
        [Parameter(Mandatory)][string]$RepoRoot
    )
    $venv = Get-ServerVenvPath -Config $Config -Name $Server.name
    $lock = Join-Path $RepoRoot $Server.wrapper.lock
    $lockHash = (Get-FileHash -LiteralPath $lock -Algorithm SHA256).Hash.ToLowerInvariant()
    $pyproject = Join-Path (Join-Path $RepoRoot $Server.wrapper.path) 'pyproject.toml'
    $line = Get-Content -LiteralPath $pyproject |
        Where-Object { $_ -match '^version\s*=\s*"([^"]+)"' } | Select-Object -First 1
    $want = ([regex]::Match("$line", '"([^"]+)"')).Groups[1].Value
    $have = Get-VenvPackageVersion -VenvPath $venv -Package (Split-Path -Leaf $Server.wrapper.path)
    $marker = Join-Path $venv '.wrapper-lock.sha256'
    $markerOk = (Test-Path -LiteralPath $marker) -and
        ((Get-Content -LiteralPath $marker -Raw).Trim() -eq $lockHash)
    return @{
        Current = ($have -eq $want -and $markerOk); Version = $want; LockHash = $lockHash
        Venv = $venv; Lock = $lock; Marker = $marker
    }
}

function Invoke-WrapperVenvInstall {
    <#
    .SYNOPSIS
        Installs a wrapper's hash-locked dependencies, then the wrapper itself.
    .DESCRIPTION
        Dependencies install with --require-hashes from the checked-in lock; the
        wrapper installs non-editable with --no-deps, so the venv does not depend
        on the repo checkout at run time. The lock-hash marker is written last,
        only after both installs succeeded.
    .PARAMETER State
        From Get-WrapperVenvState.
    .PARAMETER UvPath
        Path to uv.exe.
    .PARAMETER PackagePath
        The wrapper package directory.
    .EXAMPLE
        Invoke-WrapperVenvInstall -State $st -UvPath $uv -PackagePath $pkg
    #>
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)][hashtable]$State,
        [Parameter(Mandatory)][string]$UvPath,
        [Parameter(Mandatory)][string]$PackagePath
    )
    $py = Get-VenvPython -VenvPath $State.Venv
    if (-not (Test-Path -LiteralPath $py)) {
        $null = Invoke-CommandLine -FilePath $UvPath -Arguments @(
            'venv', '--python', '3.13', $State.Venv)
    }
    Write-ReAgentLog -Level INFO -Message "Installing locked wrapper dependencies into '$($State.Venv)'."
    $null = Invoke-CommandLine -FilePath $UvPath -Arguments @(
        'pip', 'install', '--python', $py, '--require-hashes', '-r', $State.Lock)
    $null = Invoke-CommandLine -FilePath $UvPath -Arguments @(
        'pip', 'install', '--python', $py, '--no-deps', '--reinstall', $PackagePath)
    $null = Write-FileIfChanged -Path $State.Marker -Text $State.LockHash
}

function Get-CachedSelfTest {
    <#
    .SYNOPSIS
        Returns a recorded export self-test pass for this pin and jobs value, or $null.
    .PARAMETER Root
        The pinned release directory, where the result is recorded.
    .PARAMETER Jobs
        The jobs value the self-test ran with.
    .EXAMPLE
        Get-CachedSelfTest -Root 'C:\re\kuna\v1.808' -Jobs 'auto'
    #>
    [CmdletBinding()]
    param([Parameter(Mandatory)][string]$Root, [Parameter(Mandatory)][string]$Jobs)
    $f = Join-Path $Root "selftest-$Jobs.json"
    if (-not (Test-Path -LiteralPath $f)) { return $null }
    $o = Get-Content -LiteralPath $f -Raw | ConvertFrom-Json
    return @{ Jobs = $o.Jobs; Functions = $o.Functions; Failed = $o.Failed; Seconds = $o.Seconds }
}

function Invoke-NativeCliExport {
    <#
    .SYNOPSIS
        Runs one streaming whole-binary export directly through kuna.exe.
    .DESCRIPTION
        Bypasses the wrapper on purpose: this checks the engine and its worker
        pool on this host, which upstream CI never runs on Windows. Passing means
        exit 0, no .streaming left behind, a non-empty index.jsonl, and no index
        record carrying an error.
    .PARAMETER Root
        The pinned release directory.
    .PARAMETER Jobs
        'auto' or a positive integer.
    .PARAMETER Binary
        The binary to export.
    .PARAMETER OutDir
        The export directory; replaced if present.
    .OUTPUTS
        [hashtable] Ok, Functions, Failed, Seconds, Detail.
    .EXAMPLE
        Invoke-NativeCliExport -Root $r -Jobs 'auto' -Binary $bin -OutDir $out
    #>
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)][string]$Root,
        [Parameter(Mandatory)][string]$Jobs,
        [Parameter(Mandatory)][string]$Binary,
        [Parameter(Mandatory)][string]$OutDir
    )
    if (Test-Path -LiteralPath $OutDir) { Remove-Item -LiteralPath $OutDir -Recurse -Force }
    $psi = New-Object Diagnostics.ProcessStartInfo
    $psi.FileName = Join-Path $Root 'kuna.exe'
    $psi.Arguments = "decompile-project `"$Binary`" --stream --jobs $Jobs -o `"$OutDir`""
    $psi.UseShellExecute = $false
    $psi.CreateNoWindow = $true
    $psi.EnvironmentVariables['KUNA_SPECS'] = Join-Path $Root 'specs'
    $sw = [Diagnostics.Stopwatch]::StartNew()
    $p = [Diagnostics.Process]::Start($psi)
    if (-not $p.WaitForExit(300000)) {
        $null = & taskkill.exe /T /F /PID $p.Id
        return @{ Ok = $false; Detail = 'the export exceeded 300 s' }
    }
    $rows = @(Get-ExportIndexRow -OutDir $OutDir)
    $failed = @($rows | Where-Object { $_.error }).Count
    $ok = ($p.ExitCode -eq 0) -and ($rows.Count -gt 0) -and ($failed -eq 0) -and
        -not (Test-Path -LiteralPath (Join-Path $OutDir '.streaming'))
    return @{
        Ok = $ok; Functions = $rows.Count; Failed = $failed
        Seconds = [math]::Round($sw.Elapsed.TotalSeconds, 2)
        Detail = "exit $($p.ExitCode), $($rows.Count) functions, $failed failed"
    }
}

function Get-ExportIndexRow {
    <#
    .SYNOPSIS
        Reads an export's index.jsonl records; none when it does not exist.
    .PARAMETER OutDir
        The export directory.
    .EXAMPLE
        Get-ExportIndexRow -OutDir 'C:\re\scratch\kuna-selftest'
    #>
    [CmdletBinding()]
    param([Parameter(Mandatory)][string]$OutDir)
    $index = Join-Path $OutDir 'index.jsonl'
    if (-not (Test-Path -LiteralPath $index)) { return @() }
    return @(Get-Content -LiteralPath $index | Where-Object { $_ } |
            ForEach-Object { $_ | ConvertFrom-Json })
}

function Test-NativeCliExport {
    <#
    .SYNOPSIS
        Runs the install-time export self-test (Kuna spec section 9.2), cached per jobs value.
    .DESCRIPTION
        Exports the server's first allowFiles entry (the test binary). If the
        configured jobs value fails but a single worker passes, the worker pool
        is broken on this host: the install fails and names the config fix
        rather than silently downgrading, because a config that says one thing
        while the installer does another hides the fault.
    .PARAMETER Server
        The server's config entry.
    .PARAMETER Config
        The parsed configuration object.
    .PARAMETER Root
        The pinned release directory.
    .EXAMPLE
        Test-NativeCliExport -Server $s -Config $cfg -Root 'C:\re\kuna\v1.808'
    #>
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)][object]$Server,
        [Parameter(Mandatory)][object]$Config,
        [Parameter(Mandatory)][string]$Root
    )
    $jobs = "$($Server.jobs)"
    $cached = Get-CachedSelfTest -Root $Root -Jobs $jobs
    if ($cached) { return $cached }
    $binary = @($Server.allowFiles)[0]
    $out = Join-Path $Config.paths.toolRoot "scratch\$($Server.name)-selftest"
    $r = Invoke-NativeCliExport -Root $Root -Jobs $jobs -Binary $binary -OutDir $out
    if ($r.Ok) {
        $rec = @{ Jobs = $jobs; Functions = $r.Functions; Failed = $r.Failed; Seconds = $r.Seconds }
        $null = Write-FileIfChanged -Path (Join-Path $Root "selftest-$jobs.json") `
            -Text ($rec | ConvertTo-Json -Compress)
        return $rec
    }
    if ($jobs -ne '1') {
        $single = Invoke-NativeCliExport -Root $Root -Jobs '1' -Binary $binary -OutDir $out
        if ($single.Ok) {
            throw ("The $($Server.name) export self-test failed with jobs '$jobs' " +
                "($($r.Detail)) but passed with one worker: the worker pool is broken on " +
                "this host. Set `"jobs`": 1 in the '$($Server.name)' entry of " +
                're-agent.config.json and re-run.')
        }
    }
    throw ("The $($Server.name) export self-test failed ($($r.Detail)). Native Windows " +
        'Kuna does not work on this host; the WSL1 fallback (Kuna spec section 9.3) is a ' +
        'separate slice.')
}

function Install-NativeCliStdioServer {
    <#
    .SYNOPSIS
        Installs a pinned native CLI and its stdio MCP wrapper (Kuna spec section 5.3).
    .DESCRIPTION
        Verify every release asset, expand them unless the pinned version is
        already in place, install the wrapper venv unless it is current, run the
        cached export self-test, and return the launch command. A steady-state
        re-run downloads, expands, installs and exports nothing.
    .PARAMETER Server
        The server's config entry.
    .PARAMETER Config
        The parsed configuration object.
    .PARAMETER Inventory
        The host inventory, for uv.
    .EXAMPLE
        Install-NativeCliStdioServer -Server $s -Config $cfg -Inventory $inv
    #>
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)][object]$Server,
        [Parameter(Mandatory)][object]$Config,
        [Parameter(Mandatory)][object]$Inventory
    )
    if (-not $Inventory.Uv) {
        return New-ServerResult -Server $Server -Status 'not-installed' -Reason (
            'uv was not found. The prerequisites phase installs it; re-run.')
    }
    $repoRoot = Split-Path -Parent $PSScriptRoot
    $root = Get-NativeCliRoot -Server $Server -Config $Config
    $assets = Get-VerifiedRelease -Server $Server -Config $Config
    if (-not (Test-NativeCliVersion -Server $Server -Root $root)) {
        $null = Expand-NativeCliRelease -Server $Server -Assets $assets -Root $root
        if (-not (Test-NativeCliVersion -Server $Server -Root $root)) {
            return New-ServerResult -Server $Server -Status 'failed' -Reason (
                "kuna.exe under '$root' does not report version $($Server.source.pin).")
        }
    }
    $venv = Get-WrapperVenvState -Server $Server -Config $Config -RepoRoot $repoRoot
    if (-not $venv.Current) {
        Invoke-WrapperVenvInstall -State $venv -UvPath $Inventory.Uv `
            -PackagePath (Join-Path $repoRoot $Server.wrapper.path)
    }
    # The wrapper resolves every root strictly and exits on a missing one, which
    # leaves the server listed but unable to connect.
    $roots = @($Server.allowRoots) + @(Join-Path $Config.paths.agentRoot 'cases')
    foreach ($r in $roots) { $null = New-Item -ItemType Directory -Path $r -Force }
    $selfTest = Test-NativeCliExport -Server $Server -Config $Config -Root $root
    return New-ServerResult -Server $Server -Status 'installed' `
        -Version ($Server.source.pin -replace '^v', '') `
        -Command (Get-NativeCliLaunchCommand -Server $Server -Config $Config) `
        -Details @{
        root = $root; wrapperVersion = $venv.Version; lockSha256 = $venv.LockHash
        selfTest = $selfTest
    }
}

function Install-BuildReviewServer {
    <#
    .SYNOPSIS
        Installs the published build report reader and publishes its bundled example.
    .PARAMETER Server
        The server's config entry.
    .PARAMETER Config
        The parsed configuration object.
    .PARAMETER Inventory
        The host inventory, for uv.
    #>
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)][object]$Server,
        [Parameter(Mandatory)][object]$Config,
        [Parameter(Mandatory)][object]$Inventory
    )

    if (-not $Inventory.Uv) {
        return New-ServerResult -Server $Server -Status 'not-installed' -Reason (
            'uv was not found. The prerequisites phase installs it; re-run.')
    }
    $venv = Get-ServerVenvPath -Config $Config -Name $Server.name
    $package = $Server.source.package
    $pin = $Server.source.pin
    $version = Install-VenvPackage -VenvPath $venv -Package $package -Pin $pin -UvPath $Inventory.Uv
    if ($version -ne $pin) {
        throw "Expected $package==$pin in '$venv', found '$version'."
    }

    $root = Join-Path $Config.paths.toolRoot "mcp\$($Server.name)"
    $source = Join-Path (Split-Path -Parent $PSScriptRoot) 'tools\dotnet-build-review'
    $null = New-Item -ItemType Directory -Path $root -Force -ErrorAction Stop
    foreach ($name in @('server.py', 'storage.py', 'publish.py', 'Example.cs')) {
        $from = Join-Path $source $name
        $to = Join-Path $root $name
        $hash = (Get-FileHash -LiteralPath $from -ErrorAction Stop).Hash
        if (-not (Test-Path -LiteralPath $to -PathType Leaf) -or
            $hash -ne (Get-FileHash -LiteralPath $to -ErrorAction Stop).Hash) {
            Copy-Item -LiteralPath $from -Destination $to -Force -ErrorAction Stop
        }
    }

    $command = Get-BuildReviewLaunchCommand -Server $Server -Config $Config
    $publishArgs = @((Join-Path $root 'publish.py'), '--store', (Join-Path $root 'published'),
        '--review', 'example', '--type', 'ReAgent.BuildReview.Arithmetic',
        '--source', (Join-Path $root 'Example.cs'))
    $output = Invoke-CommandLine -FilePath $command.Executable -Arguments $publishArgs -ErrorAction Stop
    if ($LASTEXITCODE -ne 0) {
        throw "Could not publish the build review example (exit $LASTEXITCODE). $($output -join ' ')"
    }
    return New-ServerResult -Server $Server -Status 'installed' -Version $version -Command $command
}

function Install-McpServer {
    <#
    .SYNOPSIS
        Installs one MCP server by dispatching on its kind.
    .DESCRIPTION
        The kind is the whole abstraction: it selects the install strategy and
        keeps this runner generic. A disabled server is still reported, because
        disabling is settings.json's job and the manifest should show it.
    .PARAMETER Server
        The server's config entry.
    .PARAMETER Config
        The parsed configuration object.
    .PARAMETER Inventory
        The host inventory.
    .EXAMPLE
        Install-McpServer -Server $s -Config $cfg -Inventory $inv
    #>
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)][object]$Server,
        [Parameter(Mandatory)][object]$Config,
        [Parameter(Mandatory)][object]$Inventory
    )

    if (-not $Server.enabled) {
        return New-ServerResult -Server $Server -Status 'not-installed' `
            -Reason 'Disabled in re-agent.config.json.'
    }

    try {
        switch ($Server.kind) {
            'venv-stdio' {
                return Install-VenvStdioServer -Server $Server -Config $Config -Inventory $Inventory
            }
            'venv-http' {
                return Install-VenvHttpServer -Server $Server -Config $Config -Inventory $Inventory
            }
            'gui-builtin-http' {
                return Install-GuiBuiltinHttpServer -Server $Server -Config $Config `
                    -Inventory $Inventory
            }
            'gui-plugin-http' {
                return Install-GuiPluginHttpServer -Server $Server -Config $Config `
                    -Inventory $Inventory
            }
            'plugin-inproc' {
                return Install-PluginInprocServer -Server $Server -Config $Config `
                    -Inventory $Inventory
            }
            'native-sse' {
                return Install-NativeSseServer -Server $Server -Config $Config `
                    -Inventory $Inventory
            }
            'native-cli-stdio' {
                return Install-NativeCliStdioServer -Server $Server -Config $Config `
                    -Inventory $Inventory
            }
            'build-review-stdio' {
                return Install-BuildReviewServer -Server $Server -Config $Config -Inventory $Inventory
            }
            default {
                return New-ServerResult -Server $Server -Status 'failed' -Reason (
                    "No install handler is implemented for kind '$($Server.kind)'.")
            }
        }
    } catch {
        return New-ServerResult -Server $Server -Status 'failed' -Reason $_.Exception.Message
    }
}

function Install-AllMcpServer {
    <#
    .SYNOPSIS
        Installs every configured MCP server, isolating each one's failures.
    .DESCRIPTION
        A broken Binary Ninja must not stop a working x64dbg, so each server is
        installed independently and always yields a result record.
    .PARAMETER Config
        The parsed configuration object.
    .PARAMETER Inventory
        The host inventory.
    .EXAMPLE
        $results = Install-AllMcpServer -Config $cfg -Inventory $inv
    #>
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)][object]$Config,
        [Parameter(Mandatory)][object]$Inventory
    )

    $results = @()
    foreach ($s in $Config.mcpServers) {
        $r = Install-McpServer -Server $s -Config $Config -Inventory $Inventory
        Write-ReAgentLog -Level INFO -Message (
            "Server '$($r.Name)' ($($r.Kind)): $($r.Status)" +
            $(if ($r.Reason) { " - $($r.Reason)" } else { '' }))
        $results += $r
    }
    return $results
}

function Invoke-Download {
    <#
    .SYNOPSIS
        Downloads a URL to a file. Exists as a mock seam.
    .PARAMETER Uri
        Source URL.
    .PARAMETER OutFile
        Destination path.
    .EXAMPLE
        Invoke-Download -Uri $u -OutFile $p
    #>
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)][string]$Uri,
        [Parameter(Mandatory)][string]$OutFile
    )
    [Net.ServicePointManager]::SecurityProtocol = [Net.SecurityProtocolType]::Tls12
    Invoke-WebRequest -Uri $Uri -OutFile $OutFile -UseBasicParsing
}

function Get-VerifiedRelease {
    <#
    .SYNOPSIS
        Downloads every pinned GitHub release asset and verifies each SHA-256.
    .DESCRIPTION
        This ecosystem is full of near-identical forks, so an unpinned or
        unverified source is a supply-chain hole. A hash mismatch aborts that
        server's install; unverified code is never executed.

        Every asset is hashed before any path is returned, so no caller can
        expand one archive while a sibling is still unverified (fail-closed,
        skills spec section 4.4). Kuna, for one, ships its engine and its SLEIGH
        specs as two assets.

        A config hash still set to the PIN-ME placeholder is also refused, but
        the error carries the hash that was actually computed so the operator
        can record it and re-run. That makes the first run a deliberate
        trust-on-first-use decision rather than an accidental one.
    .PARAMETER Server
        The server's config entry, carrying source.repo, source.pin, source.sha256.
    .PARAMETER Config
        The parsed configuration object.
    .OUTPUTS
        [hashtable] Asset file name to verified full path.
    .EXAMPLE
        $zip = (Get-VerifiedRelease -Server $s -Config $cfg)['pdbsql-windows-x64.zip']
    #>
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)][object]$Server,
        [Parameter(Mandatory)][object]$Config
    )

    # Enumerated rather than read through .Properties.Name: StrictMode throws on
    # that member when the object has no properties at all.
    $assetNames = @($Server.source.sha256.PSObject.Properties | ForEach-Object { $_.Name })
    if ($assetNames.Count -lt 1) {
        throw ("Server '$($Server.name)' must pin at least one release asset in " +
            'source.sha256.')
    }

    $dir = Join-Path $Config.paths.toolRoot 'mcp\downloads'
    if (-not (Test-Path -LiteralPath $dir)) {
        $null = New-Item -ItemType Directory -Path $dir -Force
    }

    $verified = @{}
    foreach ($asset in $assetNames) {
        $target = Join-Path $dir $asset
        if (-not (Test-Path -LiteralPath $target)) {
            $uri = "https://github.com/$($Server.source.repo)/releases/download/" +
            "$($Server.source.pin)/$asset"
            Write-ReAgentLog -Level INFO -Message "Downloading $asset from $uri"
            Invoke-Download -Uri $uri -OutFile $target
        }
        $verified[$asset] = $target
    }

    foreach ($asset in $assetNames) {
        $hash = Get-FileHash -LiteralPath $verified[$asset] -Algorithm SHA256
        $actual = $hash.Hash.ToLowerInvariant()
        Assert-FileHash -Actual $actual -Expected $Server.source.sha256.$asset -Label $asset `
            -RecordHint "mcpServers[$($Server.name)].source.sha256"
        Write-ReAgentLog -Level INFO -Message "Verified $asset ($actual)."
    }
    return $verified
}

function Expand-X64dbgPlugin {
    <#
    .SYNOPSIS
        Deploys the x64dbg MCP plugin into both architecture plugin directories.
    .DESCRIPTION
        The release ships a dist/ tree carrying x32 and x64 plugins. Both are
        installed unconditionally: a 32-bit target loads x32dbg, and a plugin
        present in only one architecture is an intermittent failure that looks
        like a bug elsewhere.
    .PARAMETER ArchivePath
        The verified release zip.
    .PARAMETER ReleaseRoot
        The x64dbg release directory holding x32\ and x64\.
    .EXAMPLE
        Expand-X64dbgPlugin -ArchivePath $z -ReleaseRoot 'C:\Tools\x64dbg\release'
    #>
    [CmdletBinding(SupportsShouldProcess)]
    param(
        [Parameter(Mandatory)][string]$ArchivePath,
        [Parameter(Mandatory)][string]$ReleaseRoot
    )

    if (-not $PSCmdlet.ShouldProcess($ReleaseRoot, 'Deploy x64dbg MCP plugin')) { return }

    $staging = Join-Path ([IO.Path]::GetTempPath()) ("reagent-x64dbg-" + [Guid]::NewGuid().ToString('N'))
    $null = New-Item -ItemType Directory -Path $staging -Force
    try {
        Expand-Archive -LiteralPath $ArchivePath -DestinationPath $staging -Force

        foreach ($arch in @('x32', 'x64')) {
            $source = Get-ChildItem -LiteralPath $staging -Recurse -Directory `
                -ErrorAction SilentlyContinue |
                Where-Object { $_.FullName -match "\\$arch\\plugins$" } |
                Select-Object -First 1
            if (-not $source) {
                throw ("The release archive has no $arch\plugins directory. " +
                    'The upstream layout has changed; re-check the pinned release.')
            }
            $dest = Join-Path $ReleaseRoot "$arch\plugins"
            if (-not (Test-Path -LiteralPath $dest)) {
                $null = New-Item -ItemType Directory -Path $dest -Force
            }
            foreach ($f in Get-ChildItem -LiteralPath $source.FullName -File) {
                $null = Copy-PluginFile -Source $f.FullName -Destination (Join-Path $dest $f.Name)
            }
        }
    } finally {
        Remove-Item -LiteralPath $staging -Recurse -Force -ErrorAction SilentlyContinue
    }
}

function Copy-PluginFile {
    <#
    .SYNOPSIS
        Copies a plugin file only when it differs, backing up what it replaces.
    .DESCRIPTION
        Idempotency: an unchanged file is left alone so a re-run reports no
        change. Anything overwritten is backed up first, because this script
        never destroys something it did not create.
    .PARAMETER Source
        File to copy.
    .PARAMETER Destination
        Where it goes.
    .EXAMPLE
        Copy-PluginFile -Source $a -Destination $b
    #>
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)][string]$Source,
        [Parameter(Mandatory)][string]$Destination
    )

    if (Test-Path -LiteralPath $Destination) {
        $a = (Get-FileHash -LiteralPath $Source -Algorithm SHA256).Hash
        $b = (Get-FileHash -LiteralPath $Destination -Algorithm SHA256).Hash
        if ($a -eq $b) {
            Write-ReAgentLog -Level INFO -Message "Unchanged: '$Destination'."
            return $false
        }
        $backup = "$Destination.bak-$((Get-Date).ToString('yyyyMMddHHmmss'))"
        Copy-Item -LiteralPath $Destination -Destination $backup -Force
        Write-ReAgentLog -Level WARN -Message "Replacing '$Destination' (backed up to '$backup')."
    }
    Copy-Item -LiteralPath $Source -Destination $Destination -Force
    return $true
}

function Get-X64dbgConfigPath {
    <#
    .SYNOPSIS
        Returns the candidate mcp_config.json paths for one x64dbg architecture.
    .DESCRIPTION
        Upstream disagrees with itself about where this file lives: the README
        says "next to the x64dbg executable", the source says "next to the
        loading module", which would be the plugins directory. Pre-seeding the
        wrong one fails silently, so both are returned - the first is written,
        and a token is read back from whichever actually exists.
    .PARAMETER ReleaseRoot
        The x64dbg release directory.
    .PARAMETER Arch
        x64 or x32.
    .EXAMPLE
        Get-X64dbgConfigPath -ReleaseRoot 'C:\Tools\x64dbg\release' -Arch 'x64'
    #>
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)][string]$ReleaseRoot,
        [Parameter(Mandatory)][ValidateSet('x64', 'x32')][string]$Arch
    )
    $archRoot = Join-Path $ReleaseRoot $Arch
    return @(
        (Join-Path $archRoot 'mcp_config.json'),
        (Join-Path $archRoot 'plugins\mcp_config.json')
    )
}

function Write-X64dbgPreseed {
    <#
    .SYNOPSIS
        Pre-seeds the x64dbg MCP plugin's config so it never picks its own values.
    .DESCRIPTION
        The plugin reads an existing mcp_config.json and preserves it, generating
        a token only when the field is missing. Writing this before x64dbg first
        runs is therefore the whole token bootstrap - no launching the GUI, no
        prompting the operator.

        The token is 32 hex chars, matching the plugin's own 16-byte format, and
        an existing token is always reused rather than rotated.
    .PARAMETER ConfigPath
        Where to write mcp_config.json.
    .PARAMETER Bind
        Bind address. Never 0.0.0.0.
    .PARAMETER Port
        Listening port, compiled in per architecture upstream.
    .PARAMETER Token
        The bearer token to seed.
    .EXAMPLE
        Write-X64dbgPreseed -ConfigPath $p -Bind '127.0.0.1' -Port 9094 -Token $t
    #>
    [CmdletBinding(SupportsShouldProcess)]
    param(
        [Parameter(Mandatory)][string]$ConfigPath,
        [Parameter(Mandatory)][string]$Bind,
        [Parameter(Mandatory)][int]$Port,
        [Parameter(Mandatory)][string]$Token
    )

    if ($Bind -ne '127.0.0.1') {
        throw "Refusing to seed x64dbg with bind '$Bind'. Only 127.0.0.1 is permitted."
    }
    if (-not $PSCmdlet.ShouldProcess($ConfigPath, 'Pre-seed x64dbg MCP config')) { return }

    $dir = Split-Path -Parent $ConfigPath
    if ($dir -and -not (Test-Path -LiteralPath $dir)) {
        $null = New-Item -ItemType Directory -Path $dir -Force
    }

    # Field names and casing verified against src/core/config.zig upstream.
    $payload = [ordered]@{
        IpAddress = $Bind
        Port      = $Port
        AutoStart = $true
        AuthToken = $Token
    }
    Write-Utf8NoBomFile -Path $ConfigPath `
        -Text (([PSCustomObject]$payload) | ConvertTo-Json -Depth 4)
}

function Install-GuiBuiltinHttpServer {
    <#
    .SYNOPSIS
        Configures Binary Ninja's vendor-built-in MCP server. Downloads nothing.
    .DESCRIPTION
        Vector 35 ships this server inside every GUI edition, so there is no
        source to pin, no hash to verify and no supply-chain surface at all. The
        install is four settings merged into Binary Ninja's own settings.json.

        Gated on capability rather than version number: Vector 35 documents no
        minimum, so Phase 0 probes the executable for the ui.mcp.enabled key. An
        older build is reported as "upgrade Binary Ninja", never as a failure.
    .PARAMETER Server
        The server's config entry.
    .PARAMETER Config
        The parsed configuration object.
    .PARAMETER Inventory
        The host inventory.
    .EXAMPLE
        Install-GuiBuiltinHttpServer -Server $s -Config $cfg -Inventory $inv
    #>
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)][object]$Server,
        [Parameter(Mandatory)][object]$Config,
        [Parameter(Mandatory)][object]$Inventory
    )

    if (-not $Inventory.BinaryNinjaRoot) {
        return New-ServerResult -Server $Server -Status 'not-installed' `
            -Reason 'Binary Ninja was not found on this host.'
    }
    if (-not $Inventory.BinaryNinjaMcpCapable) {
        return New-ServerResult -Server $Server -Status 'not-installed' -Reason (
            'This Binary Ninja build has no ui.mcp.* settings. Upgrade Binary Ninja; ' +
            'the MCP server is built in from a recent version onward.')
    }

    $token = Get-OrNewServerToken -Name $Server.name `
        -TokenRoot (Join-Path $Config.paths.toolRoot 'mcp\tokens')

    Merge-JsonFile -Path $Inventory.BinaryNinjaSettingsPath -Values @{
        'ui.mcp.enabled'  = $true
        'ui.mcp.port'     = [int]$Server.port
        'ui.mcp.endpoint' = $Server.path
        'ui.mcp.token'    = $token
    }

    return New-ServerResult -Server $Server -Status 'installed' -Reason (
        'Requires a Binary Ninja restart, then Plugins > MCP > Start Server ' +
        'ONCE PER SESSION - it does not autostart.')
}

function Install-GuiPluginHttpServer {
    <#
    .SYNOPSIS
        Installs the GhidraMCP extension, when the installed Ghidra can load it.
    .DESCRIPTION
        Ghidra enforces extension version compatibility. GhidraMCP 1.4 targets
        Ghidra 11.3.2, so a newer Ghidra will reject it outright. That is an
        expected outcome, not a failure: the server ships disabled anyway, so it
        is recorded as not-installed with the version mismatch as the reason
        rather than polluting the run's exit code.
    .PARAMETER Server
        The server's config entry.
    .PARAMETER Config
        The parsed configuration object.
    .PARAMETER Inventory
        The host inventory.
    .EXAMPLE
        Install-GuiPluginHttpServer -Server $s -Config $cfg -Inventory $inv
    #>
    [CmdletBinding()]
    # Config is part of the uniform handler signature the dispatcher calls with.
    # This handler does not need it yet because the version gate rejects every
    # host tested so far before an install path is reached.
    [Diagnostics.CodeAnalysis.SuppressMessageAttribute('PSReviewUnusedParameter', '')]
    param(
        [Parameter(Mandatory)][object]$Server,
        [Parameter(Mandatory)][object]$Config,
        [Parameter(Mandatory)][object]$Inventory
    )

    if (-not $Inventory.GhidraRoot) {
        return New-ServerResult -Server $Server -Status 'not-installed' `
            -Reason 'Ghidra was not found on this host.'
    }

    $maxName = 'maxGhidraVersion'
    if ($Server.PSObject.Properties.Name -contains $maxName -and $Inventory.GhidraVersion) {
        $max = [version]$Server.$maxName
        if ($Inventory.GhidraVersion -gt $max) {
            return New-ServerResult -Server $Server -Status 'not-installed' -Reason (
                "GhidraMCP $($Server.source.pin) targets Ghidra $max, but this host runs " +
                "$($Inventory.GhidraVersion); Ghidra would reject the extension. " +
                'This server is disabled by default, so nothing else is affected.')
        }
    }

    return New-ServerResult -Server $Server -Status 'not-installed' -Reason (
        'Extension install is not implemented: on every host tested so far the ' +
        'version gate above rejects it first. Implement when a matching Ghidra appears.')
}

function Install-PluginInprocServer {
    <#
    .SYNOPSIS
        Installs the x64dbg MCP plugin and pre-seeds its config.
    .DESCRIPTION
        One server per architecture: the plugin compiles its port in from
        pointer width (9094 for x64dbg, 9095 for x32dbg) and each process reads
        its own mcp_config.json. Both architectures get the plugin regardless,
        because a plugin present in only one is an intermittent failure that
        looks like a bug somewhere else entirely.
    .PARAMETER Server
        The server's config entry.
    .PARAMETER Config
        The parsed configuration object.
    .PARAMETER Inventory
        The host inventory.
    .EXAMPLE
        Install-PluginInprocServer -Server $s -Config $cfg -Inventory $inv
    #>
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)][object]$Server,
        [Parameter(Mandatory)][object]$Config,
        [Parameter(Mandatory)][object]$Inventory
    )

    if (-not $Inventory.X64dbgRoot) {
        return New-ServerResult -Server $Server -Status 'not-installed' `
            -Reason 'x64dbg was not found on this host.'
    }

    $payload = @((Get-VerifiedRelease -Server $Server -Config $Config).Values)[0]
    Expand-X64dbgPlugin -ArchivePath $payload -ReleaseRoot $Inventory.X64dbgRoot

    $tokenRoot = Join-Path $Config.paths.toolRoot 'mcp\tokens'
    $candidates = Get-X64dbgConfigPath -ReleaseRoot $Inventory.X64dbgRoot -Arch $Server.arch

    # If the plugin has already run it owns a token; never invent one over it.
    $existing = $null
    foreach ($c in $candidates) {
        $existing = Get-X64dbgToken -McpConfigPath $c
        if ($existing) { break }
    }
    $token = if ($existing) {
        $existing
    } else {
        Get-OrNewServerToken -Name $Server.name -TokenRoot $tokenRoot -ByteCount 16
    }
    Save-ServerToken -Name $Server.name -Token $token -TokenRoot $tokenRoot

    Write-X64dbgPreseed -ConfigPath $candidates[0] -Bind $Server.bind `
        -Port ([int]$Server.port) -Token $token

    return New-ServerResult -Server $Server -Status 'installed' -Version $Server.source.pin `
        -Reason 'Requires x64dbg to be open with the target loaded before it answers.'
}

function New-TestCrashDump {
    <#
    .SYNOPSIS
        Creates the crash dump the mcp-windbg tier-1 check needs.
    .DESCRIPTION
        mcp-windbg exposes no live-process tool and no module-list tool - only
        open_cdb_dump plus run_cdb_command - so verification needs a dump on
        disk. cdb launches a short-lived process, dumps it, and detaches.

        Idempotent: an existing dump is left alone.
    .PARAMETER CdbPath
        Path to cdb.exe.
    .PARAMETER OutputPath
        Destination .dmp file.
    .EXAMPLE
        New-TestCrashDump -CdbPath $inv.Cdb -OutputPath 'C:\re\scratch\test.dmp'
    #>
    [CmdletBinding(SupportsShouldProcess)]
    param(
        [Parameter(Mandatory)][string]$CdbPath,
        [Parameter(Mandatory)][string]$OutputPath
    )

    if (Test-Path -LiteralPath $OutputPath) {
        Write-ReAgentLog -Level INFO -Message "Test dump already present at '$OutputPath'."
        return $OutputPath
    }
    if (-not $PSCmdlet.ShouldProcess($OutputPath, 'Create verification crash dump')) {
        return $OutputPath
    }

    $dir = Split-Path -Parent $OutputPath
    if ($dir -and -not (Test-Path -LiteralPath $dir)) {
        $null = New-Item -ItemType Directory -Path $dir -Force
    }

    $target = Join-Path $env:SystemRoot 'System32\cmd.exe'
    Write-ReAgentLog -Level INFO -Message "Creating verification dump at '$OutputPath'."
    # 'q' and not 'qd': quit-and-detach leaves the debuggee alive holding the
    # inherited stdout pipe, and the caller blocks reading it forever. cmd.exe
    # with no arguments never exits on its own, so the run hangs after a dump
    # that already succeeded.
    $null = Invoke-CommandLine -FilePath $CdbPath -Arguments @(
        '-c', ".dump /ma `"$OutputPath`";q", $target)

    if (-not (Test-Path -LiteralPath $OutputPath)) {
        throw ("cdb did not produce a dump at '$OutputPath'. " +
            'Tier-1 WinDbg verification cannot run without one.')
    }
    return $OutputPath
}

function Get-TreeHash {
    <#
    .SYNOPSIS
        Deterministic digest of a directory tree.
    .DESCRIPTION
        Pinning a codeload archive's own hash is fragile: GitHub generates
        archives on demand and has changed compression before, invalidating
        pinned hashes across whole ecosystems. A control that fails for
        non-attack reasons teaches the operator to re-pin on mismatch, which
        destroys it.

        So the commit SHA is the identity and this is the integrity check:
        relative paths normalised to forward slashes and lowercased (a
        case-insensitive filesystem must not yield two answers), ordinal
        sorted, each paired with its file hash. Nothing is excluded - a stray
        file inside a vendored pack is precisely what this should catch.
    .PARAMETER Root
        Directory to digest.
    .EXAMPLE
        Get-TreeHash -Root 'vendor\skills\windbg'
    #>
    [CmdletBinding()]
    param([Parameter(Mandatory)][string]$Root)

    $full = (Resolve-Path -LiteralPath $Root).Path
    $entries = @()
    foreach ($f in (Get-ChildItem -LiteralPath $full -Recurse -File)) {
        $rel = $f.FullName.Substring($full.Length).TrimStart('\', '/')
        $rel = $rel.Replace('\', '/').ToLowerInvariant()
        $h = (Get-FileHash -LiteralPath $f.FullName -Algorithm SHA256).Hash.ToLowerInvariant()
        $entries += "$rel`n$h`n"
    }
    $sorted = [string[]]$entries
    [Array]::Sort($sorted, [StringComparer]::Ordinal)

    $bytes = [Text.Encoding]::UTF8.GetBytes(($sorted -join ''))
    $sha = [Security.Cryptography.SHA256]::Create()
    try {
        return ([BitConverter]::ToString($sha.ComputeHash($bytes)) -replace '-', '').ToLowerInvariant()
    } finally { $sha.Dispose() }
}

function Get-VerifiedGitHubArchive {
    <#
    .SYNOPSIS
        Downloads a repo archive at a pinned commit. Vendor-time only.
    .DESCRIPTION
        No installer run calls this: vendoring means the repo is the source of
        truth at install time, and a phase that needs network after seal is a
        documented top failure mode.

        The archive is cached rather than deleted so the PIN-ME loop is
        tolerable: the first run throws with the tree hash, the operator
        records it, the second run reuses the bytes.
    .PARAMETER Pack
        The pack's config entry.
    .PARAMETER CacheRoot
        Directory for cached archives.
    .EXAMPLE
        Get-VerifiedGitHubArchive -Pack $p -CacheRoot '.vendor-cache'
    #>
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)][object]$Pack,
        [Parameter(Mandatory)][string]$CacheRoot
    )

    if (-not (Test-Path -LiteralPath $CacheRoot)) {
        $null = New-Item -ItemType Directory -Path $CacheRoot -Force
    }
    $target = Join-Path $CacheRoot "$($Pack.namespace)-$($Pack.source.commit).zip"

    if (-not (Test-Path -LiteralPath $target)) {
        $uri = "https://github.com/$($Pack.source.repo)/archive/$($Pack.source.commit).zip"
        Write-ReAgentLog -Level INFO -Message "Downloading $($Pack.namespace) from $uri"
        Invoke-Download -Uri $uri -OutFile $target
    }
    return $target
}

function Expand-SkillPack {
    <#
    .SYNOPSIS
        Expands a pack archive and locates its skill directories by shape.
    .DESCRIPTION
        GitHub archives expand to {repo}-{sha}\... and pack layouts vary -
        skills/, plugins/<name>/skills/, or skill dirs at the root. So the
        locator searches for SKILL.md rather than trusting a path, and says so
        when it finds none.

        The staging directory is always removed, including on throw.
    .PARAMETER ArchivePath
        The downloaded zip.
    .PARAMETER SubPath
        Optional subtree filter, from source.subPath.
    .OUTPUTS
        DirectoryInfo per directory containing a SKILL.md, under a staging
        directory this function leaves in place on success so the caller can
        copy from it. The staging directory is removed only on failure; the
        caller owns it afterwards. Vendor-time only, so the leftover lives in
        TEMP on a maintainer's box, never on the target.
    .EXAMPLE
        Expand-SkillPack -ArchivePath $zip -SubPath 'skills'
    #>
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)][string]$ArchivePath,
        [string]$SubPath = ''
    )

    $staging = Join-Path ([IO.Path]::GetTempPath()) (
        'reagent-skills-' + [Guid]::NewGuid().ToString('N'))
    $null = New-Item -ItemType Directory -Path $staging -Force
    $ok = $false
    try {
        Expand-Archive -LiteralPath $ArchivePath -DestinationPath $staging -Force
        $dirs = @(Get-ChildItem -LiteralPath $staging -Recurse -Filter 'SKILL.md' -File |
                ForEach-Object { $_.Directory })
        if ($dirs.Count -eq 0) {
            throw ("Archive '$ArchivePath' contains no SKILL.md anywhere. The upstream " +
                'layout has changed, or the pinned commit is wrong.')
        }
        if ($SubPath) {
            $needle = '/' + $SubPath.Replace('\', '/').Trim('/') + '/'
            $dirs = @($dirs | Where-Object {
                    ($_.FullName.Replace('\', '/') + '/') -like "*$needle*"
                })
            if ($dirs.Count -eq 0) {
                throw ("No SKILL.md under subPath '$SubPath'. The upstream layout has " +
                    'changed; re-check the pinned commit.')
            }
        }
        $ok = $true
        return $dirs
    } finally {
        if (-not $ok) { Remove-Item -LiteralPath $staging -Recurse -Force -ErrorAction SilentlyContinue }
    }
}

Export-ModuleMember -Function New-ServerResult, Get-VenvPython, Get-VenvPackageVersion, `
    Install-VenvPackage, Write-ServerLauncher, Get-ServerVenvPath, Invoke-ChromaPrewarm, `
    Get-ScheduledTaskActionText, Register-ServerScheduledTask, Install-VenvStdioServer, `
    Install-VenvHttpServer, Install-McpServer, Install-AllMcpServer, New-TestCrashDump, `
    Get-X64dbgConfigPath, Write-X64dbgPreseed, Install-GuiBuiltinHttpServer, `
    Get-WindbgLaunchCommand, Get-ScheduledTaskRunState, Test-ServerRestartNeeded, `
    Restart-StaleServerTask, Get-ProcessIdByPath, Stop-ProcessByPath, Stop-ProcessById, `
    Test-TcpPortOpen, Wait-ServerListening, `
    Install-GuiPluginHttpServer, Install-PluginInprocServer, Get-VerifiedRelease, `
    Expand-X64dbgPlugin, Invoke-Download, Copy-PluginFile, Get-TreeHash, `
    Get-VerifiedGitHubArchive, Expand-SkillPack, Get-NativeSseLaunchArgument, `
    Install-NativeSseServer, Install-LibGhidraExtension, Resolve-LibGhidraExtensionZip, `
    Get-NativeCliRoot, Get-NativeCliLaunchCommand, Get-StdioLaunchCommand, `
    Test-NativeCliVersion, Get-InboxTarPath, Expand-NativeCliRelease, Expand-NativeCliAsset, `
    Get-WrapperVenvState, Invoke-WrapperVenvInstall, Get-CachedSelfTest, `
    Invoke-NativeCliExport, Get-ExportIndexRow, Test-NativeCliExport, `
    Install-NativeCliStdioServer
