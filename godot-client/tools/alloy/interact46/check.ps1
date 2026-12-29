# Run from the project root in a fresh PowerShell process. This creates
# one disposable server, client catalog and CX profile for this run only.
[CmdletBinding()]
param([ValidatePattern('^[a-z0-9-]{1,16}$')][string]$Tag=[guid]::NewGuid().ToString('N').Substring(0,12),
      [switch]$Preview,[switch]$Camera,[switch]$Turn,[switch]$Flight,[switch]$RequirePointer)
$ErrorActionPreference='Stop'
if($Flight -and ($Preview -or $Camera -or $Turn)){throw 'Use -Flight separately from -Preview, -Camera and -Turn.'}
if($RequirePointer){
 if(!$Flight){throw 'Use -RequirePointer only with -Flight'}
 . ./godot-client/tools/native-window-screen.ps1
 if((Get-NativeSecondaryScreen) -lt 0 -or (Get-Process nwmain -ErrorAction SilentlyContinue)){throw 'Need an idle secondary display for pointer capture'}
}
$r="alloy-join-functional-gui39interact46gear39state46-$Tag"
if($Tag -cnotmatch '^[a-z0-9-]{1,16}$' -or !(Test-Path 'godot-client/tools/alloy/interact46/module.mjs')){throw 'Expected project root and lowercase trial tag'}
if(Get-NetUDPEndpoint -LocalPort 5135 -ErrorAction SilentlyContinue){throw 'Occupied 5135 preserved'}
$log=".cache/alloy-host/$r-driver.log"
$profileDir=Join-Path (Get-Location) ".cache/alloy-host/trial-profiles/$r"
if((Test-Path $log) -or (Test-Path "godot-client/reports/$r.native.json") -or (Test-Path $profileDir)){throw 'Use a fresh test run name'}
$trialEnv=@{
 NWNANALOG_ALLOY_SELF_PROFILE=$profileDir
 NWNANALOG_ALLOY_HUD_CHECK='0'
 NWNANALOG_ALLOY_FLIGHT_POINTER=$(if($RequirePointer){'1'}else{'0'})
 NWNANALOG_ALLOY_FUNCTIONAL_CHECK='1'
 NWNANALOG_ALLOY_SELF_CHECK='1'
 NWNANALOG_ALLOY_TAB_TARGET_CHECK=$(if($Flight){'0'}else{'1'})
 NWNANALOG_ALLOY_TAB_FRAME_CHECK=$(if($Flight){'0'}else{'1'})
 NWNANALOG_ALLOY_INTERACT_STATE_CHECK='1'
 NWNANALOG_ALLOY_CAMERA_TURN_CHECK=$(if($Turn){'1'}else{'0'})
 NWNANALOG_ALLOY_CAMERA_ATTACH_CHECK=$(if($Camera){'1'}else{'0'})
 NWN_DO_NOT_NAT_PUNCH='1'
}
if($Flight){
 $trialEnv.NWNANALOG_ALLOY_FLIGHT_STATE_CHECK='1'
 $trialEnv.NWNANALOG_ALLOY_FREE_CAMERA_CHECK='1'
}
$previous=@{}
foreach($key in $trialEnv.Keys){$previous[$key]=[Environment]::GetEnvironmentVariable($key,'Process')}
$owned=$null
try {
$testRoot=Join-Path (Get-Location).Path "runtime-logs/interact-trials/$r"
if(Test-Path -LiteralPath $testRoot){throw 'Expected fresh isolated run'}
foreach($key in $trialEnv.Keys){[Environment]::SetEnvironmentVariable($key,$trialEnv[$key],'Process')}
$exe = & ./scripts/dense-server-path.ps1 -Root (Get-Location).Path -RendererTrial
if((Get-FileHash $exe).Hash -ne '98951511AE7D06A251355F12D4F3E4B96269A2414FA3058E641AFD70098690F6'){throw 'Unexpected server version'}
$moduleArgs=@("--run=$r")
$moduleHash='FCF8ECABB6781E99067AC6F6F700A09E3DC497D69B238A684720405B8090C718'
if($Camera){
 $moduleArgs+='--camera'
 $moduleHash='C33BA392FEC3632BAF4ACFB2A72803F64B31E8C89988B65C66D56E2911D93722'
}elseif($Flight){
 $moduleArgs+='--flight'
 $moduleHash='822370BFD2812E134F4D5E984919B0DE36CB034B336A74A6D52840DA53533CFE'
}
node godot-client/tools/alloy/interact46/module.mjs @moduleArgs
if($LASTEXITCODE){throw 'Build module failed'}
$mod=Join-Path $testRoot 'modules/DensePerf.mod'
if((Get-FileHash -LiteralPath $mod).Hash -cne $moduleHash){throw 'Wrong state module'}
[void][IO.Directory]::CreateDirectory((Join-Path $testRoot 'client/nwm'))
Copy-Item -LiteralPath $mod -Destination (Join-Path $testRoot 'client/nwm/DensePerf.nwm')
@"
[server.identity]
name = "DensePerf Interact Trial"
public = false
[server.net]
accept-relayed-connections = false
[server.login.player-dm]
enabled = false
"@ | Set-Content -LiteralPath (Join-Path $testRoot 'settings.tml') -Encoding utf8
$serverArgs=@('-userdirectory',('"' + $testRoot + '"'),'-port','5135','-publicserver','0','-servername','"DensePerf Interact Trial"','-maxclients','1','-servervault','0','-autosaveinterval','0','-module','DensePerf')
$owned=Start-Process -FilePath $exe -WorkingDirectory (Split-Path $exe) -ArgumentList $serverArgs -WindowStyle Hidden -PassThru
$receipt=Join-Path $testRoot 'launch.json'
$trialOwner=@{processId=$owned.Id;startedUtcTicks=[string]$owned.StartTime.ToUniversalTime().Ticks}
$trialOwner|ConvertTo-Json|Set-Content -LiteralPath $receipt -Encoding utf8
"Started isolated Interact server $($owned.Id)"
$deadline=[datetime]::UtcNow.AddSeconds(40)
$serverLog=Join-Path $testRoot 'logs/nwengineLog.txt'
do{
 if($owned.HasExited -or [datetime]::UtcNow -gt $deadline){throw 'No isolated Interact server'}
 $endpoints=@(Get-NetUDPEndpoint -LocalPort 5135 -ErrorAction SilentlyContinue)
 if($endpoints|Where-Object OwningProcess -ne $owned.Id){throw 'Changed 5135 owner'}
 if($endpoints.Count -eq 1 -and (Test-Path $serverLog) -and
   (Select-String -LiteralPath $serverLog -Pattern 'Loading Module: DensePerf(?:\s|$)' -Quiet)){break}
 Start-Sleep -Milliseconds 350
}while($true)
[void][IO.Directory]::CreateDirectory($profileDir)
$config=@"
general.commands=1
interact.enabled=1
interact.cycle=1
interact.activatablekey=F9
interact.transitionkey=F7
actioncam.key=F13
actioncam.migrated=1
tabtarget.enabled=1
tabtarget.filter=1
tabtarget.objects=1
tabtarget.range=80
tabtarget.camera=$(if($Turn){1}else{0})
tabtarget.clearafter=0
tabtarget.cyclekey=Tab
tabtarget.clearkey=Backspace
tabtarget.lockkey=F
tabtarget.frame=1
tabtarget.cast=$(if($Preview){2}else{1})
interact.feedbacktext=1
"@
if($Flight){$config+="`nfree.fov=63`nfree.leash=25"}
foreach($mode in 'chase','topdown','driving'){
 foreach($setting in 'enabled=1','mouselook=1','action=0','autotarget=1','assist=1','assistpx=200','right=1'){
  $config+=[char]10+"$mode.$setting"
 }
}
[IO.File]::WriteAllText((Join-Path $profileDir 'cx.cfg'),$config+[char]10,[Text.UTF8Encoding]::new($false))
& ./godot-client/join-native.ps1 -AlloyRenderer -AlloyLiveCheck -LocalOnly -Server 127.0.0.1:5135 -ShadowLights 4 -DetailedProfiling off -Run $r *> $log
if($LASTEXITCODE){throw "Interact failed, see $log"}
} finally {
 foreach($key in $previous.Keys){[Environment]::SetEnvironmentVariable($key,$previous[$key],'Process')}
 if($owned -and !$owned.HasExited){
  $owned.Kill()
  if(!$owned.WaitForExit(5000)){throw 'Isolated Interact trial did not exit'}
 }
}
$expected='INTERACT46_LOCKED=1','INTERACT46_LOCKED=0','INTERACT46_USEABLE=0','INTERACT46_USEABLE=1'
if($Camera){$expected+='CAMERA51_ATTACH','CAMERA51_SELF'}
if($Flight){$expected='FLIGHT53_LIMIT','FLIGHT53_WATCH','FLIGHT53_SELF','FLIGHT53_FIGHT','FLIGHT53_REST'}
$received=@(Select-String -LiteralPath (Join-Path $testRoot 'logs/nwserverLog1.txt') -Pattern 'INTERACT46_[A-Z]+=[01]|CAMERA51_[A-Z]+|FLIGHT53_[A-Z]+' -AllMatches|ForEach-Object {$_.Matches.Value})
if(($received -join ',') -cne ($expected -join ',')){throw 'Unexpected server lock, usability or camera transitions'}
$receipt=Get-Content "godot-client/reports/$r.json" -Raw|ConvertFrom-Json -Depth 100
if(!$receipt.success -or !$receipt.sourceUnchanged -or $receipt.publicConnections -ne 0 -or $receipt.interactRequests -ne $expected.Count){throw 'Incomplete Interact trial'}
$alloy=Get-Content "godot-client/reports/$r.native.alloy.json" -Raw|ConvertFrom-Json -Depth 100
$last=$alloy.visits[-1]
if($Flight){
 if(!$alloy.success -or !$alloy.functional_only -or $alloy.visits.Count -ne 2 -or
    $last.freeCamera.interruptions.success -isnot [bool] -or !$last.freeCamera.interruptions.success){
  throw 'Missing free camera server interruption evidence'
 }
 if($RequirePointer){
  $proof=$last.freeCamera
  foreach($seen in $proof.pointer,$proof.windowsCapture,$proof.interruptions.dragRestored,$proof.interruptions.windowsRestored){
   if($seen -isnot [bool] -or !$seen){throw 'Missing Windows capture, right-button release or server attachment restoration'}
  }
  "Verified Windows pointer capture and both releases"
 }
 "Passed $r with $($received -join ', ')"
 return
}
if($Camera -and ($receipt.cameraAttachments.Count -ne 2 -or $last.tabCamera.server.returned -isnot [bool] -or !$last.tabCamera.server.returned)){
 throw 'Missing server camera attachment and return receipts'
}
if($Turn -and ($alloy.visits[0].cameraTurn.initial -ne 1 -or $alloy.visits[0].cameraTurn.settled -ne 0)){
 throw 'No automatic camera turn and settlement'
}
if($Camera){
 $first,$second=$receipt.cameraAttachments
 if($first.objectId -ne $last.tabCamera.server.target -or !$first.findClearView -or $second.findClearView -or
    $first.controlled -ne $last.tabCamera.server.player -or $second.objectId -ne $first.controlled -or
    $first.connection -ne $last.connection -or $second.connection -ne $last.connection -or
    $first.areaGeneration -ne $last.epoch -or $second.areaGeneration -ne $last.epoch){throw 'Camera commands did not match CX subject and lifetime'}
}
$click=$last.tabClick
if(!$last.tabTarget.success -or !$last.tabTarget.held.tabOverlap -or !$last.tabTarget.held.lockInput -or
   !$last.tabFrame.success -or !$last.tabFrame.named -or !$last.tabFrame.portraitDrawn -or
   $last.tabFrame.id -ne $last.tabCast.id -or !$last.tabCamera.success){
 throw 'Missing target lock overlap, portrait, frame release or camera evidence'
}
if(!$alloy.success -or !$alloy.functional_only -or $last.tabCast.cast -ne $(if($Preview){2}else{1}) -or
   !$click.success -or !$click.withdrawn -or !$click.locks[0].refused -or $click.locks[1].locked -or
   $click.usability.Count -ne 2 -or $click.usability[0].eligible -or !$click.usability[1].eligible -or
   ($Preview -and (!$click.priority -or $click.priority.lock -ne $click.target -or
     $click.priority.crosshair -ne $click.priority.creature -or $click.priority.creature -eq $click.target -or
     $click.priority.feedback -ne 1 -or $click.priority.commands -ne 0 -or $click.priority.actions -ne 0))){
 throw 'Missing native priority, refusal, withdrawal or changed eligibility evidence'
}
"Passed $r with $($received -join ', ')"
