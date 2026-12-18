param([switch]$CheckOnly)
$ErrorActionPreference = 'Stop'

$project = [IO.Path]::GetFullPath((Join-Path $PSScriptRoot '../..'))
$api = Join-Path $project '.tools/extension-api'
$cache = Join-Path $project '.cache/custom-renderer'
$binary = Join-Path $cache 'terrain-reader-v2.dll'
$manifest = Join-Path $cache 'terrain-reader-v2-build.json'

function Get-TerrainDigest([string]$Path) {
    (Get-FileHash -LiteralPath $Path -Algorithm SHA256).Hash.ToLowerInvariant()
}

$engineHash = Get-TerrainDigest (Join-Path $project '.tools/Godot_v4.7.2-stable_win64_console.exe')
if ($engineHash -ne 'c8f0a6bc45a19b33541501e57f6f7cd972ab18453743266339d495cbbe846643') {
    throw 'Terrain reader requires the pinned Godot executable.'
}
$sources = [ordered]@{}
foreach ($path in @(
    'tools/custom-renderer/terrain_reader.cpp',
    'tools/custom-renderer/custom_terrain.hpp',
    'tools/custom-renderer/custom_actor_packet.hpp',
    'tools/custom-renderer/custom_rd_batch.hpp',
    'tools/custom-renderer/terrain_reader.gdextension',
    'tools/custom-renderer/ensure-terrain-reader.ps1',
    '.tools/extension-api/gdextension_interface.h',
    '.tools/extension-api/extension_api.json'
)) {
    $sources[$path] = Get-TerrainDigest (Join-Path $project $path)
}
if ($sources['.tools/extension-api/gdextension_interface.h'] -ne '640b48188708ba0016f8d7ace9e0e1d3279a41fa1226c59ff3193b15538bd254' -or
    $sources['.tools/extension-api/extension_api.json'] -ne 'd0e4c08c03b165156dabe6bfb6a906baf0069189f62035341230a246c86d6986') {
    throw 'Terrain reader requires the pinned Godot 4.7.2 interface and API dump.'
}

if ((Test-Path -LiteralPath $binary -PathType Leaf) -and (Test-Path -LiteralPath $manifest -PathType Leaf)) {
    try {
        $saved = Get-Content -LiteralPath $manifest -Raw | ConvertFrom-Json -AsHashtable
        $ready = $saved.engineSha256 -eq $engineHash -and $saved.binarySha256 -eq (Get-TerrainDigest $binary)
        foreach ($path in $sources.Keys) {
            if ($saved.sources[$path] -ne $sources[$path]) { $ready = $false; break }
        }
        if ($ready) { return }
    } catch {
        Write-Verbose "Cannot verify terrain reader cache. $($_.Exception.Message)"
    }
}
if ($CheckOnly) { throw 'Terrain reader cache is missing or stale.' }

$abi = Get-Content -LiteralPath (Join-Path $api 'extension_api.json') -Raw | ConvertFrom-Json
if ($abi.header.version_full_name -ne 'Godot Engine v4.7.2.stable.official' -or $abi.header.precision -ne 'single') {
    throw 'Unsupported Godot ABI for terrain reader.'
}
$sizes = ($abi.builtin_class_sizes | Where-Object build_configuration -eq 'float_64').sizes
$required = @{
    Variant = 24; Array = 8; Dictionary = 8; StringName = 8; String = 8; PackedByteArray = 16
    PackedFloat32Array = 16; PackedInt64Array = 16; Basis = 36; Transform3D = 48; Quaternion = 16
    Vector3 = 12; AABB = 24; RID = 8; Callable = 16
}
foreach ($type in $required.Keys) {
    if (($sizes | Where-Object name -eq $type).size -ne $required[$type]) {
        throw "Terrain reader GDExtension ABI size mismatch for $type."
    }
}

$vswhere = Join-Path ${env:ProgramFiles(x86)} 'Microsoft Visual Studio/Installer/vswhere.exe'
$versionFile = 'VC/Auxiliary/Build/Microsoft.VCToolsVersion.default.txt'
$vs = @(& $vswhere -all -prerelease -products '*' -property installationPath) |
    Where-Object { Test-Path -LiteralPath (Join-Path $_ $versionFile) } | Select-Object -First 1
if (-not $vs) { throw 'MSVC unavailable.' }
$version = (Get-Content -LiteralPath (Join-Path $vs $versionFile) -Raw).Trim()
$tools = Join-Path $vs "VC/Tools/MSVC/$version"
$compiler = Join-Path $tools 'bin/Hostx64/x64/cl.exe'
$sdk = Join-Path ${env:ProgramFiles(x86)} 'Windows Kits/10'
$include = Get-ChildItem -LiteralPath (Join-Path $sdk 'Include') -Directory | Sort-Object Name -Descending |
    Where-Object { Test-Path -LiteralPath (Join-Path $_.FullName 'um/Windows.h') } | Select-Object -First 1
if (-not $include) { throw 'Windows SDK unavailable.' }

$flags = @('/O2', '/fp:strict', '/EHsc', '/W4', '/WX', '/std:c++17', '/MD', '/LD')
$source = Join-Path $PSScriptRoot 'terrain_reader.cpp'
$stage = Join-Path $cache ('stage-' + [guid]::NewGuid().ToString('N'))
$oldInclude, $oldLib = $env:INCLUDE, $env:LIB
New-Item -ItemType Directory -Path $stage -Force | Out-Null
Push-Location -LiteralPath $stage
try {
    $env:INCLUDE = @((Join-Path $tools 'include'), (Join-Path $include.FullName 'ucrt'),
        (Join-Path $include.FullName 'shared'), (Join-Path $include.FullName 'um')) -join ';'
    $env:LIB = @((Join-Path $tools 'lib/x64'), (Join-Path $sdk "Lib/$($include.Name)/ucrt/x64"),
        (Join-Path $sdk "Lib/$($include.Name)/um/x64")) -join ';'
    & $compiler /nologo @flags /I $api $source /Fe:terrain-reader.dll /link /INCREMENTAL:NO
    if ($LASTEXITCODE -ne 0) { throw 'Terrain reader compilation failed.' }
    foreach ($path in $sources.Keys) {
        if ((Get-TerrainDigest (Join-Path $project $path)) -ne $sources[$path]) {
            throw "Terrain reader input changed during build. $path"
        }
    }
    $stagedBinary = Join-Path $stage 'terrain-reader.dll'
    $stagedManifest = Join-Path $stage 'terrain-reader-build.json'
    @{
        compiler = $version; sdk = $include.Name; flags = $flags -join ' '; sources = $sources
        api = $abi.header; engineSha256 = $engineHash; binarySha256 = Get-TerrainDigest $stagedBinary
    } | ConvertTo-Json -Depth 5 | Set-Content -LiteralPath $stagedManifest -Encoding utf8
    Copy-Item -LiteralPath $stagedBinary -Destination $binary -Force
    Copy-Item -LiteralPath $stagedManifest -Destination $manifest -Force
} finally {
    $env:INCLUDE, $env:LIB = $oldInclude, $oldLib
    Pop-Location
    Get-ChildItem -LiteralPath $stage -File | Remove-Item -Force
    Remove-Item -LiteralPath $stage
}
Write-Output 'Terrain reader build complete.'
