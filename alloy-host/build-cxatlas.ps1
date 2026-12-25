#Requires -Version 7.2
param([string]$BuildRoot)
# Build CX's vendored single-threaded xatlas with the Windows x64 static CRT.
$ErrorActionPreference = 'Stop'
if (-not $IsWindows -or -not [Environment]::Is64BitProcess) { throw 'Use x64 PowerShell on Windows.' }
$root = Split-Path -Parent $PSScriptRoot
if (!$BuildRoot) { $BuildRoot = $root }
$BuildRoot = (Resolve-Path -LiteralPath $BuildRoot).Path
$src = Join-Path $BuildRoot 'references/cx/native'
$native = Join-Path $BuildRoot '.cache/alloy-host/native'
$obj = Join-Path $native 'cxatlas-obj'
New-Item -ItemType Directory -Force -Path $obj | Out-Null

$symbols = @('cx_chart', 'cx_chart_free')
$exports = $symbols | ForEach-Object { "/EXPORT:$_" }
$vswhere = "${env:ProgramFiles(x86)}/Microsoft Visual Studio/Installer/vswhere.exe"
$vs = & $vswhere -all -products '*' -property installationPath | Where-Object { Test-Path -LiteralPath "$_/VC/Tools/MSVC" } | Select-Object -First 1
if (-not $vs) { throw 'Install the MSVC C++ build tools and Windows SDK.' }
$saved = [Environment]::GetEnvironmentVariables()
Push-Location $obj
try {
    & "$vs/Common7/Tools/Launch-VsDevShell.ps1" -Arch amd64 -HostArch amd64 -SkipAutomaticLocation
    $env:TMP = $obj
    $env:TEMP = $obj
    # Preserve the flags from references/cx/build-win.sh and export the two C entry points for managed P/Invoke.
    cl.exe /nologo /std:c++14 /O2 /MT /GS- /EHs-c- /GR- /DNDEBUG /DXA_MULTITHREADED=0 /LD "$src/xatlas/xatlas.cpp" "$src/cxatlas.cpp" /link /OUT:cxatlas.dll @exports
    if ($LASTEXITCODE -ne 0) { throw 'Could not build cxatlas.dll' }
    $imports = dumpbin.exe /nologo /dependents cxatlas.dll
    if ($LASTEXITCODE -ne 0) { throw 'Could not inspect cxatlas.dll dependencies' }
    $crt = $imports -match '^\s*(?:ucrtbase|msvcp|msvcr|vcruntime|concrt|api-ms-win-crt-).*\.dll\s*$'
    if ($crt) { throw "Unexpected dynamic CRT dependency in cxatlas.dll $crt" }
} finally {
    Pop-Location
    foreach ($key in [Environment]::GetEnvironmentVariables().Keys) {
        [Environment]::SetEnvironmentVariable($key, ($saved[$key] ?? [NullString]::Value))
    }
}

$lib = [System.Runtime.InteropServices.NativeLibrary]::Load("$obj/cxatlas.dll")
try {
    foreach ($symbol in $symbols) { [void][System.Runtime.InteropServices.NativeLibrary]::GetExport($lib, $symbol) }
} finally { [System.Runtime.InteropServices.NativeLibrary]::Free($lib) }
Copy-Item -Force -LiteralPath "$obj/cxatlas.dll" -Destination "$native/cxatlas.dll"
Write-Host "Verified $($symbols.Count) xatlas exports and static CRT in $native/cxatlas.dll"
