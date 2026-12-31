#Requires -Version 7.2
# Build the optional local profiler only. No dependencies are fetched or installed.
$ErrorActionPreference = 'Stop'
if (-not $IsWindows -or -not [Environment]::Is64BitProcess) { throw 'Use x64 PowerShell on Windows.' }
$root = [IO.Path]::GetFullPath((Join-Path $PSScriptRoot '../../../..'))
$tracy = Join-Path $root '.cache/stock-257-tracy-5193af31/sdk/public'
$out = Join-Path $root '.cache/alloy-host/work-tracy'

# Pin every C/C++ source and header by relative path and raw SHA-256. Ignore
# the unrelated precompiled Godot object present in the local SDK directory.
$files = [string[]](Get-ChildItem -LiteralPath $tracy -File -Recurse | Where-Object { $_.Extension -in '.cpp','.hpp','.h','.hmm' } | ForEach-Object { [IO.Path]::GetRelativePath($tracy, $_.FullName).Replace('\','/') })
[Array]::Sort($files, [StringComparer]::Ordinal)
$lines = foreach ($relative in $files) {
    "$relative $((Get-FileHash -LiteralPath (Join-Path $tracy $relative) -Algorithm SHA256).Hash)"
}
$digest = [Convert]::ToHexString([Security.Cryptography.SHA256]::HashData([Text.Encoding]::UTF8.GetBytes($lines -join "`n")))
if ($digest -ne '645263284B28971643F32A0BD222BEFD4FFDD8F2E3D16248F109BE5D15ABAD8A') {
    throw 'The NWNAnalog Tracy 0.13.0 SDK pin does not match.'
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
$flags = @('/DTRACY_ENABLE','/DTRACY_ON_DEMAND','/DTRACY_ONLY_LOCALHOST','/DTRACY_NO_BROADCAST',
           '/DTRACY_DELAYED_INIT','/DTRACY_MANUAL_LIFETIME','/DTRACY_NO_SYSTEM_TRACING',
           '/DTRACY_NO_CODE_TRANSFER','/DTRACY_NO_CRASH_HANDLER','/DTRACY_NO_FRAME_IMAGE',
           '/DTRACY_NO_SAMPLING','/DTRACY_NO_CONTEXT_SWITCH','/DTRACY_NO_CALLSTACK','/DNDEBUG')
$stage = Join-Path $out 'build'
New-Item -ItemType Directory -Force -Path $stage | Out-Null
$oldInclude, $oldLib = $env:INCLUDE, $env:LIB
Push-Location -LiteralPath $stage
try {
    $env:INCLUDE = @("$tools/include", "$($include.FullName)/ucrt", "$($include.FullName)/um", "$($include.FullName)/shared") -join ';'
    $env:LIB = @("$tools/lib/x64", "$sdk/Lib/$($include.Name)/ucrt/x64", "$sdk/Lib/$($include.Name)/um/x64") -join ';'
    & $compiler /nologo @flags /O2 /EHsc /std:c++17 /MD /LD /I $tracy "$PSScriptRoot/TracyBridge.cpp" "$tracy/TracyClient.cpp" /Fe:NwnWorkTracy.dll /link /INCREMENTAL:NO dbghelp.lib
    if ($LASTEXITCODE) { throw 'Optional NWNAnalog Tracy bridge build failed.' }
    Copy-Item -LiteralPath "$stage/NwnWorkTracy.dll" -Destination $out -Force
    Get-FileHash -LiteralPath "$out/NwnWorkTracy.dll"
} finally {
    $env:INCLUDE, $env:LIB = $oldInclude, $oldLib
    Pop-Location
}
