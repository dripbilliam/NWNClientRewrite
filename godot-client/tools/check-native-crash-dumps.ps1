# Deliberately crashes only an isolated, newly compiled probe, never a game client.
[CmdletBinding()]
param()
$ErrorActionPreference = 'Stop'
$project = [IO.Path]::GetFullPath((Join-Path $PSScriptRoot '..'))
$name = 'Godot_native_core_e_atlas_win64.exe'
$policy = Get-ItemProperty -LiteralPath ('HKLM:\SOFTWARE\Microsoft\Windows\Windows Error Reporting\LocalDumps\'+$name)
if ($policy.DumpType -ne 2) { throw 'Enable the full-dump policy first.' }
$stage = Join-Path $project ('.cache/crash-dump-probe-'+[guid]::NewGuid().ToString('N'))
New-Item -ItemType Directory -Path $stage | Out-Null
$source = Join-Path $stage 'probe.cpp'
@'
#include <windows.h>
#include <werapi.h>
#pragma comment(lib, "wer.lib")
__declspec(noinline) void crash_probe() {
    RaiseException(EXCEPTION_ACCESS_VIOLATION, EXCEPTION_NONCONTINUABLE, 0, nullptr);
}
int main() { WerSetFlags(WER_FAULT_REPORTING_NO_UI); crash_probe(); }
'@ | Set-Content -LiteralPath $source -Encoding utf8
$vswhere = Join-Path ${env:ProgramFiles(x86)} 'Microsoft Visual Studio/Installer/vswhere.exe'
$vs = @(& $vswhere -all -prerelease -products '*' -property installationPath) | Where-Object { Test-Path -LiteralPath (Join-Path $_ 'VC/Auxiliary/Build/Microsoft.VCToolsVersion.default.txt') } | Select-Object -First 1
if (-not $vs) { throw 'MSVC unavailable' }
$version = (Get-Content -LiteralPath (Join-Path $vs 'VC/Auxiliary/Build/Microsoft.VCToolsVersion.default.txt') -Raw).Trim()
$tools = Join-Path $vs "VC/Tools/MSVC/$version"
$sdk = Join-Path ${env:ProgramFiles(x86)} 'Windows Kits/10'
$include = Get-ChildItem -LiteralPath (Join-Path $sdk 'Include') -Directory | Sort-Object Name -Descending | Where-Object { Test-Path -LiteralPath (Join-Path $_.FullName 'um/Windows.h') } | Select-Object -First 1
$binary = Join-Path $stage $name
$pdb = Join-Path $stage 'probe.pdb'
$savedInclude=$env:INCLUDE; $savedLib=$env:LIB
try {
    $env:INCLUDE=((Join-Path $tools 'include'),(Join-Path $include.FullName 'ucrt'),(Join-Path $include.FullName 'shared'),(Join-Path $include.FullName 'um')) -join ';'
    $env:LIB=((Join-Path $tools 'lib/x64'),(Join-Path $sdk "Lib/$($include.Name)/ucrt/x64"),(Join-Path $sdk "Lib/$($include.Name)/um/x64")) -join ';'
    & (Join-Path $tools 'bin/Hostx64/x64/cl.exe') /nologo /Zi /Od /MT ("/Fd$stage/compiler.pdb") ("/Fo$stage/probe.obj") ("/Fe$binary") $source /link /DEBUG:FULL ("/PDB:$pdb") *> (Join-Path $stage 'build.log')
    if ($LASTEXITCODE -ne 0) { throw "Probe build failed. See $stage/build.log" }
} finally { $env:INCLUDE=$savedInclude; $env:LIB=$savedLib }
$archive = & (Join-Path $PSScriptRoot 'save-native-crash-symbols.ps1') -Binary $binary -Symbols $pdb -ArchiveDirectory (Join-Path $stage 'symbols')
& (Join-Path $PSScriptRoot 'build-windows-crash-reporting.ps1') | Out-Null
$nodeScript=Join-Path $stage 'launch.cjs'
$binaryJs=ConvertTo-Json $binary -Compress
$moduleJs=ConvertTo-Json (Join-Path $project '.tools/crash-reporting/windows-crash-reporting.node') -Compress
$receiptJs=ConvertTo-Json (Join-Path $stage 'child.json') -Compress
@"
require($moduleJs);
const fs=require('node:fs'),child=require('node:child_process').spawn($binaryJs,[],{stdio:'ignore',windowsHide:true,detached:true});
child.on('error',()=>process.exit(1));
child.on('exit',code=>{fs.writeFileSync($receiptJs,JSON.stringify({pid:child.pid,exitCode:code}));});
"@ | Set-Content -LiteralPath $nodeScript -Encoding utf8
$start = [Diagnostics.ProcessStartInfo]::new((Get-Command node.exe).Source)
$start.Arguments='"'+$nodeScript+'"'
$start.UseShellExecute=$false; $start.CreateNoWindow=$true; $start.WorkingDirectory=$stage
$probe = [Diagnostics.Process]::Start($start)
if (-not $probe.WaitForExit(30000)) { $probe.Kill(); throw 'Isolated crash probe timed out.' }
$child=Get-Content -LiteralPath (Join-Path $stage 'child.json') -Raw | ConvertFrom-Json
$dump = Join-Path ([Environment]::ExpandEnvironmentVariables($policy.DumpFolder)) ($name+'.'+$child.pid+'.dmp')
for ($attempt=0; $attempt -lt 15 -and -not (Test-Path -LiteralPath $dump); $attempt++) { Start-Sleep -Seconds 1 }
if (-not (Test-Path -LiteralPath $dump)) { throw "No full dump was saved for isolated probe PID $($probe.Id)." }
$stream = [IO.File]::OpenRead($dump)
try { $header=[byte[]]::new(32); if ($stream.Read($header,0,32) -ne 32) { throw 'Incomplete dump header.' } } finally { $stream.Dispose() }
if ([BitConverter]::ToUInt32($header,0) -ne 0x504d444d -or ([BitConverter]::ToUInt64($header,24) -band 2) -ne 2) { throw 'Saved artifact is not a full-memory minidump.' }
$savedDump=Join-Path $stage (Split-Path -Leaf $dump)
Move-Item -LiteralPath $dump -Destination $savedDump
$dump=$savedDump
$receipt=@{success=$true; fixtureOnly=$true; nodeHost=$true; processId=$child.pid; executable=$binary; exitCode=$child.exitCode; dump=$dump; fullMemory=$true; symbolArchive=$archive}
$receipt | ConvertTo-Json | Set-Content -LiteralPath (Join-Path $stage 'result.json') -Encoding utf8
$receipt | ConvertTo-Json
