#Requires -Version 7.2
# Reuse the private host-session produced by alloy-host/updates/check-host.ps1.
[CmdletBinding()]
param(
    [Parameter(Mandatory)][string]$BuildRoot,
    [Parameter(Mandatory)][string]$Install,
    # Include the effect and lighting trials when given the exported DensePerf headers.
    [string]$WindowAreas,
    [switch]$NativeMotion
)
$ErrorActionPreference = 'Stop'
$root = (Resolve-Path "$PSScriptRoot/../../../..").Path
$run = (Resolve-Path "$BuildRoot/.cache/host-session").Path
$game = (Resolve-Path $Install).Path
$project = "$run/godot-client"
$hostData = "$run/.cache/alloy-host/bin/NWNAnalog.AlloyHost/release_win-x64/host-data"
$test = 'tools/alloy/ice_lookup_check.gd'
if ($run -eq $root -or !(Test-Path "$game/data/nwn_base.key") -or !(Test-Path "$run/work_trace_host_check.txt")) {
    throw 'Use a completed, isolated v0.18.6 host check and an installed NWN game.'
}
$receipt = [IO.File]::ReadAllText("$root/.cache/alloy-host/client-v0.18.6.json")
if ((& "$root/alloy-host/updates/client-build.ps1" -Stage $run) -cne $receipt) {
    throw 'The isolated host must match the installed, verified build.'
}
$runtime = Get-Content "$root/godot-client/tools/alloy/gui-runtime.json" -Raw | ConvertFrom-Json
$godot = Join-Path "$root/godot-client" $runtime.relative
if ((Get-FileHash -LiteralPath $godot).Hash -ne $runtime.sha256) { throw 'Unexpected Godot runtime.' }
$cases = @('control','natural')
$scripts = @($test,'tools/alloy/work_trace_host_check.gd','tools/alloy/program_texture_check.gd',
         'tools/alloy/live_world.gd','systems/visual_runtime.gd','systems/visual_world.gd','systems/world_audio.gd',
         'systems/native_render/live_world.gd','systems/native_render/effect_world.gd',
         'systems/native_render/effect_model.gd','systems/native_render/placeable_lights.gd')
if ($WindowAreas) {
    $areas = (Resolve-Path -LiteralPath $WindowAreas).Path
    $cases += 'publication_count_check','light_publication_check','crowd_count_check','position_count_check','idle_playback_check'
    $scripts += 'tools/alloy/position_count_check.gd','tools/alloy/effect_position_check.gd','tools/alloy/idle_playback_check.gd'
    $scripts += 'tools/alloy/crowd_count_check.gd','tools/alloy/effect_owner_count_check.gd'
    $scripts += 'tools/alloy/effect_part_count_check.gd','tools/alloy/alpha_owner_count_check.gd'
    $scripts += 'systems/native_data/visual_definition.gd','systems/native_render/actor_instance.gd'
    $scripts += 'systems/native_render/actor_alpha/actor-alpha-owner.gd','systems/native_render/effect_audio.gd'
    $scripts += 'tools/alloy/publication_count_check.gd','tools/alloy/light_publication_check.gd','tools/alloy/blind_lights_check.gd'
    $scripts += 'tools/alloy/retained_duration_check.gd','tools/alloy/bound_alpha_check.gd'
    $scripts += 'systems/visual_clock.gd','systems/visual_phases.gd'
    $scripts += 'systems/model_rigs.gd','systems/native_render/projectile_world.gd'
    $scripts += 'systems/combat_animation.gd','systems/native_data/stock_gait_presentation.gd'
    $scripts += 'systems/native_render/combat_presentation.gd','systems/native_render/creature_look_targets.gd'
    $scripts += 'systems/native_render/live_world_support.gd','systems/native_render/live_world_quiescent_candidate.gd'
    $scripts += 'systems/native_render/live_world_pending_appearances.gd','systems/native_render/perception_visuals.gd'
    $scripts += 'tools/alloy/motion_floor_check.gd','systems/network_motion.gd','systems/native_render/native_client_support_scene.gd'
    $scripts += 'systems/native_render/native_client_support_scene_box.gd','systems/native_render/native_client_support_scene_parts.gd'
}
foreach ($relative in $scripts) {
    $staged = [IO.File]::ReadAllText("$project/$relative").ReplaceLineEndings()
    $source = [IO.File]::ReadAllText("$root/godot-client/$relative").ReplaceLineEndings()
    if ($staged -cne $source) {
        throw "Outdated host-session script $relative. Restage the isolated project."
    }
}

$traces = foreach ($order in $cases) {
    $script = $test
    $marker = 'ICE shared pair verified'
    $owner = 'CX actor texture ownership verified'
    if ($order -eq 'publication_count_check') {
        $script = "tools/alloy/$order.gd"
        $marker = 'Publication counts verified'
    } elseif ($order -eq 'crowd_count_check') {
        $script = "tools/alloy/$order.gd"
        $marker = 'Crowd counts verified'
    } elseif ($order -eq 'position_count_check') {
        $script = "tools/alloy/$order.gd"
        $marker = 'Voice position counts verified'
    } elseif ($order -eq 'idle_playback_check') {
        $script = "tools/alloy/$order.gd"
        $marker = 'Idle controls verified'
    } elseif ($order -eq 'light_publication_check') {
        $script = "tools/alloy/$order.gd"
        $marker = 'Light publication counts verified'
        $owner = 'Alloy installed blackout ownership verified'
    }
    $id = [guid]::NewGuid().ToString('N')
    $profile = "$hostData/profile-checks/$id"
    [void][IO.Directory]::CreateDirectory($profile)
    [IO.File]::WriteAllText("$profile/cx.cfg", "worktrace.mode=1`n")
    $start = [Diagnostics.ProcessStartInfo]::new($godot)
    $start.UseShellExecute = $false
    $start.CreateNoWindow = $true
    $start.RedirectStandardOutput = $start.RedirectStandardError = $true
    $start.Environment['NWNANALOG_ALLOY_FUNCTIONAL_CHECK'] = '1'
    $start.Environment['NWNANALOG_ALLOY_OFFSCREEN_CHECK'] = '1'
    $start.Environment['NWNANALOG_ALLOY_OFFSCREEN_PROFILE_ID'] = $id
    $start.Environment['NWNANALOG_CATALOG_TEST_INSTALL'] = $game
    $start.Environment['NWNANALOG_WORK_TRACY'] = '0'
    if ($order -eq 'light_publication_check') { $start.Environment['NWNANALOG_WINDOW_AREAS'] = $areas }
    foreach ($key in 'APPDATA','LOCALAPPDATA','USERPROFILE') { $start.Environment[$key] = $profile }
    foreach ($arg in '--headless','--audio-driver','Dummy','--path',$project,'--no-header',
             '--log-file',"$profile/godot.log",'--script',"res://$script",'--','--skins') {
        $start.ArgumentList.Add($arg)
    }
    if ($order -eq 'natural') { $start.ArgumentList.Add('--natural-first') }
    $before = @(Get-ChildItem "$hostData/logs" -Filter 'work-*.jsonl' -Name)
    $child = [Diagnostics.Process]::Start($start)
    try {
        $stdout = $child.StandardOutput.ReadToEndAsync()
        $stderr = $child.StandardError.ReadToEndAsync()
        if (!$child.WaitForExit(120000)) { $child.Kill(); throw "Timeout in the $order trial." }
        $log = $stdout.Result + $stderr.Result
        [IO.File]::WriteAllText("$profile/fixture.log", $log)
        if ($child.ExitCode -or $log -match 'SCRIPT ERROR:|ERROR:|Unhandled exception' -or
            $log -notmatch $marker -or $log -notmatch $owner -or
            $log -notmatch 'Installed actor pose gameplay verified') { throw "Check $profile/fixture.log" }
        $file = @(Get-ChildItem "$hostData/logs" -Filter "work-*-$($child.Id)-*.jsonl" |
            Where-Object { $_.Name -notin $before })
        if ($file.Count -ne 1) { throw "Expected one $order trial capture." }
        $file[0].FullName
    } finally { $child.Dispose() }
}
& py -3.12 -B "$PSScriptRoot/ice_lookup.py" $traces[0] $traces[1]
if ($LASTEXITCODE) { throw 'Ice lookup validation failed.' }
if ($WindowAreas) {
    $mode = @()
    if ($NativeMotion) { $mode += '--native-motion' }
    & py -3.12 -B "$PSScriptRoot/publication_counts.py" $traces[2] $traces[3] $traces[4] $traces[5] @mode
    if ($LASTEXITCODE) { throw 'Effect or lighting count validation failed.' }
}
