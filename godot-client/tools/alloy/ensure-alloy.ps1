#Requires -Version 7.2
# The native extension depends on the SDK headers, not a managed rebuild.
param([switch]$CheckOnly, [string]$StandaloneOutput)
$ErrorActionPreference = 'Stop'
if (-not $IsWindows -or -not [Environment]::Is64BitProcess) { throw 'Use x64 PowerShell on Windows.' }
$project = [IO.Path]::GetFullPath((Join-Path $PSScriptRoot '../..'))
$dotnet = Join-Path (Split-Path $project -Parent) '.cache/alloy-toolchain/dotnet'
$headers = Join-Path $dotnet 'packs/Microsoft.NETCore.App.Host.win-x64/10.0.16/runtimes/win-x64/native'
$api = Join-Path $project '.tools/extension-api'
$cache = if ($StandaloneOutput) { [IO.Path]::GetFullPath($StandaloneOutput) } else { Join-Path $project '.cache/alloy' }
$defines = @(if ($StandaloneOutput) { '/DNWNANALOG_STANDALONE' })
$binary = Join-Path $cache 'alloy.dll'
$manifest = Join-Path $cache 'alloy-build.json'
function Get-AlloyDigest([string]$Path) { (Get-FileHash -LiteralPath $Path -Algorithm SHA256).Hash }

$gui = Get-Content -LiteralPath (Join-Path $PSScriptRoot 'gui-runtime.json') -Raw | ConvertFrom-Json
$guiPath = Join-Path $project $gui.relative
if (!(Test-Path -LiteralPath $guiPath -PathType Leaf) -and !$CheckOnly) {
    & "$project/.cache/core-e-atlas-tools/python/python.exe" -B "$PSScriptRoot/build_gui_runtime.py"
    if ($LASTEXITCODE) { throw 'The native client could not be linked with stb_truetype.' }
}
$pins = [ordered]@{
    $guiPath = $gui.sha256
    "$project/.tools/Godot_v4.7.2-stable_win64_console.exe" = 'C8F0A6BC45A19B33541501E57F6F7CD972AB18453743266339D495CBBE846643'
    "$api/gdextension_interface.h" = '640B48188708BA0016F8D7ACE9E0E1D3279A41FA1226C59FF3193B15538BD254'
    "$headers/coreclr_delegates.h" = 'F1BE3DD52842835B1F824E28A070B9A9626ECD73B1572A1EF772AC07088E8775'
    "$headers/hostfxr.h" = 'F365479A3B54703E288054DF05943A215B8A005D145885E8B0508D1EF596AFC7'
    "$dotnet/host/fxr/10.0.16/hostfxr.dll" = 'A9079F418D751CEB5242DA26C18EEBC902CF7D6A5F736CCCAAD0DA050FD9AB12'
}
foreach ($path in $pins.Keys) {
    if (-not (Test-Path -LiteralPath $path -PathType Leaf) -or (Get-AlloyDigest $path) -ne $pins[$path]) {
        throw "Missing or incorrect pinned Alloy dependency $path"
    }
}
$sources = [ordered]@{}
foreach ($file in 'alloy.cpp', 'texture_file.bridge.inl', 'model_catalog.bridge.inl', 'ui_audio.bridge.inl', 'alloy.gdextension', 'ensure-alloy.ps1') {
    $sources[$file] = Get-AlloyDigest (Join-Path $PSScriptRoot $file)
}
if ((Test-Path -LiteralPath $binary) -and (Test-Path -LiteralPath $manifest)) {
    try {
        $saved = Get-Content -LiteralPath $manifest -Raw | ConvertFrom-Json -AsHashtable
        $ready = $saved.standalone -eq [bool]$StandaloneOutput -and $saved.binarySha256 -eq (Get-AlloyDigest $binary)
        foreach ($file in $sources.Keys) {
            if ($saved.sources[$file] -ne $sources[$file]) { $ready = $false }
        }
        if ($ready) { return }
    } catch { Write-Verbose "Alloy extension cache validation failed. $_" }
}
if ($CheckOnly) { throw 'Alloy extension is missing or stale.' }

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


$stage = Join-Path $cache 'build'
New-Item -ItemType Directory -Force -Path $stage | Out-Null
$oldInclude, $oldLib = $env:INCLUDE, $env:LIB
Push-Location -LiteralPath $stage
try {
    $env:INCLUDE = @("$tools/include", "$($include.FullName)/ucrt", "$($include.FullName)/um", "$($include.FullName)/shared") -join ';'
    $env:LIB = @("$tools/lib/x64", "$sdk/Lib/$($include.Name)/ucrt/x64", "$sdk/Lib/$($include.Name)/um/x64") -join ';'
    & $compiler /nologo @defines /O2 /EHsc /W4 /WX /std:c++17 /MD /LD /I $api /I $headers "$PSScriptRoot/alloy.cpp" /Fe:alloy.dll /link /INCREMENTAL:NO
    if ($LASTEXITCODE) { throw 'Alloy extension build failed.' }
    foreach ($file in $sources.Keys) {
        if ($sources[$file] -ne (Get-AlloyDigest (Join-Path $PSScriptRoot $file))) { throw "Changed while building $file" }
    }
    Copy-Item -LiteralPath "$stage/alloy.dll" -Destination $binary -Force
    @{ standalone = [bool]$StandaloneOutput; compiler = $version; sdk = $include.Name; sources = $sources; binarySha256 = Get-AlloyDigest $binary } |
        ConvertTo-Json -Depth 4 | Set-Content -LiteralPath $manifest -Encoding utf8
} finally {
    $env:INCLUDE, $env:LIB = $oldInclude, $oldLib
    Pop-Location
}
