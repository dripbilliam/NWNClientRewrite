param(
    [ValidateSet('Start','Status','Stop')][string]$Action = 'Status',
    [switch]$Showcase,
    [switch]$SettingsHub,
    [switch]$NWSyncLab,
    [switch]$RendererTrial,
    [switch]$ProtectedDetails
)
$ErrorActionPreference = 'Stop'
if (($Showcase -and $SettingsHub) -or ($NWSyncLab -and ($Showcase -or $SettingsHub))) { throw 'Choose one Dense Performance module.' }
if ($ProtectedDetails -and (-not $RendererTrial -or $Action -ne 'Start')) { throw 'ProtectedDetails is only for starting the isolated renderer trial.' }
if ($RendererTrial -and ($Showcase -or $SettingsHub -or $NWSyncLab)) { throw 'RendererTrial uses the standard DensePerf module only.' }
$denseRoot = Split-Path $PSScriptRoot -Parent
$hub = $SettingsHub -or $NWSyncLab
$useLaunchReceipt = $Showcase -or $hub -or $RendererTrial
$denseProfile = if ($hub) { 'dense-performance-settings-hub-server' } elseif ($Showcase) { 'dense-performance-cx-server' } else { 'dense-performance-server' }
$denseModule = if ($hub) { 'DensePerfHub' } elseif ($Showcase) { 'DensePerfCx' } else { 'DensePerf' }
$densePort = if ($hub) { 5134 } elseif ($Showcase) { 5133 } else { 5123 }
$denseName = if ($hub) { 'Owned Settings Test Hub' } elseif ($Showcase) { 'Dense Performance CX Showcase' } else { 'Owned Dense Performance Fixture' }
# Independent opt-in test instance. Never reconfigure or stop the main fixture.
if ($RendererTrial) {
    $denseProfile = 'dense-performance-renderer-trial'
    $densePort = 5135
    $denseName = 'DensePerf Renderer Trial'
}
$denseHome = [IO.Path]::GetFullPath((Join-Path $denseRoot "runtime-logs/$denseProfile"))
$denseExecutable = [IO.Path]::GetFullPath((Join-Path $denseRoot '../FullDecomp/NwnRootInstall/bin/win32/nwserver.exe'))
$denseReceipt = Join-Path $denseHome 'launch.json'
function Get-ShowcaseEndpoint {
    foreach ($line in (netstat.exe -ano -p udp)) {
        if ($line -match "^\s*UDP\s+(\S+):$densePort\s+\S+\s+(\d+)\s*$") {
            [pscustomobject]@{ LocalAddress = $Matches[1]; LocalPort = $densePort; OwningProcess = [int]$Matches[2] }
        }
    }
}
function Get-DenseOwnedServer {
    if ($useLaunchReceipt) {
        if (-not (Test-Path -LiteralPath $denseReceipt -PathType Leaf)) { return }
        $launch = Get-Content -LiteralPath $denseReceipt -Raw | ConvertFrom-Json
        $process = Get-Process -Id $launch.processId -ErrorAction SilentlyContinue
        if ($process -and $process.Path -eq $denseExecutable -and $process.StartTime.ToUniversalTime().Ticks -eq [long]$launch.startedUtcTicks) {
            [pscustomobject]@{ ProcessId = $process.Id }
        }
        return
    }
    Get-CimInstance Win32_Process -Filter "Name = 'nwserver.exe'" | Where-Object { $_.ExecutablePath -eq $denseExecutable -and $_.CommandLine -and $_.CommandLine.Contains('"' + $denseHome + '"') }
}
if ($Action -eq 'Start') {
    if (@(Get-DenseOwnedServer).Count) { throw 'The dense test server is already running.' }
    $denseEndpoint = if ($useLaunchReceipt) { Get-ShowcaseEndpoint } else { Get-NetUDPEndpoint -LocalPort $densePort -ErrorAction SilentlyContinue }
    if ($denseEndpoint) { throw "UDP $densePort is occupied." }
    if ((Get-FileHash -LiteralPath $denseExecutable -Algorithm SHA256).Hash -ne '98951511AE7D06A251355F12D4F3E4B96269A2414FA3058E641AFD70098690F6') { throw 'Unverified installed server build.' }
    $modulePath = Join-Path $denseHome "modules/$denseModule.mod"
    if ($RendererTrial) {
        $source = Join-Path $denseRoot 'runtime-logs/dense-performance-server/modules/DensePerf.mod'
        if (-not (Test-Path -LiteralPath $source -PathType Leaf)) { throw 'Create the DensePerf module first.' }
        [void][IO.Directory]::CreateDirectory((Split-Path -Parent $modulePath))
        if (-not (Test-Path -LiteralPath $modulePath)) { Copy-Item -LiteralPath $source -Destination $modulePath }
        if ((Get-FileHash -LiteralPath $modulePath).Hash -ne (Get-FileHash -LiteralPath $source).Hash) {
            throw 'Renderer trial module differs from the main DensePerf module.'
        }
    }
    if ($hub -and -not (Test-Path -LiteralPath $modulePath)) {
        Push-Location -LiteralPath $denseRoot
        try {
            node 'scripts/create-settings-hub-fixture.mjs' "--output=$modulePath"
            if ($LASTEXITCODE -ne 0) { throw 'The authored Settings Test Hub could not be built.' }
        } finally { Pop-Location }
    }
    if (-not (Test-Path -LiteralPath $modulePath)) { throw "Create $denseModule with the authored fixture generator first." }
    $denseSettings = @"
[server.identity]
name = "$denseName"
public = false
[server.net]
accept-relayed-connections = false
[server.login.player-dm]
enabled = false
"@
    if ($hub) {
        $denseSettings += "`n[masterserver.key-authentication]`nmode = `"if-reachable`""
    }
    $denseArguments = @('-userdirectory', ('"' + $denseHome + '"'), '-port', "$densePort", '-publicserver', '0', '-servername', ('"' + $denseName + '"'), '-maxclients', '2', '-servervault', '0', '-autosaveinterval', '0', '-module', $denseModule)
    if ($ProtectedDetails) {
        # Query-only test. Advertise a real lock without sharing a credential with the client.
        $denseArguments += @('-playerpassword', [Guid]::NewGuid().ToString('N').Substring(0, 16))
    }
    $nwsyncReceipt = Join-Path $denseHome 'nwsync-lab.json'
    if ($NWSyncLab -and -not (Test-Path -LiteralPath $nwsyncReceipt -PathType Leaf)) { throw 'The shared DensePerf hub has no verified NWSync manifest.' }
    if ($hub -and (Test-Path -LiteralPath $nwsyncReceipt -PathType Leaf)) {
        $lab = Get-Content -LiteralPath $nwsyncReceipt -Raw | ConvertFrom-Json
        if ($lab.manifest -notmatch '^[a-f0-9]{40}$') { throw 'The NWSync lab has no verified local manifest.' }
        # The fixture uses the installed manifest. A cache miss cannot reach a public content server.
        $denseArguments += @('-nwsyncurl', 'http://127.0.0.1:9/', '-nwsynchash', $lab.manifest, '-reloadwhenempty', '0')
    }
    $denseSettings | Set-Content -LiteralPath (Join-Path $denseHome 'settings.tml') -Encoding utf8
    $densePreviousNat = [Environment]::GetEnvironmentVariable('NWN_DO_NOT_NAT_PUNCH', 'Process')
    try {
        [Environment]::SetEnvironmentVariable('NWN_DO_NOT_NAT_PUNCH', '1', 'Process')
        $denseProcess = Start-Process -FilePath $denseExecutable -WorkingDirectory (Split-Path $denseExecutable) -ArgumentList $denseArguments -WindowStyle Hidden -PassThru
    } finally { [Environment]::SetEnvironmentVariable('NWN_DO_NOT_NAT_PUNCH', $densePreviousNat, 'Process') }
    if ($useLaunchReceipt) {
        @{ processId = $denseProcess.Id; startedUtcTicks = [string]$denseProcess.StartTime.ToUniversalTime().Ticks } |
            ConvertTo-Json | Set-Content -LiteralPath $denseReceipt -Encoding utf8
    }
    Write-Output "Started $denseModule server PID $($denseProcess.Id), connect at 127.0.0.1:$densePort."
} elseif ($Action -eq 'Stop') {
    foreach ($denseProcess in @(Get-DenseOwnedServer)) {
        $process = Get-Process -Id $denseProcess.ProcessId -ErrorAction SilentlyContinue
        if ($process -and $process.Path -eq $denseExecutable -and -not $process.HasExited) {
            $process.Kill()
            if (-not $process.WaitForExit(5000)) { throw 'Owned DensePerf server did not exit.' }
        }
    }
    Write-Output "Stopped only the $denseModule test server."
} else {
    foreach ($denseProcess in @(Get-DenseOwnedServer)) {
        if ($useLaunchReceipt) { Get-ShowcaseEndpoint | Where-Object OwningProcess -eq $denseProcess.ProcessId }
        else { Get-NetUDPEndpoint -OwningProcess $denseProcess.ProcessId -ErrorAction SilentlyContinue | Select-Object LocalAddress,LocalPort,OwningProcess }
    }
    if (Test-Path -LiteralPath (Join-Path $denseHome 'logs/nwengineLog.txt')) { Get-Content -LiteralPath (Join-Path $denseHome 'logs/nwengineLog.txt') -Tail 12 }
}
