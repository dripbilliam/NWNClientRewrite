#Requires -Version 7.2
[CmdletBinding()]
param(
    [string]$Key = (Join-Path ([Environment]::GetFolderPath('ProgramFilesX86')) 'Steam/steamapps/common/Neverwinter Nights/data/nwn_base.key'),
    [string]$Model = 'plc_x0_jar',
    [switch]$Show,
    [switch]$WindowWorld,
    [switch]$StagedDensePerf,
    [switch]$DirectorCapture,
    [switch]$Stream,
    [switch]$Present,
    [switch]$TilePixels,
    [switch]$ModelLifetime,
    [switch]$DeferredReferences,
    [string]$Raster
)

$ErrorActionPreference = 'Stop'
$root = Split-Path -Parent $PSScriptRoot
$out = Join-Path $root '.cache/alloy-host'
if ($StagedDensePerf -and -not $WindowWorld) { throw '-StagedDensePerf requires -WindowWorld.' }
if ($StagedDensePerf -or $DirectorCapture) {
    $candidate = Join-Path $out 'denseperf/modules/DensePerf.mod'
    $candidateHash = (Get-FileHash -LiteralPath $candidate).Hash.ToLowerInvariant()
    Push-Location $root
    try {
        node scripts/verify-dense-terrain.mjs
        if ($LASTEXITCODE) { throw 'Staged DensePerf terrain verification failed.' }
    } finally { Pop-Location }
}
$keyPath = (Resolve-Path -LiteralPath $Key).Path
& "$PSScriptRoot/build.ps1"
$dotnet = Join-Path $root '.cache/alloy-toolchain/dotnet/dotnet.exe'
$bin = Join-Path $out 'bin/NWNAnalog.AlloyHost/release_win-x64'
$hostDll = Join-Path $bin 'NWNAnalog.AlloyHost.dll'

function Invoke-AlloyHostCheck([string]$Option, [string[]]$Parameters = @()) {
    $log = Join-Path $out ($Option.TrimStart('-') + '.log')
    & $dotnet $hostDll $Option @Parameters 2>&1 | Tee-Object -FilePath $log | Select-Object -Last 1
    if ($LASTEXITCODE) { throw "$Option returned $LASTEXITCODE. See $log" }
    if (Select-String -LiteralPath $log -Pattern 'worker fault|HARD FAILURE' -Quiet) {
        throw "An Alloy worker failed. See $log"
    }
    $refusals = @(Select-String -LiteralPath $log -Pattern 'TexRegistry: .*did not load')
    if ($Option -eq '--check-raster-gpu') {
        # RasterGpuProbe also checks the failed slot and unchanged GPU allocation.
        if ($refusals.Count -ne 1 -or $refusals[0].Line -notmatch '^TexRegistry: "probe_badmap" \(Plain\) did not load -- an index outside the colour map, or the stream ends before the pixels do\.') {
            throw "Expected only the truncated indexed raster refusal. See $log"
        }
    } elseif ($refusals.Count) {
        throw "An Alloy resource failed. See $log"
    }
}

function Invoke-AlloyClientCheck([string]$Name, [string]$Marker = '', [string[]]$Parameters = @(), [string]$LogSuffix = '') {
    $log = Join-Path $out "$Name$LogSuffix.log"
    if ($Name -eq 'light_input_owner_check') {
        & (Join-Path $project 'tools/ensure-particle-kernel.ps1') -CheckOnly
        $coreFlags = & node -e "
            const selector = require(process.argv[1]);
            const core = selector.acceptedRenderCore(true, true);
            selector.selectPerformanceRuntime(process.argv[2], 'verified-native', true).then(runtime => {
                if (runtime.executableSha256 !== core.engineSha256 || runtime.selectionEvidence.nativeKernelSha256 !== core.nativeKernelSha256)
                    throw Error('Alloy startup pins differ from the selected client');
                process.stdout.write(JSON.stringify(core.flags));
            }).catch(error => { console.error(error.message); process.exitCode = 1; });
        " (Join-Path $project 'tools/native-performance-runtime.cjs') $project | ConvertFrom-Json
        $expectedFlags = @('--visibility-chain-cache=epochs','--pair-record-reuse=exact')
        if ($LASTEXITCODE -or ($coreFlags -join ',') -cne ($expectedFlags -join ',')) { throw 'Alloy runtime or production flag check failed' }
        $Parameters = @('--') + $coreFlags
    }
    $exe = "$project/.tools/Godot_v4.7.2-stable_win64_console.exe"
    if ($env:NWNANALOG_ALLOY_OFFSCREEN_CHECK -eq '1') {
        # Offscreen world checks also start the CX UI and require the GUI runtime's font exports.
        $gui = Get-Content -LiteralPath "$project/tools/alloy/gui-runtime.json" -Raw | ConvertFrom-Json
        $exe = Join-Path $project $gui.relative
        if ($Name -eq 'tile_pixels_check') { $Marker = 'Alloy tile pixels verified' }
    }
    & $exe --headless --path $project --script "res://tools/alloy/$Name.gd" @Parameters 2>&1 |
        Tee-Object -FilePath $log | Select-Object -Last 1
    if ($LASTEXITCODE -or (Select-String -LiteralPath $log -Pattern 'SCRIPT ERROR:|^ERROR:' -Quiet) -or
        ($Marker -and !(Select-String -LiteralPath $log -SimpleMatch $Marker -Quiet))) {
        throw "Failed $Name$LogSuffix (exit $LASTEXITCODE). See $log"
    }
}

function Get-PlaybackTrace([string]$Name) {
    $trace = @(Select-String -LiteralPath "$out/$Name.log" -Pattern '^Playback wrist trace (.*)$')
    if ($trace.Count -ne 1) { throw "Missing wrist trace for $Name" }
    $trace[0].Matches[0].Groups[1].Value | ConvertFrom-Json
}

function Compare-PlaybackTraces {
    $normal = @(Get-PlaybackTrace 'playback_pixels_check')
    $late = @(Get-PlaybackTrace 'playback_late_check')
    if ($normal.Count -ne 67 -or $late.Count -ne 67) { throw 'Incomplete playback comparison' }
    $max = 0.0
    for ($i = 0; $i -lt $normal.Count; ++$i) {
        if ($normal[$i].Count -ne 3 -or $late[$i].Count -ne 3) { throw "Bad wrist sample $i" }
        for ($axis = 0; $axis -lt 3; ++$axis) {
            $errorOnAxis = [Math]::Abs($normal[$i][$axis] - $late[$i][$axis])
            if (!($errorOnAxis -lt 0.0001)) { throw "Reappearing wrist diverged at sample $i by $errorOnAxis" }
            $max = [Math]::Max($max, $errorOnAxis)
        }
    }
    Write-Host "Alloy wrist matched through 67 frames after reappearance, largest component error $max"
}

# CX keeps procedural gait history while a body is disclosed. A new
# disclosure resumes from accepted runs without that history. Bound the
# first draw and measure the full divergence separately from raw clips.
function Compare-ProceduralPlayback {
    $normal = @(Get-PlaybackTrace 'playback_pixels_check-active')
    $late = @(Get-PlaybackTrace 'playback_late_check-active')
    if ($normal.Count -ne 67 -or $late.Count -ne 67) { throw 'Incomplete procedural playback' }
    $max = 0.0
    for ($i = 0; $i -lt $normal.Count; ++$i) {
        if ($normal[$i].Count -ne 3 -or $late[$i].Count -ne 3) { throw "Invalid wrist sample $i" }
        $squared = 0.0
        for ($axis = 0; $axis -lt 3; ++$axis) {
            $squared += [Math]::Pow($normal[$i][$axis] - $late[$i][$axis], 2)
        }
        $distance = [Math]::Sqrt($squared)
        if ($i -eq 0) { $first = $distance }
        if (!($distance -lt 0.08)) { throw "Procedural wrist diverged by $distance m at $i" }
        $max = [Math]::Max($max, $distance)
    }
    Write-Host "Alloy procedural wrist over 67 frames, first $first m, peak $max m, last $distance m"
    if (!($first -lt 0.01 -and $distance -lt 0.01)) { throw 'Procedural wrist jumped on reveal or did not settle' }
}

# Check that each managed CX source, including the grass sampler, comes
# from the approved worktree. An excluded file can hide a host replacement.
$cx = Join-Path $root 'references/cx-standalone-pose'
$managed = Join-Path $cx 'managed'
$expected = @(git -C $cx ls-files -- 'managed/*.cs' | ForEach-Object { [IO.Path]::GetFullPath((Join-Path $cx $_)) })
if ($LASTEXITCODE -or !$expected.Count) { throw 'Cannot enumerate the pinned managed sources.' }
$items = & $dotnet msbuild "$PSScriptRoot/NWNAnalog.AlloyHost.csproj" -nologo "-p:ArtifactsPath=$out" -p:Configuration=Release -getItem:Compile
if ($LASTEXITCODE) { throw 'Cannot inspect Alloy compilation inputs.' }
$files = ($items | Out-String | ConvertFrom-Json).Items.Compile.FullPath
$actual = @($files | Where-Object { $_.StartsWith("$managed\", [StringComparison]::OrdinalIgnoreCase) })
if (($files -match '[\\/]cx-resources[\\/]') -or (Compare-Object $expected $actual)) {
    throw 'Alloy must compile the complete pinned CX source tree directly.'
}
Write-Host "Verified $($actual.Count) direct managed CX source inputs."

# Exercise the same inspector, extension and accepted presentation observer
# used by the client. A new directory prevents a stale take from passing.
if ($DirectorCapture -or $StagedDensePerf) {
    $project = Join-Path $root 'godot-client'
    & "$project/tools/alloy/ensure-alloy.ps1"
    Invoke-AlloyHostCheck '--check-local-windows'
    $visit = Join-Path $out ('director/' + [Guid]::NewGuid().ToString('N'))
    $takes = Join-Path $visit 'takes'
    [void][IO.Directory]::CreateDirectory($takes)
    $previous = @{}
    try {
        $checkEnv = @{
            NWNANALOG_DIRECTOR_OUTPUT = $takes
            NWNANALOG_DIRECTOR_REPLAY = $null
            NWNANALOG_ALLOY_OFFSCREEN_CHECK = '1'
            NWNANALOG_CATALOG_TEST_INSTALL = Split-Path -Parent (Split-Path -Parent $keyPath)
            APPDATA = Join-Path $visit 'app'
            LOCALAPPDATA = Join-Path $visit 'local'
        }
        foreach ($name in $checkEnv.Keys) {
            $previous[$name] = [Environment]::GetEnvironmentVariable($name)
            [Environment]::SetEnvironmentVariable($name, $checkEnv[$name])
        }
        Invoke-AlloyClientCheck 'director_capture_check' 'Director DensePerf capture passed'
        $manifests = @(Get-ChildItem -Path "$takes/*/manifest.json" -File | ForEach-Object {
            Get-Content -LiteralPath $_.FullName -Raw | ConvertFrom-Json
        })
        $take = @($manifests | Where-Object mode -eq 'take')
        if ($manifests.Count -ne 2 -or $take.Count -ne 1) { throw "Expected one snapshot and one take in $takes." }
        & node "$project/tools/alloy/check-director-capture.mjs" $takes $take[0].take_id
        if ($LASTEXITCODE) { throw "Invalid Director capture in $takes." }
    } finally {
        foreach ($name in $previous.Keys) { [Environment]::SetEnvironmentVariable($name, $previous[$name]) }
    }
    if ($DirectorCapture -and !$WindowWorld) { return }
}

# Each check owns a fresh process. Alloy keeps global scene and device state.
Invoke-AlloyHostCheck '--check-scene'
if ($ModelLifetime) { Invoke-AlloyHostCheck '--check-vision-clips' @($keyPath) }
Invoke-AlloyHostCheck '--check-weather'
if ($Raster) {
    $rasterPath = (Resolve-Path -LiteralPath $Raster).Path
    Invoke-AlloyHostCheck '--check-raster' @($rasterPath)
    Invoke-AlloyHostCheck '--check-raster-loader' @($rasterPath)
    Invoke-AlloyHostCheck '--check-raster-gpu' @($rasterPath, $keyPath)
} else {
    Invoke-AlloyHostCheck '--check-raster'
}
Invoke-AlloyHostCheck '--check-model' @($keyPath, $Model)
Invoke-AlloyHostCheck '--check-viewport' @($keyPath)
if ($Stream) { Invoke-AlloyHostCheck '--check-stream' @($keyPath) }
if ($Present) { Invoke-AlloyHostCheck '--check-present' @($keyPath) }
Invoke-AlloyHostCheck '--check-draw' @($keyPath, $Model)

if ($WindowWorld) {
    $project = Join-Path $root 'godot-client'
    . "$project/tools/native-window-screen.ps1"
    $screenArgs = @()
    try {
        $screen = Get-NativeSecondaryScreen
        if ($screen -ge 0) { $screenArgs = @('--screen', $screen) }
    } catch {
        Write-Warning 'Display discovery failed. Using the default display for the window check.'
    }
    & "$project/tools/alloy/ensure-alloy.ps1"
    $oldProfile = $env:NWNANALOG_ALLOY_PROFILE
    $oldFunctional = $env:NWNANALOG_ALLOY_FUNCTIONAL_CHECK
    Invoke-AlloyClientCheck 'first_reveal_check' 'Alloy first reveal loading checks passed'
    $oldInstall = $env:NWNANALOG_CATALOG_TEST_INSTALL
    try {
        $env:NWNANALOG_CATALOG_TEST_INSTALL = Split-Path -Parent (Split-Path -Parent $keyPath)
        $worldArgs = @('--dense','--crowd')
        $log = Join-Path $out 'window_world_check.log'
        if ($StagedDensePerf) {
            $oldTerrainCheck = $env:NWNANALOG_ALLOY_OFFSCREEN_CHECK
            $oldTerrainAreas = $env:NWNANALOG_WINDOW_AREAS
            try {
                $env:NWNANALOG_ALLOY_OFFSCREEN_CHECK = '1'
                Invoke-AlloyClientCheck 'dense_terrain_inputs_check' 'DensePerf physical terrain samples collected'
                $env:NWNANALOG_WINDOW_AREAS = Join-Path $out 'terrain_areas.json'
                $terrainModule = Join-Path $out 'denseperf/modules/DensePerf.mod'
                & node "$project/tools/alloy/weather_inputs.mjs" --install $env:NWNANALOG_CATALOG_TEST_INSTALL --dense $terrainModule --output $env:NWNANALOG_WINDOW_AREAS
                if ($LASTEXITCODE) { throw 'Failed to read the DensePerf terrain lighting headers.' }
                Invoke-AlloyClientCheck 'shiny_water_options_check' 'Shiny Water options verified'
                $oldWorldProfile, $oldSelfCheck = $env:NWNANALOG_ALLOY_OFFSCREEN_PROFILE_ID, $env:CX_SELFCHECK
                try {
                    $env:NWNANALOG_ALLOY_OFFSCREEN_PROFILE_ID = [guid]::NewGuid().ToString('N')
                    $env:CX_SELFCHECK = $null
                    Invoke-AlloyClientCheck 'water_noise_check' 'Alloy water noise ownership verified'
                    $env:NWNANALOG_ALLOY_OFFSCREEN_PROFILE_ID = [guid]::NewGuid().ToString('N')
                    Invoke-AlloyClientCheck 'camera_cut_check' 'Alloy camera cuts verified across two area lifetimes'
                } finally {
                    $env:NWNANALOG_ALLOY_OFFSCREEN_PROFILE_ID, $env:CX_SELFCHECK = $oldWorldProfile, $oldSelfCheck
                }
                Invoke-AlloyClientCheck 'startup_ownership_check' 'Alloy startup ownership verified'
                Invoke-AlloyClientCheck 'grass_inputs_check' 'Alloy DensePerf grass atlas ownership verified'
                & node "$project/tools/alloy/transition_inputs.mjs"
                if ($LASTEXITCODE) { throw 'Failed to read the DensePerf transition fixtures.' }
                Invoke-AlloyClientCheck 'pick_segment_check' 'Alloy pointer segments verified across two DensePerf area lifetimes'
                Invoke-AlloyClientCheck 'transition_inputs_check' 'DensePerf trigger creation verified (creation-only)' @('--','--creation-only') '-creation'
                Invoke-AlloyClientCheck 'transition_inputs_check' 'DensePerf trigger creation verified' @() '-full'
            } finally {
                $env:NWNANALOG_WINDOW_AREAS = $oldTerrainAreas
                $env:NWNANALOG_ALLOY_OFFSCREEN_CHECK = $oldTerrainCheck
            }
            Push-Location $root
            try {
                node scripts/verify-dense-terrain.mjs --client
                if ($LASTEXITCODE) { throw 'Staged DensePerf client terrain disagrees with server data.' }
            } finally { Pop-Location }
            $worldArgs += '--staged-dense'
            $log = Join-Path $out 'denseperf/window_world_check.log'
        }
        # UiHost must use the same font exports and isolated settings as a live client.
        $gui = Get-Content -LiteralPath "$project/tools/alloy/gui-runtime.json" -Raw | ConvertFrom-Json
        $windowExe = Join-Path $project $gui.relative
        if ((Get-FileHash -LiteralPath $windowExe).Hash.ToLowerInvariant() -cne $gui.sha256) { throw 'Unverified Alloy window host' }
        $env:NWNANALOG_ALLOY_PROFILE = Join-Path $out ('trial-profiles/window-follow-' + [guid]::NewGuid().ToString('N'))
        $env:NWNANALOG_ALLOY_FUNCTIONAL_CHECK = '1'
        & $windowExe @screenArgs --windowed --resolution 1280x800 `
            --path $project --max-fps 48 --quit-after 5600 --script res://tools/alloy/window_world_check.gd -- @worldArgs 2>&1 |
            Tee-Object -FilePath $log | Select-String '^ALLOY window (stable|verified|check passed)'
        if ($LASTEXITCODE -or (Select-String -LiteralPath $log -Pattern 'SCRIPT ERROR:|^ERROR:' -Quiet) -or
            ($StagedDensePerf -and !(Select-String -LiteralPath $log -Pattern "^ALLOY staged terrain $candidateHash$" -Quiet)) -or
            @(Select-String -LiteralPath $log -Pattern '^ALLOY first reveal verified ').Count -ne 3 -or
            !(Select-String -LiteralPath $log -Pattern 'ALLOY window check passed' -Quiet)) { throw "Window check failed. See $log" }
    } finally {
        $env:NWNANALOG_CATALOG_TEST_INSTALL = $oldInstall
        $env:NWNANALOG_ALLOY_PROFILE = $oldProfile
        $env:NWNANALOG_ALLOY_FUNCTIONAL_CHECK = $oldFunctional
    }
}

if ($TilePixels -or $ModelLifetime) {
    $project = Join-Path $root 'godot-client'
    & "$project/tools/alloy/ensure-alloy.ps1"
    $oldAreas = $env:NWNANALOG_WINDOW_AREAS
    $oldInstall, $oldCheck = $env:NWNANALOG_CATALOG_TEST_INSTALL, $env:NWNANALOG_ALLOY_OFFSCREEN_CHECK
    try {
        $env:NWNANALOG_CATALOG_TEST_INSTALL = Split-Path -Parent (Split-Path -Parent $keyPath)
        $env:NWNANALOG_ALLOY_OFFSCREEN_CHECK = '1'
        $checks = @('actor_inputs_test', 'actor_install_inputs_test', 'catalog_inputs_test', 'area_wind_inputs_check')
        if ($TilePixels) {
            $checks += 'tile_pixels_check', 'tile_animation_inputs_check', 'tile_reference_inputs_check', 'object_reference_inputs_check', 'object_lod_inputs_check', 'palette_inputs_test', 'tile_motion_check'
            $checks += 'prop_material_inputs_check', 'placeable_light_inputs_check'
            & node --test "$root/scripts/verify-area-static-lighting.mjs" 2>&1 |
                Tee-Object -FilePath (Join-Path $out 'area-static-lighting.log') | Select-Object -Last 7
            if ($LASTEXITCODE) { throw "Failed area light messages. See $out/area-static-lighting.log" }
        }
        if ($ModelLifetime) {
            & node --test "$project/tools/alloy/motion_identity_check.mjs" "$project/tools/raw-world-deltas.test.cjs" 2>&1 |
                Tee-Object -FilePath (Join-Path $out 'motion-identity.log') | Select-Object -Last 7
            if ($LASTEXITCODE) { throw "Failed motion ownership checks. See $out/motion-identity.log" }
            Invoke-AlloyClientCheck 'controlled_loop_travel_test' 'Alloy controlled loop travel verified'
            Invoke-AlloyClientCheck 'blind_lights_check' 'Alloy installed blackout ownership verified'
            Invoke-AlloyClientCheck 'program_texture_check' 'CX actor texture ownership verified' @('--','--skins')
            Invoke-AlloyClientCheck 'program_texture_check' 'CX actor texture ownership verified' @('--','--skins','--model-template=packed') '-packed'
            $actorModule = Join-Path $out 'denseperf/modules/DensePerf.mod'
            $env:NWNANALOG_WINDOW_AREAS = Join-Path $out 'actor_areas.json'
            & node "$project/tools/alloy/weather_inputs.mjs" --install $env:NWNANALOG_CATALOG_TEST_INSTALL --dense $actorModule --output $env:NWNANALOG_WINDOW_AREAS
            if ($LASTEXITCODE) { throw 'Failed to read the DensePerf actor lighting headers.' }
            $checks += 'object_identity_check', 'session_motion_check', 'actor_lifetime_check'
        }
        foreach ($name in $checks) {
            if ($name -ne 'catalog_inputs_test') { Invoke-AlloyClientCheck $name; continue }
            # The catalog test has no session or recorder. Exercise the CX
            # notice against the real font exports without recording a game.
            $oldNotice = $env:NWNANALOG_ALLOY_RECORDING_NOTICE
            try {
                $env:NWNANALOG_ALLOY_RECORDING_NOTICE = '1'
                Invoke-AlloyClientCheck $name 'Alloy catalog inputs verified'
                foreach ($proof in 'CX recording notice verified', 'CX loading notice wrapped') {
                    if (!(Select-String -LiteralPath (Join-Path $out "$name.log") -SimpleMatch $proof -Quiet)) {
                        throw "Missing notice evidence for $proof"
                    }
                }
            } finally { $env:NWNANALOG_ALLOY_RECORDING_NOTICE = $oldNotice }
        }
        if ($TilePixels) {
            if (!(Select-String -LiteralPath (Join-Path $out 'catalog_inputs_test.log') -SimpleMatch 'Alloy tile main lights verified' -Quiet)) {
                throw 'Missing installed tile main light evidence'
            }
            Invoke-AlloyClientCheck 'tile_light_inputs_check' 'Installed tile light inputs verified'
            Invoke-AlloyClientCheck 'tile_light_scope_check' 'Alloy tile light scope verified'
            Invoke-AlloyClientCheck 'caster_selection_check' 'retired shadow selection absent'
            Invoke-AlloyClientCheck 'light_input_owner_check' 'Alloy client verified animated light facts without a Godot light or registry'
            Invoke-AlloyClientCheck 'creation_bindings_check' 'Alloy bindings verified across 17 creation and 9 level-up panels, refusal, reopening and teardown'
            Invoke-AlloyClientCheck 'party_lifetime_check' 'Alloy party lifetime PASS'
            Invoke-AlloyClientCheck 'inventory_scope_check' 'CX_INVENTORY_SCOPE_OK'
            Invoke-AlloyClientCheck 'menu_input_check' 'failures []'
            Invoke-AlloyClientCheck 'spellbook_options_check' 'Spellbook options ownership verified'
            Invoke-AlloyClientCheck 'hud_strip_inputs_check' 'HUD strip inputs verified (CPU only)'
            Invoke-AlloyClientCheck 'information_scope_test' '"success":true'
            Invoke-AlloyClientCheck 'dm_scene_inputs_check' 'Alloy DM scene command gates verified'
            Invoke-AlloyClientCheck 'env_map_inputs_check' 'Alloy environment input activation verified'
            Invoke-AlloyClientCheck 'scene_sky_check' 'Alloy scene sky inputs verified'
            Invoke-AlloyClientCheck 'sky_alpha_check' 'Alloy sky alpha inputs verified'
            Invoke-AlloyClientCheck 'sky_visibility_check' 'Alloy sky visibility verified'
            $oldWeather = $env:NWNANALOG_WEATHER_INPUTS
            try {
                $env:NWNANALOG_WEATHER_INPUTS = Join-Path $out 'weather_inputs.json'
                & node "$project/tools/alloy/weather_inputs.mjs" --output $env:NWNANALOG_WEATHER_INPUTS
                if ($LASTEXITCODE) { throw 'Failed to produce Chapter 1 area weather messages.' }
                Invoke-AlloyClientCheck 'area_direction_check' 'Alloy area direction inputs verified'
                Invoke-AlloyClientCheck 'weather_delivery_check' 'Chapter 1 weather delivery verified'
                Invoke-AlloyClientCheck 'weather_inputs_check' 'Alloy weather inputs verified'
                Invoke-AlloyClientCheck 'rain_cover_check' 'Alloy rain cover verified'
            } finally { $env:NWNANALOG_WEATHER_INPUTS = $oldWeather }
            Invoke-AlloyClientCheck 'target_inputs_check' 'Target preview inputs verified for Alloy'
            Invoke-AlloyClientCheck 'keyhole_inputs_check' 'Alloy keyhole preferences verified'
            Invoke-AlloyClientCheck 'keyhole_world_check' 'Alloy keyhole ownership verified'
            Invoke-AlloyClientCheck 'actor_picking_check' 'CX installed actor picks verified'
            Invoke-AlloyClientCheck 'door_picking_check' 'Alloy installed door and chest picks verified'
            Invoke-AlloyClientCheck 'loose_item_check' 'Alloy installed loose item picks verified'
            Invoke-AlloyClientCheck 'door_owner_check' 'Alloy door owner inputs verified'
            Invoke-AlloyClientCheck 'model_reload_check' 'Alloy model reload verified'
            Invoke-AlloyClientCheck 'model_reload_check' 'Alloy missing child reload reported and retired' @('--','--missing-child') '-missing-child'
            Invoke-AlloyClientCheck 'static_model_reload_check' 'CX static model reload verified'
            Invoke-AlloyClientCheck 'walkmesh_model_reload_check' 'CX live walkmesh swap verified'
            Invoke-AlloyClientCheck 'walkmesh_model_reload_check' 'CX live walkmesh swap verified' @('--', '--missing-texture') '-missing-texture'
            if (!(Select-String -LiteralPath (Join-Path $out 'catalog_inputs_test.log') -SimpleMatch 'Alloy tile seams verified' -Quiet)) {
                throw 'Missing installed terrain seam evidence'
            }
            Invoke-AlloyClientCheck 'terrain_physics_check' 'Alloy physical terrain verified with Chapter 1 ramp and landing'
            Invoke-AlloyClientCheck 'terrain_physics_check' 'Alloy physical terrain verified with Chapter 1 ramp and landing' @('--', '--model-template=packed') '-packed'
            Invoke-AlloyClientCheck 'glow_scene_check' 'CX installed door trap, hover, Tab, stale request and withdrawal verified'
            if (!(Select-String -LiteralPath "$out/glow_scene_check.log" -SimpleMatch 'Alloy installed prop pixels verified' -Quiet)) {
                throw 'Missing the installed prop checks after highlight withdrawal.'
            }
            Invoke-AlloyClientCheck 'prop_light_pixels_check' 'Alloy installed prop light pixels verified'
            Invoke-AlloyClientCheck 'caster_world_check' 'Alloy installed caster world verified'
            $oldCasterProfile, $oldSelfCheck = $env:NWNANALOG_ALLOY_OFFSCREEN_PROFILE_ID, $env:CX_SELFCHECK
            try {
                $env:NWNANALOG_ALLOY_OFFSCREEN_PROFILE_ID = [guid]::NewGuid().ToString('N')
                $env:CX_SELFCHECK = $null
                Invoke-AlloyClientCheck 'caster_world_check' 'Alloy client caster recovery verified' @() '-client'
                $env:NWNANALOG_ALLOY_OFFSCREEN_PROFILE_ID = [guid]::NewGuid().ToString('N')
                Invoke-AlloyClientCheck 'sky_visibility_check' 'Alloy client sky recovery verified' @() '-client'
                $env:NWNANALOG_ALLOY_OFFSCREEN_PROFILE_ID = [guid]::NewGuid().ToString('N')
                Invoke-AlloyClientCheck 'keyhole_world_check' 'Alloy client keyhole settings verified' @() '-client'
            } finally {
                $env:NWNANALOG_ALLOY_OFFSCREEN_PROFILE_ID, $env:CX_SELFCHECK = $oldCasterProfile, $oldSelfCheck
            }
        }
        if ($ModelLifetime) {
            Invoke-AlloyClientCheck 'creature_helpers_check' 'Alloy creature helpers verified'
            Invoke-AlloyClientCheck 'creature_helpers_check' 'Alloy creature helpers verified' @('--', '--model-template=recipe') '-recipe'
            Invoke-AlloyClientCheck 'creature_owner_check' 'Alloy creature model ownership verified'
            Invoke-AlloyClientCheck 'equipment_failure_check' 'Held equipment failure scope verified'
            Invoke-AlloyClientCheck 'equipment_failure_check' 'Held equipment failure scope verified' @('--', '--model-template=recipe') '-recipe'
            Invoke-AlloyClientCheck 'creature_gameplay_check' 'Installed creature gameplay verified' @('--', '--crowd', '--skins', '--authored') '-unbound'
            Invoke-AlloyClientCheck 'creature_pixels_check' 'Alloy installed creature pixels verified' @('--', '--crowd', '--skins', '--authored') '-authored'
            Invoke-AlloyClientCheck 'creature_pixels_check' 'Alloy installed creature pixels verified' @('--', '--crowd', '--skins')
            Invoke-AlloyClientCheck 'equipment_clock_check' 'Equipment clock guards verified'
            Invoke-AlloyClientCheck 'actor_callback_check' 'Alloy actor callbacks verified'
            Invoke-AlloyClientCheck 'actor_withdrawal_check' 'Alloy actor withdrawal verified'
            Invoke-AlloyClientCheck 'add_in_check' 'Alloy add-in loading verified'
            Invoke-AlloyClientCheck 'actor_part_pose_check' 'Alloy projectile actor part poses verified'
            Invoke-AlloyClientCheck 'effect_models_check' 'Alloy installed effect models verified'
            Invoke-AlloyClientCheck 'effect_models_check' 'Alloy installed effect models verified' @('--','--model-template=packed') '-packed'
            Invoke-AlloyClientCheck 'playback_gameplay_check' 'Alloy bound actor gameplay playback verified' @('--', '--bound') '-bound'
            Invoke-AlloyClientCheck 'playback_gameplay_check' 'Alloy bound actor gameplay playback verified' @('--', '--bound', '--churn') '-bound-churn'
            Invoke-AlloyClientCheck 'equipment_gameplay_check' 'Installed equipment gameplay verified' @() '-unbound'
            Invoke-AlloyClientCheck 'equipment_pixels_check' 'Alloy equipment pixels verified'
            Invoke-AlloyClientCheck 'wardrobe_pixels_check' 'Alloy remote equipment arrival verified'
            Invoke-AlloyClientCheck 'pose_clock_check' 'Alloy pose clock verified'
            Invoke-AlloyClientCheck 'pose_pixels_check' 'Alloy pose pixels verified'
            Invoke-AlloyClientCheck 'nameplate_pixels_check' 'CX Wizard hook retired through c_dummy and unload'
            Invoke-AlloyClientCheck 'foot_inputs_check' 'Alloy foot placement verified'
            Invoke-AlloyClientCheck 'footfall_check' 'Alloy footfall contacts verified' @('--', '--stock-footstep-scene-bsp')
            Invoke-AlloyClientCheck 'footfall_gait_check' 'Alloy footfall contacts verified'
            Invoke-AlloyClientCheck 'playback_pixels_check' 'Alloy playback pixels verified'
            Invoke-AlloyClientCheck 'playback_pixels_check' 'Alloy playback pixels verified' @('--', '--stock-motion') '-stock'
            Invoke-AlloyClientCheck 'playback_late_check' 'Alloy late playback verified'
            Compare-PlaybackTraces
            Invoke-AlloyClientCheck 'playback_pixels_check' 'Alloy playback pixels verified' @('--', '--procedural', '--churn') '-churn'
            Invoke-AlloyClientCheck 'playback_pixels_check' 'Alloy playback pixels verified' @('--', '--procedural') '-active'
            Invoke-AlloyClientCheck 'playback_late_check' 'Alloy late playback verified' @('--', '--procedural') '-active'
            Compare-ProceduralPlayback
        }
    } finally {
        $env:NWNANALOG_WINDOW_AREAS = $oldAreas
        $env:NWNANALOG_CATALOG_TEST_INSTALL, $env:NWNANALOG_ALLOY_OFFSCREEN_CHECK = $oldInstall, $oldCheck
    }
}

# Preserve a human-readable test image. The interactive window presents its
# own Vulkan swapchain, with no CPU pixels in the display path.
Add-Type -AssemblyName System.Drawing
function Save-AlloyCheckImage([string]$name) {
    $pixels = [IO.File]::ReadAllBytes("$bin/host-data/$name.bgra")
    if ($pixels.Length -ne 640 * 360 * 4) { throw 'Invalid offscreen readback size.' }
    $pin = [Runtime.InteropServices.GCHandle]::Alloc($pixels, [Runtime.InteropServices.GCHandleType]::Pinned)
    try {
        $bitmap = [Drawing.Bitmap]::new(640, 360, 640 * 4, [Drawing.Imaging.PixelFormat]::Format32bppRgb, $pin.AddrOfPinnedObject())
        try { $bitmap.Save("$out/$name.png", [Drawing.Imaging.ImageFormat]::Png) }
        finally { $bitmap.Dispose() }
    } finally { $pin.Free() }
    Write-Host "Offscreen image saved to $out/$name.png"
}
Save-AlloyCheckImage 'world'
if ($TilePixels) {
    foreach ($stage in 'closed', 'opening_end', 'open', 'closing_mid', 'closed_again', 'rebound', 'removed-first', 'removed-eight', 'removed', 'removed-cut',
            'closed-sunoff', 'open-sunoff', 'light_on', 'light_off-first', 'light_off', 'light_relit', 'light_damage', 'light_die', 'light_removed') {
        Save-AlloyCheckImage "prop-$stage"
    }
    foreach ($stage in 'admission-0', 'admission-1', 'admission-2', 'admission-3', 'tile-initial', 'tile-shared', 'tile-cleared', 'tile-deleted', 'object-before', 'object-after', 'object-moved', 'object-retired', 'lod-0', 'lod-1', 'lod-2', 'windmill-before', 'windmill-after', 'window-day', 'window-night', 'tile-references') { Save-AlloyCheckImage $stage }
}

if ($ModelLifetime) {
    foreach ($stage in 'ramp', 'turn', 'turned', 'stairs') { Save-AlloyCheckImage "feet-$stage" }
    Save-AlloyCheckImage 'wswls'
    Save-AlloyCheckImage 'wspsc'
    foreach ($stage in 'walk-24', 'reverse-12', 'interrupt-12', 'run-30', 'strike-12', 'strike-24', 'strike-30', 'strike-36', 'recover-18', 'hidden-11', 'late-1', 'continued-18') {
        Save-AlloyCheckImage "playback-$stage"
        Save-AlloyCheckImage "playback-active-$stage"
    }
    foreach ($stage in 'initial','stationary','turning','turned','correction','corrected','teleport','scaled','recycled','stale','moved','transferred','targeted','removed','settled') {
        Save-AlloyCheckImage "pose-$stage"
    }
    foreach ($stage in 'shield', 'bow', 'dye', 'restored', 'outside', 'arrived') {
        Save-AlloyCheckImage "outfit-$stage"
    }
    foreach ($stage in '0', '20', '40', 'empty', 'crowd', 'skins-0', 'skins-20', 'skins-40') {
        Save-AlloyCheckImage "creature-$stage"
    }
}

if ($Show) { Invoke-AlloyHostCheck '--show' @($keyPath, $Model) }
if ($DeferredReferences) { Invoke-AlloyHostCheck '--check-gpu' }
