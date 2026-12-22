#Requires -Version 7.2
# Isolated GodotNui6 visit. The extension resolves hostfxr and the managed
# assembly relative to its own DLL, so preserve the repository layout here.
param([Parameter(Mandatory)][string]$Run)
$ErrorActionPreference = 'Stop'
$project = [IO.Path]::GetFullPath((Join-Path $PSScriptRoot '../..'))
$root = Split-Path $project -Parent
if (!$IsWindows -or ![Environment]::Is64BitProcess -or
    $Run -cnotmatch '^alloy-join-functional-gui39[a-z0-9-]{1,48}$' -or
    $env:NWNANALOG_ALLOY_NUI_CHECK -cne '1' -or
    $env:NWNANALOG_ALLOY_SELF_PROFILE -ne (Join-Path $root ".cache/alloy-host/trial-profiles/$Run")) {
    throw 'Use the isolated ServerNui launcher with a fresh trial profile.'
}

# Only copy regular build inputs and resources. Never traverse a linked tree
# or reuse a stage, including one left behind by a failed build.
function Assert-NuiSource([IO.FileSystemInfo]$Item) {
    if (!$Item.Exists -or ($Item.Attributes -band [IO.FileAttributes]::ReparsePoint)) {
        throw "Missing or linked NUI trial input: $($Item.FullName)"
    }
}
function Copy-NuiFile([IO.FileInfo]$File, [string]$Destination) {
    Assert-NuiSource $File
    [void][IO.Directory]::CreateDirectory([IO.Path]::GetDirectoryName($Destination))
    [IO.File]::Copy($File.FullName, $Destination, $false)
}
function Copy-NuiInputs([string]$Source, [string]$Destination, [string[]]$Names) {
    foreach ($name in $Names) {
        $file = [IO.FileInfo]::new((Join-Path $Source $name))
        for ($dir = $file.Directory; $dir.FullName -ne $root; $dir = $dir.Parent) {
            Assert-NuiSource $dir
        }
        Copy-NuiFile $file (Join-Path $Destination $name)
    }
}
function Copy-NuiScripts([IO.DirectoryInfo]$Directory, [string]$Destination) {
    Assert-NuiSource $Directory
    foreach ($entry in $Directory.EnumerateFileSystemInfos()) {
        if ($entry.Name.StartsWith('.')) { continue }
        if ($entry -is [IO.DirectoryInfo]) {
            if ($entry.Name -in 'backups','logs','reports','settings','runtime-logs','node_modules') { continue }
            Copy-NuiScripts $entry (Join-Path $Destination $entry.Name)
        } elseif ($entry.Extension -in '.gd','.gdextension','.tscn','.tres','.gdshader','.gdshaderinc') {
            Copy-NuiFile $entry (Join-Path $Destination $entry.Name)
        }
    }
}

$base = $root
foreach ($part in '.cache','alloy-host','nui56') {
    $base = Join-Path $base $part
    if (!(Test-Path -LiteralPath $base)) { [void](New-Item -ItemType Directory -Path $base) }
    Assert-NuiSource ([IO.DirectoryInfo]::new($base))
}
$stage = Join-Path $base $Run
[void](New-Item -ItemType Directory -Path $stage)
$client = Join-Path $stage 'godot-client'
& (Join-Path $project 'tools/ensure-particle-kernel.ps1') -CheckOnly
& (Join-Path $project 'tools/ensure-resource-index.ps1') -CheckOnly
& (Join-Path $root 'alloy-host/build.ps1') -CheckNuiInputs

# The isolated input check can generate logs and shader caches beside the
# host. Copy only the release binaries and their runtime manifests.
$bin = 'bin/NWNAnalog.AlloyHost/release_win-x64'
$built = Join-Path $base "isolated/$bin"
$hostBin = Join-Path $stage ".cache/alloy-host/$bin"
$libraries = [IO.Directory]::GetFiles($built, '*.dll') | ForEach-Object { [IO.Path]::GetFileName($_) }
Copy-NuiInputs $built $hostBin (@($libraries) + @(
    'NWNAnalog.AlloyHost.runtimeconfig.json','NWNAnalog.AlloyHost.deps.json','NWNAnalog.AlloyHost.exe'
))
foreach ($name in 'NWNAnalog.AlloyHost.dll','cxrs.dll','nwnnui.dll') {
    if ($name -notin $libraries) { throw "Missing isolated NUI host library: $name" }
}
$runtime = '.cache/alloy-toolchain/dotnet'
$framework = 'shared/Microsoft.NETCore.App/10.0.16'
$headers = 'packs/Microsoft.NETCore.App.Host.win-x64/10.0.16/runtimes/win-x64/native'
$dotnet = Join-Path $root $runtime
$privateDotnet = Join-Path $stage $runtime
Copy-NuiInputs $dotnet $privateDotnet @(
    'host/fxr/10.0.16/hostfxr.dll', "$headers/hostfxr.h", "$headers/coreclr_delegates.h"
)
$shared = Join-Path $dotnet $framework
$runtimeFiles = [IO.Directory]::GetFiles($shared, '*.dll') | ForEach-Object { [IO.Path]::GetFileName($_) }
Copy-NuiInputs $shared (Join-Path $privateDotnet $framework) (@($runtimeFiles) + @(
    'Microsoft.NETCore.App.deps.json','Microsoft.NETCore.App.runtimeconfig.json','.version','createdump.exe'
))

Copy-NuiInputs $project $client @(
    'project.godot','main.gd','main.tscn','default_bus_layout.tres',
    'native_area_view.gd','native_capture_world.gd','native_live_world.gd','native_model_view.gd','native_session_world.gd',
    'data/native_text_codepages.json','systems/native_data/client_feature_registry.json','systems/native_data/feedback_descriptors.json',
    '.godot/global_script_class_cache.cfg','.godot/extension_list.cfg',
    '.cache/native-resource-index/nwn-resource-index.dll','.cache/native-resource-index/build-manifest.json',
    '.cache/native-kernel/nwn-particle-kernel.dll','.cache/native-kernel/build-manifest.json',
    '.tools/native-core/Godot_alloy_ui_win64.exe','.tools/Godot_v4.7.2-stable_win64_console.exe',
    '.tools/extension-api/gdextension_interface.h','tools/alloy/gui-runtime.json',
    'tools/alloy/ensure-alloy.ps1','tools/alloy/alloy.cpp','tools/build-window-modes.ps1','native/window_modes.c'
)
foreach ($name in 'systems','native','tools','tests','scripts','data') {
    Copy-NuiScripts ([IO.DirectoryInfo]::new((Join-Path $project $name))) (Join-Path $client $name)
}
# Both builders use their own script location. Their output stays private,
# and the normal Alloy builder verifies the GUI, ABI headers and hostfxr.
& (Join-Path $client 'tools/build-window-modes.ps1')
& (Join-Path $client 'tools/alloy/ensure-alloy.ps1')

# Check the same staged extension and native UI exports before going live.
# This also gives the new profile's host a populated, private shader cache.
$installation = [IO.Path]::GetFullPath((Join-Path $root '../FullDecomp/NwnRootInstall'))
$jui = Join-Path $root 'runtime-logs/local-multiplayer-server/override/godot_nui_jui.jui'
$child = Join-Path $base 'isolated/child.json'
$log = Join-Path $stage 'module.log'
$read = @"
import {pathToFileURL} from 'node:url';
import {readFileSync} from 'node:fs';
const {parseTalkTable} = await import(pathToFileURL(process.argv[2]));
const label = parseTalkTable(readFileSync(process.argv[3])).get(42);
if (!label) throw Error('Missing installed TLK label');
process.stdout.write(label);
"@
$label = $read | node --input-type=module - (Join-Path $root 'src/talk_table.js') (Join-Path $installation 'lang/en/data/dialog.tlk')
if ($LASTEXITCODE -or !$label) { throw 'Missing NUI test label.' }
$check = [Diagnostics.ProcessStartInfo]::new()
$check.UseShellExecute = $false
$check.CreateNoWindow = $true
$check.FileName = Join-Path $client '.tools/native-core/Godot_alloy_ui_win64.exe'
foreach ($arg in '--headless','--path',$client,'--log-file',$log,'--script','res://tools/alloy/nui_module_check.gd',
    '--',$jui,(Join-Path $installation 'data/nwn_base.key'),$child) { $check.ArgumentList.Add($arg) }
$check.Environment['NWNANALOG_ALLOY_OFFSCREEN_CHECK'] = '1'
$check.Environment['NWNANALOG_NUI_TLK_42'] = $label
$check.Environment['NWN_ENTITY_API_REST'] = '0'
$check.Environment['DOTNET_ROOT'] = $privateDotnet
$childProcess = [Diagnostics.Process]::Start($check)
try {
    if (!$childProcess.WaitForExit(140000) -or $childProcess.ExitCode -ne 0 -or
        !(Select-String -LiteralPath $log -SimpleMatch -Pattern 'Server NUI module inputs and native release verified' -Quiet) -or
        (Select-String -LiteralPath $log -Pattern 'SCRIPT ERROR|^ERROR:' -Quiet)) {
        throw 'The private native UI module check failed.'
    }
} finally { $childProcess.Dispose() }
