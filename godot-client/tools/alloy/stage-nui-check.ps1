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
# Keep the installed host, Rust runtime and extension together. The verifier
# also checks the source inputs and the standalone ABI before the copy.
$verify = Join-Path $root 'alloy-host/updates/client-build.ps1'
& $verify
$receipt = [IO.File]::ReadAllText((Join-Path $root '.cache/alloy-host/client-v0.18.6.json'))
$release = '.cache/alloy-host/bin/NWNAnalog.AlloyHost/release_win-x64'
$hostBin = Join-Path $stage $release
$inputs = ($receipt | ConvertFrom-Json -AsHashtable).Keys | Where-Object {
    $_.StartsWith("$release/") -or $_.StartsWith('godot-client/.cache/alloy/')
}
Copy-NuiInputs $root $stage $inputs
if ((& $verify -Stage $stage) -cne $receipt) { throw 'The private NUI client differs from the installed pair.' }

$runtime = '.cache/alloy-toolchain/dotnet'
$framework = 'shared/Microsoft.NETCore.App/10.0.16'
$dotnet = Join-Path $root $runtime
# An isolated build can supply the loose runtime from its verified host stage.
if ($env:DOTNET_ROOT) {
    $candidate = [IO.Path]::GetFullPath($env:DOTNET_ROOT)
    if ($candidate.StartsWith($root + '\', [StringComparison]::OrdinalIgnoreCase) -and
        $candidate.EndsWith('\.cache\host-session\.cache\alloy-toolchain\dotnet', [StringComparison]::OrdinalIgnoreCase)) {
        $sourceStage = [IO.Path]::GetFullPath((Join-Path $candidate '../../..'))
        if ((& $verify -Stage $sourceStage) -cne $receipt) { throw 'Mismatched NUI host stage.' }
        $dotnet = $candidate
    }
}
$privateDotnet = Join-Path $stage $runtime
Copy-NuiInputs $dotnet $privateDotnet @('host/fxr/10.0.16/hostfxr.dll')
$shared = Join-Path $dotnet $framework
$runtimeFiles = [IO.Directory]::GetFiles($shared, '*.dll') | ForEach-Object { [IO.Path]::GetFileName($_) }
Copy-NuiInputs $shared (Join-Path $privateDotnet $framework) (@($runtimeFiles) + @(
    'Microsoft.NETCore.App.deps.json','Microsoft.NETCore.App.runtimeconfig.json','.version','createdump.exe'
))

Copy-NuiInputs $project $client @(
    'project.godot','main.gd','main.tscn','default_bus_layout.tres',
    'native_live_world.gd','native_session_world.gd',
    'data/native_text_codepages.json','systems/native_data/client_feature_registry.json','systems/native_data/feedback_descriptors.json',
    '.godot/global_script_class_cache.cfg','.godot/extension_list.cfg',
    '.cache/native-resource-index/nwn-resource-index.dll','.cache/native-resource-index/build-manifest.json',
    '.cache/native-kernel/nwn-particle-kernel.dll','.cache/native-kernel/build-manifest.json',
    '.tools/native-core/Godot_alloy_ui_win64.exe','.tools/Godot_v4.7.2-stable_win64_console.exe',
    'tools/alloy/gui-runtime.json','tools/build-window-modes.ps1','native/window_modes.c'
)
foreach ($name in 'systems','native','tools','tests','scripts','data') {
    if ($name -eq 'tests' -and !(Test-Path -LiteralPath (Join-Path $project $name))) { continue }
    Copy-NuiScripts ([IO.DirectoryInfo]::new((Join-Path $project $name))) (Join-Path $client $name)
}
& (Join-Path $client 'tools/build-window-modes.ps1')

# Prepare the original UI inputs for both the host and extension checks.
$installation = if ($env:NWNANALOG_CATALOG_TEST_INSTALL) {
    [IO.Path]::GetFullPath($env:NWNANALOG_CATALOG_TEST_INSTALL)
} else { [IO.Path]::GetFullPath((Join-Path $root '../FullDecomp/NwnRootInstall')) }
$jui = Join-Path $root 'runtime-logs/local-multiplayer-server/override/godot_nui_jui.jui'
if ((Get-FileHash -LiteralPath $jui).Hash -cne '0681DDA6631D46B142C472B081FE9F5E8D3507193641694025521E4CD72595C8') {
    throw 'Expected the original GodotNui6 grandchild resource.'
}
$isolated = Join-Path $base 'isolated'
if (!(Test-Path -LiteralPath $isolated)) { [void](New-Item -ItemType Directory -Path $isolated) }
Assert-NuiSource ([IO.DirectoryInfo]::new($isolated))
$fixtures = Join-Path $isolated $Run
[void](New-Item -ItemType Directory -Path $fixtures)
$child = Join-Path $fixtures 'child.json'
& node "$root/alloy-host/nui/check-child.mjs" $child
if ($LASTEXITCODE) { throw 'Failed to read the original child window.' }
& node "$root/alloy-host/nui/check-session.mjs" (Join-Path $fixtures 'session.json')
if ($LASTEXITCODE) { throw 'Failed to decode the NUI session.' }
$key = Join-Path $installation 'data/nwn_base.key'
$oldDotnet = $env:DOTNET_ROOT
try {
    $env:DOTNET_ROOT = $privateDotnet
    & "$hostBin/NWNAnalog.AlloyHost.exe" --check-nui-inputs $jui $key $child
    if ($LASTEXITCODE) { throw 'Nuklear input lifetime check failed.' }
} finally { $env:DOTNET_ROOT = $oldDotnet }

# Check the same staged extension and native UI exports before going live.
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
    '--',$jui,$key,$child) { $check.ArgumentList.Add($arg) }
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
