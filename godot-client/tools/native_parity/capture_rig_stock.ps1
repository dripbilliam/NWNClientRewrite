# Record a private, single-player animation fixture using the stock Tracy client.
# Pass the prepared #488 profile as input. Only the fixture, test character
# and settings are copied. All engine logs and writes go to a new directory.
[CmdletBinding()]
param(
    [Parameter(Mandatory)][string]$Install,
    [Parameter(Mandatory)][string]$Fixture,
    [Parameter(Mandatory)][ValidateSet('idle','seated','walk-stop','crowd','modular','modular-walk','modular-held','skin-rigid','skin-skin')][string]$Motion,
    [Parameter(Mandatory)][ValidatePattern('^[a-zA-Z0-9_-]+$')][string]$Tag,
    [ValidateRange(3,30)][int]$Seconds = 8,
    [ValidateRange(49152,65535)][int]$Port = 56283
)
$ErrorActionPreference = 'Stop'
$modules = @{
    'skin-rigid'='5aee0b7f6eaa6ab5879cfcea1e82062e68691a5ba943b455cba65b63213788bd'
    'skin-skin'='43e97432eeadcf5f2736582d58edee04997712b6eadd061d53eab57199e00339'
    'modular-held'='44b7eed063fe4532805cf4a21426d666aa0f66e74b37d27210ae72e03ec1f8d7'
    'modular-walk'='349781ae7ebc2283585bf102df1fc588641585e01e837b511c918fc9ee5715ee'
    'modular'='6f3e7581887d4993c3f8a236d96c74897698f8701516fd94f3aa9c1e295bedb5'
    'crowd'='61f66d6ab53924d83c282f0d006a74f9c77c4a94934408e8eb89100f78ce25d9'
    'idle'='ea9c2ccfe2dd0007960d88a4a62cd9957671ae5ada9839e08e30c24cf094d004'
    'seated'='0617a568021a59613f363d6cd4b7cdfc77069aabf4c11bf89cb19b52d36e6c86'
    'walk-stop'='0309adb10364b1f44291e595cf6fdf5318a85ac7a2e4c93a7f369ff71dc5e672'
}
function Assert-FixtureHash([string]$Path,[string]$Hash) {
    if ((Get-FileHash -Algorithm SHA256 -LiteralPath $Path).Hash -ne $Hash) {
        throw "Unrecognized test input $Path"
    }
}
$bin = (Resolve-Path -LiteralPath (Join-Path $Install 'bin/win32')).Path
$game = Join-Path $bin 'nwmain.exe'
$collector = Join-Path $bin 'tracy/capture.exe'
Assert-FixtureHash $game '3b7cb1252e0edb2ce22d7971f333aade027039ae30a45b4bc64732c3e6bec73a'
Assert-FixtureHash $collector 'da1a5b986858e4c877678e7c512645b2ef4b25c6779df6b96dc461fc016c175e'
$module = 'modules/GodotLifecycle.mod'
$character = 'localvault/monk.bic'
$project = (Resolve-Path -LiteralPath (Join-Path $PSScriptRoot '../..')).Path
$walking = $Motion -eq 'modular-walk'
$held = $Motion -eq 'modular-held'
if ($walking) {
    if (-not $PSBoundParameters.ContainsKey('Seconds')) { $Seconds = 4 }
    if ($Seconds -gt 4) { throw 'Use 3 or 4 seconds inside the verified NPC walking interval' }
    $verifier = Join-Path $PSScriptRoot 'rig_modular_walk.mjs'
    $nodePath = (Get-Command node.exe -CommandType Application | Select-Object -First 1).Source
    $walkReceipt = Join-Path $project '.cache/rig-parity-dec16/modular-walk/receipt.json'
    Assert-FixtureHash $walkReceipt '80f92321e8415f2a277d8537e295d5adadcfa3c62bbdfae9f4f5b87719c5abeb'
    if (-not (Test-Path -LiteralPath $verifier -PathType Leaf)) { throw 'Missing movement verifier' }
}
$skinControl = $Motion -in @('skin-rigid','skin-skin')
$moduleInput = if ($skinControl) {
    # rig_skin_control.mjs with the default single identity driver.
    $variant = $Motion.Substring(5)
    $directory = Join-Path $project ".cache/rig-parity-dec16/skin-control-$variant"
    $skinReceipt = Join-Path $directory 'receipt.json'
    $skinHash = if ($variant -eq 'skin') {
        '98d4206221f15b6ea79f2244385505cd83aa85c40726bc01112821c57eb3c9be'
    } else {
        '2b7f7740603c5849f59130d7dd65a7ab00c4ad497470dfd0e03f027e74837215'
    }
    Assert-FixtureHash $skinReceipt $skinHash
    $proof = Get-Content -LiteralPath $skinReceipt -Raw | ConvertFrom-Json
    if ($proof.skinControl.variant -ne $variant -or $proof.moduleSHA256 -ne $modules[$Motion]) {
        throw "Unexpected skin control $variant"
    }
    Assert-FixtureHash (Join-Path $directory 'models/it_torch_003.mdl') $proof.held.modelSHA256
    Join-Path $directory "profile/$module"
} elseif ($walking) {
    Join-Path $project ".cache/rig-parity-dec16/modular-walk/profile/$module"
} elseif ($held) {
    $heldReceipt = Join-Path $project '.cache/rig-parity-dec16/modular-held/receipt.json'
    $heldReceiptHash = 'e642476d9f1daa64f4b54fd7f2b27c8f85d9908208486985e8fd7f64760d652e'
    Assert-FixtureHash $heldReceipt $heldReceiptHash
    # The inert model and template are in the signed-off module itself.
    # Never copy loose models into the client's override directory.
    Join-Path $project ".cache/rig-parity-dec16/modular-held/profile/$module"
} elseif ($Motion -eq 'modular') {
    Join-Path $project ".cache/rig-parity-dec16/modular-crowd/profile/$module"
} elseif ($Motion -eq 'crowd') {
    Join-Path $project ".cache/rig-parity-dec16/golem-crowd/profile/$module"
} else { Join-Path $Fixture $module }
Assert-FixtureHash $moduleInput $modules[$Motion]
Assert-FixtureHash (Join-Path $Fixture $character) '77b605ab223b074ae5144f2538ad2068a3740ad1c832235cb1c99a64b831504b'
$source = Join-Path $Fixture 'settings.tml'
Assert-FixtureHash $source '676a39279a2535407b281e587a320db25fa39d80ad1d4626278c8db82354e701'
$settings = [IO.File]::ReadAllText($source).Replace([string][char]13,'')
$pattern = '(?m)(^\s*\[instrumentation\.tracy\]\n\s*enabled = )false(\n\s*port = )8086$'
if ([regex]::Matches($settings,$pattern).Count -ne 1) { throw 'Unexpected Tracy settings' }
$settings = $settings -replace $pattern, ('$'+'{1}true$' + '{2}' + $Port)
$settings = $settings -replace '(?m)^(\s*volume = )0\.50000000000000000$', ('$'+'{1}0.0')
if (Get-Process -Name nwmain -ErrorAction SilentlyContinue) { throw 'Another stock client is already running' }
if ([Net.NetworkInformation.IPGlobalProperties]::GetIPGlobalProperties().GetActiveTcpListeners().Port -contains $Port) {
    throw 'Test port is occupied'
}
$directory = Join-Path $project ".cache/rig-parity-dec16/stock-$Tag"
if (Test-Path -LiteralPath $directory) { throw 'Use a fresh tag' }
$homeDir = Join-Path $directory 'profile'
New-Item -ItemType Directory -Path $directory | Out-Null
foreach ($relative in @($module, $character)) {
    $file = Join-Path $homeDir $relative
    New-Item -ItemType Directory -Path ([IO.Path]::GetDirectoryName($file)) | Out-Null
    $inputPath = if ($relative -eq $module) { $moduleInput } else { Join-Path $Fixture $relative }
    Copy-Item -LiteralPath $inputPath -Destination $file
    if ($relative -eq $module) { Assert-FixtureHash $file $modules[$Motion] }
}
$configuration = Join-Path $homeDir 'settings.tml'
[IO.File]::WriteAllText($configuration,$settings,[Text.UTF8Encoding]::new($false))
$manifest = [ordered]@{
    motion=$Motion
    module=$modules[$Motion]
    settings=(Get-FileHash -LiteralPath $configuration).Hash
    engine=(Get-FileHash -LiteralPath $game).Hash
    seconds=$Seconds
    port=$Port
    ready=$false
    complete=$false
}
if ($walking) {
    $manifest.walk_fixture_sha256 = (Get-FileHash -LiteralPath $walkReceipt).Hash
    $manifest.walk_verifier_sha256 = (Get-FileHash -LiteralPath $verifier).Hash
    $manifest.walk_verified = $false
}
if ($held) {
    # This pins the input only. Check the held hierarchy in the saved trace.
    $manifest.held_fixture_sha256 = $heldReceiptHash
}
if ($skinControl) {
    $manifest.skin_fixture_sha256 = $skinHash
    $manifest.skin_model_sha256 = $proof.held.modelSHA256
}
$log = Join-Path $homeDir 'logs/nwclientLog1.txt'
$trace = Join-Path $directory 'stock.tracy'
$client = $null
$recorder = $null
try {
    $client = Start-Process -FilePath $game -WindowStyle Hidden -WorkingDirectory $bin -PassThru -ArgumentList @(
        '-userdirectory', ('"' + $homeDir + '"'), '+TestNewModule', 'GodotLifecycle')
    $deadline = [DateTime]::UtcNow.AddSeconds(32)
    do {
        if ($client.HasExited) { throw "Test client exited $($client.ExitCode)" }
        if (Test-Path -LiteralPath $log) {
            $logText = Get-Content -LiteralPath $log -Raw
            $manifest.ready = $logText -match 'Loading Module: GodotLifecycle' -and
                $logText -match 'NWN83_STOCK_WEARER_END' -and
                ($Motion -ne 'seated' -or $logText -match 'NWN488_STOCK_CHAIR_OCCUPIED_BY_PC')
            if ($manifest.ready) { break }
        }
        Start-Sleep -Milliseconds 250
    } while ([DateTime]::UtcNow -lt $deadline)
    if (-not $manifest.ready) { throw 'Missing in-game action completion marker' }
    Write-Output "Offline $Motion reached the scripted marker"
    $listener = @(Get-NetTCPConnection -State Listen -LocalPort $Port -OwningProcess $client.Id -ErrorAction SilentlyContinue)
    if ($listener.Count -eq 0) { throw "No stock Tracy listener on the test process at port $Port" }
    if ($walking) {
        # The authored program reports once per second. Check the listener before
        # waiting for motion so its startup cost stays outside this short window.
        $deadline = [DateTime]::UtcNow.AddSeconds(12)
        do {
            if ($client.HasExited) { throw 'Test client quit before walking' }
            $logText = Get-Content -LiteralPath $log -Raw
            if ($logText -match 'NWN528_WALK_FAIL_(\S+)') { throw "Motion rejected at $($Matches[1])" }
            if ($logText -match 'NWN528_WALK_GATE_0[3-8]') { throw 'Missed the early walking window' }
            if ($logText -match 'NWN528_WALK_GATE_02') { break }
            Start-Sleep -Milliseconds 50
        } while ([DateTime]::UtcNow -lt $deadline)
        if ($logText -notmatch 'NWN528_WALK_GATE_01' -or $logText -notmatch 'NWN528_WALK_GATE_02') {
            throw 'Missing walking observations before capture'
        }
        $manifest.walk_start_after_gate = 2
    } else {
        Start-Sleep -Seconds 3
    }
    if ($client.HasExited) { throw 'Client quit before capture' }
    $recorder = Start-Process -FilePath $collector -WindowStyle Hidden -PassThru -WorkingDirectory $directory -ArgumentList @(
        '-a','127.0.0.1','-p',$Port,'-s',$Seconds,'-o','stock.tracy') -RedirectStandardOutput (Join-Path $directory 'capture.stdout') -RedirectStandardError (Join-Path $directory 'capture.stderr')
    if (-not $recorder.WaitForExit(($Seconds + 30) * 1000)) { throw 'Tracy did not finish' }
    if ($recorder.ExitCode -ne 0 -or $client.HasExited -or -not (Test-Path -LiteralPath $trace)) {
        throw "Capture failed, exit $($recorder.ExitCode)"
    }
    if ($walking) {
        $logText = Get-Content -LiteralPath $log -Raw
        if ($logText -match 'NWN528_WALK_GATE_08') { throw 'Trace outlasted verified movement' }
        if ($logText -notmatch 'NWN528_WALK_GATE_0[45]') { throw 'No continuing movement during capture' }
        $manifest.walk_exit_after_gate = [int]([regex]::Matches($logText, 'NWN528_WALK_GATE_(\d\d)')[-1].Groups[1].Value)
        $deadline = [DateTime]::UtcNow.AddSeconds(8)
        do {
            if ($client.HasExited) { throw 'Test client quit during walking verification' }
            if ($logText -match 'NWN528_WALK_FAIL_(\S+)') { throw "Motion rejected at $($Matches[1])" }
            if ($logText -match 'NWN528_WALK_GATE_08') { break }
            Start-Sleep -Milliseconds 100
            $logText = Get-Content -LiteralPath $log -Raw
        } while ([DateTime]::UtcNow -lt $deadline)
        if ($logText -notmatch 'NWN528_WALK_GATE_08') { throw 'Missing walking observation after capture' }
        $proof = & $nodePath $verifier "--verify-log=$log"
        if ($LASTEXITCODE -ne 0) { throw 'Failed validation of offline NPC movement' }
        $samples = $proof | ConvertFrom-Json
        if ($samples.observations -ne 96 -or $samples.lastGate -ne 'NWN528_WALK_GATE_08') {
            throw 'Incomplete offline NPC movement evidence'
        }
        $evidence = Join-Path $directory 'walk.json'
        [IO.File]::WriteAllText($evidence, $proof, [Text.UTF8Encoding]::new($false))
        $manifest.walk_evidence_sha256 = (Get-FileHash -LiteralPath $evidence).Hash
        $manifest.walk_observations = $samples.observations
        $manifest.walk_verified = $true
    }
    $manifest.bytes = (Get-Item -LiteralPath $trace).Length
    $manifest.sha256 = (Get-FileHash -LiteralPath $trace).Hash
    $manifest.complete = $manifest.bytes -gt 0
} finally {
    if ($recorder -and -not $recorder.HasExited) { $recorder.Kill(); $recorder.WaitForExit() }
    if ($client -and -not $client.HasExited) {
        [void]$client.CloseMainWindow()
        if (-not $client.WaitForExit(4000)) { $client.Kill(); $client.WaitForExit() }
    }
    $manifest | ConvertTo-Json | Set-Content -LiteralPath (Join-Path $directory 'capture.json') -Encoding utf8
    $manifest | ConvertTo-Json -Compress
}
