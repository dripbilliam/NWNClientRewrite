[CmdletBinding()]
param()
$ErrorActionPreference='Stop'
$project=[IO.Path]::GetFullPath((Join-Path $PSScriptRoot '..'))
$source=Join-Path $project 'native/windows_crash_reporting.cpp'
$directory=Join-Path $project '.tools/crash-reporting'
$vswhere=Join-Path ${env:ProgramFiles(x86)} 'Microsoft Visual Studio/Installer/vswhere.exe'
$vs=@(& $vswhere -all -prerelease -products '*' -property installationPath) | Where-Object {Test-Path -LiteralPath (Join-Path $_ 'VC/Auxiliary/Build/Microsoft.VCToolsVersion.default.txt')} | Select-Object -First 1
if(-not $vs){throw 'MSVC unavailable for the Windows crash reporting helper.'}
$version=(Get-Content -LiteralPath (Join-Path $vs 'VC/Auxiliary/Build/Microsoft.VCToolsVersion.default.txt') -Raw).Trim()
$tools=Join-Path $vs "VC/Tools/MSVC/$version"
$sdk=Join-Path ${env:ProgramFiles(x86)} 'Windows Kits/10'
$include=Get-ChildItem -LiteralPath (Join-Path $sdk 'Include') -Directory | Sort-Object Name -Descending | Where-Object {Test-Path -LiteralPath (Join-Path $_.FullName 'um/Windows.h')} | Select-Object -First 1
if(-not $include){throw 'Windows SDK unavailable.'}
New-Item -ItemType Directory -Path $directory -Force | Out-Null
$binary=Join-Path $directory 'windows-crash-reporting.node'
$savedInclude=$env:INCLUDE; $savedLib=$env:LIB
try{
 $env:INCLUDE=((Join-Path $tools 'include'),(Join-Path $include.FullName 'ucrt'),(Join-Path $include.FullName 'shared'),(Join-Path $include.FullName 'um')) -join ';'
 $env:LIB=((Join-Path $tools 'lib/x64'),(Join-Path $sdk "Lib/$($include.Name)/ucrt/x64"),(Join-Path $sdk "Lib/$($include.Name)/um/x64")) -join ';'
 & (Join-Path $tools 'bin/Hostx64/x64/cl.exe') /nologo /O2 /W4 /WX /MT /LD ("/Fo$directory/helper.obj") $source /link ("/OUT:$binary") ("/IMPLIB:$directory/helper.lib") *> (Join-Path $directory 'build.log')
 if($LASTEXITCODE -ne 0){throw 'Windows crash reporting helper build failed.'}
 @{version=1;sourceSha256=(Get-FileHash -LiteralPath $source).Hash.ToLowerInvariant();binarySha256=(Get-FileHash -LiteralPath $binary).Hash.ToLowerInvariant()} | ConvertTo-Json | Set-Content -LiteralPath (Join-Path $directory 'receipt.json') -Encoding utf8
}finally{$env:INCLUDE=$savedInclude;$env:LIB=$savedLib}
$binary
