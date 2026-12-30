# Isolated, functional-only Alloy visit. Never reuse the DensePerf server or an actions profile.
param(
 [ValidatePattern('^alloy-join-functional-gui39[a-z0-9-]{1,48}$')]
 [string]$Run,
 [switch]$Transfer,
 [switch]$Players,
 [switch]$PlayerPeer,
 [switch]$Barter,
 [switch]$Invitations,
 [ValidateSet('replies','withdraw','escape','preference','hidden')]
 [string]$InvitationCase='replies',
 [switch]$EffectIcons,
 [switch]$CombatText,
 [switch]$ServerNui,
 [switch]$Store,
 [switch]$StoreDrag,
 [switch]$StoreMenu,
 [switch]$StoreStack,
 [switch]$StoreSplit,
 [switch]$StoreRestricted,
 [switch]$Identify,
 [switch]$Conversation,
 [switch]$ConversationStock,
 [switch]$ConversationHidden,
 [switch]$ConversationOverflow,
 [switch]$ConversationEnd,
 [switch]$Journal,
 [switch]$JournalOverflow,
 [switch]$ServerNuiItem,
 [switch]$ServerNuiLook,
 [switch]$ServerNuiModel,
 [switch]$ServerNuiTravel
)
if($ServerNuiTravel){$ServerNuiModel=$true}
if($ServerNuiModel){$ServerNuiLook=$true}
if($ServerNuiLook){$ServerNuiItem=$true}
if($ServerNuiItem){$ServerNui=$true}
$dialogVariants=@($ConversationStock,$ConversationHidden,$ConversationOverflow,$ConversationEnd) | Where-Object {$_}
if(@($dialogVariants).Count -gt 1){throw 'Choose just one conversation variant.'}
if($dialogVariants){$Conversation=$true}
$conversationVariant=if($ConversationStock){'stock'}elseif($ConversationHidden){'hidden'}elseif($ConversationOverflow){'overflow'}elseif($ConversationEnd){'end'}else{'custom'}
if($JournalOverflow){$Journal=$true}
if($StoreSplit){$StoreStack=$true}
$storeVariants=@($StoreMenu,$StoreDrag,$StoreStack,$StoreRestricted) | Where-Object {$_}
if(@($storeVariants).Count -gt 1){throw 'Choose only one of StoreMenu, StoreDrag, StoreStack (or StoreSplit) or StoreRestricted.'}
if($storeVariants){$Store=$true}
$ErrorActionPreference='Stop'
$client=[IO.Path]::GetFullPath((Join-Path $PSScriptRoot '../..'))
$root=Split-Path $client -Parent
if($Transfer -and ($env:NWNANALOG_TRANSFER_TRIAL -ceq '1' -or ($PSBoundParameters.Keys | Where-Object {$_ -notin 'Run','Transfer'}))){
 throw 'Use the solo inventory transfer fixture separately.'
}
if($ServerNui -and ($PSBoundParameters.Keys | Where-Object {$_ -notin 'Run','ServerNui','ServerNuiItem','ServerNuiLook','ServerNuiModel','ServerNuiTravel'})){throw 'Run the solo server NUI fixture separately.'}
if($CombatText -and ($PSBoundParameters.Keys | Where-Object {$_ -notin 'Run','CombatText'})){throw 'Run the solo combat text fixture separately.'}
if($Conversation -and ($Journal -or $EffectIcons -or $Players -or $PlayerPeer -or $Invitations -or $Barter -or $Identify -or $Store)){
 throw 'Use the isolated Conversation fixture by itself with one player.'
}
if($Store -and ($Journal -or $EffectIcons -or $Players -or $Identify)){throw 'Use the isolated Store fixture by itself.'}
if($Identify -and ($Journal -or $EffectIcons -or $Players)){throw 'Use the isolated Identify fixture by itself.'}
if($Journal -and $EffectIcons){throw 'Use a separate isolated trial for each fixture.'}
if($PSBoundParameters.ContainsKey('InvitationCase') -and -not $Invitations){throw 'Use -Invitations to select the popup trial.'}
if($Invitations -and -not $PlayerPeer){throw 'Invitations require the second isolated participant.'}
if($Barter -and (-not $PlayerPeer -or $Invitations)){throw 'Barter requires -Players -PlayerPeer without invitations.'}
if($PlayerPeer -and -not $Players){throw 'The participant requires the isolated Players trial.'}
if($Players -and ($Journal -or $EffectIcons)){throw 'Use the isolated Players fixture by itself.'}
if($ServerNui){
 $module='GodotNui6'
 $fixture=Join-Path $root 'runtime-logs/local-multiplayer-server/modules/GodotNui6.mod'
 $hash='71623937F71BF943C8437FAAEB130280251F2327B2636F4DA614A6FC70BD869B'
 $jui=Join-Path $root 'runtime-logs/local-multiplayer-server/override/godot_nui_jui.jui'
 $juiHash='0681DDA6631D46B142C472B081FE9F5E8D3507193641694025521E4CD72595C8'
 if((Get-FileHash -LiteralPath $jui).Hash -ne $juiHash){throw 'Unexpected server NUI grandchild resource.'}
 $folder='nui-trials'
 $label='Server NUI'
 $prefix=if($ServerNuiModel){'nui-model-'}elseif($ServerNuiLook){'nui-look-'}elseif($ServerNuiItem){'nui-item-'}else{'nui-'}
}elseif($Players){
 $module='GodotPlayers8'
 $fixture=Join-Path $root 'runtime-logs/native-playability-actions-server/modules/GodotPlayers8.mod'
 $hash='FB7B70F447E09ECDC292ABD498BF71CE1F68BBC936BA23C14BB12E7FC78BE451'
 $folder='players-trials'
 $label='Players'
 $prefix=if($Barter){'barter-'}else{'players-'}
}elseif($Journal -or $Identify -or $Store -or $Conversation){
 $module='GodotJournal2'
 $fixture=Join-Path $root 'runtime-logs/native-playability-actions-server/modules/GodotJournal2.mod'
 $hash='534BD3868FE3BF8C751E215A7AC3AE12DF5AA21857490B8157EA5A3A6CD88F0E'
 if($StoreStack -or $StoreRestricted){
  $fixture=Join-Path $root 'runtime-logs/local-multiplayer-server/modules/GodotContainers.mod'
  $hash='4FFA4116D44BE2B93B37FBB6FE12BE1AE9DA674EB6D6F9DA4C45BBAE8D66693E'
 }
 $folder='journal-trials'
 $label=if($Store){'Store'}elseif($Identify){'Identify'}elseif($Conversation){'Conversation'}else{'Journal'}
 $prefix=if($Store){'store-'}elseif($Identify){'identify-'}elseif($Conversation){'conversation-'}else{'journal-'}
}elseif($CombatText){
 $module='GodotFeedback1'
 $fixture=Join-Path $root 'runtime-logs/local-multiplayer-server/modules/GodotFeedback1.mod'
 $hash='0923E003EF612D80E5B1423661B05AB6492CBC4FF95EDF7E9857751B3FE2A237'
 $folder='combat-text-trials'
 $label='Combat Text'
 $prefix='combattext-'
}elseif($EffectIcons){
 $module='GodotBuffs1'
 $fixture=Join-Path $root 'runtime-logs/local-multiplayer-server/modules/GodotBuffs1.mod'
 $hash='4CA09495E6A6F39602061CED22C5088AD17598738F5B2A2AF430CBC4DCC0B5CC'
 $folder='effect-icon-trials'
 $label='Effect Icons'
 $prefix='effect-'
}else{
 $module='GodotQuick3'
 $fixture=Join-Path $root 'runtime-logs/native-playability-actions-server/modules/GodotQuick3.mod'
 $hash='B586C212C5F7C77A2D17ACCD3754CB3991EFCEB2CF523FAE7A3B9AF26007E490'
 $folder='associate-inventory-trials'
 $label=if($Transfer){'Inventory Transfer'}else{'Associate Inventory'}
 $prefix=if($Transfer){'transfer-'}else{'associate-'}
}
if(-not $PSBoundParameters.ContainsKey('Run')){$Run='alloy-join-functional-gui39'+$prefix+[guid]::NewGuid().ToString('N').Substring(0,10)}
if($Run -cnotmatch '^alloy-join-functional-gui39[a-z0-9-]{1,48}$'){throw 'Use a unique lowercase HUD check run name.'}
$trial=Join-Path $root "runtime-logs/$folder/$Run"
$install = if ($ServerNui -and $env:NWNANALOG_CATALOG_TEST_INSTALL) {
 [IO.Path]::GetFullPath($env:NWNANALOG_CATALOG_TEST_INSTALL)
} else { [IO.Path]::GetFullPath((Join-Path $root '../FullDecomp/NwnRootInstall')) }
$server=Join-Path $install 'bin/win32/nwserver.exe'
if(Get-NetUDPEndpoint -LocalPort 5135 -ErrorAction SilentlyContinue){throw 'UDP 5135 is occupied. Existing server preserved.'}
if((Get-FileHash -LiteralPath $server).Hash -ne '98951511AE7D06A251355F12D4F3E4B96269A2414FA3058E641AFD70098690F6' -or
   (Get-FileHash -LiteralPath $fixture).Hash -ne $hash){
 throw "Expected the installed original server and the existing authored $module fixture."
}
$trialProfile=Join-Path $root ".cache/alloy-host/trial-profiles/$Run"
if((Test-Path -LiteralPath $trial) -or (Test-Path -LiteralPath $trialProfile) -or
   (Get-ChildItem -LiteralPath (Join-Path $client 'reports') -Filter "$Run.*")){
 throw 'The requested trial name is in use. Use a fresh name.'
}
$null=New-Item -ItemType Directory -Path $trial
if($JournalOverflow){
 # Exercise the other stock slot using CX’s own saved chat position in this private profile.
 $null=New-Item -ItemType Directory -Path $trialProfile
 $null=New-Item -ItemType File -Path (Join-Path $trialProfile 'cx.cfg') -Value "chat.w0.x=650`nchat.w0.y=40`nchat.w0.w=520`nchat.w0.h=300`n"
}
if($ConversationStock -or $ConversationOverflow -or $ConversationEnd){
 # The same private directory native-session-host gives this run to CX.
 $null=New-Item -ItemType Directory -Path $trialProfile
 $null=New-Item -ItemType File -Path (Join-Path $trialProfile 'cx.cfg') -Value "dialog.enabled=0`n"
}
$null=New-Item -ItemType Directory -Path (Join-Path $trial 'modules'),(Join-Path $trial 'client/nwm')
if($ServerNuiItem){
 $itemVariant=if($ServerNuiModel){'model'}elseif($ServerNuiLook){'look'}else{'item'}
 $nuiItemHash=if($ServerNuiModel){'9cb6025f92341b7bb1a46531109ab66be54ecb6f604e0e2f04ae06eff1bec0e9'}
              elseif($ServerNuiLook){'43526dc8bce8bff07e62fc42ee0e8753f762419f48e47516953eb95e8d2c0b1d'}
              else{'f173d0448bd5614f0b13a94d88ffee5c1766b8e82826786898900892275b07aa'}
 @'
import {readFile, writeFile} from 'node:fs/promises';
import {pathToFileURL} from 'node:url';
import {join} from 'node:path';
import {createHash} from 'node:crypto';
const [tool,original,trial,variant,expected]=process.argv.slice(2);
const {generateNuiItemFixture}=await import(pathToFileURL(tool));
const bytes=await generateNuiItemFixture(await readFile(original),variant==='look'||variant==='model',variant==='model');
const verify=b=>{
 if(createHash('sha256').update(b).digest('hex')!==expected)
  throw Error('Unexpected server NUI item module');
};
verify(bytes);
for(const name of ['modules/GodotNui6.mod','client/nwm/GodotNui6.nwm']){
 const file=join(trial,name);
 await writeFile(file,bytes,{flag:'wx'});
 verify(await readFile(file));
}
'@ | node --input-type=module - (Join-Path $PSScriptRoot 'nui_item_fixture.mjs') $fixture $trial $itemVariant $nuiItemHash
 if($LASTEXITCODE){throw 'Could not prepare the isolated server NUI item module.'}
}elseif($StoreStack -or $StoreRestricted){
 $variant=if($StoreRestricted){'restricted'}else{'stack'}
 @"
import {readFile, writeFile} from 'node:fs/promises';
import {pathToFileURL} from 'node:url';
import {join} from 'node:path';
import {createHash} from 'node:crypto';
const [tool,trial,variant]=process.argv.slice(2);
const {createStoreFixture}=await import(pathToFileURL(tool));
const expected=variant==='restricted'?'d8a7448fef03b49cd6aa6dae02a8eb74df2cb5de59f5666584ac9a6dccbb2ec4':
 '78c3df1ddaa021129891a02d0c05c1a9517a5dc63a1d35473b17e6553eeb8048';
const bytes=await createStoreFixture(variant);
const verify=b=>{if(createHash('sha256').update(b).digest('hex')!==expected)throw Error('Unexpected merchant module');};
verify(bytes);
for(const name of ['modules/GodotJournal2.mod','client/nwm/GodotJournal2.nwm']){
 const file=join(trial,name);
 await writeFile(file,bytes,{flag:'wx'});
 verify(await readFile(file));
}
"@ | node --input-type=module - (Join-Path $client 'tools/create-store-server.mjs') $trial $variant
 if($LASTEXITCODE){throw 'Could not prepare the isolated scroll merchant fixture.'}
}elseif($ConversationOverflow -or $ConversationEnd){
 @"
import {readFile, writeFile} from 'node:fs/promises';
import {pathToFileURL} from 'node:url';
import {join} from 'node:path';
import {createHash} from 'node:crypto';
const [tool,original,trial,kind]=process.argv.slice(2);
const {conversationOverflow,conversationEnd}=await import(pathToFileURL(tool));
const variant=(kind==='overflow'?conversationOverflow:conversationEnd)(await readFile(original));
const expected=kind==='overflow'?'9b5c86df0a8feca67449bfbcafa9a6d53e83e36e2a7b7a3aa95a1bc9b3334215':'765e05c9957aefe60a9a0a4048284e6a6dca7c234dcbd1505912412f9c045aab';
if(createHash('sha256').update(variant).digest('hex')!==expected)
 throw Error('Unexpected conversation module');
for(const name of ['modules/GodotJournal2.mod','client/nwm/GodotJournal2.nwm'])
 await writeFile(join(trial,name),variant,{flag:'wx'});
"@ | node --input-type=module - (Join-Path $client 'tools/alloy/conversation_fixture.mjs') $fixture $trial $conversationVariant
 if($LASTEXITCODE){throw 'Could not prepare the isolated conversation module.'}
}elseif($JournalOverflow){
 @"
import {readFile, writeFile} from 'node:fs/promises';
import {pathToFileURL} from 'node:url';
import {join} from 'node:path';
import {createHash} from 'node:crypto';
const [tool,original,trial]=process.argv.slice(2);
const {journalOverflow}=await import(pathToFileURL(tool));
const variant=journalOverflow(await readFile(original));
if(createHash('sha256').update(variant).digest('hex')!=='a0ffa191009eafe2636f4ea48a869a024a459cf1828143eacff7695e42a5b1fd')
 throw Error('Unexpected authored overflow module');
for(const name of ['modules/GodotJournal2.mod','client/nwm/GodotJournal2.nwm'])
 await writeFile(join(trial,name),variant,{flag:'wx'});
"@ | node --input-type=module - (Join-Path $client 'tools/native-journal-fixture.mjs') $fixture $trial
 if($LASTEXITCODE){throw 'Could not prepare the isolated journal overflow fixture.'}
}else{
 foreach($name in "modules/$module.mod","client/nwm/$module.nwm"){
  [IO.File]::Copy($fixture,(Join-Path $trial $name),$false)
 }
}
if($ServerNui){
 foreach($folderName in 'override','client/override'){
  $dir=Join-Path $trial $folderName
  $null=New-Item -ItemType Directory -Path $dir
  [IO.File]::Copy($jui,(Join-Path $dir 'godot_nui_jui.jui'),$false)
 }
}
@"
[server.identity]
name = "Owned Alloy $label"
public = false
[server.net]
accept-relayed-connections = false
[server.login.player-dm]
enabled = false
"@ | Set-Content -LiteralPath (Join-Path $trial 'settings.tml') -Encoding utf8

$previous=@{}
$previous.NWNANALOG_ALLOY_TRANSFER_CHECK=[Environment]::GetEnvironmentVariable('NWNANALOG_ALLOY_TRANSFER_CHECK','Process')
$previous.NWNANALOG_ALLOY_NUI_MODEL_CHECK=[Environment]::GetEnvironmentVariable('NWNANALOG_ALLOY_NUI_MODEL_CHECK','Process')
$previous.NWNANALOG_ALLOY_NUI_TRAVEL_CHECK=[Environment]::GetEnvironmentVariable('NWNANALOG_ALLOY_NUI_TRAVEL_CHECK','Process')
$previous.NWNANALOG_ALLOY_NUI_LOOK_CHECK=[Environment]::GetEnvironmentVariable('NWNANALOG_ALLOY_NUI_LOOK_CHECK','Process')
$previous.NWNANALOG_ALLOY_NUI_ITEM_CHECK=[Environment]::GetEnvironmentVariable('NWNANALOG_ALLOY_NUI_ITEM_CHECK','Process')
$previous.NWNANALOG_ALLOY_NUI_CHECK=[Environment]::GetEnvironmentVariable('NWNANALOG_ALLOY_NUI_CHECK','Process')
if($ServerNui){
 foreach($name in 'NWNANALOG_ALLOY_SELF_CHECK','NWNANALOG_ALLOY_SELF_PROFILE'){
  $previous[$name]=[Environment]::GetEnvironmentVariable($name,'Process')
 }
}
$previous.NWNANALOG_ALLOY_COMBAT_TEXT_CHECK=[Environment]::GetEnvironmentVariable('NWNANALOG_ALLOY_COMBAT_TEXT_CHECK','Process')
$previous.NWNANALOG_ALLOY_CONVERSATION_VARIANT=[Environment]::GetEnvironmentVariable('NWNANALOG_ALLOY_CONVERSATION_VARIANT','Process')
$previous.NWNANALOG_ALLOY_CONVERSATION_CHECK=[Environment]::GetEnvironmentVariable('NWNANALOG_ALLOY_CONVERSATION_CHECK','Process')
$previous.NWNANALOG_ALLOY_PLAYERS_BARTER=[Environment]::GetEnvironmentVariable('NWNANALOG_ALLOY_PLAYERS_BARTER','Process')
foreach($name in 'NWN_DO_NOT_NAT_PUNCH','NWNANALOG_ALLOY_PLAYERS_INVITE_CASE','NWNANALOG_ALLOY_PLAYERS_INVITES','NWNANALOG_ALLOY_PLAYERS_PEER','NWNANALOG_ALLOY_PLAYERS_CHECK','NWNANALOG_ALLOY_HUD_CHECK','NWNANALOG_ALLOY_FUNCTIONAL_CHECK','NWNANALOG_ALLOY_ASSOCIATE_CHECK','NWNANALOG_ALLOY_EFFECT_FIXTURE_CHECK','NWNANALOG_ALLOY_JOURNAL_CHECK','NWNANALOG_ALLOY_JOURNAL_OVERFLOW','NWNANALOG_ALLOY_IDENTIFY_CHECK','NWNANALOG_ALLOY_STORE_CHECK','NWNANALOG_ALLOY_STORE_DRAG','NWNANALOG_ALLOY_STORE_MENU','NWNANALOG_ALLOY_STORE_STACK','NWNANALOG_ALLOY_STORE_SPLIT','NWNANALOG_ALLOY_STORE_RESTRICTED'){
 $previous[$name]=[Environment]::GetEnvironmentVariable($name,'Process')
}
$owned=$null
try{
 [Environment]::SetEnvironmentVariable('NWNANALOG_ALLOY_TRANSFER_CHECK',$null,'Process')
 $env:NWNANALOG_ALLOY_STORE_STACK=if($StoreStack){'1'}else{'0'}
 $env:NWNANALOG_ALLOY_STORE_SPLIT=if($StoreSplit){'1'}else{'0'}
 $env:NWNANALOG_ALLOY_STORE_RESTRICTED=if($StoreRestricted){'1'}else{'0'}
 $env:NWNANALOG_ALLOY_STORE_MENU=if($StoreMenu){'1'}else{'0'}
 $env:NWNANALOG_ALLOY_STORE_DRAG=if($StoreDrag){'1'}else{'0'}
 [Environment]::SetEnvironmentVariable('NWNANALOG_ALLOY_PLAYERS_CHECK',$null,'Process')
 [Environment]::SetEnvironmentVariable('NWNANALOG_ALLOY_CONVERSATION_CHECK',$null,'Process')
 [Environment]::SetEnvironmentVariable('NWNANALOG_ALLOY_CONVERSATION_VARIANT',$null,'Process')
 [Environment]::SetEnvironmentVariable('NWNANALOG_ALLOY_COMBAT_TEXT_CHECK',$null,'Process')
 [Environment]::SetEnvironmentVariable('NWNANALOG_ALLOY_NUI_CHECK',$null,'Process')
 [Environment]::SetEnvironmentVariable('NWNANALOG_ALLOY_NUI_ITEM_CHECK',$null,'Process')
 [Environment]::SetEnvironmentVariable('NWNANALOG_ALLOY_NUI_LOOK_CHECK',$null,'Process')
 [Environment]::SetEnvironmentVariable('NWNANALOG_ALLOY_NUI_MODEL_CHECK',$null,'Process')
 [Environment]::SetEnvironmentVariable('NWNANALOG_ALLOY_NUI_TRAVEL_CHECK',$null,'Process')
 if($Transfer -or $ServerNui -or $CombatText -or $EffectIcons -or $Journal -or $Identify -or $Players -or $Store -or $Conversation){
  foreach($flag in @(Get-ChildItem Env:NWNANALOG_ALLOY_*_CHECK)){
   $previous[$flag.Name]=$flag.Value
   [Environment]::SetEnvironmentVariable($flag.Name,$null,'Process')
  }
 }else{
  [Environment]::SetEnvironmentVariable('NWNANALOG_ALLOY_EFFECT_FIXTURE_CHECK',$null,'Process')
  [Environment]::SetEnvironmentVariable('NWNANALOG_ALLOY_JOURNAL_CHECK',$null,'Process')
  [Environment]::SetEnvironmentVariable('NWNANALOG_ALLOY_STORE_CHECK',$null,'Process')
  [Environment]::SetEnvironmentVariable('NWNANALOG_ALLOY_IDENTIFY_CHECK',$null,'Process')
 }
 $env:NWNANALOG_ALLOY_PLAYERS_PEER=if($PlayerPeer){'1'}else{'0'}
 $env:NWNANALOG_ALLOY_PLAYERS_BARTER=if($Barter){'1'}else{'0'}
 $env:NWNANALOG_ALLOY_PLAYERS_INVITES=if($Invitations){'1'}else{'0'}
 $env:NWNANALOG_ALLOY_PLAYERS_INVITE_CASE=if($Invitations){$InvitationCase.ToLowerInvariant()}else{$null}
 $maximumClients=if($PlayerPeer){'2'}else{'1'}
 $env:NWN_DO_NOT_NAT_PUNCH='1'
 $arguments=@('-userdirectory',('"'+$trial+'"'),'-port','5135','-publicserver','0','-servername',('"Owned Alloy '+$label+'"'),
    '-maxclients',$maximumClients,'-servervault','0','-autosaveinterval','0','-module',$module)
 # Match the original Players fixture. The server otherwise puts new
 # arrivals into the first player's party before the roster has settled.
 if($Players){$arguments+=@('-oneparty','0')}
 $owned=Start-Process -FilePath $server -WorkingDirectory (Split-Path $server) -ArgumentList $arguments -WindowStyle Hidden -PassThru
 [Environment]::SetEnvironmentVariable('NWN_DO_NOT_NAT_PUNCH',$previous.NWN_DO_NOT_NAT_PUNCH,'Process')
 $ticks=$owned.StartTime.ToUniversalTime().Ticks
 @{processId=$owned.Id;startedUtcTicks=[string]$ticks} | ConvertTo-Json | Set-Content -LiteralPath (Join-Path $trial 'launch.json') -Encoding utf8
 $deadline=[DateTime]::UtcNow.AddSeconds(40)
 $log=Join-Path $trial 'logs/nwengineLog.txt'
 do{
  if($owned.HasExited){throw "$module exited before admission."}
  $endpoints=@(Get-NetUDPEndpoint -LocalPort 5135 -ErrorAction SilentlyContinue)
  if($endpoints | Where-Object {$_.OwningProcess -ne $owned.Id}){throw 'The isolated trial lost UDP port ownership.'}
  if($endpoints.Count -eq 1 -and (Test-Path -LiteralPath $log) -and
     (Select-String -LiteralPath $log -Pattern ('Loading Module: '+$module+'(?:\s|$)') -Quiet)){break}
  if([DateTime]::UtcNow -ge $deadline){throw "$module did not load on the isolated endpoint."}
  Start-Sleep -Milliseconds 250
 }while($true)
 $env:NWNANALOG_ALLOY_HUD_CHECK='1'
 $env:NWNANALOG_ALLOY_FUNCTIONAL_CHECK='1'
 if($ServerNui){
  $env:NWNANALOG_ALLOY_NUI_CHECK='1'
  if($ServerNuiItem){$env:NWNANALOG_ALLOY_NUI_ITEM_CHECK='1'}
  if($ServerNuiLook){$env:NWNANALOG_ALLOY_NUI_LOOK_CHECK='1'}
  if($ServerNuiModel){$env:NWNANALOG_ALLOY_NUI_MODEL_CHECK='1'}
  if($ServerNuiTravel){$env:NWNANALOG_ALLOY_NUI_TRAVEL_CHECK='1'}
  $env:NWNANALOG_ALLOY_SELF_CHECK='1'
  $env:NWNANALOG_ALLOY_SELF_PROFILE=$trialProfile
 }
 elseif($Players){$env:NWNANALOG_ALLOY_PLAYERS_CHECK='1'}
 elseif($Store){
  $env:NWNANALOG_ALLOY_STORE_CHECK='1'
  $env:NWNANALOG_ALLOY_JOURNAL_OVERFLOW='0'
 }
 elseif($Identify){
  $env:NWNANALOG_ALLOY_IDENTIFY_CHECK='1'
  $env:NWNANALOG_ALLOY_JOURNAL_OVERFLOW='0'
 }
 elseif($Conversation){
  $env:NWNANALOG_ALLOY_CONVERSATION_CHECK='1'
  $env:NWNANALOG_ALLOY_CONVERSATION_VARIANT=$conversationVariant
  $env:NWNANALOG_ALLOY_JOURNAL_OVERFLOW='0'
 }
 elseif($Journal){
  $env:NWNANALOG_ALLOY_JOURNAL_CHECK='1'
  $env:NWNANALOG_ALLOY_JOURNAL_OVERFLOW=if($JournalOverflow){'1'}else{'0'}
 }
 elseif($CombatText){$env:NWNANALOG_ALLOY_COMBAT_TEXT_CHECK='1'}
 elseif($EffectIcons){$env:NWNANALOG_ALLOY_EFFECT_FIXTURE_CHECK='1'}
 elseif($Transfer){$env:NWNANALOG_ALLOY_TRANSFER_CHECK='1'}
 else{$env:NWNANALOG_ALLOY_ASSOCIATE_CHECK='1'}
 Write-Output "Isolated $label check $Run"
 & (Join-Path $client 'join-native.ps1') -AlloyRenderer -AlloyLiveCheck -LocalOnly -Server 127.0.0.1:5135 -ShadowLights 4 -DetailedProfiling off -Run $Run
 if($LASTEXITCODE -ne 0){throw "The $label client failed for $Run."}
 $report=Get-Content -LiteralPath (Join-Path $client "reports/$Run.json") -Raw | ConvertFrom-Json -Depth 100
 if($Transfer){
  if($report.success -ne $true -or $report.sourceUnchanged -ne $true -or $report.publicConnections -ne 0 -or
     $report.alloyTransferCheck.success -ne $true -or $report.transferWireVerified -ne $true){
   throw 'Incomplete CX inventory move, chest transfer, restoration or release.'
  }
 }elseif($ServerNui){
  if($report.success -ne $true -or $report.serverNuiVerified -ne $true){throw 'Incomplete CX server NUI verification.'}
  if([bool]$report.serverNuiTravel -ne [bool]$ServerNuiTravel -or
     [bool]$report.serverNuiModelFixture -ne [bool]$ServerNuiModel -or
     [bool]$report.serverNuiLookFixture -ne [bool]$ServerNuiLook -or
     [bool]$report.serverNuiItemFixture -ne [bool]$ServerNuiItem -or
     ($ServerNuiItem -and $report.serverNuiItemModuleSha256 -cne $nuiItemHash)){
   throw 'Unexpected CX server NUI module variant.'
  }
 }elseif($Players){
  if([bool]$report.barterFixture -ne [bool]$Barter -or ($Barter -and $report.barterVerified -ne $true)){throw 'Incomplete CX barter verification.'}
  if($Invitations -and $report.invitationCase -ne $InvitationCase){throw 'Wrong CX invitation trial.'}
  if($report.success -ne $true -or $report.playersVerified -ne $true -or $report.playersPeer -ne [bool]$PlayerPeer -or $report.invitationFixture -ne [bool]$Invitations){throw 'Incomplete CX Players verification.'}
 }elseif($Store){
  if($report.success -ne $true -or $report.storeVerified -ne $true -or $report.storeProof.dragPurchase -ne [bool]$StoreDrag -or
     $report.storeProof.menuPurchase -ne [bool]$StoreMenu -or $report.storeProof.stackPurchase -ne [bool]$StoreStack -or
     $report.storeProof.splitPurchase -ne [bool]$StoreSplit -or
     $report.storeProof.restrictedPurchase -ne [bool]$StoreRestricted){throw 'Incomplete CX Store verification.'}
 }elseif($Identify){
  if($report.success -ne $true -or $report.identifyVerified -ne $true){throw 'Incomplete CX Identify verification.'}
 }elseif($Conversation){
  $native=Get-Content -LiteralPath (Join-Path $client "reports/$Run.native.json") -Raw | ConvertFrom-Json -Depth 100
  if($report.success -ne $true -or $report.conversationVerified -ne $true -or $report.conversationProof.variant -cne $conversationVariant -or
     $native.alloy_live_check.success -ne $true -or $native.alloy_live_check.conversation.verified -ne $true -or
     $native.alloy_live_check.conversation.variant -cne $conversationVariant){
   throw 'Incomplete CX Conversation verification.'
  }
 }elseif($Journal){
  if($report.success -ne $true -or $report.alloyJournalCheck.success -ne $true -or
     $report.journalWireVerified -ne $true -or $report.journalQuestVerified -ne $true -or $report.journalBodyVerified -ne $true){
   throw 'Incomplete journal panel, quest or subscription proof.'
  }
 }elseif($CombatText){
  if($report.success -ne $true -or $report.combatTextVerified -ne $true){throw 'Incomplete CX combat text verification.'}
 }elseif($EffectIcons){
  if($report.success -ne $true -or $report.alloyEffectFixture.success -ne $true -or $report.effectWireVerified -ne $true){
   throw 'Incomplete effect icon receipt or wire proof.'
  }
 }elseif($report.success -ne $true -or $report.alloyAssociateCheck.success -ne $true -or
    $report.associateWireVerified -ne $true -or $report.playerMoveWireVerified -ne $true -or
    $report.associateSheetVerified -ne $true -or $report.associateSheetSelectionsVerified -ne $true){
  throw 'Incomplete player move, restoration, companion inventory or character record proof.'
 }
}finally{
 foreach($name in $previous.Keys){[Environment]::SetEnvironmentVariable($name,$previous[$name],'Process')}
 if($null -ne $owned){
  if(-not $owned.HasExited){
   $identity=Get-CimInstance Win32_Process -Filter "ProcessId = $($owned.Id)"
   if($identity.ExecutablePath -ne $server -or -not $identity.CommandLine.Contains('"'+$trial+'"') -or
      $identity.CommandLine -notmatch ('(?:^|\s)-module\s+"?'+$module+'"?(?:\s|$)') -or
      $ticks -ne (Get-Process -Id $owned.Id).StartTime.ToUniversalTime().Ticks){
    throw 'The child server no longer matches the trial receipt. Other processes preserved.'
   }
   $owned.Kill()
   if(-not $owned.WaitForExit(10000)){throw 'The isolated child server did not exit.'}
  }
  $owned.Dispose()
 }
}
Write-Output "Alloy $label and closed trial verified for $Run"
