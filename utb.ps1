[CmdletBinding()]
param(
    [Parameter(Position = 0)]
    [string]$Command = 'help',

    [Parameter(Position = 1)]
    [string]$Argument,

    [string]$Clsid,
    [string]$ConsoleClsid
)

$ErrorActionPreference = 'Stop'
$script:Root = Split-Path -Parent $MyInvocation.MyCommand.Path
$script:HostExe = Join-Path $script:Root 'dist\UniversalTerminalBridgeHost.exe'
$script:ProxyDll = Join-Path $script:Root 'dist\UniversalTerminalBridgeProxy.dll'
# GitHub release artifacts place the binaries beside this script. Local builds
# use .\dist; accept both layouts so the same manager works in either case.
if (-not (Test-Path -LiteralPath $script:HostExe) -and
    (Test-Path -LiteralPath (Join-Path $script:Root 'UniversalTerminalBridgeHost.exe'))) {
    $script:HostExe = Join-Path $script:Root 'UniversalTerminalBridgeHost.exe'
    $script:ProxyDll = Join-Path $script:Root 'UniversalTerminalBridgeProxy.dll'
}
$script:AdaptersFile = Join-Path $script:Root 'adapters\adapters.json'
$script:BridgeClsid = '{DC2577AE-DA61-4AA1-8327-88AEF2BB1D21}'
$script:ProxyClsid = '{D440045D-68E5-4902-9895-A16D0F1ED8C1}'
$script:TerminalHandoffIid = '{6F23DA90-15C5-4203-9DB0-64E73F1B1B00}'
$script:DefaultTerminalMarkerIid = '{746E6BC0-AB05-4E38-AB14-71E86763141F}'
$script:WindowsTerminalClsid = '{E12CFF52-A866-4C77-9A90-F570A7AA2C6B}'
$script:StartupKey = 'Console\%%Startup'
$script:BridgeKey = 'Software\UniversalTerminalBridge'
$script:BridgeClsidKey = "Software\Classes\CLSID\$($script:BridgeClsid)"
$script:ProxyClsidKey = "Software\Classes\CLSID\$($script:ProxyClsid)"
$script:LocalAppData = if ($env:LOCALAPPDATA) { $env:LOCALAPPDATA } else { $script:Root }
$script:StateDirectory = Join-Path $script:LocalAppData 'UniversalTerminalBridge'
$script:BackupFile = Join-Path $script:StateDirectory 'install-backup.json'
$script:HKCU = [Microsoft.Win32.Registry]::CurrentUser

function Assert-Windows {
    if ($env:OS -ne 'Windows_NT') { throw 'Universal Terminal Bridge runs on Windows 10 22H2+ and Windows 11.' }
    if (-not [Environment]::Is64BitProcess) { throw 'Run this script from 64-bit PowerShell. The native COM bridge is x64.' }
    $versionKey = [Microsoft.Win32.Registry]::LocalMachine.OpenSubKey('SOFTWARE\Microsoft\Windows NT\CurrentVersion', $false)
    if ($null -eq $versionKey) { throw 'Could not determine the Windows build.' }
    try {
        $build = [int]$versionKey.GetValue('CurrentBuildNumber', '0')
        $ubr = [int]$versionKey.GetValue('UBR', 0)
    } finally { $versionKey.Dispose() }
    if ($build -lt 22000 -and -not ($build -eq 19045 -and $ubr -ge 3031)) {
        throw "Unsupported Windows build $build.$ubr. Requires Windows 11 or Windows 10 22H2 build 19045.3031 (KB5026435) or later."
    }
}

function Normalize-Clsid([string]$Value) {
    $parsed = [guid]::Empty
    if (-not [guid]::TryParse($Value, [ref]$parsed)) { throw "Invalid CLSID: $Value" }
    return '{' + $parsed.ToString().ToUpperInvariant() + '}'
}

function Get-RegValue([string]$Path, [string]$Name) {
    $key = $script:HKCU.OpenSubKey($Path, $false)
    if ($null -eq $key) { return [pscustomobject]@{ Exists = $false; Value = $null } }
    try {
        $exists = $key.GetValueNames() -contains $Name
        if (-not $exists) { return [pscustomobject]@{ Exists = $false; Value = $null } }
        $value = $key.GetValue($Name, $null, [Microsoft.Win32.RegistryValueOptions]::DoNotExpandEnvironmentNames)
        return [pscustomobject]@{ Exists = $true; Value = [string]$value }
    } finally { $key.Dispose() }
}

function Set-RegValue([string]$Path, [string]$Name, [string]$Value) {
    $key = $script:HKCU.CreateSubKey($Path)
    if ($null -eq $key) { throw "Could not create HKCU\$Path" }
    try { $key.SetValue($Name, $Value, [Microsoft.Win32.RegistryValueKind]::String) }
    finally { $key.Dispose() }
}

function Remove-RegValue([string]$Path, [string]$Name) {
    $key = $script:HKCU.OpenSubKey($Path, $true)
    if ($null -eq $key) { return }
    try { $key.DeleteValue($Name, $false) }
    finally { $key.Dispose() }
}

function Remove-RegTree([string]$Path) {
    try { $script:HKCU.DeleteSubKeyTree($Path, $false) } catch [System.ArgumentException] { }
}

function Restore-RegValue([string]$Path, [string]$Name, $Snapshot) {
    if ($Snapshot.Exists) { Set-RegValue $Path $Name ([string]$Snapshot.Value) }
    else { Remove-RegValue $Path $Name }
}

function Read-Adapters {
    if (-not (Test-Path $script:AdaptersFile)) { throw "Adapter catalog missing: $($script:AdaptersFile)" }
    return (Get-Content -LiteralPath $script:AdaptersFile -Raw | ConvertFrom-Json)
}

function Resolve-Target([string]$Value) {
    if ([string]::IsNullOrWhiteSpace($Value)) { throw 'Specify an adapter id or -Clsid.' }
    $catalog = Read-Adapters
    $match = $catalog.adapters | Where-Object { $_.id -eq $Value } | Select-Object -First 1
    if ($null -ne $match) {
        if ([string]::IsNullOrWhiteSpace([string]$match.clsid)) {
            throw "$($match.name) has no registered ITerminalHandoff3 adapter yet. $($match.notes)"
        }
        return [pscustomobject]@{
            Id = $match.id
            Name = $match.name
            Clsid = (Normalize-Clsid $match.clsid)
            ConsoleClsid = [string]$match.consoleClsid
            Notes = $match.notes
        }
    }
    $raw = Normalize-Clsid $Value
    return [pscustomobject]@{ Id = 'custom'; Name = 'Custom terminal adapter'; Clsid = $raw; ConsoleClsid = $null; Notes = 'User-supplied COM adapter.' }
}

function Test-Target([string]$TargetClsid) {
    if (-not (Test-Path $script:HostExe)) { throw "Native bridge not built. Run: .\build.ps1 (from Visual Studio Developer PowerShell)." }
    $process = Start-Process -FilePath $script:HostExe -ArgumentList @('--probe-target', $TargetClsid) -PassThru -Wait
    if ($process.ExitCode -ne 0) {
        throw "The target $TargetClsid did not activate as an ITerminalHandoff3 COM server (exit code $($process.ExitCode)). It may be uninstalled or lack the required adapter."
    }
}

function Get-InstallBackup {
    if (Test-Path $script:BackupFile) {
        return (Get-Content -LiteralPath $script:BackupFile -Raw | ConvertFrom-Json)
    }
    return $null
}

function Save-InstallBackup($Backup) {
    New-Item -ItemType Directory -Path $script:StateDirectory -Force | Out-Null
    $Backup | ConvertTo-Json -Depth 8 | Set-Content -LiteralPath $script:BackupFile -Encoding UTF8
}

function Show-Adapters {
    $catalog = Read-Adapters
    Write-Host 'Available terminal adapters' -ForegroundColor Cyan
    foreach ($adapter in $catalog.adapters) {
        $status = switch ($adapter.status) {
            'native' { 'Native protocol support' }
            'experimental' { 'Experimental / non-stock build' }
            default { 'Adapter implementation required' }
        }
        Write-Host ("  {0,-24} {1} - {2}" -f $adapter.id, $adapter.name, $status)
        if ($adapter.clsid) { Write-Host ("  {0,-24} CLSID {1}" -f '', $adapter.clsid) }
    }
    Write-Host ''
    Write-Host 'Any third-party terminal can be targeted by CLSID if it implements ITerminalHandoff3.'
}

function Show-Status {
    $startup = Get-RegValue $script:StartupKey 'DelegationTerminal'
    $console = Get-RegValue $script:StartupKey 'DelegationConsole'
    $target = Get-RegValue $script:BridgeKey 'TargetCLSID'
    $hostRegistration = Get-RegValue "$($script:BridgeClsidKey)\LocalServer32" ''
    $proxyRegistration = Get-RegValue "$($script:ProxyClsidKey)\InProcServer32" ''

    Write-Host 'Universal Terminal Bridge status' -ForegroundColor Cyan
    Write-Host ("  Bridge binaries : {0}" -f $(if ((Test-Path $script:HostExe) -and (Test-Path $script:ProxyDll)) { 'built' } else { 'not built' }))
    Write-Host ("  COM host        : {0}" -f $(if ($hostRegistration.Exists) { $hostRegistration.Value } else { 'not registered' }))
    Write-Host ("  Proxy DLL       : {0}" -f $(if ($proxyRegistration.Exists) { $proxyRegistration.Value } else { 'not registered by this manager (an existing system proxy may be used)' }))
    Write-Host ("  DelegationConsole : {0}" -f $(if ($console.Exists) { $console.Value } else { '(not set)' }))
    Write-Host ("  DelegationTerminal: {0}" -f $(if ($startup.Exists) { $startup.Value } else { '(not set)' }))
    Write-Host ("  Bridge selected   : {0}" -f ($startup.Exists -and ($startup.Value -ieq $script:BridgeClsid)))
    Write-Host ("  Target CLSID      : {0}" -f $(if ($target.Exists) { $target.Value } else { '(not configured)' }))
    if (Test-Path $script:BackupFile) { Write-Host ("  Backup            : {0}" -f $script:BackupFile) }
}

function Install-Bridge {
    Assert-Windows
    if (-not (Test-Path $script:HostExe)) { throw 'Run .\build.ps1 first; UniversalTerminalBridgeHost.exe is missing.' }
    if (-not (Test-Path $script:ProxyDll)) { throw 'Run .\build.ps1 first; UniversalTerminalBridgeProxy.dll is missing.' }
    if (Test-Path $script:BackupFile) { throw 'UTB already has an installation backup. Use set-target to change adapters, or uninstall before reinstalling.' }

    $target = Resolve-Target $(if ($Argument) { $Argument } elseif ($Clsid) { $Clsid } else { 'windows-terminal' })

    $oldConsole = Get-RegValue $script:StartupKey 'DelegationConsole'
    if ($ConsoleClsid) {
        $consoleValue = Normalize-Clsid $ConsoleClsid
    } elseif ($oldConsole.Exists -and $oldConsole.Value -match '^\{[0-9A-Fa-f-]{36}\}$' -and $oldConsole.Value -notmatch '^\{0{8}-0{4}-0{4}-0{4}-0{12}\}$') {
        $consoleValue = $oldConsole.Value
    } else {
        throw 'No active DelegationConsole CLSID was found. First set Windows Terminal as the current default terminal, or pass -ConsoleClsid with an installed OpenConsole host CLSID. The bridge deliberately does not guess or overwrite this console-host registration.'
    }

    # Branded Windows Terminal packages use matched console-host and terminal
    # CLSIDs. Validate the pair before changing DelegationTerminal.
    $expectedConsoleClsid = [string]$target.ConsoleClsid
    if (-not [string]::IsNullOrWhiteSpace($expectedConsoleClsid) -and
        $consoleValue -ine (Normalize-Clsid $expectedConsoleClsid)) {
        throw ("The current DelegationConsole CLSID ({0}) does not match the selected {1} adapter. " +
            "Set {1} as the default terminal application in its Startup settings, then rerun " +
            "status and install. Expected DelegationConsole: {2}.") -f $consoleValue, $target.Name, $expectedConsoleClsid
    }

    $existingHost = Get-RegValue "$($script:BridgeClsidKey)\LocalServer32" ''
    if ($existingHost.Exists -and $existingHost.Value.Trim('"') -ine $script:HostExe) {
        throw "Bridge CLSID is already owned by another executable: $($existingHost.Value). Remove that installation first."
    }

    $oldTerminal = Get-RegValue $script:StartupKey 'DelegationTerminal'
    $oldTarget = Get-RegValue $script:BridgeKey 'TargetCLSID'
    $proxyInterfaceEntries = @()
    foreach ($iid in @($script:TerminalHandoffIid, $script:DefaultTerminalMarkerIid)) {
        $path = "Software\Classes\Interface\$iid\ProxyStubClsid32"
        $existing = Get-RegValue $path ''
        $proxyInterfaceEntries += [pscustomobject]@{ Path = $path; Name = ''; WasPresent = $existing.Exists; PreviousValue = $existing.Value; CreatedByUs = (-not $existing.Exists) }
    }

    if (-not (Test-Path $script:StateDirectory)) { New-Item -ItemType Directory -Path $script:StateDirectory -Force | Out-Null }
    $backup = [pscustomobject]@{
        Version = 1
        CreatedAt = (Get-Date).ToString('o')
        OriginalDelegationTerminal = $oldTerminal
        OriginalDelegationConsole = $oldConsole
        OriginalTargetClsid = $oldTarget
        OriginalTargetName = (Get-RegValue $script:BridgeKey 'TargetName')
        InterfaceProxyEntries = $proxyInterfaceEntries
        CreatedBridgeClsid = (-not $existingHost.Exists)
        CreatedProxyClsid = $false
        ProxyDllPath = $script:ProxyDll
        HostExePath = $script:HostExe
        ConsoleWasExplicitlyOverridden = [bool]$ConsoleClsid
        InstalledDelegationConsole = $consoleValue
    }
    if (-not (Test-Path $script:BackupFile)) { Save-InstallBackup $backup }

    # Register the out-of-process bridge COM class for this user only.
    Set-RegValue $script:BridgeClsidKey '' 'Universal Terminal Bridge'
    Set-RegValue "$($script:BridgeClsidKey)\LocalServer32" '' ('"' + $script:HostExe + '"')

    # Register our proxy/stub only where no proxy is already registered.
    $proxyNeeded = $false
    foreach ($entry in $proxyInterfaceEntries) {
        if ($entry.CreatedByUs) {
            Set-RegValue $entry.Path '' $script:ProxyClsid
            $proxyNeeded = $true
        }
    }
    if ($proxyNeeded) {
        Set-RegValue $script:ProxyClsidKey '' 'Universal Terminal Bridge COM Proxy'
        Set-RegValue "$($script:ProxyClsidKey)\InProcServer32" '' $script:ProxyDll
        Set-RegValue "$($script:ProxyClsidKey)\InProcServer32" 'ThreadingModel' 'Both'
        $backup.CreatedProxyClsid = $true
        Save-InstallBackup $backup
    }

    # Probe only after our MIDL proxy is registered, because COM needs the
    # interface proxy while activating an out-of-process target. The default
    # terminal selection is not changed until the probe succeeds.
    try {
        Test-Target $target.Clsid
    } catch {
        throw "Adapter probe failed. The bridge COM/proxy registrations were prepared, but Windows' default-terminal selection was left untouched. Run .\utb.ps1 uninstall to roll them back. Details: $($_.Exception.Message)"
    }

    if ($ConsoleClsid) { Set-RegValue $script:StartupKey 'DelegationConsole' $consoleValue }
    Set-RegValue $script:BridgeKey 'TargetCLSID' $target.Clsid
    Set-RegValue $script:BridgeKey 'TargetName' $target.Name
    Set-RegValue $script:StartupKey 'DelegationTerminal' $script:BridgeClsid

    Write-Host 'Universal Terminal Bridge installed and enabled.' -ForegroundColor Green
    Write-Host ("  Target terminal : {0} ({1})" -f $target.Name, $target.Clsid)
    Write-Host ("  Console host    : {0}" -f $consoleValue)
    Write-Host ("  Bridge CLSID    : {0}" -f $script:BridgeClsid)
    Write-Host '  Scope           : current Windows user (HKCU only)'
}

function Set-Target {
    Assert-Windows
    if (-not (Test-Path $script:HostExe)) { throw 'Native bridge is not built. Run .\build.ps1 first.' }
    $hostReg = Get-RegValue "$($script:BridgeClsidKey)\LocalServer32" ''
    if (-not $hostReg.Exists) { throw 'Install the bridge before changing its target: .\utb.ps1 install windows-terminal' }
    $target = Resolve-Target $(if ($Argument) { $Argument } else { $Clsid })
    Test-Target $target.Clsid
    Set-RegValue $script:BridgeKey 'TargetCLSID' $target.Clsid
    Set-RegValue $script:BridgeKey 'TargetName' $target.Name
    Write-Host "Routing target set to $($target.Name) ($($target.Clsid))." -ForegroundColor Green
}

function Enable-Bridge {
    Assert-Windows
    $hostReg = Get-RegValue "$($script:BridgeClsidKey)\LocalServer32" ''
    if (-not $hostReg.Exists) { throw 'Bridge is not installed. Run .\utb.ps1 install first.' }
    $target = Get-RegValue $script:BridgeKey 'TargetCLSID'
    if (-not $target.Exists) { throw 'No target adapter configured. Run .\utb.ps1 set-target windows-terminal.' }
    Test-Target $target.Value
    Set-RegValue $script:StartupKey 'DelegationTerminal' $script:BridgeClsid
    Write-Host 'Universal Terminal Bridge is now the Windows default terminal host.' -ForegroundColor Green
}

function Disable-Bridge {
    $backup = Get-InstallBackup
    $current = Get-RegValue $script:StartupKey 'DelegationTerminal'
    if ($current.Exists -and $current.Value -ieq $script:BridgeClsid) {
        if ($null -ne $backup) {
            Restore-RegValue $script:StartupKey 'DelegationTerminal' $backup.OriginalDelegationTerminal
            Write-Host 'Restored the previous default terminal selection.' -ForegroundColor Green
        } else {
            Remove-RegValue $script:StartupKey 'DelegationTerminal'
            Write-Host 'Removed the bridge as default terminal; Windows will choose its default.' -ForegroundColor Yellow
        }
    } else {
        Write-Host 'The bridge is not currently selected. No default-terminal setting was changed.' -ForegroundColor Yellow
    }
}

function Uninstall-Bridge {
    Disable-Bridge
    $backup = Get-InstallBackup
    if ($null -eq $backup) {
        Write-Warning 'No installation backup exists. Removing only registry entries that point to this bridge.'
        Remove-RegValue $script:BridgeKey 'TargetCLSID'
        Remove-RegValue $script:BridgeKey 'TargetName'
    } else {
        if ($backup.ConsoleWasExplicitlyOverridden) {
            $currentConsole = Get-RegValue $script:StartupKey 'DelegationConsole'
            if ($currentConsole.Exists -and $currentConsole.Value -ieq $backup.InstalledDelegationConsole) {
                Restore-RegValue $script:StartupKey 'DelegationConsole' $backup.OriginalDelegationConsole
            } else {
                Write-Warning 'DelegationConsole changed after UTB installation; preserving the newer value.'
            }
        }
        if ($backup.OriginalTargetClsid) { Restore-RegValue $script:BridgeKey 'TargetCLSID' $backup.OriginalTargetClsid }
        else { Remove-RegValue $script:BridgeKey 'TargetCLSID' }
        if ($backup.OriginalTargetName) { Restore-RegValue $script:BridgeKey 'TargetName' $backup.OriginalTargetName }
        else { Remove-RegValue $script:BridgeKey 'TargetName' }
        if ($backup.InterfaceProxyEntries) {
            foreach ($entry in $backup.InterfaceProxyEntries) {
                if ($entry.CreatedByUs) {
                    $current = Get-RegValue $entry.Path $entry.Name
                    if ($current.Exists -and $current.Value -ieq $script:ProxyClsid) { Remove-RegValue $entry.Path $entry.Name }
                }
            }
        }
        if ($backup.CreatedProxyClsid) {
            $proxyPath = Get-RegValue "$($script:ProxyClsidKey)\InProcServer32" ''
            if ($proxyPath.Exists -and $proxyPath.Value -ieq $script:ProxyDll) { Remove-RegTree $script:ProxyClsidKey }
        }
    }

    $hostPath = Get-RegValue "$($script:BridgeClsidKey)\LocalServer32" ''
    $mayRemoveHost = ($null -eq $backup) -or [bool]$backup.CreatedBridgeClsid
    if ($mayRemoveHost -and $hostPath.Exists -and $hostPath.Value.Trim('"') -ieq $script:HostExe) { Remove-RegTree $script:BridgeClsidKey }

    if (Test-Path $script:BackupFile) { Remove-Item -LiteralPath $script:BackupFile -Force }
    Write-Host 'Bridge registration removed. The executable files were left in place.' -ForegroundColor Green
}

function Show-Help {
@'
Universal Terminal Bridge (prototype)

  .\utb.ps1 build
  .\utb.ps1 adapters
  .\utb.ps1 status
  .\utb.ps1 install windows-terminal
  .\utb.ps1 set-target windows-terminal
  .\utb.ps1 set-target '{YOUR-TERMINAL-COM-CLSID}'
  .\utb.ps1 enable
  .\utb.ps1 disable
  .\utb.ps1 uninstall

Optional install parameter:
  .\utb.ps1 install windows-terminal -ConsoleClsid {OPENCONSOLE-CLSID}

The selected target must implement Microsoft's ITerminalHandoff3 COM interface.
This project does not make unsupported terminal applications compatible by itself.
'@ | Write-Host
}

try {
    switch ($Command.ToLowerInvariant()) {
        'help' { Show-Help }
        'build' { & (Join-Path $script:Root 'build.ps1') }
        'adapters' { Show-Adapters }
        'status' { Assert-Windows; Show-Status }
        'install' { Install-Bridge }
        'set-target' { Set-Target }
        'target' { Set-Target }
        'enable' { Enable-Bridge }
        'disable' { Disable-Bridge }
        'uninstall' { Uninstall-Bridge }
        default { Show-Help; throw "Unknown command: $Command" }
    }
} catch {
    Write-Error $_
    exit 1
}
