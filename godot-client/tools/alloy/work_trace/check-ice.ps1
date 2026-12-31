#Requires -Version 7.2
# Reuse the private host-session produced by alloy-host/updates/check-host.ps1.
[CmdletBinding()]
param(
    [Parameter(Mandatory)][string]$BuildRoot,
    [Parameter(Mandatory)][string]$Install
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
foreach ($relative in $test,'tools/alloy/work_trace_host_check.gd','tools/alloy/program_texture_check.gd',
         'tools/alloy/live_world.gd','systems/visual_runtime.gd','systems/visual_world.gd',
         'systems/native_render/live_world.gd','systems/native_render/effect_world.gd') {
    $staged = [IO.File]::ReadAllText("$project/$relative").ReplaceLineEndings()
    $source = [IO.File]::ReadAllText("$root/godot-client/$relative").ReplaceLineEndings()
    if ($staged -cne $source) {
        throw "Outdated host-session script $relative. Restage the isolated project."
    }
}

$traces = foreach ($order in 'control','natural') {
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
    foreach ($key in 'APPDATA','LOCALAPPDATA','USERPROFILE') { $start.Environment[$key] = $profile }
    foreach ($arg in '--headless','--audio-driver','Dummy','--path',$project,'--no-header',
             '--log-file',"$profile/godot.log",'--script',"res://$test",'--','--skins') {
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
            $log -notmatch 'ICE shared pair verified' -or $log -notmatch 'CX actor texture ownership verified' -or
            $log -notmatch 'Installed actor pose gameplay verified') { throw "Check $profile/fixture.log" }
        $file = @(Get-ChildItem "$hostData/logs" -Filter "work-*-$($child.Id)-*.jsonl" |
            Where-Object { $_.Name -notin $before })
        if ($file.Count -ne 1) { throw "Expected one $order trial capture." }
        $file[0].FullName
    } finally { $child.Dispose() }
}
& py -3.12 -B "$PSScriptRoot/ice_lookup.py" @traces
if ($LASTEXITCODE) { throw 'Ice lookup validation failed.' }
