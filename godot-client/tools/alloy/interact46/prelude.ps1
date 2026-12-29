# Run from the project root in a fresh PowerShell process. Both sides use
# the installed campaign. Do not put a module override in either profile.
[CmdletBinding()]
param([string]$Tag=[guid]::NewGuid().ToString('N').Substring(0,12))
$ErrorActionPreference='Stop'
$root=(Get-Location).Path
if($Tag -cnotmatch '\A[a-z0-9]{1,16}\z' -or
   (Join-Path $root 'godot-client/tools/alloy/interact46/prelude.ps1') -ne $PSCommandPath){
 throw 'Expected the project root and a lowercase alphanumeric trial tag.'
}
$run="alloy-join-functional-prelude46-$Tag"
$trial=Join-Path $root "runtime-logs/interact-trials/$run"
$profileDir=Join-Path $root ".cache/alloy-host/trial-profiles/$run"
$log=Join-Path $root ".cache/alloy-host/$run-driver.log"
$reports=Join-Path $root 'godot-client/reports'
if((Test-Path -LiteralPath $trial) -or (Test-Path -LiteralPath $profileDir) -or
   (Test-Path -LiteralPath $log) -or (Test-Path "$reports/$run.*")){
 throw 'Choose a fresh Prelude trial name.'
}
if(Get-NetUDPEndpoint -LocalPort 5135 -ErrorAction SilentlyContinue){throw 'Occupied port 5135 preserved.'}
. ./godot-client/tools/native-window-screen.ps1
function Get-PreludeTrialScreen {
 if(Get-Process -Name nwmain,Godot*,NWNAnalog -ErrorAction SilentlyContinue){throw 'An existing game or client is open.'}
 $screen=Get-NativeSecondaryScreen
 if($screen -lt 0){throw 'The Prelude client requires a secondary display.'}
 return $screen
}
$secondary=Get-PreludeTrialScreen
$trialEnv=@{
 NWNANALOG_ALLOY_SELF_PROFILE=$profileDir
 NWNANALOG_ALLOY_PRELUDE_CHECK='1'
 NWNANALOG_ALLOY_FUNCTIONAL_CHECK='1'
 NWNANALOG_ALLOY_SELF_CHECK='1'
 NWNANALOG_ALLOY_HUD_CHECK='0'
 NWN_DO_NOT_NAT_PUNCH='1'
}
$previous=@{}
$owned=$null
try {
 foreach($key in $trialEnv.Keys){
  $previous[$key]=[Environment]::GetEnvironmentVariable($key,'Process')
  [Environment]::SetEnvironmentVariable($key,$trialEnv[$key],'Process')
 }
 $exe=& ./scripts/dense-server-path.ps1 -Root $root -RendererTrial
 $install=[IO.Path]::GetFullPath((Join-Path (Split-Path $exe) '../..'))
 $previous['NWNANALOG_CATALOG_TEST_INSTALL']=$env:NWNANALOG_CATALOG_TEST_INSTALL
 $env:NWNANALOG_CATALOG_TEST_INSTALL=$install
 $campaign=Join-Path $install 'data/nwm/Prelude.nwm'
 $campaignHash='3DAAE6B779197CD71A202D87A06BD9C5B2362D3957067490562EA32740D5ADB8'
 if((Get-FileHash -LiteralPath $exe).Hash -ne '98951511AE7D06A251355F12D4F3E4B96269A2414FA3058E641AFD70098690F6' -or
    (Get-FileHash -LiteralPath $campaign).Hash -ne $campaignHash){throw 'Unexpected installed server or Prelude module.'}
 $null=New-Item -ItemType Directory -Path $trial,$profileDir
 $null=New-Item -ItemType Directory -Path (Join-Path $trial 'client')
 @'
general.commands=1
post.scale=1
interact.enabled=1
interact.doorkey=F10
interact.transitionkey=F7
interact.pickupkey=F8
interact.feedbacktext=1
'@ | Set-Content -LiteralPath (Join-Path $profileDir 'cx.cfg') -Encoding utf8NoBOM
 @'
[server.identity]
name = "Prelude Interact Trial"
public = false
[server.net]
accept-relayed-connections = false
[server.login.player-dm]
enabled = false
'@ | Set-Content -LiteralPath (Join-Path $trial 'settings.tml') -Encoding utf8NoBOM
 $serverArgs=@('-userdirectory',('"' + $trial + '"'),'-port','5135','-publicserver','0',
               '-servername','"Prelude Interact Trial"','-maxclients','1','-servervault','0',
               '-autosaveinterval','0','-module','Prelude')
 $owned=Start-Process -FilePath $exe -WorkingDirectory (Split-Path $exe) -ArgumentList $serverArgs -WindowStyle Hidden -PassThru
 @{processId=$owned.Id;startedUtcTicks=[string]$owned.StartTime.ToUniversalTime().Ticks} |
  ConvertTo-Json | Set-Content -LiteralPath (Join-Path $trial 'launch.json') -Encoding utf8NoBOM
 $deadline=[datetime]::UtcNow.AddSeconds(40)
 $serverLog=Join-Path $trial 'logs/nwengineLog.txt'
 do {
  if($owned.HasExited -or [datetime]::UtcNow -gt $deadline){throw 'The private Prelude server did not start.'}
  $endpoints=@(Get-NetUDPEndpoint -LocalPort 5135 -ErrorAction SilentlyContinue)
  if($endpoints | Where-Object OwningProcess -ne $owned.Id){throw 'Changed port 5135 owner.'}
  if($endpoints.Count -eq 1 -and (Test-Path -LiteralPath $serverLog) -and
     (Select-String -LiteralPath $serverLog -Pattern 'Loading Module: Prelude(?:\s|$)' -Quiet)){break}
  Start-Sleep -Milliseconds 350
 }while($true)
 if((Get-PreludeTrialScreen) -ne $secondary){throw 'Secondary display changed before the Prelude trial.'}
 & ./godot-client/join-native.ps1 -AlloyRenderer -AlloyLiveCheck -LocalOnly -Server 127.0.0.1:5135 -ShadowLights 4 -DetailedProfiling off -Run $run *> $log
 if($LASTEXITCODE){throw "Prelude failed, see $log"}
} finally {
 foreach($key in $previous.Keys){[Environment]::SetEnvironmentVariable($key,$previous[$key],'Process')}
 if($owned -and !$owned.HasExited){
  $owned.Kill()
  if(!$owned.WaitForExit(5000)){throw 'The isolated Prelude server did not exit.'}
 }
}
$report=Get-Content -LiteralPath (Join-Path $reports "$run.json") -Raw | ConvertFrom-Json -Depth 100
if(!$report.success -or !$report.sourceUnchanged -or $report.publicConnections -ne 0 -or
   $report.preludeVerified -isnot [bool] -or !$report.preludeVerified -or
   $report.startupScreen -ne $secondary -or (Get-FileHash -LiteralPath $campaign).Hash -ne $campaignHash){
 throw "Missing isolated Prelude linked door evidence, see $log"
}
"Passed $run"
