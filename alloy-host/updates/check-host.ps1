#Requires -Version 7.2
# Use the production executable and extension in an isolated application root.
# check-startup supplies the Rust and Kiwi builds it made for this checkout.
[CmdletBinding()]
param(
    [Parameter(Mandatory)][string]$BuildRoot,
    [Parameter(Mandatory)][string]$Key,
    [Parameter(Mandatory)][string]$RustLibrary,
    [Parameter(Mandatory)][string]$NuiLibrary,
    [switch]$InstallClient,
    [switch]$CheckWindowWorld,
    [switch]$AreaBFirst,
    [switch]$CatalogOnly
)
if ($CatalogOnly -and ($InstallClient -or $CheckWindowWorld -or $AreaBFirst)) {
    throw 'A headless catalog check cannot install or launch the client.'
}
$ErrorActionPreference = 'Stop'
$hostDir = Split-Path -Parent $PSScriptRoot
$root = Split-Path -Parent $hostDir
$stage = (Resolve-Path -LiteralPath $BuildRoot).Path
if (!$IsWindows -or $stage -eq $root) { throw 'Expected an isolated Windows build.' }
$work = Join-Path $stage 'references/cx-standalone-pose'
$native = Join-Path $stage '.cache/alloy-host/native'
$bundle = Join-Path $PSScriptRoot 'v0.18.6.bundle'
$tip = git -C $work rev-parse HEAD
if ($LASTEXITCODE -or (git -C $work status --porcelain) -or
    (git -C $work bundle list-heads $bundle) -cne "$tip refs/heads/nwnanalog/update-v0186") {
    throw 'The CX checkout must be clean and match the standalone bundle.'
}
git -C $work merge-base --is-ancestor d5083fdb8aa0116b9e72f11ae6988de428d88d2f $tip
if ($LASTEXITCODE) { throw 'Expected CX v0.18.6 ancestry.' }
$source = Join-Path $root 'godot-client'
$tools = Join-Path $root '.cache/alloy-toolchain'
$dotnet = Join-Path $tools 'dotnet/dotnet.exe'
$run = Join-Path $stage '.cache/host-session'
$project = Join-Path $run 'godot-client'
$bin = Join-Path $run '.cache/alloy-host/bin/NWNAnalog.AlloyHost/release_win-x64'
$extension = Join-Path $project '.cache/alloy'
$game = Split-Path -Parent (Split-Path -Parent (Resolve-Path -LiteralPath $Key).Path)
if ((Resolve-Path -LiteralPath "$game/data/nwn_base.key").Path -ne (Resolve-Path -LiteralPath $Key).Path) {
    throw 'Expected the installed base game KEY.'
}
[void][IO.Directory]::CreateDirectory($run)
$runtime = Get-Content -LiteralPath "$source/tools/alloy/gui-runtime.json" -Raw | ConvertFrom-Json
$godot = Join-Path $source $runtime.relative
if ((Get-FileHash -LiteralPath $godot).Hash -ne $runtime.sha256) { throw 'Unexpected Alloy UI runtime.' }

# Keep the v0.16.x lock file and all live binaries out of this build.
$buildLog = Join-Path $run 'build.txt'
& $dotnet build "$hostDir/NWNAnalog.AlloyHost.csproj" -c Release -o $bin -m:1 `
    "-p:BaseIntermediateOutputPath=$run/obj/" "-p:Cx=$work" "-p:NativeFolder=$native" `
    "-p:RuntimeFolder=$native/runtime" "-p:RustLibrary=$RustLibrary" "-p:NuiLibrary=$NuiLibrary" `
    "-p:DefineConstants=WINDOWS%3BNWNANALOG_STANDALONE" "-p:RestoreSources=$tools/nuget" `
    -p:RestoreLockedMode=true -p:NuGetAudit=false -p:UseSharedCompilation=false -v:minimal *> $buildLog
if ($LASTEXITCODE) { Get-Content $buildLog -Tail 14; throw 'Full host build failed.' }
& (Get-Process -Id $PID).Path -NoProfile -File "$PSScriptRoot/build-inventory-tooltip.ps1" -BuildRoot $stage -Output $native
if ($LASTEXITCODE) { throw 'Inventory tooltip bridge build failed.' }
Copy-Item -LiteralPath "$native/nwn_inventory_tooltip.dll" -Destination $bin -Force
$storeSource = @()
if ($env:NWNANALOG_CONTENT_SOURCE_ROOT) { $storeSource = @('-SourceRoot', $env:NWNANALOG_CONTENT_SOURCE_ROOT) }
& (Get-Process -Id $PID).Path -NoProfile -File "$root/scripts/build-content-reader.ps1" `
    -IfNeeded -AlloyStore -OutputDirectory "$native/nwsync" @storeSource
if ($LASTEXITCODE) { throw 'NWSync store build failed.' }
Copy-Item -LiteralPath "$native/nwsync/nwnsync_store.dll", "$native/nwsync/zstd-LICENSE.txt" -Destination $bin -Force
$inputs = @{
    'nwn_inventory_tooltip.dll' = "$native/nwn_inventory_tooltip.dll"
    'nwnsync_store.dll' = "$native/nwsync/nwnsync_store.dll"
    'zstd-LICENSE.txt' = "$root/scripts/native/zstd-LICENSE.txt"
    'cxrs.dll' = $RustLibrary
    'cxatlas.dll' = "$native/cxatlas.dll"
    'cxmeshopt.dll' = "$native/cxmeshopt.dll"
    'funchook.dll' = "$native/funchook-win/funchook.dll"
    'nwnnui.dll' = $NuiLibrary
    'vma.dll' = "$native/runtime/vma.dll"
    'shaderc_shared.dll' = "$native/runtime/shaderc_shared.dll"
}
foreach ($name in $inputs.Keys) {
    if ((Get-FileHash -LiteralPath $inputs[$name]).Hash -ne (Get-FileHash -LiteralPath "$bin/$name").Hash) {
        throw "Unexpected native dependency $name"
    }
}
Write-Output "Full host CX $tip, Rust $((Get-FileHash -LiteralPath $RustLibrary).Hash)"
& "$source/tools/alloy/ensure-alloy.ps1" -StandaloneOutput $extension
& "$source/tools/alloy/ensure-alloy.ps1" -StandaloneOutput $extension -CheckOnly

# The extension locates hostfxr relative to its own directory.
foreach ($dir in 'host/fxr/10.0.16', 'shared/Microsoft.NETCore.App/10.0.16') {
    $dest = "$run/.cache/alloy-toolchain/dotnet/$dir"
    [void][IO.Directory]::CreateDirectory($dest)
    Get-ChildItem -LiteralPath "$tools/dotnet/$dir" -File | Copy-Item -Destination $dest -Force
}
$files = git -C $source ls-files -- '*.gd' '*.gdextension' '*.tres' '*.tscn' 'project.godot' 'tools/alloy/*.json' 'systems/*.json' 'data/*'
if ($LASTEXITCODE -or !$files) { throw 'Missing tracked client inputs.' }
foreach ($relative in $files) {
    $dest = Join-Path $project $relative
    [void][IO.Directory]::CreateDirectory([IO.Path]::GetDirectoryName($dest))
    [IO.File]::Copy((Join-Path $source $relative), $dest, $true)
}
[void][IO.Directory]::CreateDirectory("$project/.godot")
[IO.File]::WriteAllText("$project/.godot/global_script_class_cache.cfg", "list=[]`n")

function Invoke-IntegratedHostCheck([string]$Name, [string[]]$Proof, [string[]]$Options = @()) {
    $log = Join-Path $run "$Name.txt"
    if ($Options -contains '--authored') { $log = Join-Path $run "$Name-authored.txt" }
    if ($Options -contains '--churn') { $log = Join-Path $run "$Name-churn.txt" }
    $env:NWNANALOG_ALLOY_OFFSCREEN_PROFILE_ID = [guid]::NewGuid().ToString('N')
    if ($Name -eq 'work_trace_host_check') {
        $profileDir = Join-Path $bin "host-data/profile-checks/$env:NWNANALOG_ALLOY_OFFSCREEN_PROFILE_ID"
        [void][IO.Directory]::CreateDirectory($profileDir)
        [IO.File]::WriteAllLines("$profileDir/cx.cfg", @('worktrace.mode=1'))
    }
    if ($Options -contains '--sky-engine') {
        $profileDir = Join-Path $bin "host-data/profile-checks/$env:NWNANALOG_ALLOY_OFFSCREEN_PROFILE_ID"
        if (Test-Path -LiteralPath $profileDir) { throw 'Expected a new offscreen profile.' }
        [void][IO.Directory]::CreateDirectory($profileDir)
        [IO.File]::WriteAllLines("$profileDir/cx.cfg", @('sky.engine=on'))
        $log = Join-Path $run "$Name-engine.txt"
    }
    & $godot --headless --audio-driver Dummy --path $project --no-header --log-file "$log.godot" `
        --script "res://tools/alloy/$Name.gd" @Options 2>&1 | Out-File -LiteralPath $log -Encoding utf8
    $status = $LASTEXITCODE
    if ($status -or (Select-String -LiteralPath $log -Pattern 'SCRIPT ERROR:|^ERROR:|Unhandled exception' -Quiet)) {
        Get-Content -LiteralPath $log -Tail 12
        throw "$Name failed with exit code $status"
    }
    foreach ($line in $Proof) {
        if (!(Select-String -LiteralPath $log -SimpleMatch $line -Quiet)) { throw "Missing $Name evidence for $line" }
    }
    Write-Output "$Name passed"
}

function Invoke-ModelCompilerCheck {
    $trial = Join-Path $run ('model-compiler-' + [guid]::NewGuid().ToString('N'))
    [void][IO.Directory]::CreateDirectory($trial)
    function Invoke-CompileProcess([string]$Name, [int]$Expected, [string[]]$Options) {
        $log = Join-Path $trial "$Name.txt"
        $info = [Diagnostics.ProcessStartInfo]::new($godot)
        $info.UseShellExecute = $false
        $info.CreateNoWindow = $true
        $info.WindowStyle = [Diagnostics.ProcessWindowStyle]::Hidden
        $info.RedirectStandardOutput = $info.RedirectStandardError = $true
        $info.Environment['NWNANALOG_ALLOY_PROFILE'] = Join-Path $trial 'settings'
        foreach ($arg in @('--headless', '--audio-driver', 'Dummy', '--path', $project, '--no-header',
                '--log-file', "$log.godot", '--script', 'res://tools/alloy/compile_models.gd', '--',
                "--install=$game") + $Options) {
            $info.ArgumentList.Add($arg)
        }
        # CX writes both streams. Wait for the actual runtime, including its shutdown.
        $child = [Diagnostics.Process]::Start($info)
        try {
            $stdout = $child.StandardOutput.ReadToEndAsync()
            $stderr = $child.StandardError.ReadToEndAsync()
            $child.WaitForExit()
            [IO.File]::WriteAllText($log, ($stdout.Result + [Environment]::NewLine + $stderr.Result))
            if ($child.ExitCode -ne $Expected -or
                (Select-String -LiteralPath $log, "$log.godot" -Pattern 'SCRIPT ERROR:|Unhandled exception|leaked at exit|^ERROR: BUG:|in use exist at exit' -Quiet)) {
                throw "Unexpected CX compiler exit or shutdown. See $log"
            }
        } finally { $child.Dispose() }
    }
    Invoke-CompileProcess 'explicit' 0 @('--compile-model', 'plc_x0_jar', '--compile-out', "$trial/explicit")
    Invoke-CompileProcess 'profile' 0 @('--compile-model=plc_x0_jar.mdl')
    Invoke-CompileProcess 'missing' 1 @('--compile-model', 'cx_absent_mdl', '--compile-out', "$trial/missing")
    Invoke-CompileProcess 'no-plan' 2 @()
    if ((Get-FileHash "$trial/explicit/plc_x0_jar.mdl").Hash -ne
            (Get-FileHash "$trial/settings/modelcompiler/plc_x0_jar.mdl").Hash -or
        (Test-Path "$trial/missing/cx_absent_mdl.mdl") -or
        !(Select-String -LiteralPath "$trial/missing.txt" -SimpleMatch 'cx_absent_mdl' -Quiet) -or
        !(Select-String -LiteralPath "$trial/no-plan.txt" -SimpleMatch 'CX did not receive a headless model compile request' -Quiet)) {
        throw "CX model compiler results did not match the installed and refused inputs. See $trial"
    }
    Write-Output 'CX model compiler passed explicit, profile, missing resource and no-plan checks.'
}

function Invoke-InstalledPreview([string]$Mode, [string[]]$Proof, [string[]]$Options = @()) {
    $log = Join-Path $run "preview-$Mode.txt"
    & $dotnet "$bin/NWNAnalog.AlloyHost.dll" "--check-$Mode" $Key @Options *> $log
    if ($LASTEXITCODE -or (Select-String -LiteralPath $log -Pattern 'VkBackend: REFUSED|Unhandled exception' -Quiet)) {
        Get-Content -LiteralPath $log -Tail 10
        throw "Installed $Mode failed. See $log"
    }
    foreach ($line in $Proof + @('VkBackend: disposed')) {
        if (!(Select-String -LiteralPath $log -SimpleMatch $line -Quiet)) { throw "Missing $Mode evidence for $line" }
    }
    Write-Output "Installed $Mode passed"
}

# Run only the installed-content window fixture. A network session is checked separately.
function Invoke-HostWindowCheck {
    $module = Join-Path $root '.cache/alloy-host/denseperf/modules/DensePerf.mod'
    $hash = (Get-FileHash -LiteralPath $module).Hash
    $moduleDir = Join-Path $run '.cache/alloy-host/denseperf/modules'
    [void][IO.Directory]::CreateDirectory($moduleDir)
    Copy-Item -LiteralPath $module -Destination $moduleDir -Force
    $env:NWNANALOG_WINDOW_AREAS = Join-Path $run 'window_area.json'
    $options = @(if ($AreaBFirst) { '--area-b' })
    & node "$source/tools/alloy/weather_inputs.mjs" --install $game --dense $module --output $env:NWNANALOG_WINDOW_AREAS @options
    if ($LASTEXITCODE -or (Get-FileHash -LiteralPath $module).Hash -ne $hash) { throw 'Invalid DensePerf area inputs.' }
    Invoke-IntegratedHostCheck 'blind_lights_check' @(
        'CX transformed vision 243 scale and ownership verified, foreign source rejected',
        'CX transformed vision 247 scale and ownership verified, foreign source rejected',
        'Alloy installed blackout ownership verified')
    Invoke-IntegratedHostCheck 'grass_inputs_check' @(
        'DensePerf grass atlas refusal', 'CX grass parting verified with five actors',
        'CX ignored the reused actor ID with only a weapon attached', 'Alloy DensePerf grass atlas ownership verified')

    $env:NWNANALOG_ALLOY_OFFSCREEN_CHECK = $null
    $env:NWNANALOG_ALLOY_OFFSCREEN_PROFILE_ID = $null
    $id = [guid]::NewGuid().ToString('N')
    $env:NWNANALOG_ALLOY_PROFILE = Join-Path $run "profile/window-$id"
    $log = Join-Path $run "window-$id.log"
    # A recycled process ID can overwrite a previous live log.
    $previous = @{}
    Get-ChildItem -LiteralPath "$bin/host-data/logs" -Filter 'live-*.log' |
        ForEach-Object { $previous[$_.Name] = $_.LastWriteTimeUtc }
    . "$source/tools/native-window-screen.ps1"
    $screen = Get-NativeSecondaryScreen
    if ($screen -lt 0 -or (Get-Process nwmain -ErrorAction SilentlyContinue)) {
        throw 'Defer the window fixture until a secondary monitor is available and the game is closed.'
    }
    Invoke-InstalledPreview present @('3 presents on secondary display', '0 skipped')
    & $godot --screen $screen --windowed --resolution 1280x800 --path $project --audio-driver Dummy `
        --log-file $log --max-fps 48 --quit-after 5600 --script res://tools/alloy/window_world_check.gd `
        -- --dense --crowd --staged-dense @options 2>&1 | Out-File -LiteralPath "$log.console" -Encoding utf8
    if ($LASTEXITCODE -or (Select-String -LiteralPath $log, "$log.console" -Pattern 'SCRIPT ERROR:|^ERROR:|Unhandled exception' -Quiet) -or
        !(Select-String -LiteralPath $log -Pattern "^ALLOY staged terrain $hash$" -Quiet) -or
        @(Select-String -LiteralPath $log -Pattern '^ALLOY first reveal verified ').Count -ne 3 -or
        @(Select-String -LiteralPath $log -Pattern '^ALLOY window verified ').Count -ne 9 -or
        !(Select-String -LiteralPath $log -Pattern '^ALLOY window check passed, .*HUD clicks=7$' -Quiet)) {
        throw "Integrated window check failed. See $log"
    }
    $logs = @(Get-ChildItem -LiteralPath "$bin/host-data/logs" -Filter 'live-*.log' |
        Where-Object { $_.LastWriteTimeUtc -ne $previous[$_.Name] })
    if ($logs.Count -ne 1) { throw 'Expected one new CX host log.' }
    $lines = Get-Content -LiteralPath $logs[0].FullName
    if (!($lines -match 'world pass is LIVE \(Rust\) for the G-buffer pass') -or
        @($lines -match 'model retirement before source release: .* 0 remaining,').Count -ne 3 -or
        @($lines -match 'VkBackend: disposed').Count -ne 1 -or
        ($lines -match 'VulkanFrame: \[(slow|vkgpu|vkpipe|vkpass)\]|CasterPass: \[casters\]|AlloyRenderer: \[alloy\] ')) {
        throw "CX window evidence failed. See $($logs[0].FullName)"
    }
    Write-Output "Window check passed. See $log and $($logs[0].FullName)"
}

if ($InstallClient) { $verifiedInputs = & "$PSScriptRoot/client-build.ps1" -Stage $run }
$before = [Environment]::GetEnvironmentVariables()
try {
    $env:APPDATA = "$run/profile/app"
    $env:LOCALAPPDATA = "$run/profile/local"
    $env:USERPROFILE = "$run/profile"
    foreach ($dir in $env:APPDATA, $env:LOCALAPPDATA) { [void][IO.Directory]::CreateDirectory($dir) }
    $env:NWNANALOG_CATALOG_TEST_INSTALL = $game
    $env:NWNANALOG_ALLOY_OFFSCREEN_CHECK = '1'
    $env:NWNANALOG_ALLOY_FUNCTIONAL_CHECK = '1'
    # check-startup runs CX's two deliberate copy refusals on their own device.
    $env:CX_SELFCHECK = $null
    $env:NWNANALOG_ALLOY_RECORDING_NOTICE = '1'
    Invoke-IntegratedHostCheck 'catalog_inputs_test' @(
        'Alloy installed catalog placements verified', 'Alloy palette, material and shader read failures and recovery verified',
        'CX compiled and reparsed plc_x0_jar nodes=14 refs=2 with two refusals.',
        'fresh=14 binarySkipped=True', 'CX compiled both visible selections from',
        'CX compiler used the profile alias, refused an absent chat receiver and released the directory.',
        'Alloy object references verified. CX factory children', 'Alloy authored LOD verified.',
        'CX recording notice verified', 'CX loading notice wrapped', 'Alloy model churn verified', 'Alloy catalog inputs verified')
    $env:NWNANALOG_ALLOY_RECORDING_NOTICE = $null
    Invoke-ModelCompilerCheck
    if ($CatalogOnly) { return }

    # Isolated CX panel and synthetic intervals only. No display or live timing.
    $traceCheck = Join-Path $run 'frame-drop-check.txt'
    & $dotnet "$bin/NWNAnalog.AlloyHost.dll" --check-frame-drops *> $traceCheck
    if ($LASTEXITCODE -or !(Select-String -LiteralPath $traceCheck -SimpleMatch 'Alloy frame drop logging passed' -Quiet)) {
        Get-Content -LiteralPath $traceCheck -Tail 10
        throw 'Alloy frame drop logging check failed.'
    }
    Write-Output 'Alloy frame drop logging passed'

    # The headless program_texture_check loads this extension before any window test.
    & "$source/tools/ensure-particle-kernel.ps1"
    $kernel = "$source/.cache/native-kernel/nwn-particle-kernel.dll"
    if ((Get-FileHash -LiteralPath $kernel).Hash -ne $runtime.nativeKernelSha256) { throw 'Unexpected native kernel.' }
    $dest = Join-Path $project '.cache/native-kernel'
    [void][IO.Directory]::CreateDirectory($dest)
    Copy-Item -LiteralPath $kernel, "$source/.cache/native-kernel/build-manifest.json" -Destination $dest -Force

    foreach ($option in '--check-scene', '--check-weather') {
        & $dotnet "$bin/NWNAnalog.AlloyHost.dll" $option *> "$run/$option.txt"
        if ($LASTEXITCODE) { throw "Full host $option failed." }
    }
    Invoke-InstalledPreview viewport @('CX reported three separate G-buffer allocations at 640x360.',
        'CX reported three separate G-buffer allocations at 800x600.', 'CX viewport verified across two target changes')
    Invoke-InstalledPreview draw @('Alloy Vulkan plc_x0_jar.mdl', 'pixels different from background') @('plc_x0_jar')
    Invoke-InstalledPreview stream @('First-use particle test.', 'Particle preference {"enabled":false',
        'Particle preference {"enabled":true', 'Alloy Vulkan plc_i05.mdl', 'pixels different from background')
    Invoke-IntegratedHostCheck 'startup_ownership_check' @(
        'Alloy rejected both startup attempts and released ownership', 'Alloy startup ownership verified')

    Invoke-IntegratedHostCheck 'creation_bindings_check' @('Alloy bindings verified across 17 creation and 9 level-up panels, refusal, reopening and teardown')
    Invoke-IntegratedHostCheck 'wardrobe_pixels_check' @('Alloy remote equipment arrival verified', 'Installed equipment gameplay verified')
    # Compare like disclosure histories. CX adjusts stride only while it owns
    # the actor. The late case also verifies both clocks at readmission.
    foreach ($scriptName in 'playback_pixels_check', 'playback_late_check') {
        $marker = if ($scriptName -eq 'playback_pixels_check') { 'Alloy playback pixels verified' } else { 'Alloy late playback verified' }
        $proof = @($marker, 'Installed actor playback gameplay verified')
        Invoke-IntegratedHostCheck $scriptName $proof @('--', '--procedural')
        Invoke-IntegratedHostCheck $scriptName $proof @('--', '--procedural', '--churn')
        $comparison = Join-Path $run "$scriptName-churn.txt"
        $removed = @(Select-String -LiteralPath $comparison -Pattern '^Withdrew animated door before frame (\d+)$')
        if ($removed.Count -ne 16) { throw "Missing door removals in $scriptName." }
        for ($i = 0; $i -lt $removed.Count; ++$i) {
            if ([int]$removed[$i].Matches[0].Groups[1].Value -ne 5 + 2 * $i) { throw "Unexpected door removal in $scriptName." }
        }
        $traces = foreach ($path in (Join-Path $run "$scriptName.txt"), $comparison) {
            $trace = @(Select-String -LiteralPath $path -Pattern '^Playback wrist trace (.*)$')
            if ($trace.Count -ne 1) { throw "Missing wrist trace in $path." }
            $trace[0].Matches[0].Groups[1].Value
        }
        $samples = $traces[0] | ConvertFrom-Json
        if ($samples.Count -ne 67 -or $traces[0] -cne $traces[1]) { throw "Door removal changed $scriptName wrist output." }
    }
    $crowdProof = @('Refused last weapon part after robe admission and rolled back',
        'Alloy installed creature pixels verified', 'Installed creature gameplay verified')
    Invoke-IntegratedHostCheck 'creature_pixels_check' $crowdProof @('--', '--crowd', '--skins')
    Invoke-IntegratedHostCheck 'creature_pixels_check' $crowdProof @('--', '--crowd', '--skins', '--authored')
    Invoke-IntegratedHostCheck 'equipment_pixels_check' @('Alloy equipment pixels verified', 'Installed equipment gameplay verified')
    Invoke-IntegratedHostCheck 'program_texture_check' @('CX actor texture ownership verified', 'Installed actor pose gameplay verified') @('--', '--skins')
    $logPath = Join-Path $bin 'host-data/logs'
    $previousWork = @(Get-ChildItem -LiteralPath $logPath -Filter 'work-*.jsonl' -Name)
    Invoke-IntegratedHostCheck 'work_trace_host_check' @('Work capture verified two simultaneous ice owners and nine call counts',
        'CX actor texture ownership verified', 'Installed actor pose gameplay verified') @('--', '--skins')
    $freshWork = @(Get-ChildItem -LiteralPath $logPath -Filter 'work-*.jsonl' |
        Where-Object { $_.Name -notin $previousWork })
    if ($freshWork.Count -ne 1) { throw "Expected one offscreen counter file, got $($freshWork.Count)." }
    $records = @(Get-Content -LiteralPath $freshWork[0].FullName | ForEach-Object { ConvertFrom-Json -InputObject $_ })
    if ($records[0].mode -ne 'counters' -or $records[-1].kind -ne 'end' -or
        $records[-1].lost -ne 0 -or $records[-1].truncated) { throw 'Incomplete offscreen work record.' }
    $events = @($records | Where-Object kind -eq 'frame' | ForEach-Object { $_.events })
    $targets = @($events | Where-Object { $_.op -eq 'fixture.target' -and $_.result -eq 'applied' })
    $related = @($targets | Where-Object { $_.entity -ne $_.source -and $_.life -ge 0 -and $_.sourceLife -ge 0 })
    if ($targets.Count -ne 2 -or $related.Count -ne 1) { throw 'Lost shared texture source or actor lifetime.' }
    foreach ($level in 0,1,2,4,8,16,32,64,128) {
        $checked = @($events | Where-Object { $_.op -eq 'fixture.checked' -and $_.resource -eq "$level" })
        if ([int]($checked | Measure-Object -Property count -Sum).Sum -ne $level) { throw "Bad counter at $level checks." }
    }
    $calls = ($events | Where-Object op -eq 'bridge.check_program_texture' | Measure-Object -Property count -Sum).Sum
    $ice = @($events | Where-Object { $_.op -eq 'resource.texture.program' -and $_.resource -eq 'vdu_tex_ice' } |
        Select-Object -ExpandProperty entity -Unique)
    # This pinned fixture makes 44 normal checks (including one deliberate
    # missing-texture refusal) and 255 calls across the nine probe levels.
    $failures = @($events | Where-Object { $_.op -eq 'bridge.check_program_texture' -and $_.result -eq 'error' })
    if ($calls -ne 299 -or $failures.Count -ne 1 -or $failures[0].count -ne 1 -or
        $ice -notcontains $related[0].entity -or $ice -notcontains $related[0].source) {
        throw 'Missing native checks or per-owner ice requests.'
    }
    Write-Output "Work capture counters passed ($calls native checks, 255 scheduled probes, $($ice.Count) ice owners)."
    Invoke-IntegratedHostCheck 'door_picking_check' @(
        'CX door fade and pick threshold verified',
        'CX placeable raw PWK, timed picks, reset and release verified',
        'CX door raw fade, ceiling and floor hatch picks, owner refusals and reset verified',
        'Alloy installed door and chest picks verified', 'Installed door and chest gameplay verified')
    Invoke-IntegratedHostCheck 'party_lifetime_check' @('Alloy party lifetime PASS')
    Invoke-IntegratedHostCheck 'inventory_scope_check' @('CX_INVENTORY_SCOPE_OK')
    Invoke-IntegratedHostCheck 'menu_input_check' @('failures []')
    Invoke-IntegratedHostCheck 'spellbook_options_check' @('Spellbook options ownership verified')
    Invoke-IntegratedHostCheck 'hud_strip_inputs_check' @('HUD strip inputs verified (CPU only)')
    Invoke-IntegratedHostCheck 'information_scope_test' @('"success":true')

    Invoke-IntegratedHostCheck 'model_reload_check' @(
        'CX material-only model reload verified', 'CX material edits retired') @('--', '--material')
    Invoke-IntegratedHostCheck 'caster_world_check' @(
        'Alloy client caster recovery verified', 'Alloy installed caster world verified')
    $env:NWNANALOG_WEATHER_INPUTS = Join-Path $run 'environment_inputs.json'
    & node "$source/tools/alloy/weather_inputs.mjs" --install $game --environment --output $env:NWNANALOG_WEATHER_INPUTS
    if ($LASTEXITCODE) { throw 'Failed to produce Chapter 1 tileset area packets.' }
    Invoke-IntegratedHostCheck 'env_map_inputs_check' @('Alloy environment input activation verified')
    $env:NWNANALOG_WEATHER_INPUTS = Join-Path $run 'weather_inputs.json'
    & node "$source/tools/alloy/weather_inputs.mjs" --install $game --output $env:NWNANALOG_WEATHER_INPUTS
    if ($LASTEXITCODE) { throw 'Failed to produce Chapter 1 area packets.' }
    Invoke-IntegratedHostCheck 'weather_delivery_check' @('Chapter 1 weather delivery verified across three areas and 16 commands before audio')
    Invoke-IntegratedHostCheck 'scene_sky_check' @('CX rejected missing skyfade1 without retaining a sky', 'Alloy scene sky inputs verified')
    Invoke-IntegratedHostCheck 'sky_alpha_check' @('32 applied slot 44 calls across two exteriors and zero indoors')
    Invoke-IntegratedHostCheck 'sky_visibility_check' @('Alloy client sky recovery verified',
        'CX horizon crossing 81 engine=false', 'CX horizon crossing 83 engine=false', 'Alloy sky visibility verified')
    Invoke-IntegratedHostCheck 'sky_visibility_check' @('Alloy client sky recovery verified',
        'CX horizon crossing 81 engine=true', 'CX horizon crossing 83 engine=true', 'Alloy sky visibility verified') @('--', '--sky-engine')
    Invoke-IntegratedHostCheck 'rain_cover_check' @('CX cover 81 ', 'CX cover 82 ', 'CX cover 83 ',
        'Alloy rain cover verified', 'Alloy scene sky inputs verified')
    Invoke-IntegratedHostCheck 'weather_inputs_check' @('CX zero FadeTime receiver verified',
        '35 game requests, 12 native views and three clean retirements')
    if ($CheckWindowWorld) { Invoke-HostWindowCheck }
    if ($InstallClient) { & "$PSScriptRoot/client-build.ps1" -Stage $run -VerifiedInputs $verifiedInputs }
} finally {
    foreach ($key in [Environment]::GetEnvironmentVariables().Keys) {
        if (!$before.ContainsKey($key)) { [Environment]::SetEnvironmentVariable($key, $null) }
    }
    foreach ($key in $before.Keys) { [Environment]::SetEnvironmentVariable($key, $before[$key]) }
}
