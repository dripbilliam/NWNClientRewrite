[CmdletBinding(PositionalBinding=$false)]
param(
 [switch]$Headless,
 [switch]$NativeVerbose,
 [int]$PreserveOriginalPid=0,
 [switch]$MenuExitSmoke,
 [string]$Report=''
)
$ErrorActionPreference='Stop'
if($MenuExitSmoke -and $Headless){throw 'The Main Menu Exit check needs the graphical Alloy client.'}
$launch=@{}
if($Report){
 if($Report -cnotmatch '^[a-z0-9-]+\.json$'){throw 'Provide a lowercase report name ending in .json.'}
 $launch.Run=[IO.Path]::GetFileNameWithoutExtension($Report)
}
. (Join-Path $PSScriptRoot 'tools/local-test-guard.ps1')
Assert-NativeLocalTestAvailable $PSScriptRoot -PreserveOriginalPid $PreserveOriginalPid

if($MenuExitSmoke){
 # Exercise the installed Exit button before starting any local server.
 $previousExitCheck=$env:NWN_NATIVE_MENU_EXIT_CHECK
 try{
  $env:NWN_NATIVE_MENU_EXIT_CHECK='1'
  & (Join-Path $PSScriptRoot 'join-native.ps1') -MenuCheck -LocalOnly @launch
  $result=$LASTEXITCODE
 } finally {
  $env:NWN_NATIVE_MENU_EXIT_CHECK=$previousExitCheck
 }
 exit $result
}

$root=Split-Path $PSScriptRoot -Parent
$ownedHome=[IO.Path]::GetFullPath((Join-Path $root 'runtime-logs/local-multiplayer-server'))
$installedServer=[IO.Path]::GetFullPath((Join-Path $root '../FullDecomp/NwnRootInstall/bin/win32/nwserver.exe'))
$owned=@(Get-CimInstance Win32_Process -Filter "Name = 'nwserver.exe'" | Where-Object {$_.ExecutablePath-eq $installedServer -and $_.CommandLine -and $_.CommandLine.Contains('"'+$ownedHome+'"')})
if(-not $owned.Count){& (Join-Path $root 'scripts/local-multiplayer-server.ps1') -Action Start -Port 5121 -Module Prelude}
$deadline=[DateTime]::UtcNow.AddSeconds(30)
do{
 $endpoint=Get-NetUDPEndpoint -LocalPort 5121 -ErrorAction SilentlyContinue
 if($endpoint){break}
 Start-Sleep -Milliseconds 250
}while([DateTime]::UtcNow-lt $deadline)
if(-not $endpoint){throw 'Owned local server did not open UDP 5121'}
$owned=@(Get-CimInstance Win32_Process -Filter "Name = 'nwserver.exe'" | Where-Object {$_.ExecutablePath-eq $installedServer -and $_.CommandLine -and $_.CommandLine.Contains('"'+$ownedHome+'"')})
if(-not @($owned | Where-Object {$_.ProcessId-in $endpoint.OwningProcess}).Count){throw 'UDP 5121 belongs to another process; it was preserved'}
if($NativeVerbose){Write-Verbose 'Opening the local Prelude session on 127.0.0.1:5121.' -Verbose}
& (Join-Path $PSScriptRoot 'join-native.ps1') -LocalOnly -Server '127.0.0.1:5121' -Headless:$Headless @launch
exit $LASTEXITCODE
