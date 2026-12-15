[CmdletBinding()]
param([Parameter(Mandatory)][ValidatePattern('^[a-z0-9-]+$')][string]$Stage)
$ErrorActionPreference = 'Stop'
$project = [IO.Path]::GetFullPath((Join-Path $PSScriptRoot '..'))
$output = Join-Path $project ".cache/crash-symbol-builds/$Stage"
if (Test-Path -LiteralPath $output) { throw 'Use a new stage to preserve prior build evidence.' }
$vswhere = Join-Path ${env:ProgramFiles(x86)} 'Microsoft Visual Studio/Installer/vswhere.exe'
$vs = @(& $vswhere -all -prerelease -products '*' -property installationPath) | Where-Object { Test-Path -LiteralPath (Join-Path $_ 'VC/Auxiliary/Build/Microsoft.VCToolsVersion.default.txt') } | Select-Object -First 1
if (-not $vs) { throw 'MSVC unavailable' }
$version = (Get-Content -LiteralPath (Join-Path $vs 'VC/Auxiliary/Build/Microsoft.VCToolsVersion.default.txt') -Raw).Trim()
$tools = Join-Path $vs "VC/Tools/MSVC/$version"
$compiler = Join-Path $tools 'bin/Hostx64/x64/cl.exe'
$sdk = Join-Path ${env:ProgramFiles(x86)} 'Windows Kits/10'
$include = Get-ChildItem -LiteralPath (Join-Path $sdk 'Include') -Directory | Sort-Object Name -Descending | Where-Object { Test-Path -LiteralPath (Join-Path $_.FullName 'um/Windows.h') } | Select-Object -First 1
if (-not $include) { throw 'Windows SDK unavailable' }
$savedInclude = $env:INCLUDE; $savedLib = $env:LIB
New-Item -ItemType Directory -Path $output -Force | Out-Null
$binary = Join-Path $output 'nwn-particle-kernel.dll'
$symbols = Join-Path $output 'nwn-particle-kernel.pdb'
$source = Join-Path $project 'native/particle_kernel.cpp'
$arguments = @('/nologo','/O2','/fp:strict','/EHsc','/W4','/WX','/std:c++17','/MD','/LD','/Zi',('/Fd'+(Join-Path $output 'compiler.pdb')),('/I'+(Join-Path $project '.tools/extension-api')),('/Fo'+(Join-Path $output 'kernel.obj')),('/Fe'+$binary),$source,'/link','/DEBUG:FULL','/INCREMENTAL:NO',('/PDB:'+$symbols),('/IMPLIB:'+(Join-Path $output 'kernel.lib')))
$receipt = @{version=1; success=$false; compiler=$compiler; arguments=$arguments; sourceSha256=(Get-FileHash -LiteralPath $source).Hash.ToLowerInvariant()}
try {
    $env:INCLUDE = ((Join-Path $tools 'include'),(Join-Path $include.FullName 'ucrt'),(Join-Path $include.FullName 'shared'),(Join-Path $include.FullName 'um')) -join ';'
    $env:LIB = ((Join-Path $tools 'lib/x64'),(Join-Path $sdk "Lib/$($include.Name)/ucrt/x64"),(Join-Path $sdk "Lib/$($include.Name)/um/x64")) -join ';'
    & $compiler @arguments *> (Join-Path $output 'build.log')
    if ($LASTEXITCODE -ne 0) { throw "Native symbol build failed. See $output/build.log" }
    if ((Get-FileHash -LiteralPath $source).Hash.ToLowerInvariant() -ne $receipt.sourceSha256) { throw 'Source changed during build.' }
    $receipt.symbolArchive = & (Join-Path $PSScriptRoot 'save-native-crash-symbols.ps1') -Binary $binary -Symbols $symbols
    $receipt.success = $true
} finally {
    $env:INCLUDE = $savedInclude; $env:LIB = $savedLib
    $receipt | ConvertTo-Json -Depth 6 | Set-Content -LiteralPath (Join-Path $output 'receipt.json') -Encoding utf8
}
# This produces a new build. Its PDB cannot symbolize the currently installed DLL.
# Promotion still requires the ordinary native bundle validation.
$receipt | ConvertTo-Json -Depth 6
