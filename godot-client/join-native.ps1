# Implicit ordinary gameplay policy is resolved centrally in native-client-flags.
# An implicit editor fallback is not an explicit EngineRuntime choice; explicit
# standard/editor/release and NWN_GODOT_RUNTIME choices remain authoritative.
param([string]$PlayerName='',[string]$ProtectedKeyFile='',[string]$Server='',[switch]$LocalOnly,[switch]$MenuCheck,[switch]$LocalCheck,[switch]$ActionCheck,[switch]$CreationCheck,[ValidatePattern('^[a-z0-9_]+$')][string]$CreationClass='fighter',[ValidateSet('manual','recommended')][string]$CreationPackage='manual',[string]$CreationDirectory='',[ValidateSet(5121,5129)][int]$CreationPort=5121,[string]$CreationReconnectFrom='',[switch]$NuiCheck,[switch]$EffectsCheck,[switch]$Headless,[switch]$Debugger,[ValidatePattern('^[a-z0-9-]+$')][string]$Run='',[switch]$GdParticles,[switch]$SharedParticles,[switch]$ParticleSimReuse,[switch]$CombinedBackpack,[switch]$ListFlags,[ValidateSet('standard','verified-native')][string]$PerformanceRuntime='standard',[ValidateSet('default','safe','separate')][string]$RenderThread='default',[ValidateSet('legacy','indexed')][string]$DriveCollision='indexed',[ValidateSet('off','worker')][string]$DriveHeightPlan='off',[ValidateSet('off','on')][string]$DrivePreviewHeightIndex='off',[ValidateSet('script','builtin')][string]$LightInputRegistry='script',[ValidateSet('script','workers')][string]$WorldSnapshotPreparation='script',[ValidateSet('on','off')][string]$WorldSnapshotVerifiedPacket='on',[ValidateSet('saved','on','off')][string]$DetailedProfiling='saved',[ValidateSet('gameplay','legacy')][string]$RenderProfile,[ValidateSet('ordinary','streamed','merged')][string]$LoadingPipeline='ordinary',[switch]$SharedAnimationPreparation,[switch]$NativeDrawCache,[ValidateScript({ $_ -cmatch '^[1-9][0-9]{1,3}$' -and [int]$_ -ge 25 -and [int]$_ -le 1024 })][string]$NativeCacheGiB='25',[ValidateRange(1,8)][int]$LocalCycles=1,[switch]$LocalStreamAbort,[switch]$LocalCancelCheck,[switch]$Profile,[switch]$RangedCheck,[ValidateSet('bow','sling')][string]$RangedWeapon='bow',[switch]$DeflectionCheck,[switch]$MissCheck,[switch]$ParryCheck,[switch]$ShieldCheck,[ValidateSet('small','large','tower')][string]$ShieldKind='small',[switch]$SpecialAttackCheck,[ValidateSet('stun','quivering','ki')][string]$SpecialAttackKind='stun',[switch]$ParticleCrowdCheck,[switch]$CorrectionCheck,[switch]$RadialCheck,[switch]$FeatCheck,[switch]$BarterCheck,[string]$BarterPeerKeyFile='',[switch]$PlayersCheck,[switch]$LobbyPagesCheck,[switch]$LocalVaultCheck,[switch]$LocalDeleteCheck,[ValidateSet('standard','wizard','cleric')][string]$RadialCaster='standard',[ValidateSet('editor','release','review-rig-apply')][string]$EngineRuntime,[ValidateSet('godot','enhanced')][string]$Lighting,[ValidateRange(0,4)][int]$ShadowLights=1,[switch]$QuickbarCheck,[switch]$PolymorphCheck,[switch]$WorldRadialCheck,[switch]$CombatPresentationCheck,[switch]$AssociateRecordCheck,[string]$AssociateRecordDirectory='',[string]$AssociateRecordDistinctAudit='',[switch]$NpcCombatCheck,[string]$NpcCombatDistinctAudit='',[switch]$LevelUpSourceCheck,[ValidateSet('wizard-multiclass','sorcerer-caster','cleric-new-class')][string]$LevelUpSourceCase='wizard-multiclass',[string]$LevelUpSourceDirectory='',[switch]$ScriptFloatingCheck,[string]$ScriptFloatingDirectory='',[switch]$OrdinarySpeechCheck,[switch]$ScriptFloatingVisual,[ValidateRange(30,180)][int]$VisualSeconds=120,[switch]$DirectHandoffCheck,[string]$DirectHandoffDirectory='',[ValidateSet('roundtrip','cancel','failure')][string]$DirectHandoffScenario='roundtrip',[switch]$CustomRenderer,[switch]$DenseRendererCheck,[switch]$AlloyRenderer,[switch]$AlloyLiveCheck)
$ErrorActionPreference='Stop'
if($env:NWNANALOG_ALLOY_LOGIN_CHECK){
 $profileProbeArgs=@('Run','MenuCheck','AlloyRenderer','DetailedProfiling','LocalOnly')
 if(!$MenuCheck -or !$AlloyRenderer -or $env:NWNANALOG_ALLOY_PRE_MAIN_CHECK -ne '1' -or
    $env:NWNANALOG_ALLOY_LOGIN_CHECK -notin @('locked','draft') -or
    ($PSBoundParameters.Keys | Where-Object {$_ -notin $profileProbeArgs})){
  throw 'An isolated login window check accepts only an offline Alloy menu, no account, server or gameplay arguments.'
 }
}
if($ListFlags){& node (Join-Path $PSScriptRoot 'tools/native-client-flags.cjs') --list-flags;if($LASTEXITCODE-ne0){throw 'Client flag listing failed'};return}
if($PSBoundParameters.ContainsKey('NativeCacheGiB')-and-not$NativeDrawCache){throw 'NativeCacheGiB requires NativeDrawCache'}
if($DirectHandoffCheck){
 $directAllowed=@('DirectHandoffCheck','DirectHandoffDirectory','DirectHandoffScenario','Headless','LocalOnly','ProtectedKeyFile','EngineRuntime','Run','Debugger')
 if(-not$Headless-or-not$LocalOnly-or-not$ProtectedKeyFile-or-not$DirectHandoffDirectory-or($EngineRuntime-and$EngineRuntime-ne'editor')-or@($PSBoundParameters.Keys|Where-Object{$_-notin$directAllowed}).Count-or$Run-notmatch'^native-direct-handoff-[a-z0-9-]+$'-or$env:NWN_RECORD_LOADING-eq'1'){throw 'Direct handoff requires its exclusive protected headless local editor check'}
}elseif($DirectHandoffDirectory-or$PSBoundParameters.ContainsKey('DirectHandoffScenario')){throw 'Direct handoff parameters require their explicit check'}
if($OrdinarySpeechCheck-and-not$ScriptFloatingCheck){throw 'Ordinary speech requires the composed ScriptFloating check'}
if($ScriptFloatingVisual){
 $visualAllowed=@('ScriptFloatingVisual','ScriptFloatingDirectory','VisualSeconds','LocalOnly','ProtectedKeyFile','EngineRuntime','Run')
 if($Headless-or-not$LocalOnly-or-not$ProtectedKeyFile-or-not$ScriptFloatingDirectory-or($EngineRuntime-and$EngineRuntime-ne'editor')-or@($PSBoundParameters.Keys|Where-Object{$_-notin$visualAllowed}).Count-or$Run-notmatch'^native-script-floating-[a-z0-9-]+$'-or$env:NWN_RECORD_LOADING-eq'1'){throw 'Visual mode requires its exclusive protected graphical original-local editor route'}
}elseif($PSBoundParameters.ContainsKey('VisualSeconds')){throw 'VisualSeconds requires the distinct visual mode'}
if($ScriptFloatingCheck){
 $floatingAllowedParameters=@('ScriptFloatingCheck','ScriptFloatingDirectory','OrdinarySpeechCheck','Headless','LocalOnly','ProtectedKeyFile','EngineRuntime','Run')
 if(-not$Headless-or-not$LocalOnly-or-not$ProtectedKeyFile-or-not$ScriptFloatingDirectory-or($EngineRuntime-and$EngineRuntime-ne'editor')-or@($PSBoundParameters.Keys|Where-Object{$_-notin$floatingAllowedParameters}).Count){throw 'ScriptFloating requires its exclusive protected headless original-local editor check'}
 if($env:NWN_RECORD_LOADING-eq'1'){throw 'ScriptFloating cannot combine the loading-recording mode'}
}elseif($ScriptFloatingDirectory-and-not$ScriptFloatingVisual){throw 'ScriptFloating directory requires its explicit check'}
if($LevelUpSourceCheck-and(-not$Headless-or-not$LocalOnly-or-not$Debugger-or-not$ProtectedKeyFile-or-not$LevelUpSourceDirectory-or$ActionCheck-or$CreationCheck-or$LocalCheck-or$MenuCheck-or$LocalCycles-ne1-or$LocalStreamAbort-or$LocalCancelCheck-or($EngineRuntime-and$EngineRuntime-ne'editor'))){throw 'Source level-up requires its exclusive protected headless original-local editor check'}
if(-not$LevelUpSourceCheck-and($LevelUpSourceDirectory-or$PSBoundParameters.ContainsKey('LevelUpSourceCase'))){throw 'Source level-up arguments require their explicit check'}
if($LevelUpSourceCheck){
 $sourceAllowedParameters=@('LevelUpSourceCheck','LevelUpSourceCase','LevelUpSourceDirectory','Headless','LocalOnly','Debugger','ProtectedKeyFile','EngineRuntime','Run')
 if(@($PSBoundParameters.Keys|Where-Object{$_-notin$sourceAllowedParameters}).Count){throw 'Source level-up cannot combine unrelated launch or check parameters'}
}
$menuExitCheck=$env:NWN_NATIVE_MENU_EXIT_CHECK-eq'1'
if($menuExitCheck-and-not$MenuCheck){throw 'Native menu Exit check requires the isolated menu check'}
$nativeRuntime=if($EngineRuntime){$EngineRuntime}elseif($env:NWN_GODOT_RUNTIME){$env:NWN_GODOT_RUNTIME}else{'editor'}
if($nativeRuntime-notin@('editor','release','review-rig-apply')){throw 'Invalid native engine runtime'}
if($ParticleSimReuse-and($GdParticles-or$nativeRuntime-eq'release')){throw 'Particle simulation reuse requires the compiled kernel and current project'}
if($LevelUpSourceCheck-and$nativeRuntime-ne'editor'){throw 'Source level-up requires the existing editor engine; no release preparation authorized'}
if(($DirectHandoffCheck-or$ScriptFloatingCheck-or$ScriptFloatingVisual)-and$nativeRuntime-ne'editor'){throw 'ScriptFloating requires the existing editor engine; no release preparation authorized'}
if($PlayersCheck-and(-not$ActionCheck-or-not$BarterCheck)){throw 'Players checks require the owned two-participant action harness'}
if($BarterPeerKeyFile -and (-not $ActionCheck -or (-not $BarterCheck -and -not $LobbyPagesCheck))){throw 'Participant credentials require an isolated two-participant check'}
if($ActionCheck-and($LocalCheck-or$MenuCheck)){throw 'Choose either action or ordinary local checks'}
if($CreationCheck-and($ActionCheck-or$LocalCheck-or$MenuCheck-or$LocalCycles-ne1-or$LocalStreamAbort)){throw 'Creation checks require one isolated local connection'}
if($LocalCycles-ne1-and-not$LocalCheck){throw 'Repeated connection checks require LocalCheck'}
if($LocalStreamAbort-and(-not$LocalCheck-or$LocalCycles-lt2)){throw 'Streaming abort check requires LocalCheck and at least two full cycles'}
if($LocalCancelCheck-and-not$LocalCheck){throw 'Cancel checks require LocalCheck'}
$nativeRoot=Split-Path $PSScriptRoot -Parent
if($AlloyRenderer -and ($CustomRenderer -or $Headless -or $DenseRendererCheck)){
 throw 'AlloyRenderer requires a graphical client without CustomRenderer or DenseRendererCheck.'
}
if($AlloyLiveCheck -and -not $AlloyRenderer){throw 'AlloyLiveCheck requires -AlloyRenderer.'}
$dmPopupTrial = $env:NWNANALOG_ALLOY_DM_CHECK -ceq '1'
if($dmPopupTrial -and (-not $AlloyLiveCheck -or -not $LocalOnly -or $Server -cne '127.0.0.1:5135' -or
   $Run -cnotmatch '^alloy-join-functional-gui39notice-dm-[a-z0-9]{1,24}$' -or
   $env:NWNANALOG_ALLOY_DM_TRIAL -cnotmatch '^[a-f0-9]{24}$' -or
   $env:NWNANALOG_ALLOY_FUNCTIONAL_CHECK -cne '1' -or $env:NWNANALOG_ALLOY_HUD_CHECK -cne '1' -or
   $DetailedProfiling -cne 'off' -or $ShadowLights -ne 4 -or
   (Get-ChildItem Env:NWNANALOG_ALLOY_*_CHECK | Where-Object {
      $_.Value -eq '1' -and $_.Name -notin 'NWNANALOG_ALLOY_HUD_CHECK','NWNANALOG_ALLOY_FUNCTIONAL_CHECK','NWNANALOG_ALLOY_DM_CHECK','NWNANALOG_ALLOY_DISPLAY_CHECK'
   }))){throw 'DM naming requires its own isolated solo trial.'}
$levelClassTrial = $env:NWNANALOG_ALLOY_LEVEL_CHECK -ceq '1'
$levelSubmitTrial = $env:NWNANALOG_ALLOY_LEVEL_SUBMIT -ceq '1'
if ($levelSubmitTrial -and (-not $levelClassTrial -or $Run -cnotmatch '^alloy-join-functional-gui39level-attributes-skills-summary-stock-submit-[a-z0-9]+$')) {
    throw 'The isolated Wizard rejoin submission requires its own stock Level Up trial.'
}
if($levelClassTrial -and (-not $AlloyLiveCheck -or -not $LocalOnly -or $Server -cne '127.0.0.1:5135' -or
   $Run -cnotmatch '^alloy-join-functional-gui39level-[a-z0-9][a-z0-9-]{0,41}$' -or
   $env:NWNANALOG_ALLOY_PLAYERS_PEER -ceq '1' -or $env:NWNANALOG_ALLOY_SELF_PROFILE -or
   $ShadowLights -ne 4 -or $DetailedProfiling -cne 'off' -or
   $env:NWNANALOG_ALLOY_HUD_CHECK -cne '1' -or $env:NWNANALOG_ALLOY_FUNCTIONAL_CHECK -cne '1' -or
   (Get-ChildItem Env:NWNANALOG_ALLOY_*_CHECK | Where-Object {
    $_.Value -eq '1' -and $_.Name -notin 'NWNANALOG_ALLOY_LEVEL_CHECK','NWNANALOG_ALLOY_HUD_CHECK','NWNANALOG_ALLOY_FUNCTIONAL_CHECK'
   }))){throw 'Level Up requires the isolated solo, untimed DensePerf renderer trial.'}
$serverNuiTrial = $env:NWNANALOG_ALLOY_NUI_CHECK -ceq '1'
$serverNuiItemTrial = $env:NWNANALOG_ALLOY_NUI_ITEM_CHECK -ceq '1'
$serverNuiLookTrial = $env:NWNANALOG_ALLOY_NUI_LOOK_CHECK -ceq '1'
$serverNuiModelTrial = $env:NWNANALOG_ALLOY_NUI_MODEL_CHECK -ceq '1'
if($env:NWNANALOG_ALLOY_NUI_TRAVEL_CHECK -ceq '1' -and -not $serverNuiModelTrial){throw 'NUI travel requires the private model trial.'}
if($serverNuiModelTrial -and -not $serverNuiLookTrial){throw 'The NUI model check requires the isolated server NUI look trial.'}
if($serverNuiLookTrial -and (-not $serverNuiTrial -or -not $serverNuiItemTrial)){throw 'The NUI look check requires the isolated server NUI and item checks.'}
if($serverNuiItemTrial -and -not $serverNuiTrial){throw 'The NUI item check requires the isolated server NUI trial.'}
if($serverNuiTrial -and -not $AlloyLiveCheck){throw 'The server NUI trial requires the isolated Alloy launcher.'}
if($DenseRendererCheck -or $AlloyLiveCheck){
 $denseAllowed=@('LocalOnly','Server','Run','ShadowLights','DetailedProfiling')
 if($AlloyLiveCheck){$denseAllowed+=@('AlloyLiveCheck','AlloyRenderer')}
 else{$denseAllowed+=@('DenseRendererCheck','CustomRenderer')}
 $isolatedTrial = $AlloyLiveCheck -and $Server -ceq '127.0.0.1:5135'
 $interactTrial = $AlloyLiveCheck -and $env:NWNANALOG_ALLOY_INTERACT_STATE_CHECK -ceq '1'
 $cameraAttachTrial = $AlloyLiveCheck -and $env:NWNANALOG_ALLOY_CAMERA_ATTACH_CHECK -ceq '1'
 $flightTrial = $AlloyLiveCheck -and $env:NWNANALOG_ALLOY_FLIGHT_STATE_CHECK -ceq '1'
 if($cameraAttachTrial -and !$interactTrial){throw 'Camera attachments require the isolated server script.'}
 if($flightTrial -and (!$interactTrial -or $env:NWNANALOG_ALLOY_FREE_CAMERA_CHECK -cne '1' -or
    $env:NWNANALOG_ALLOY_TAB_TARGET_CHECK -cne '0' -or $env:NWNANALOG_ALLOY_TAB_FRAME_CHECK -cne '0')){
  throw 'Flight requires the isolated server script with Tab checks off.'
 }
 $interactChecks='NWNANALOG_ALLOY_SELF_CHECK','NWNANALOG_ALLOY_INTERACT_STATE_CHECK','NWNANALOG_ALLOY_FUNCTIONAL_CHECK'
 if($flightTrial){$interactChecks+='NWNANALOG_ALLOY_FLIGHT_STATE_CHECK','NWNANALOG_ALLOY_FREE_CAMERA_CHECK'}
 else{$interactChecks+='NWNANALOG_ALLOY_CAMERA_ATTACH_CHECK','NWNANALOG_ALLOY_CAMERA_TURN_CHECK','NWNANALOG_ALLOY_TAB_TARGET_CHECK','NWNANALOG_ALLOY_TAB_FRAME_CHECK'}
 if($interactTrial -and (-not $isolatedTrial -or $Run -cnotmatch '^alloy-join-functional-gui39interact46gear39state46-[a-z0-9-]{1,16}$' -or
    $env:NWNANALOG_ALLOY_FUNCTIONAL_CHECK -cne '1' -or (!$flightTrial -and $env:NWNANALOG_ALLOY_TAB_TARGET_CHECK -cne '1') -or
    $ShadowLights -ne 4 -or $DetailedProfiling -ne 'off' -or (Get-ChildItem Env:NWNANALOG_ALLOY_*_CHECK | Where-Object {
       $_.Value -eq '1' -and $_.Name -notin $interactChecks
    }))){throw 'Interact state requires the isolated solo DensePerf fixture on 5135.'}
 $associateTrial = $AlloyLiveCheck -and $env:NWNANALOG_ALLOY_ASSOCIATE_CHECK -ceq '1'
 $effectTrial = $AlloyLiveCheck -and $env:NWNANALOG_ALLOY_EFFECT_FIXTURE_CHECK -ceq '1'
 $playersTrial = $AlloyLiveCheck -and $env:NWNANALOG_ALLOY_PLAYERS_CHECK -ceq '1'
 if($playersTrial -and (Get-ChildItem Env:NWNANALOG_ALLOY_*_CHECK | Where-Object {
    $_.Value -eq '1' -and $_.Name -notin 'NWNANALOG_ALLOY_HUD_CHECK','NWNANALOG_ALLOY_FUNCTIONAL_CHECK','NWNANALOG_ALLOY_PLAYERS_CHECK'
 })){throw 'Use the dedicated Players fixture separately.'}
 $journalTrial = $AlloyLiveCheck -and $env:NWNANALOG_ALLOY_JOURNAL_CHECK -ceq '1'
 $identifyTrial = $AlloyLiveCheck -and $env:NWNANALOG_ALLOY_IDENTIFY_CHECK -ceq '1'
 $storeTrial = $AlloyLiveCheck -and $env:NWNANALOG_ALLOY_STORE_CHECK -ceq '1'
 $conversationTrial = $AlloyLiveCheck -and $env:NWNANALOG_ALLOY_CONVERSATION_CHECK -ceq '1'
 $journalModule = $journalTrial -or $identifyTrial -or $storeTrial -or $conversationTrial
 if($conversationTrial -and ($env:NWNANALOG_ALLOY_JOURNAL_OVERFLOW -ceq '1' -or (Get-ChildItem Env:NWNANALOG_ALLOY_*_CHECK | Where-Object {
    $_.Value -eq '1' -and $_.Name -notin 'NWNANALOG_ALLOY_HUD_CHECK','NWNANALOG_ALLOY_FUNCTIONAL_CHECK','NWNANALOG_ALLOY_CONVERSATION_CHECK'
 }))){throw 'Conversation requires the isolated speaker module without other Alloy checks.'}
 if($storeTrial -and ($env:NWNANALOG_ALLOY_JOURNAL_OVERFLOW -ceq '1' -or (Get-ChildItem Env:NWNANALOG_ALLOY_*_CHECK | Where-Object {
    $_.Value -eq '1' -and $_.Name -notin 'NWNANALOG_ALLOY_HUD_CHECK','NWNANALOG_ALLOY_FUNCTIONAL_CHECK','NWNANALOG_ALLOY_STORE_CHECK'
 }))){throw 'Store requires the isolated merchant module without other Alloy checks.'}
 if($identifyTrial -and ($env:NWNANALOG_ALLOY_JOURNAL_OVERFLOW -ceq '1' -or (Get-ChildItem Env:NWNANALOG_ALLOY_*_CHECK | Where-Object {
    $_.Value -eq '1' -and $_.Name -notin 'NWNANALOG_ALLOY_HUD_CHECK','NWNANALOG_ALLOY_FUNCTIONAL_CHECK','NWNANALOG_ALLOY_IDENTIFY_CHECK'
 }))){throw 'Identify requires the original isolated journal module without other Alloy checks.'}
 if($journalTrial -and (Get-ChildItem Env:NWNANALOG_ALLOY_*_CHECK | Where-Object {
    $_.Value -eq '1' -and $_.Name -notin 'NWNANALOG_ALLOY_HUD_CHECK','NWNANALOG_ALLOY_FUNCTIONAL_CHECK','NWNANALOG_ALLOY_JOURNAL_CHECK'
 })){throw 'The journal fixture cannot be combined with other Alloy checks.'}
 if($effectTrial -and (Get-ChildItem Env:NWNANALOG_ALLOY_*_CHECK | Where-Object {
    $_.Value -eq '1' -and $_.Name -notin 'NWNANALOG_ALLOY_HUD_CHECK','NWNANALOG_ALLOY_FUNCTIONAL_CHECK','NWNANALOG_ALLOY_EFFECT_FIXTURE_CHECK'
 })){throw 'The effect icon fixture cannot be combined with other Alloy checks.'}
 $combatTextTrial = $AlloyLiveCheck -and $env:NWNANALOG_ALLOY_COMBAT_TEXT_CHECK -ceq '1'
 if($combatTextTrial -and (Get-ChildItem Env:NWNANALOG_ALLOY_*_CHECK | Where-Object {
    $_.Value -eq '1' -and $_.Name -notin 'NWNANALOG_ALLOY_HUD_CHECK','NWNANALOG_ALLOY_FUNCTIONAL_CHECK','NWNANALOG_ALLOY_COMBAT_TEXT_CHECK'
 })){throw 'The combat text fixture requires its own solo visit.'}
 if($serverNuiTrial -and ($env:NWNANALOG_ALLOY_SELF_CHECK -cne '1' -or
    $env:NWNANALOG_ALLOY_SELF_PROFILE -ne (Join-Path $nativeRoot ".cache/alloy-host/trial-profiles/$Run") -or
    (Get-ChildItem Env:NWNANALOG_ALLOY_*_CHECK | Where-Object {
      $_.Value -eq '1' -and $_.Name -notin 'NWNANALOG_ALLOY_HUD_CHECK','NWNANALOG_ALLOY_FUNCTIONAL_CHECK','NWNANALOG_ALLOY_NUI_CHECK','NWNANALOG_ALLOY_NUI_ITEM_CHECK','NWNANALOG_ALLOY_NUI_LOOK_CHECK','NWNANALOG_ALLOY_NUI_MODEL_CHECK','NWNANALOG_ALLOY_NUI_TRAVEL_CHECK','NWNANALOG_ALLOY_SELF_CHECK'
    }))){throw 'The server NUI check requires its own solo visit and private CX profile.'}
 $trialModule = if($serverNuiTrial){'GodotNui6'}elseif($combatTextTrial){'GodotFeedback1'}elseif($playersTrial){'GodotPlayers8'}elseif($journalModule){'GodotJournal2'}elseif($effectTrial){'GodotBuffs1'}elseif($associateTrial){'GodotQuick3'}else{'DensePerf'}
 if(($associateTrial -or $effectTrial -or $journalModule -or $playersTrial -or $combatTextTrial -or $serverNuiTrial) -and (-not $isolatedTrial -or $env:NWNANALOG_ALLOY_HUD_CHECK -cne '1' -or
    $env:NWNANALOG_ALLOY_FUNCTIONAL_CHECK -cne '1' -or $Run -cnotmatch '^alloy-join-functional-gui39[a-z0-9-]{1,48}$' -or
    $ShadowLights -ne 4 -or $DetailedProfiling -ne 'off')){
  throw "This HUD check requires the dedicated isolated $trialModule launcher."
 }
 if(-not $LocalOnly -or ($Server -cne '127.0.0.1:5123' -and -not $isolatedTrial) -or @($PSBoundParameters.Keys | Where-Object {$_ -notin $denseAllowed}).Count -or $env:NWN_RECORD_LOADING -eq '1' -or $env:NWN_GODOT_RUNTIME -or $env:NWN_PORTABLE_DATA){
  if($AlloyLiveCheck){throw 'AlloyLiveCheck requires ordinary -AlloyRenderer -LocalOnly -Server 127.0.0.1:5123 or the isolated 127.0.0.1:5135 with optional -ShadowLights, -Run and -DetailedProfiling.'}
  throw 'DenseRendererCheck requires ordinary -LocalOnly -Server 127.0.0.1:5123 with optional -CustomRenderer, -ShadowLights, -Run and -DetailedProfiling.'
 }
 # Verify the existing fixture without starting or stopping any process.
 $denseHome=Join-Path $nativeRoot 'runtime-logs/dense-performance-server'
 $denseServer=[IO.Path]::GetFullPath((Join-Path $nativeRoot '../FullDecomp/NwnRootInstall/bin/win32/nwserver.exe'))
 $profilePattern='(?i)(?:^|\s)-userdirectory\s+"('+[regex]::Escape($denseHome)+'(?:\\launch-[a-f0-9]{32})?)"(?=\s|$)'
 $densePort=5123
 if($isolatedTrial){
  $densePort=5135
  $trialHome=Join-Path $nativeRoot 'runtime-logs/dense-performance-renderer-trial'
  if($dmPopupTrial){$trialHome=Join-Path $nativeRoot "runtime-logs/dm-creator-trials/$Run"}
  if($interactTrial){$trialHome=Join-Path $nativeRoot "runtime-logs/interact-trials/$Run"}
  if($combatTextTrial){$trialHome=Join-Path $nativeRoot "runtime-logs/combat-text-trials/$Run"}
  if($serverNuiTrial){$trialHome=Join-Path $nativeRoot "runtime-logs/nui-trials/$Run"}
  if($associateTrial){$trialHome=Join-Path $nativeRoot "runtime-logs/associate-inventory-trials/$Run"}
  if($effectTrial){$trialHome=Join-Path $nativeRoot "runtime-logs/effect-icon-trials/$Run"}
  if($playersTrial){$trialHome=Join-Path $nativeRoot "runtime-logs/players-trials/$Run"}
  if($journalModule){$trialHome=Join-Path $nativeRoot "runtime-logs/journal-trials/$Run"}
  $profilePattern='(?i)(?:^|\s)-userdirectory\s+"('+[regex]::Escape($trialHome)+')"(?=\s|$)'
 }
 $denseEndpoints=@(Get-NetUDPEndpoint -LocalPort $densePort -ErrorAction SilentlyContinue | Where-Object {$_.LocalAddress -in @('127.0.0.1','0.0.0.0')})
 $denseOwners=@(Get-CimInstance Win32_Process -Filter "Name = 'nwserver.exe'" | Where-Object {
  $_.ProcessId -in $denseEndpoints.OwningProcess -and $_.ExecutablePath -eq $denseServer -and $_.CommandLine -and
  $_.CommandLine -match $profilePattern -and
  $_.CommandLine -match ('(?:^|\s)-module\s+"?'+$trialModule+'"?(?:\s|$)') -and
  $_.CommandLine -match '(?:^|\s)-publicserver\s+0(?:\s|$)'
 })
 if($denseEndpoints.Count -ne 1 -or $denseOwners.Count -ne 1 -or
    (Get-FileHash -LiteralPath $denseServer -Algorithm SHA256).Hash -ne '98951511AE7D06A251355F12D4F3E4B96269A2414FA3058E641AFD70098690F6'){
  throw "Renderer checks require the running owned $trialModule server on UDP $densePort."
 }
 $activeHome=[regex]::Match($denseOwners[0].CommandLine,$profilePattern).Groups[1].Value
 if($dmPopupTrial -and ($denseOwners[0].CommandLine -notmatch '(?:^|\s)-maxclients\s+1(?:\s|$)' -or
    $denseOwners[0].CommandLine -notmatch '(?:^|\s)-servervault\s+0(?:\s|$)' -or
    $denseOwners[0].CommandLine -notmatch '(?:^|\s)-autosaveinterval\s+0(?:\s|$)')){
  throw 'Expected the isolated one-player DensePerf DM trial.'
 }
 if($levelClassTrial -and ($denseOwners[0].CommandLine -notmatch '(?:^|\s)-servervault\s+0(?:\s|$)' -or
    $denseOwners[0].CommandLine -notmatch '(?:^|\s)-autosaveinterval\s+0(?:\s|$)' -or
    $denseOwners[0].CommandLine -notmatch '(?:^|\s)-servername\s+"DensePerf Renderer Trial"(?:\s|$)' -or
    $denseOwners[0].CommandLine -match '(?:^|\s)-playerpassword\s')){
  throw 'Level Class requires the standard local-vault DensePerf RendererTrial.'
 }
 if($isolatedTrial){
  $trialReceipt=Get-Content -LiteralPath (Join-Path $activeHome 'launch.json') -Raw | ConvertFrom-Json
  if($trialReceipt.processId -ne $denseOwners[0].ProcessId -or
     [long]$trialReceipt.startedUtcTicks -ne (Get-Process -Id $denseOwners[0].ProcessId).StartTime.ToUniversalTime().Ticks){
   throw "The isolated $trialModule renderer trial process does not match its launch receipt."
  }
 }
 if($associateTrial -or $effectTrial -or $journalModule -or $playersTrial -or $combatTextTrial -or $interactTrial -or $serverNuiTrial){
  if($serverNuiTrial){
   if($denseOwners[0].CommandLine -notmatch '(?:^|\s)-maxclients\s+1(?:\s|$)'){throw 'Expected the isolated solo NUI trial.'}
   foreach($name in 'override/godot_nui_jui.jui','client/override/godot_nui_jui.jui'){
    if((Get-FileHash -LiteralPath (Join-Path $activeHome $name)).Hash -ne '0681DDA6631D46B142C472B081FE9F5E8D3507193641694025521E4CD72595C8'){
     throw 'The server NUI trial requires the original grandchild JUI in both catalogs.'
    }
   }
  }
  if($interactTrial -and $denseOwners[0].CommandLine -notmatch '(?:^|\s)-maxclients\s+1(?:\s|$)'){throw 'Expected the isolated solo Interact trial.'}
  if($storeTrial -and $denseOwners[0].CommandLine -notmatch '(?:^|\s)-maxclients\s+1(?:\s|$)'){
   throw 'Expected the isolated solo merchant trial.'
  }
  if($playersTrial -and $denseOwners[0].CommandLine -notmatch '(?:^|\s)-oneparty\s+0(?:\s|$)'){
   throw 'The Players trial needs independent parties.'
  }
  if($playersTrial -and $env:NWNANALOG_ALLOY_PLAYERS_PEER -ceq '1' -and
     $denseOwners[0].CommandLine -notmatch '(?:^|\s)-maxclients\s+2(?:\s|$)'){
   throw 'Expected the owned two-player trial.'
  }
  if($combatTextTrial -and $denseOwners[0].CommandLine -notmatch '(?:^|\s)-maxclients\s+1(?:\s|$)'){throw 'Expected the isolated solo feedback trial.'}
  $moduleHash=if($flightTrial){'822370BFD2812E134F4D5E984919B0DE36CB034B336A74A6D52840DA53533CFE'}
              elseif($serverNuiModelTrial){'78AF972547F2161A123F0FD70B528EBDF353EFD6D943D1472E8ABEFF4ED18A4D'}
              elseif($serverNuiLookTrial){'43526DC8BCE8BFF07E62FC42EE0E8753F762419F48E47516953EB95E8D2C0B1D'}
              elseif($serverNuiItemTrial){'F173D0448BD5614F0B13A94D88FFEE5C1766B8E82826786898900892275B07AA'}
              elseif($serverNuiTrial){'71623937F71BF943C8437FAAEB130280251F2327B2636F4DA614A6FC70BD869B'}
              elseif($cameraAttachTrial){'C33BA392FEC3632BAF4ACFB2A72803F64B31E8C89988B65C66D56E2911D93722'}
              elseif($interactTrial){'FCF8ECABB6781E99067AC6F6F700A09E3DC497D69B238A684720405B8090C718'}
              elseif($combatTextTrial){'0923E003EF612D80E5B1423661B05AB6492CBC4FF95EDF7E9857751B3FE2A237'}
              elseif($playersTrial){'FB7B70F447E09ECDC292ABD498BF71CE1F68BBC936BA23C14BB12E7FC78BE451'}
              elseif($journalTrial -and $env:NWNANALOG_ALLOY_JOURNAL_OVERFLOW -ceq '1'){'A0FFA191009EAFE2636F4EA48A869A024A459CF1828143EACFF7695E42A5B1FD'}
              elseif($storeTrial -and $env:NWNANALOG_ALLOY_STORE_STACK -ceq '1'){'78C3DF1DDAA021129891A02D0C05C1A9517A5DC63A1D35473B17E6553EEB8048'}
              elseif($storeTrial -and $env:NWNANALOG_ALLOY_STORE_RESTRICTED -ceq '1'){'D8A7448FEF03B49CD6AA6DAE02A8EB74DF2CB5DE59F5666584AC9A6DCCBB2EC4'}
              elseif($conversationTrial -and $env:NWNANALOG_ALLOY_CONVERSATION_VARIANT -ceq 'overflow'){'9B5C86DF0A8FECA67449BFBCAFA9A6D53E83E36E2A7B7A3AA95A1BC9B3334215'}
              elseif($conversationTrial -and $env:NWNANALOG_ALLOY_CONVERSATION_VARIANT -ceq 'end'){'765E05C9957AEFE60A9A0A4048284E6A6DCA7C234DCBD1505912412F9C045AAB'}
              elseif($journalModule){'534BD3868FE3BF8C751E215A7AC3AE12DF5AA21857490B8157EA5A3A6CD88F0E'}
              elseif($effectTrial){'4CA09495E6A6F39602061CED22C5088AD17598738F5B2A2AF430CBC4DCC0B5CC'}
              else{'B586C212C5F7C77A2D17ACCD3754CB3991EFCEB2CF523FAE7A3B9AF26007E490'}
  if((Get-FileHash -LiteralPath (Join-Path $activeHome "modules/$trialModule.mod")).Hash -ne $moduleHash -or
     (Get-FileHash -LiteralPath (Join-Path $activeHome "client/nwm/$trialModule.nwm")).Hash -ne $moduleHash -or
     -not (Select-String -LiteralPath (Join-Path $activeHome 'logs/nwengineLog.txt') -Pattern ('Loading Module: '+$trialModule+'(?:\s|$)') -Quiet)){
   throw "The isolated server did not load the expected $trialModule module."
  }
 }else{
  # Only the isolated one-player launcher may select the verified --stage grid.
  $expectedDenseHash=if($dmPopupTrial -and $trialReceipt.stagedTerrain -is [bool] -and $trialReceipt.stagedTerrain){
   'E344F3E6BD61F052B00744BC1F0443A2F22ABDF80B8DE8DF564B932E452F014E'
  }else{(Get-FileHash -LiteralPath (Join-Path $denseHome 'modules/DensePerf.mod')).Hash}
  if((Get-FileHash -LiteralPath (Join-Path $activeHome 'modules/DensePerf.mod')).Hash -ne $expectedDenseHash -or
     -not (Select-String -LiteralPath (Join-Path $activeHome 'logs/nwengineLog.txt') -Pattern 'Loading Module: DensePerf(?:\s|$)' -Quiet)){
   throw 'The local server did not load the expected DensePerf module.'
  }
 }
}
if($DirectHandoffCheck-or$LevelUpSourceCheck-or$ScriptFloatingCheck-or$ScriptFloatingVisual){
 . (Join-Path $PSScriptRoot 'tools/native-level-up-no-build.ps1')
 Assert-NativeLevelUpNoBuild -Root $PSScriptRoot
}elseif($serverNuiTrial){
 # Keep the installed client and its loaded extension files untouched.
 & (Join-Path $PSScriptRoot 'tools/alloy/stage-nui-check.ps1') -Run $Run
}else{
 & (Join-Path $PSScriptRoot 'tools/build-window-modes.ps1')
 if(-not$GdParticles){& (Join-Path $PSScriptRoot 'tools/ensure-particle-kernel.ps1')}
 & (Join-Path $PSScriptRoot 'tools/ensure-resource-index.ps1')
}
if(-not$Run){$Run='native-session-'+[DateTimeOffset]::UtcNow.ToUnixTimeMilliseconds()}
$nativeStart=[Diagnostics.ProcessStartInfo]::new()
$nativeStart.FileName=Join-Path $nativeRoot 'node_modules/electron/dist/electron.exe'
$nativeStart.WorkingDirectory=$nativeRoot;$nativeStart.UseShellExecute=$false;$nativeStart.CreateNoWindow=$true
$nativeStart.Environment.Remove('ELECTRON_RUN_AS_NODE')|Out-Null
$nativeStart.Environment['NWN_PARTICLE_KERNEL']=if($GdParticles){'gd'}else{'compiled'}
if($Headless){$nativeStart.ArgumentList.Add('--disable-gpu')}
$nativeStart.ArgumentList.Add((Join-Path $PSScriptRoot 'tools/native-session-bootstrap.cjs'))
$nativeStart.ArgumentList.Add('--run='+$Run)
if($PSBoundParameters.ContainsKey('EngineRuntime')-or$env:NWN_GODOT_RUNTIME){$nativeStart.ArgumentList.Add('--native-runtime='+$nativeRuntime)}
if($PSBoundParameters.ContainsKey('PerformanceRuntime')){$nativeStart.ArgumentList.Add('--performance-runtime='+$PerformanceRuntime.ToLowerInvariant())}
if($PSBoundParameters.ContainsKey('RenderThread')){$nativeStart.ArgumentList.Add('--render-thread='+$RenderThread.ToLowerInvariant())}
if($PSBoundParameters.ContainsKey('DriveCollision')){$nativeStart.ArgumentList.Add('--drive-collision='+$DriveCollision.ToLowerInvariant())}
if($PSBoundParameters.ContainsKey('DriveHeightPlan')){$nativeStart.ArgumentList.Add('--drive-height-plan='+$DriveHeightPlan.ToLowerInvariant())}
if($PSBoundParameters.ContainsKey('DrivePreviewHeightIndex')){$nativeStart.ArgumentList.Add('--drive-preview-height-index='+$DrivePreviewHeightIndex.ToLowerInvariant())}
if($PSBoundParameters.ContainsKey('LightInputRegistry')){$nativeStart.ArgumentList.Add('--light-input-registry='+$LightInputRegistry.ToLowerInvariant())}
if($PSBoundParameters.ContainsKey('WorldSnapshotPreparation')){$nativeStart.ArgumentList.Add('--world-snapshot-preparation='+$WorldSnapshotPreparation.ToLowerInvariant())}
if($PSBoundParameters.ContainsKey('WorldSnapshotVerifiedPacket')){$nativeStart.ArgumentList.Add('--world-snapshot-verified-packet='+$WorldSnapshotVerifiedPacket.ToLowerInvariant())}
if($PSBoundParameters.ContainsKey('DetailedProfiling')){$nativeStart.ArgumentList.Add('--detailed-profiling='+$DetailedProfiling.ToLowerInvariant())}
if($PSBoundParameters.ContainsKey('LoadingPipeline')){$nativeStart.ArgumentList.Add('--loading-pipeline='+$LoadingPipeline.ToLowerInvariant())}
if($SharedAnimationPreparation){$nativeStart.ArgumentList.Add('--shared-animation-preparation=true')}
if($NativeDrawCache){$nativeStart.ArgumentList.Add('--native-draw-cache=prepared')}
if($PSBoundParameters.ContainsKey('NativeCacheGiB')){$nativeStart.ArgumentList.Add('--native-draw-cache-gib='+$NativeCacheGiB)}
if($SharedParticles){$nativeStart.ArgumentList.Add('--particle-presentation=shared');$nativeStart.ArgumentList.Add('--particle-lighting=pooled')}
if($ParticleSimReuse){$nativeStart.ArgumentList.Add('--particle-sim-reuse=on')}
if($CombinedBackpack){$nativeStart.ArgumentList.Add('--combined-backpack')}
if($CustomRenderer){& (Join-Path $PSScriptRoot 'tools/custom-renderer/ensure-terrain-reader.ps1')}
if($CustomRenderer){$nativeStart.ArgumentList.Add('--custom-renderer')}
if($RenderProfile){$nativeStart.ArgumentList.Add('--render-profile='+$RenderProfile)}
elseif($GdParticles){$nativeStart.ArgumentList.Add('--render-profile=legacy')}
if($Lighting){$nativeStart.ArgumentList.Add('--native-lighting='+$Lighting)}
if($PSBoundParameters.ContainsKey('ShadowLights')){$nativeStart.ArgumentList.Add('--native-shadow-lights='+$ShadowLights)}
if($nativeRuntime-eq'release'){$nativePackage=& (Join-Path $PSScriptRoot 'tools/prepare-release-test.ps1');$nativeStart.ArgumentList.Add('--native-runtime-package='+$nativePackage.selection)}
if(-not$Headless){
 . (Join-Path $PSScriptRoot 'tools/native-window-screen.ps1')
 try {
  $nativeSecondaryScreen=Get-NativeSecondaryScreen
  # A private, unfocused NUI visit can use another secondary when a player is on the largest one.
  if($serverNuiTrial -and $env:NWNANALOG_NUI_TRIAL_SCREEN -cmatch '^(0|[1-9][0-9]?)$'){
   foreach($screen in (Get-NativeScreenTopology | ConvertFrom-Json)){
    if(!$screen.primary -and $screen.index -eq [int]$env:NWNANALOG_NUI_TRIAL_SCREEN){$nativeSecondaryScreen=$screen.index}
   }
  }
 }
 catch {
  if(-not $AlloyRenderer){throw}
  Write-Warning 'Display discovery failed. Using the default display for Alloy.'
  $nativeSecondaryScreen=-1
 }
 if($DenseRendererCheck){
  if($nativeSecondaryScreen -lt 0){throw 'DenseRendererCheck requires a secondary display.'}
  $nativeStart.ArgumentList.Add('--dense-renderer-trial')
 }
 if($AlloyLiveCheck){
  $nativeStart.ArgumentList.Add('--alloy-live-trial')
 }
 if($nativeSecondaryScreen-ge0){$nativeStart.ArgumentList.Add('--native-screen='+$nativeSecondaryScreen)}
}
if($AlloyRenderer){
 if(-not $serverNuiTrial){
  & (Join-Path $nativeRoot 'alloy-host/build.ps1')
  & (Join-Path $PSScriptRoot 'tools/alloy/ensure-alloy.ps1')
 }
 $nativeStart.ArgumentList.Add('--alloy-renderer')
}
if($LocalOnly-and-not($MenuCheck-or$LocalCheck-or$ActionCheck-or$CreationCheck-or$DirectHandoffCheck-or$LevelUpSourceCheck-or$ScriptFloatingCheck-or$ScriptFloatingVisual)){$nativeStart.ArgumentList.Add('--local-only')}
if($PlayerName){$nativeStart.ArgumentList.Add('--player-name='+$PlayerName)}
if($Server){$nativeStart.ArgumentList.Add('--server='+$Server)}
if($MenuCheck){
 $nativeStart.ArgumentList.Add('--menu-check')
 if($AlloyRenderer -and $LocalOnly -and $Server -ceq '127.0.0.1:5135' -and $env:NWNANALOG_ALLOY_DETAILS_CHECK -eq '1'){
  $nativeStart.ArgumentList.Add('--local-only')
 }
}
if($menuExitCheck){$nativeStart.ArgumentList.Add('--menu-exit-check')}
if($CorrectionCheck){if(-not$ActionCheck){throw 'Correction checks require isolated local action mode'};$nativeStart.ArgumentList.Add('--action-correction-check')}
if($RadialCheck){if(-not$ActionCheck){throw 'Radial checks require isolated local action mode'};$nativeStart.ArgumentList.Add('--action-radial-check')}
if($QuickbarCheck){if(-not$ActionCheck-or-not$Headless){throw 'Quickbar checks require the owned headless local action mode'};$nativeStart.ArgumentList.Add('--action-quickbar-check')}
if($PolymorphCheck){if(-not$ActionCheck-or-not$Headless-or$QuickbarCheck){throw 'Polymorph requires its isolated headless local action mode'};$nativeStart.ArgumentList.Add('--action-polymorph-check')}
if($CombatPresentationCheck){if(-not$ActionCheck-or-not$Headless-or$QuickbarCheck-or$PolymorphCheck-or$WorldRadialCheck){throw 'CombatPresentation requires its isolated headless local action mode'};$nativeStart.ArgumentList.Add('--action-combat-presentation-check')}
if($NpcCombatCheck){if(-not$ActionCheck-or-not$Headless-or$QuickbarCheck-or$PolymorphCheck-or$WorldRadialCheck-or$CombatPresentationCheck-or$AssociateRecordCheck-or-not$NpcCombatDistinctAudit-or-not$ProtectedKeyFile){throw 'NPC combat requires its isolated headless loopback mode and explicit protected participant/audit'};$nativeStart.ArgumentList.Add('--action-npc-combat-check');$nativeStart.ArgumentList.Add('--npc-combat-distinct-audit='+[IO.Path]::GetFullPath($NpcCombatDistinctAudit))}
elseif($NpcCombatDistinctAudit){throw 'NPC combat audit requires its isolated check'}
if($AssociateRecordCheck){if(-not$ActionCheck-or-not$Headless-or$QuickbarCheck-or$PolymorphCheck-or$WorldRadialCheck-or$CombatPresentationCheck-or-not$AssociateRecordDirectory-or-not$AssociateRecordDistinctAudit){throw 'Associate Record requires its isolated owned headless directory'};$nativeStart.ArgumentList.Add('--action-associate-record-check');$nativeStart.ArgumentList.Add('--associate-record-directory='+[IO.Path]::GetFullPath($AssociateRecordDirectory));$nativeStart.ArgumentList.Add('--associate-record-distinct-audit='+[IO.Path]::GetFullPath($AssociateRecordDistinctAudit))}
elseif($AssociateRecordDirectory-or$AssociateRecordDistinctAudit){throw 'Associate Record directory/audit requires its isolated check'}
if($WorldRadialCheck){if(-not$ActionCheck-or-not$Headless-or$QuickbarCheck-or$PolymorphCheck){throw 'WorldRadial requires its isolated headless local action mode'};$nativeStart.ArgumentList.Add('--action-world-radial-check')}
if($RadialCaster-ne'standard'){if(-not$ActionCheck-or-not$RadialCheck){throw 'Radial spell fixtures require owned local radial checks'};$nativeStart.ArgumentList.Add('--radial-caster='+$RadialCaster)}
if($FeatCheck){if(-not$ActionCheck){throw 'Feat checks require isolated local action mode'};$nativeStart.ArgumentList.Add('--action-feat-check')}
if($BarterCheck){if(-not$ActionCheck){throw 'Barter checks require isolated local action mode'};$nativeStart.ArgumentList.Add('--action-barter-check')}
if($PlayersCheck){$nativeStart.ArgumentList.Add('--action-players-check')}
if($LobbyPagesCheck){if(-not $ActionCheck -or $Headless -or $BarterCheck -or -not $BarterPeerKeyFile){throw 'Lobby page checks require the graphical owned action fixture and a protected participant key'};$nativeStart.ArgumentList.Add('--action-lobby-pages-check')}
if($LocalDeleteCheck){if(-not $LocalVaultCheck -or -not $ActionCheck -or $Headless){throw 'Local Delete requires the graphical owned local-vault check'};$nativeStart.ArgumentList.Add('--action-local-delete-check')}
if($LocalVaultCheck){if(-not$ActionCheck){throw 'Local vault checks require the owned action fixture'};$nativeStart.ArgumentList.Add('--action-local-vault-check')}
if($LocalCheck){$nativeStart.ArgumentList.Add('--local-check')}
if($ActionCheck){$nativeStart.ArgumentList.Add('--action-check')}
if($CreationPackage-ne'manual'-and-not$CreationCheck){throw 'Package route requires the isolated creation check'}
if(($CreationDirectory-or$CreationPort-ne5121-or$CreationReconnectFrom)-and(-not$CreationCheck-or-not$CreationDirectory-or$CreationPort-ne5129)){throw 'Vault parameters require the isolated creation check on5129'}
if($LevelUpSourceCheck){$nativeStart.ArgumentList.Add('--level-source-check');$nativeStart.ArgumentList.Add('--level-source-case='+$LevelUpSourceCase);$nativeStart.ArgumentList.Add('--level-source-directory='+[IO.Path]::GetFullPath($LevelUpSourceDirectory))}
if($DirectHandoffCheck){$nativeStart.ArgumentList.Add('--direct-handoff-check');$nativeStart.ArgumentList.Add('--direct-handoff-directory='+[IO.Path]::GetFullPath($DirectHandoffDirectory));$nativeStart.ArgumentList.Add('--direct-handoff-scenario='+$DirectHandoffScenario)}
if($ScriptFloatingCheck){$nativeStart.ArgumentList.Add('--script-floating-check');$nativeStart.ArgumentList.Add('--script-floating-directory='+[IO.Path]::GetFullPath($ScriptFloatingDirectory))}
if($ScriptFloatingVisual){$nativeStart.ArgumentList.Add('--script-floating-visual');$nativeStart.ArgumentList.Add('--script-floating-directory='+[IO.Path]::GetFullPath($ScriptFloatingDirectory));$nativeStart.ArgumentList.Add('--visual-seconds='+$VisualSeconds)}
if($OrdinarySpeechCheck){$nativeStart.ArgumentList.Add('--ordinary-speech-check')}
if($CreationCheck){$nativeStart.ArgumentList.Add('--creation-check');$nativeStart.ArgumentList.Add('--creation-class='+$CreationClass);$nativeStart.ArgumentList.Add('--creation-package='+$CreationPackage);if($CreationDirectory){$nativeStart.ArgumentList.Add('--creation-directory='+[IO.Path]::GetFullPath($CreationDirectory));$nativeStart.ArgumentList.Add('--creation-port=5129')};if($CreationReconnectFrom){$nativeStart.ArgumentList.Add('--creation-reconnect-from='+[IO.Path]::GetFullPath($CreationReconnectFrom))}}
if($NuiCheck){if(-not$ActionCheck){throw 'NUI checks require isolated action mode'};$nativeStart.ArgumentList.Add('--action-nui-check')}
if($EffectsCheck){if(-not$ActionCheck-or$NuiCheck){throw 'Effects checks require isolated action mode'};$nativeStart.ArgumentList.Add('--action-effects-check')}
if($ParticleCrowdCheck){if(-not$EffectsCheck-or-not$Profile){throw 'Particle crowd requires EffectsCheck and Profile'};$nativeStart.ArgumentList.Add('--action-particle-crowd')}
if($RangedCheck){if(-not$ActionCheck-or$NuiCheck-or$EffectsCheck){throw 'Ranged checks require isolated action mode'};$nativeStart.ArgumentList.Add('--action-ranged-check');$nativeStart.ArgumentList.Add('--ranged-weapon='+$RangedWeapon)}
elseif($RangedWeapon-ne'bow'){throw 'Alternate ranged weapon requires an isolated ranged check'}
if($DeflectionCheck){if(-not$RangedCheck-or$RangedWeapon-ne'bow'){throw 'Deflection requires the isolated bow check'};$nativeStart.ArgumentList.Add('--action-deflection-check')}
if($MissCheck){if(-not$RangedCheck-or$RangedWeapon-ne'sling'-or$DeflectionCheck){throw 'Miss scenario requires the isolated sling check'};$nativeStart.ArgumentList.Add('--action-miss-check')}
if($ParryCheck){if(-not$ActionCheck-or$NuiCheck-or$EffectsCheck-or$RangedCheck){throw 'Parry requires one isolated melee check'};$nativeStart.ArgumentList.Add('--action-parry-check')}
if($SpecialAttackCheck){if(-not$ActionCheck-or$NuiCheck-or$EffectsCheck-or$RangedCheck-or$ParryCheck){throw 'Special attacks require one isolated melee check'};$nativeStart.ArgumentList.Add('--action-special-attack-check');$nativeStart.ArgumentList.Add('--special-attack-kind='+$SpecialAttackKind)}
if($ShieldCheck){if(-not$RangedCheck-or$RangedWeapon-ne'bow'-or$DeflectionCheck-or$MissCheck){throw 'Shield requires one isolated bow check'};$nativeStart.ArgumentList.Add('--action-shield-check');$nativeStart.ArgumentList.Add('--shield-kind='+$ShieldKind)}
if($LocalCycles-ne1){$nativeStart.ArgumentList.Add('--local-cycles='+$LocalCycles)}
if($LocalStreamAbort){$nativeStart.ArgumentList.Add('--local-stream-abort')}
if($LocalCancelCheck){$nativeStart.ArgumentList.Add('--local-cancel-check')}
if($Headless){$nativeStart.ArgumentList.Add('--native-headless')}
if($Debugger){$nativeStart.ArgumentList.Add('--native-debugger')}
if($Profile){$nativeStart.ArgumentList.Add('--native-profile')}
if($env:NWN_RECORD_LOADING-eq'1'){$nativeStart.ArgumentList.Add('--record-loading')}
if($ProtectedKeyFile){
 $nativePipeName='nwn-private-login-'+[Guid]::NewGuid().ToString('N')
 $nativeStart.ArgumentList.Add('--private-login-pipe='+$nativePipeName)
 try{
  $nativeSecure=Get-Content -LiteralPath $ProtectedKeyFile -Raw|ConvertTo-SecureString
  $nativePlain=[Net.NetworkCredential]::new('', $nativeSecure).Password
  $nativePayload=@{cdKey=$nativePlain}|ConvertTo-Json -Compress
 }finally{$nativePlain='';if($nativeSecure){$nativeSecure.Dispose()}}
 $nativePipe=[IO.Pipes.NamedPipeServerStream]::new($nativePipeName,[IO.Pipes.PipeDirection]::Out,1,[IO.Pipes.PipeTransmissionMode]::Byte,([IO.Pipes.PipeOptions]::Asynchronous -bor [IO.Pipes.PipeOptions]::CurrentUserOnly))
}
if($BarterPeerKeyFile){
 $barterPipeName='nwn-private-login-'+[Guid]::NewGuid().ToString('N')
 $nativeStart.ArgumentList.Add('--barter-peer-key-pipe='+$barterPipeName)
 try{
  $barterSecure=Get-Content -LiteralPath $BarterPeerKeyFile -Raw|ConvertTo-SecureString
  $barterPlain=[Net.NetworkCredential]::new('', $barterSecure).Password
  $barterPayload=@{cdKey=$barterPlain}|ConvertTo-Json -Compress
 }finally{$barterPlain='';if($barterSecure){$barterSecure.Dispose()}}
 $barterPipe=[IO.Pipes.NamedPipeServerStream]::new($barterPipeName,[IO.Pipes.PipeDirection]::Out,1,[IO.Pipes.PipeTransmissionMode]::Byte,([IO.Pipes.PipeOptions]::Asynchronous -bor [IO.Pipes.PipeOptions]::CurrentUserOnly))
}
$nativeOwnedSeconds=if($DirectHandoffCheck){480}else{360}
$nativeOwnedDeadline=[DateTime]::UtcNow.AddSeconds($nativeOwnedSeconds)
$nativeProcess=$null
try{
$nativeProcess=[Diagnostics.Process]::Start($nativeStart)
if($ProtectedKeyFile){
 try{
  $nativeTimeout=[Threading.CancellationTokenSource]::new(20000)
  $nativePipe.WaitForConnectionAsync($nativeTimeout.Token).GetAwaiter().GetResult()
  $nativeBytes=[Text.Encoding]::UTF8.GetBytes($nativePayload)
  $nativePipe.Write($nativeBytes,0,$nativeBytes.Length)
 }finally{$nativePayload='';if($nativeBytes){[Array]::Clear($nativeBytes,0,$nativeBytes.Length)};$nativePipe.Dispose();if($nativeTimeout){$nativeTimeout.Dispose()}}
}
if($BarterPeerKeyFile){
 try{
  $barterTimeout=[Threading.CancellationTokenSource]::new(20000)
  $barterPipe.WaitForConnectionAsync($barterTimeout.Token).GetAwaiter().GetResult()
  $barterBytes=[Text.Encoding]::UTF8.GetBytes($barterPayload)
  $barterPipe.Write($barterBytes,0,$barterBytes.Length)
 }finally{$barterPayload='';if($barterBytes){[Array]::Clear($barterBytes,0,$barterBytes.Length)};$barterPipe.Dispose();if($barterTimeout){$barterTimeout.Dispose()}}
}
if($DirectHandoffCheck-or$ScriptFloatingCheck-or$ScriptFloatingVisual){
 $nativeRemaining=[Math]::Max(1,[Math]::Min([int]::MaxValue,($nativeOwnedDeadline-[DateTime]::UtcNow).TotalMilliseconds))
 if(-not$nativeProcess.WaitForExit([int]$nativeRemaining)){throw 'Owned native check exceeded its broker deadline; no retry'}
}else{$nativeProcess.WaitForExit()}
$nativeExitCode=$nativeProcess.ExitCode
}finally{
 if(($DirectHandoffCheck-or$ScriptFloatingCheck-or$ScriptFloatingVisual)-and$nativeProcess-and-not$nativeProcess.HasExited){
  $nativeOwned=Get-CimInstance Win32_Process -Filter ('ProcessId='+$nativeProcess.Id)
  if($nativeOwned.ExecutablePath-eq$nativeStart.FileName-and$nativeOwned.CommandLine.Contains((Join-Path $PSScriptRoot 'tools/native-session-bootstrap.cjs'))-and$nativeOwned.CommandLine.Contains('--run='+$Run)-and[Math]::Abs(($nativeOwned.CreationDate.ToUniversalTime()-$nativeProcess.StartTime.ToUniversalTime()).TotalMilliseconds)-lt1000){$nativeProcess.Kill($true);$nativeProcess.WaitForExit(10000)|Out-Null}else{throw 'Owned ScriptFloating broker identity changed; unrelated processes preserved'}
 }
}
exit $nativeExitCode
