# Isolated, functional-only Alloy visit. Never reuse the DensePerf server or an actions profile.
param(
 [ValidatePattern('^alloy-join-functional-gui39[a-z0-9-]{1,48}$')]
 [string]$Run = ('alloy-join-functional-gui39associate-' + [guid]::NewGuid().ToString('N').Substring(0,10))
)
$ErrorActionPreference='Stop'
$client=[IO.Path]::GetFullPath((Join-Path $PSScriptRoot '../..'))
$root=Split-Path $client -Parent
$trial=Join-Path $root "runtime-logs/associate-inventory-trials/$Run"
$fixture=Join-Path $root 'runtime-logs/native-playability-actions-server/modules/GodotQuick3.mod'
$server=[IO.Path]::GetFullPath((Join-Path $root '../FullDecomp/NwnRootInstall/bin/win32/nwserver.exe'))
if($Run -cnotmatch '^alloy-join-functional-gui39[a-z0-9-]{1,48}$'){throw 'Use a unique lowercase inventory check run name.'}
if(Get-NetUDPEndpoint -LocalPort 5135 -ErrorAction SilentlyContinue){throw 'UDP 5135 is occupied. Existing server preserved.'}
if((Get-FileHash -LiteralPath $server).Hash -ne '98951511AE7D06A251355F12D4F3E4B96269A2414FA3058E641AFD70098690F6' -or
   (Get-FileHash -LiteralPath $fixture).Hash -ne 'B586C212C5F7C77A2D17ACCD3754CB3991EFCEB2CF523FAE7A3B9AF26007E490'){
 throw 'Expected the installed original server and the existing authored GodotQuick3 fixture.'
}
if((Test-Path -LiteralPath $trial) -or (Test-Path -LiteralPath (Join-Path $root ".cache/alloy-host/trial-profiles/$Run")) -or
   (Get-ChildItem -LiteralPath (Join-Path $client 'reports') -Filter "$Run.*")){
 throw 'The requested trial name is in use. Use a fresh name.'
}
$null=New-Item -ItemType Directory -Path $trial
$null=New-Item -ItemType Directory -Path (Join-Path $trial 'modules'),(Join-Path $trial 'client/nwm')
foreach($name in 'modules/GodotQuick3.mod','client/nwm/GodotQuick3.nwm'){
 [IO.File]::Copy($fixture,(Join-Path $trial $name),$false)
}
@"
[server.identity]
name = "Owned Alloy Associate Inventory"
public = false
[server.net]
accept-relayed-connections = false
[server.login.player-dm]
enabled = false
"@ | Set-Content -LiteralPath (Join-Path $trial 'settings.tml') -Encoding utf8

$previous=@{}
foreach($name in 'NWN_DO_NOT_NAT_PUNCH','NWNANALOG_ALLOY_HUD_CHECK','NWNANALOG_ALLOY_FUNCTIONAL_CHECK','NWNANALOG_ALLOY_ASSOCIATE_CHECK'){
 $previous[$name]=[Environment]::GetEnvironmentVariable($name,'Process')
}
$owned=$null
try{
 $env:NWN_DO_NOT_NAT_PUNCH='1'
 $arguments=@('-userdirectory',('"'+$trial+'"'),'-port','5135','-publicserver','0','-servername','"Owned Alloy Associate Inventory"',
    '-maxclients','1','-servervault','0','-autosaveinterval','0','-module','GodotQuick3')
 $owned=Start-Process -FilePath $server -WorkingDirectory (Split-Path $server) -ArgumentList $arguments -WindowStyle Hidden -PassThru
 [Environment]::SetEnvironmentVariable('NWN_DO_NOT_NAT_PUNCH',$previous.NWN_DO_NOT_NAT_PUNCH,'Process')
 $ticks=$owned.StartTime.ToUniversalTime().Ticks
 @{processId=$owned.Id;startedUtcTicks=[string]$ticks} | ConvertTo-Json | Set-Content -LiteralPath (Join-Path $trial 'launch.json') -Encoding utf8
 $deadline=[DateTime]::UtcNow.AddSeconds(40)
 $log=Join-Path $trial 'logs/nwengineLog.txt'
 do{
  if($owned.HasExited){throw 'GodotQuick3 exited before admission.'}
  $endpoints=@(Get-NetUDPEndpoint -LocalPort 5135 -ErrorAction SilentlyContinue)
  if($endpoints | Where-Object {$_.OwningProcess -ne $owned.Id}){throw 'The isolated trial lost UDP port ownership.'}
  if($endpoints.Count -eq 1 -and (Test-Path -LiteralPath $log) -and
     (Select-String -LiteralPath $log -Pattern 'Loading Module: GodotQuick3(?:\s|$)' -Quiet)){break}
  if([DateTime]::UtcNow -ge $deadline){throw 'GodotQuick3 did not load on the isolated endpoint.'}
  Start-Sleep -Milliseconds 250
 }while($true)
 $env:NWNANALOG_ALLOY_HUD_CHECK='1'
 $env:NWNANALOG_ALLOY_FUNCTIONAL_CHECK='1'
 $env:NWNANALOG_ALLOY_ASSOCIATE_CHECK='1'
 Write-Output "Isolated associate inventory check $Run"
 & (Join-Path $client 'join-native.ps1') -AlloyRenderer -AlloyLiveCheck -LocalOnly -Server 127.0.0.1:5135 -ShadowLights 4 -DetailedProfiling off -Run $Run
 if($LASTEXITCODE -ne 0){throw "The associate inventory client failed for $Run."}
 $report=Get-Content -LiteralPath (Join-Path $client "reports/$Run.json") -Raw | ConvertFrom-Json -Depth 100
 if($report.success -ne $true -or $report.alloyAssociateCheck.success -ne $true -or
    $report.associateWireVerified -ne $true -or $report.playerMoveWireVerified -ne $true){
  throw 'Incomplete player move, restoration or associate inventory wire proof.'
 }
}finally{
 foreach($name in $previous.Keys){[Environment]::SetEnvironmentVariable($name,$previous[$name],'Process')}
 if($null -ne $owned){
  if(-not $owned.HasExited){
   $identity=Get-CimInstance Win32_Process -Filter "ProcessId = $($owned.Id)"
   if($identity.ExecutablePath -ne $server -or -not $identity.CommandLine.Contains('"'+$trial+'"') -or
      $identity.CommandLine -notmatch '(?:^|\s)-module\s+"?GodotQuick3"?(?:\s|$)' -or
      $ticks -ne (Get-Process -Id $owned.Id).StartTime.ToUniversalTime().Ticks){
    throw 'The child server no longer matches the trial receipt. Other processes preserved.'
   }
   $owned.Kill()
   if(-not $owned.WaitForExit(10000)){throw 'The isolated child server did not exit.'}
  }
  $owned.Dispose()
 }
}
Write-Output "Alloy associate inventory and closed trial verified for $Run"
