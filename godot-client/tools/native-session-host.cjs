// Protocol and protected-login owner only. No BrowserWindow or render staging.
const fs=require('node:fs/promises'),path=require('node:path'),os=require('node:os'),net=require('node:net'),crypto=require('node:crypto'),{spawn}=require('node:child_process'),{registerHooks}=require('node:module'),{fileURLToPath}=require('node:url');
if(process.argv.includes('--list-flags')){const flags=require('./native-client-flags.cjs');process.stdout.write(process.argv.includes('--json')?JSON.stringify(flags.catalogue(),null,2)+'\n':flags.markdown());process.exit(0);}
const portableData=process.env.NWN_PORTABLE_DATA||null;
const clientFlags=require('./native-client-flags.cjs');const managedClientOptions=clientFlags.validateHostOptions(process.argv.slice(2),undefined,!portableData);
const performanceOptions=clientFlags.resolvePerformanceOptions(process.argv.slice(2),{env:process.env});
const featureManifest=require('./native-feature-manifest.cjs');let startupFeatureManifest=null,featureWorldScope='';
const nuiInboundNumbers=require('./native-nui-inbound-numbers.cjs');
const {requestChatTellNotice}=require('./chat-tell-notice.cjs');
const project=path.resolve(__dirname,'..'),root=path.dirname(project),loaded=new Set();
const {previewProofMatches}=require('./native-character-preview-proof.cjs');
registerHooks({resolve(specifier,context,next){const value=next(specifier,context);if(specifier==='three'||specifier.startsWith('three/')||/\/(?:character_creation|character_creation_assets|model_parser|model_hierarchy|prepared_model_geometry|network_scene|native_ui_assets|native_rich_text|network_text|nui_skin|inventory_layout|item_icon|main|model_particles|particle_[^/]+|fountain_emitter|fountain_particle_providers|burst_single_emitter|lightning_emitter|emitter_target|model_reference_assets|model_reference_scene|model_references)\.js$/.test(value.url)||/\/(?:export-room|export-rigs|export-particles|particle-simulation|particle-workers|particle-worker|staging-area|staging-content|creation-service|gameplay-text|nui-service|inventory-service)\./.test(value.url))throw Error('Rendering dependency forbidden in native session owner: '+specifier);if(value.url.startsWith('file:'))loaded.add(fileURLToPath(value.url));return value;}});
const arg=name=>process.argv.find(v=>v.startsWith('--'+name+'='))?.slice(name.length+3);
const loadingPipeline=require('./native-loading-pipeline.cjs').resolveNativeLoadingPipeline(process.argv.slice(2));
const engineRuntime=performanceOptions.nativeRuntime.value,enginePackage=arg('native-runtime-package');
if(performanceOptions.runtime!=='standard'&&engineRuntime!=='editor')throw Error('Verified native runtime uses current project scripts; do not combine it with a packaged release');
if(!['editor','release','review-cx','review-rig-apply'].includes(engineRuntime))throw Error('Invalid native engine runtime');
if(engineRuntime==='review-cx'&&process.env.NWN_PARTICLE_KERNEL==='gd')throw Error('CX review requires the compiled particle kernel');
if(managedClientOptions.values['particle-sim-reuse']==='on'&&(process.env.NWN_PARTICLE_KERNEL==='gd'||engineRuntime==='release'))throw Error('Particle simulation reuse requires the compiled kernel and current project');
const nativeOverheadClocks=managedClientOptions.values['native-overhead-clocks']==='true';
if(nativeOverheadClocks&&engineRuntime!=='editor')throw Error('Native overhead clock candidate requires the reviewed editor runtime; release packaging is not validated');
const menuCheck=process.argv.includes('--menu-check'),headless=process.argv.includes('--native-headless');
const startupFeatureCheck=process.argv.includes('--startup-feature-check');if(startupFeatureCheck&&(!headless||process.argv.some(value=>['--menu-check','--public-servers','--local-check','--action-check','--creation-check','--script-floating-check','--script-floating-visual','--direct-handoff-check','--level-source-check','--record-loading'].includes(value))))throw Error('Startup feature checks require exclusive headless startup mode without server admission');
const menuExitCheck=process.argv.includes('--menu-exit-check');
if(menuExitCheck&&!menuCheck)throw Error('Original Exit control check requires the isolated no-server menu check');
const nativeScreen=arg('native-screen');if(nativeScreen!==undefined&&!/^(0|[1-9][0-9]*)$/.test(nativeScreen))throw Error('Invalid native display index');
const actionNuiCheck=process.argv.includes('--action-nui-check');
const actionNuiObserverFixture=arg('action-nui-observer-fixture'),actionNuiObserverVersion=arg('action-nui-observer-version');
const actionNuiObserverCheck=actionNuiObserverFixture!==undefined||actionNuiObserverVersion!==undefined;
const actionCorrectionCheck=process.argv.includes('--action-correction-check');
const actionRadialCheck=process.argv.includes('--action-radial-check');
const actionQuickbarCheck=process.argv.includes('--action-quickbar-check');
const actionPolymorphCheck=process.argv.includes('--action-polymorph-check');
const actionWorldRadialCheck=process.argv.includes('--action-world-radial-check');
const actionCombatPresentationCheck=process.argv.includes('--action-combat-presentation-check');
const actionNpcCombatCheck=process.argv.includes('--action-npc-combat-check');
const npcCombatAudit=arg('npc-combat-distinct-audit');
if(Boolean(npcCombatAudit)!==actionNpcCombatCheck)throw Error('NPC combat requires its explicit distinct-identity audit');
const actionAssociateRecordCheck=process.argv.includes('--action-associate-record-check');
const associateRecordHome=arg('associate-record-directory');
if(Boolean(associateRecordHome)!==actionAssociateRecordCheck)throw Error('Associate Record directory requires its isolated acceptance mode');
const associateRecordAudit=arg('associate-record-distinct-audit');
if(Boolean(associateRecordAudit)!==actionAssociateRecordCheck)throw Error('Associate Record requires its explicit distinct-identity audit');
const quickbarTestItemIds=new Set();
function quickbarTestItemState(world,id){const item=world.registry.get(id),actor=world.registry.get(world.localObjectId);return{id,exists:Boolean(item),objectType:item?.objectType,replicationRemoved:item?.replicationRemoved,deletionFlag:item?.deletionFlag,areaId:item?.areaId,location:item?.inventoryLocation,locationStatus:item?.inventoryLocationStatus,inventoryEquipmentSlot:item?.inventoryEquipmentSlot,equipmentOwnerId:item?.equipmentOwnerId,equippedSlots:Object.entries(actor?.clientEquipmentSlots??{}).filter(([,itemId])=>itemId===id).map(([slot])=>Number(slot)),baseItem:item?.item?.baseItem,canUse:item?.item?.canUse,shortcutSlots:world.quickbar.flatMap((b,index)=>b.type===1&&(b.itemId===id||b.secondaryItemId===id)?[index]:[])};}
const radialCaster=arg('radial-caster')??'standard';if(!['standard','wizard','cleric'].includes(radialCaster)||radialCaster!=='standard'&&!actionRadialCheck)throw Error('Radial spell fixture requires local radial mode');
const actionFeatCheck=process.argv.includes('--action-feat-check');
const actionBarterCheck=process.argv.includes('--action-barter-check');
const actionLobbyPagesCheck=process.argv.includes('--action-lobby-pages-check');
const actionLocalVaultCheck=process.argv.includes('--action-local-vault-check');
const actionLocalDeleteCheck=process.argv.includes('--action-local-delete-check');
let lobbyParticipant=null,lobbyParticipantWork=null,lobbyParticipantAbort=null;
const actionPlayersCheck=process.argv.includes('--action-players-check');if(actionPlayersCheck&&!actionBarterCheck)throw Error('Players check requires the owned two-peer fixture');
let barterPeer=null,barterPeerWork=null,barterPeerAbort=null;
const actionEffectsCheck=process.argv.includes('--action-effects-check');
const actionParticleCrowd=process.argv.includes('--action-particle-crowd');if(actionParticleCrowd&&!actionEffectsCheck)throw Error('Particle crowd requires isolated effects checks');
const actionRangedCheck=process.argv.includes('--action-ranged-check');
const actionParryCheck=process.argv.includes('--action-parry-check');
const actionSpecialAttackCheck=process.argv.includes('--action-special-attack-check');
const actionShieldCheck=process.argv.includes('--action-shield-check');
const actionDeflectionCheck=process.argv.includes('--action-deflection-check');if(actionDeflectionCheck&&!actionRangedCheck)throw Error('Deflection requires isolated ranged checks');
const actionMissCheck=process.argv.includes('--action-miss-check');if(actionMissCheck&&(!actionRangedCheck||actionDeflectionCheck))throw Error('Miss scenario requires an isolated ranged check');
const rangedWeapon=arg('ranged-weapon')??'bow';if(!['bow','sling'].includes(rangedWeapon)||rangedWeapon!=='bow'&&!actionRangedCheck)throw Error('Invalid isolated ranged weapon');
const shieldKind=arg('shield-kind')??'small';if(!['small','large','tower'].includes(shieldKind)||shieldKind!=='small'&&!actionShieldCheck)throw Error('Invalid isolated shield kind');
const specialAttackKind=arg('special-attack-kind')??'stun';if(!['stun','quivering','ki'].includes(specialAttackKind))throw Error('Invalid local special attack kind');
const directHandoffMode=require('./native-direct-handoff-mode.cjs').options(process.argv.slice(2)),directHandoffCheck=directHandoffMode.enabled;let directHandoffHarness=null,directHandoffFixture=null;
const levelSourceCheck=process.argv.includes('--level-source-check'),levelSourceName=arg('level-source-case'),levelSourceDirectory=arg('level-source-directory');let levelSourceHarness=null;
const scriptFloatingCheck=process.argv.includes('--script-floating-check'),scriptFloatingDirectory=arg('script-floating-directory');let scriptFloatingHarness=null;
const visualMode=require('./native-ordinary-speech-visual-mode.cjs').options(process.argv.slice(2)),scriptFloatingVisual=visualMode.enabled,scriptFloatingOwned=scriptFloatingCheck||scriptFloatingVisual;
const ordinarySpeechCheck=process.argv.includes('--ordinary-speech-check');if(ordinarySpeechCheck&&!scriptFloatingCheck)throw Error('Ordinary speech requires the composed ScriptFloating check');
if(scriptFloatingCheck&&(!headless||engineRuntime!=='editor'||!scriptFloatingDirectory||!arg('private-login-pipe')||process.argv.some(value=>['--level-source-check','--action-check','--creation-check','--local-check','--menu-check','--public-servers','--record-loading','--native-profile'].includes(value))))throw Error('ScriptFloating requires its exclusive protected headless original-local editor check');
if(!scriptFloatingOwned&&scriptFloatingDirectory)throw Error('ScriptFloating directory requires its explicit check');
if(levelSourceCheck&&(!headless||engineRuntime!=='editor'||!process.argv.includes('--native-debugger')||!levelSourceDirectory||!['wizard-multiclass','sorcerer-caster','cleric-new-class'].includes(levelSourceName)||process.argv.some(v=>['--action-check','--creation-check','--local-check','--menu-check','--public-servers'].includes(v))))throw Error('Source level-up requires its exclusive owned headless editor check');
if(!levelSourceCheck&&(levelSourceName||levelSourceDirectory))throw Error('Source level-up parameters require their explicit check');
const creationCheck=process.argv.includes('--creation-check');
const creationPackage=arg('creation-package')??'manual';if(!['manual','recommended'].includes(creationPackage)||!creationCheck&&arg('creation-package')!==undefined)throw Error('Package route requires its isolated creation check');
const creationCompletion=creationCheck?new(require('./native-creation-completion.cjs').CreationCompletion)():null;let creationHpOwner=null;
const creationDirectory=arg('creation-directory'),creationReconnectFrom=arg('creation-reconnect-from');
if((creationDirectory||arg('creation-port')||creationReconnectFrom)&&(!creationCheck||!creationDirectory||arg('creation-port')!=='5129'))throw Error('Vault parameters require isolated creation5129');
const actionCheck=process.argv.includes('--action-check'),localPort=directHandoffCheck||scriptFloatingOwned||levelSourceCheck||creationDirectory?5129:actionAssociateRecordCheck?5127:actionCheck?5125:5121;
const headlessPlayersCheck=actionCheck&&(actionPlayersCheck||actionQuickbarCheck||actionPolymorphCheck||actionWorldRadialCheck||actionCombatPresentationCheck||actionAssociateRecordCheck||actionNpcCombatCheck||actionNuiObserverCheck)&&headless;
if(actionNuiObserverCheck){
 const selected=new Set(['--action-check','--action-nui-check','--action-nui-observer-fixture','--action-nui-observer-version']);
 const conflicts=process.argv.some(value=>value.startsWith('--action-')&&!selected.has(value.split('=',1)[0])||
  ['--menu-check','--startup-feature-check','--creation-check','--record-loading','--public-servers'].includes(value));
 if(!actionCheck||!actionNuiCheck||!headless||engineRuntime!=='editor'||portableData||!actionNuiObserverFixture||!['0','1'].includes(actionNuiObserverVersion)||localPort!==5125||conflicts)throw Error('NUI observer check requires its exclusive owned headless loopback fixture');
}
if(actionNpcCombatCheck&&(!actionCheck||!headless||actionAssociateRecordCheck||actionQuickbarCheck||actionPolymorphCheck||actionWorldRadialCheck||actionCombatPresentationCheck||actionPlayersCheck||actionBarterCheck||actionNuiCheck||actionEffectsCheck||actionRadialCheck||actionFeatCheck||actionRangedCheck||actionParryCheck||actionSpecialAttackCheck||actionLobbyPagesCheck||actionLocalVaultCheck))throw Error('NPC combat requires its isolated owned headless loopback fixture');
if(actionAssociateRecordCheck&&(!actionCheck||!headless||actionQuickbarCheck||actionPolymorphCheck||actionWorldRadialCheck||actionCombatPresentationCheck||actionPlayersCheck||actionBarterCheck||actionNuiCheck||actionEffectsCheck||actionRadialCheck||actionFeatCheck||actionRangedCheck||actionParryCheck||actionSpecialAttackCheck||actionLobbyPagesCheck||actionLocalVaultCheck))throw Error('Associate Record requires its isolated owned headless loopback fixture');
if(actionCombatPresentationCheck&&(!actionCheck||!headless||actionQuickbarCheck||actionPolymorphCheck||actionWorldRadialCheck||actionPlayersCheck||actionNuiCheck||actionEffectsCheck||actionRadialCheck||actionFeatCheck))throw Error('CombatPresentation requires its isolated owned headless loopback fixture');
if(actionWorldRadialCheck&&(!actionCheck||!headless||actionQuickbarCheck||actionPolymorphCheck||actionPlayersCheck||actionNuiCheck||actionRadialCheck))throw Error('WorldRadial requires its isolated owned headless loopback fixture');
if(actionPolymorphCheck&&(!actionCheck||!headless||actionQuickbarCheck||actionPlayersCheck||actionNuiCheck))throw Error('Polymorph check requires its isolated owned headless loopback fixture');
if(actionQuickbarCheck&&(!actionCheck||!headless))throw Error('Quickbar check requires the owned headless loopback action fixture');
if(radialCaster!=='standard'&&!actionCheck)throw Error('Radial spell fixtures forbid public sessions');
if(actionLobbyPagesCheck&&(!actionCheck||headless||actionBarterCheck))throw Error('Lobby page checks require the isolated graphical local action fixture');
if(actionShieldCheck&&(!actionCheck||!actionRangedCheck||rangedWeapon!=='bow'||actionDeflectionCheck||actionMissCheck))throw Error('Shield requires one isolated bow check');
if(actionParryCheck&&(!actionCheck||actionRangedCheck||actionEffectsCheck||actionNuiCheck))throw Error('Parry requires one isolated melee check');
if(actionSpecialAttackCheck&&(!actionCheck||actionRangedCheck||actionEffectsCheck||actionNuiCheck||actionParryCheck))throw Error('Special attacks require isolated melee checks');
const localCheck=directHandoffCheck||scriptFloatingOwned||levelSourceCheck||creationCheck||actionCheck||process.argv.includes('--local-check');if(localCheck&&process.argv.includes('--public-servers'))throw Error('Local check forbids public endpoints');
const privateNuiInboundNumbers=nuiInboundNumbers.enabled({requested:process.env.NWN_PRIVATE_NUI_INBOUND_NUMBERS,localCheck,headless,runtime:engineRuntime,portable:portableData,publicServers:process.argv.includes('--public-servers')});
const privateNuiLayoutRecovery=nuiInboundNumbers.enabled({requested:process.env.NWN_PRIVATE_NUI_LAYOUT_RECOVERY,localCheck,headless,runtime:engineRuntime,portable:portableData,publicServers:process.argv.includes('--public-servers')});
const localOnly=process.argv.includes('--local-only');
// Keep the regular gameplay policy. The host reserves *-check for isolated fixtures.
const denseRendererTrial=process.argv.includes('--dense-renderer-trial');
const alloyRenderer=process.argv.includes('--alloy-renderer');
const movieTrial=process.env.NWNANALOG_ALLOY_MOVIE_CHECK==='1';
if(movieTrial&&(!menuExitCheck||!alloyRenderer||arg('server')||arg('player-name')||portableData||
   process.env.NWNANALOG_ALLOY_FUNCTIONAL_CHECK!=='1'||!process.argv.includes('--detailed-profiling=off')))
 throw Error('Installed movie check requires the offline, untimed Alloy Exit trial');
const preMainTrial=menuCheck&&alloyRenderer&&process.env.NWNANALOG_ALLOY_PRE_MAIN_CHECK==='1';
const loginTrial=process.env.NWNANALOG_ALLOY_LOGIN_CHECK;
if(loginTrial&&(!['locked','draft'].includes(loginTrial)||!preMainTrial||arg('server')||arg('player-name')||portableData))
 throw Error('Login profile checks require the offline menu trial');
const loginOperations=[];
const detailsTrial=preMainTrial&&process.env.NWNANALOG_ALLOY_DETAILS_CHECK==='1';
if(detailsTrial&&(!localOnly||arg('server')!=='127.0.0.1:5135'||process.argv.includes('--public-servers')))
 throw Error('Details requires the private renderer trial on 127.0.0.1:5135');
const preMainBrowser={profiles:0,joins:0,saves:0,inspects:0,extended:false,filterWrites:0,filterPersisted:false};
const trialFilter=v=>v?.module==='DensePerf'&&v.hideEmpty===true&&v.hideFull===true&&Object.keys(v).length===3;
const alloyLiveTrial=process.argv.includes('--alloy-live-trial');
const traceHudTravel=alloyLiveTrial&&process.argv.includes('--server=127.0.0.1:5135')&&
 process.env.NWNANALOG_ALLOY_FUNCTIONAL_CHECK==='1'&&process.env.NWNANALOG_ALLOY_HUD_CHECK==='1';
const driveTrial=alloyLiveTrial&&process.env.NWNANALOG_ALLOY_CAMERA_DRIVE_CHECK==='1';
if(driveTrial&&(process.env.NWNANALOG_ALLOY_FUNCTIONAL_CHECK!=='1'||!process.argv.includes('--server=127.0.0.1:5135')))
 throw Error('Drive verification requires the isolated functional trial');
const interactTrial=alloyLiveTrial&&process.env.NWNANALOG_ALLOY_INTERACT_STATE_CHECK==='1';
const cameraAttachTrial=alloyLiveTrial&&process.env.NWNANALOG_ALLOY_CAMERA_ATTACH_CHECK==='1';
const flightTrial=alloyLiveTrial&&process.env.NWNANALOG_ALLOY_FLIGHT_STATE_CHECK==='1';
if(cameraAttachTrial&&!interactTrial)throw Error('Camera attach check requires the private solo module');
if(flightTrial&&(!interactTrial||cameraAttachTrial||process.env.NWNANALOG_ALLOY_CAMERA_TURN_CHECK==='1'||
   process.env.NWNANALOG_ALLOY_TAB_FRAME_CHECK!=='0'||process.env.NWNANALOG_ALLOY_TAB_TARGET_CHECK!=='0'||
   process.env.NWNANALOG_ALLOY_FREE_CAMERA_CHECK!=='1'||process.env.NWNANALOG_ALLOY_SELF_CHECK!=='1'||
   !process.argv.includes('--native-shadow-lights=4')||!process.argv.includes('--detailed-profiling=off')))
 throw Error('Flight requires the isolated solo module and private free camera check');
const chatTrial=alloyLiveTrial&&process.env.NWNANALOG_ALLOY_CHAT_CHECK==='1';
const associateTrial=alloyLiveTrial&&process.env.NWNANALOG_ALLOY_ASSOCIATE_CHECK==='1';
const effectFixture=alloyLiveTrial&&process.env.NWNANALOG_ALLOY_EFFECT_FIXTURE_CHECK==='1';
const journalFixture=alloyLiveTrial&&process.env.NWNANALOG_ALLOY_JOURNAL_CHECK==='1';
const conversationFixture=alloyLiveTrial&&process.env.NWNANALOG_ALLOY_CONVERSATION_CHECK==='1';
if(conversationFixture&&(process.env.NWNANALOG_ALLOY_JOURNAL_OVERFLOW==='1'||Object.keys(process.env).some(key=>
   /^NWNANALOG_ALLOY_.*_CHECK$/.test(key)&&process.env[key]==='1'&&
   !['NWNANALOG_ALLOY_CONVERSATION_CHECK','NWNANALOG_ALLOY_HUD_CHECK','NWNANALOG_ALLOY_FUNCTIONAL_CHECK'].includes(key))))
 throw Error('Use the original isolated speaker fixture by itself');
const identifyFixture=alloyLiveTrial&&process.env.NWNANALOG_ALLOY_IDENTIFY_CHECK==='1';
const storeFixture=alloyLiveTrial&&process.env.NWNANALOG_ALLOY_STORE_CHECK==='1';
if(storeFixture&&process.env.NWNANALOG_ALLOY_STORE_SPLIT==='1'&&process.env.NWNANALOG_ALLOY_STORE_STACK!=='1')
 throw Error('StoreSplit requires the isolated stack fixture');
const merchant=storeFixture?require('./alloy/store_receipts.cjs'):null;
const identify=identifyFixture?require('./alloy/identify_receipts.cjs'):null;
const playersFixture=alloyLiveTrial&&process.env.NWNANALOG_ALLOY_PLAYERS_CHECK==='1';
const playersPeer=playersFixture&&process.env.NWNANALOG_ALLOY_PLAYERS_PEER==='1';
const invitationFixture=playersPeer&&process.env.NWNANALOG_ALLOY_PLAYERS_INVITES==='1';
const barterFixture=playersPeer&&process.env.NWNANALOG_ALLOY_PLAYERS_BARTER==='1';
if(process.env.NWNANALOG_ALLOY_PLAYERS_BARTER==='1'&&(!barterFixture||invitationFixture))
 throw Error('Barter verification requires the isolated Players pair without invitations');
let barterTrial=null;
const invitationCase=invitationFixture?process.env.NWNANALOG_ALLOY_PLAYERS_INVITE_CASE:null;
const invitationPlans={
 replies:{operations:['start','invite','invite','leave','invite','close'],answers:['reject','accept','ignore']},
 withdraw:{operations:['start','invite','close'],answers:[]},
 preference:{operations:['start','invite','invite','close'],answers:['reject']},
 hidden:{operations:['start','invite','close'],answers:[]},
 escape:{operations:['start','invite','close'],answers:['ignore']}
};
if(invitationFixture&&!Object.hasOwn(invitationPlans,invitationCase))throw Error('Unknown isolated invitation check');
if(playersPeer&&(!localOnly||!alloyRenderer||process.argv.includes('--public-servers')||actionCheck))
 throw Error('Dedicated local Players visit required');
if(playersFixture&&Object.keys(process.env).some(key=>/^NWNANALOG_ALLOY_.*_CHECK$/.test(key)&&process.env[key]==='1'&&
   !['NWNANALOG_ALLOY_PLAYERS_CHECK','NWNANALOG_ALLOY_HUD_CHECK','NWNANALOG_ALLOY_FUNCTIONAL_CHECK'].includes(key)))
 throw Error('Use the Players fixture separately from other HUD visits');
const journalModule=journalFixture||conversationFixture||identifyFixture||storeFixture;
const serverNuiFixture=process.env.NWNANALOG_ALLOY_NUI_CHECK==='1';
const serverNuiItemFixture=process.env.NWNANALOG_ALLOY_NUI_ITEM_CHECK==='1';
const serverNuiLookFixture=process.env.NWNANALOG_ALLOY_NUI_LOOK_CHECK==='1';
const serverNuiModelFixture=process.env.NWNANALOG_ALLOY_NUI_MODEL_CHECK==='1';
const serverNuiTravel=process.env.NWNANALOG_ALLOY_NUI_TRAVEL_CHECK==='1';
if(serverNuiTravel&&!serverNuiModelFixture)throw Error('NUI travel requires the private model trial');
if(serverNuiModelFixture&&!serverNuiLookFixture)throw Error('The NUI model check requires the isolated server NUI look trial');
if(serverNuiLookFixture&&(!serverNuiFixture||!serverNuiItemFixture))throw Error('The NUI look check requires the isolated server NUI and item checks');
if(serverNuiItemFixture&&!serverNuiFixture)throw Error('The NUI item check requires the isolated server NUI trial');
if(serverNuiFixture&&(!alloyLiveTrial||process.env.NWNANALOG_ALLOY_SELF_CHECK!=='1'||
   Object.keys(process.env).some(key=>/^NWNANALOG_ALLOY_.*_CHECK$/.test(key)&&process.env[key]==='1'&&
    !['NWNANALOG_ALLOY_NUI_CHECK','NWNANALOG_ALLOY_NUI_ITEM_CHECK','NWNANALOG_ALLOY_NUI_LOOK_CHECK','NWNANALOG_ALLOY_NUI_MODEL_CHECK','NWNANALOG_ALLOY_NUI_TRAVEL_CHECK','NWNANALOG_ALLOY_HUD_CHECK','NWNANALOG_ALLOY_FUNCTIONAL_CHECK','NWNANALOG_ALLOY_SELF_CHECK'].includes(key))))
 throw Error('Use the isolated server NUI fixture separately from other live checks');
const serverNui=serverNuiFixture?require('./alloy/nui_receipts.cjs'):null;
const combatTextFixture=alloyLiveTrial&&process.env.NWNANALOG_ALLOY_COMBAT_TEXT_CHECK==='1';
if(combatTextFixture&&Object.keys(process.env).some(key=>/^NWNANALOG_ALLOY_.*_CHECK$/.test(key)&&process.env[key]==='1'&&
   !['NWNANALOG_ALLOY_HUD_CHECK','NWNANALOG_ALLOY_FUNCTIONAL_CHECK','NWNANALOG_ALLOY_COMBAT_TEXT_CHECK'].includes(key)))
 throw Error('Use the combat text fixture by itself');
const hudFixture=associateTrial||effectFixture||journalModule||playersFixture||combatTextFixture||serverNuiFixture;
if(storeFixture&&(process.env.NWNANALOG_ALLOY_JOURNAL_OVERFLOW==='1'||Object.keys(process.env).some(key=>
   /^NWNANALOG_ALLOY_.*_CHECK$/.test(key)&&process.env[key]==='1'&&
   !['NWNANALOG_ALLOY_STORE_CHECK','NWNANALOG_ALLOY_HUD_CHECK','NWNANALOG_ALLOY_FUNCTIONAL_CHECK'].includes(key))))
 throw Error('Use the Store fixture separately from other HUD visits');
if(identifyFixture&&(process.env.NWNANALOG_ALLOY_JOURNAL_OVERFLOW==='1'||Object.keys(process.env).some(key=>
   /^NWNANALOG_ALLOY_.*_CHECK$/.test(key)&&process.env[key]==='1'&&
   !['NWNANALOG_ALLOY_IDENTIFY_CHECK','NWNANALOG_ALLOY_HUD_CHECK','NWNANALOG_ALLOY_FUNCTIONAL_CHECK'].includes(key))))
 throw Error('Use the Identify fixture separately from other HUD visits');
if(journalFixture&&Object.keys(process.env).some(key=>/^NWNANALOG_ALLOY_.*_CHECK$/.test(key)&&process.env[key]==='1'&&
   !['NWNANALOG_ALLOY_JOURNAL_CHECK','NWNANALOG_ALLOY_HUD_CHECK','NWNANALOG_ALLOY_FUNCTIONAL_CHECK'].includes(key)))
 throw Error('Use the journal fixture separately from other HUD visits');
const sheetTrial=alloyLiveTrial&&process.env.NWNANALOG_ALLOY_SHEET_CHECK==='1';
if(sheetTrial&&(hudFixture||process.env.NWNANALOG_ALLOY_FUNCTIONAL_CHECK!=='1'||process.env.NWNANALOG_ALLOY_HUD_CHECK!=='1'||
   process.env.NWNANALOG_ALLOY_SELF_CHECK!=='1'||!process.argv.includes('--server=127.0.0.1:5135')))
 throw Error('The character sheet check requires the isolated functional HUD self-action trial on 5135');
if(effectFixture&&(associateTrial||process.env.NWNANALOG_ALLOY_EFFECT_CHECK==='1'||process.env.NWNANALOG_ALLOY_EFFECT_LIFETIME_CHECK==='1'))
 throw Error('Use the dedicated effect fixture separately from other HUD visits');
if(hudFixture&&(chatTrial||process.env.NWNANALOG_ALLOY_FUNCTIONAL_CHECK!=='1'||process.env.NWNANALOG_ALLOY_HUD_CHECK!=='1'||
   !process.argv.includes('--server=127.0.0.1:5135')||!process.argv.includes('--native-shadow-lights=4')||
   !process.argv.includes('--detailed-profiling=off')))
 throw Error('CX HUD fixture checks require the isolated untimed client on 5135');
const connectTrial=alloyLiveTrial&&process.env.NWNANALOG_ALLOY_CONNECT_CHECK==='1';
if(connectTrial&&(hudFixture||!process.argv.includes('--server=127.0.0.1:5135')||
   process.env.NWNANALOG_ALLOY_FUNCTIONAL_CHECK!=='1'||!process.argv.includes('--detailed-profiling=off')))
 throw Error('Connection check requires an isolated untimed DensePerf run on 5135');
const optionsGearTrial=alloyLiveTrial&&process.env.NWNANALOG_ALLOY_OPTIONS_GEAR_CHECK==='1';
if(optionsGearTrial&&(hudFixture||!process.argv.includes('--server=127.0.0.1:5135')||
   process.env.NWNANALOG_ALLOY_FUNCTIONAL_CHECK!=='1'||!process.argv.includes('--detailed-profiling=off')))
 throw Error('The Options gear check requires an isolated untimed DensePerf run on 5135');
const voiceMenuTrial=alloyLiveTrial&&process.env.NWNANALOG_ALLOY_VOICE_MENU_CHECK==='1';
if(voiceMenuTrial&&(hudFixture||!process.argv.includes('--server=127.0.0.1:5135')||
   process.env.NWNANALOG_ALLOY_FUNCTIONAL_CHECK!=='1'||process.env.NWNANALOG_ALLOY_PLATE_INPUT_CHECK!=='1'||
   process.env.NWNANALOG_ALLOY_PLATE_QUICK_CHAT_CHECK==='1'||process.env.NWNANALOG_ALLOY_MEMBER_CHECK==='1'))
 throw Error('The voice chooser check requires the isolated solo DensePerf nameplate run on 5135');
const selfTellCheck=chatTrial&&process.env.NWNANALOG_ALLOY_SELF_TELL_CHECK==='1';
if(chatTrial&&(!process.argv.includes('--server=127.0.0.1:5135')||process.env.NWNANALOG_ALLOY_FUNCTIONAL_CHECK!=='1'))
 throw Error('CX chat checks require the isolated renderer trial');
if(alloyRenderer&&(headless||denseRendererTrial||process.argv.includes('--custom-renderer')))
 throw Error('Alloy requires a graphical client without the custom renderer or Dense renderer trial');
if(alloyLiveTrial){
 const endpoint=process.argv.includes('--server=127.0.0.1:5135')?'--server=127.0.0.1:5135':'--server=127.0.0.1:5123';
 const allowed=new Set(['--alloy-live-trial','--alloy-renderer','--local-only',endpoint,
  '--detailed-profiling=on','--detailed-profiling=off','--detailed-profiling=saved']);
 const incompatible=process.argv.slice(2).some(value=>!allowed.has(value)&&!/^--(?:run=[a-z0-9-]+|native-screen=(?:0|[1-9][0-9]*)|native-shadow-lights=[0-4])$/.test(value));
 if(!alloyRenderer||!localOnly||!process.argv.includes(endpoint)||incompatible||portableData||!performanceOptions.policy.normalGameplay)
  throw Error('Alloy live check requires ordinary graphical --alloy-renderer --local-only with the owned DensePerf endpoint (127.0.0.1:5123 or 127.0.0.1:5135)');
}
if(denseRendererTrial){
 const endpoint='--server=127.0.0.1:5123';
 const allowed=new Set(['--dense-renderer-trial','--custom-renderer','--local-only',endpoint,
  '--detailed-profiling=on','--detailed-profiling=off','--detailed-profiling=saved']);
 const incompatible=process.argv.slice(2).some(value=>!allowed.has(value)&&!/^--(?:run=[a-z0-9-]+|native-screen=(?:0|[1-9][0-9]*)|native-shadow-lights=[0-4])$/.test(value));
 if(!localOnly||!process.argv.includes(endpoint)||nativeScreen===undefined||incompatible||portableData||!performanceOptions.policy.normalGameplay)
  throw Error('Dense renderer trial requires ordinary graphical --local-only --server=127.0.0.1:5123 with a secondary display');
}
const lightFadeView=arg('light-fade-view');
if(lightFadeView!==undefined&&!['script','native'].includes(lightFadeView))throw Error('Invalid light fade view mode');
const renderConfiguration=require('./native-render-configuration.cjs').resolveNativeRenderConfiguration({arg,env:process.env,isolated:localCheck||menuCheck});
if(actionLocalVaultCheck&&(!actionCheck||actionSpecialAttackCheck||actionParryCheck||actionRangedCheck||actionFeatCheck||actionNuiCheck||actionEffectsCheck||actionBarterCheck))throw Error('Local vault checks require the isolated standard action fixture');
if(actionLocalDeleteCheck&&(!actionLocalVaultCheck||headless||actionLobbyPagesCheck))throw Error('Local Delete requires the graphical isolated local-vault fixture');
const checkedCharacterKey=levelSourceCheck?(levelSourceName==='sorcerer-caster'?'installed:sorcerer.bic':levelSourceName==='cleric-new-class'?'installed:fighter.bic':'installed:wizard.bic'):actionAssociateRecordCheck?'installed:bard.bic':actionLocalVaultCheck?'local:nwn_local_ui.bic':actionSpecialAttackCheck?'installed:monk.bic':actionParryCheck?'installed:fighter.bic':actionRangedCheck?'installed:ranger.bic':actionFeatCheck?'installed:druid.bic':radialCaster==='cleric'?'installed:cleric.bic':'installed:wizard.bic';
const localCycles=Number(arg('local-cycles')??1);if(!Number.isSafeInteger(localCycles)||localCycles<1||localCycles>8||localCycles!==1&&!localCheck)throw Error('Invalid native local connection cycle count');
const localStreamAbort=process.argv.includes('--local-stream-abort');if(localStreamAbort&&(!localCheck||localCycles<2))throw Error('Streaming abort requires repeated local checks');
const localCancelCheck=process.argv.includes('--local-cancel-check');if(localCancelCheck&&!localCheck)throw Error('Cancel check requires local mode');
let cancellationSink,cancellationStage=0,cancellationSentAt=0;
const debuggerCheck=process.argv.includes('--native-debugger');
const nativeProfile=process.argv.includes('--native-profile');let profileAt=0,settingsProbeSent=false,desktopProbeSent=false,actionsProbeSent=false,menuCheckFinishing=false,localAdmissionPending=false;
const recordLoading=process.argv.includes('--record-loading');let loadingRecording=null,recordingDirectory=null,recordingCatalog=0;
const steadyObservation=engineRuntime==='editor'&&!headless&&!localCheck&&!menuCheck&&!recordLoading&&!debuggerCheck&&!performanceOptions.policy.isolated;
let profileNativeAt=null;
function cadenceProfileDue(now,previous,nativeNow,previousNative,usesCadence){
 return now-previous>=2000||(usesCadence&&Number.isFinite(nativeNow)&&Number.isFinite(previousNative)&&nativeNow-previousNative>=2000);
}
const {performance,monitorEventLoopDelay}=require('node:perf_hooks');
const hostDelay=monitorEventLoopDelay({resolution:20});let hostDelayEnabled=false;
let hostCpu=process.cpuUsage(),hostClock=performance.now(),hostLoop=performance.eventLoopUtilization();
function setHostProfiling(value){if(value===hostDelayEnabled)return;hostDelayEnabled=value;if(value){hostDelay.enable();hostDelay.reset();hostCpu=process.cpuUsage();hostClock=performance.now();hostLoop=performance.eventLoopUtilization();}else hostDelay.disable();}
function hostMetrics(){const now=performance.now(),cpu=process.cpuUsage(),loop=performance.eventLoopUtilization(),span=Math.max(1,now-hostClock);const out={interval_ms:span,cpu_ms:(cpu.user+cpu.system-hostCpu.user-hostCpu.system)/1000,event_loop_utilization:performance.eventLoopUtilization(loop,hostLoop).utilization,event_loop_resolution_ms:20,event_loop_mean_ms:Number.isFinite(hostDelay.mean)?hostDelay.mean/1e6:0,event_loop_p95_ms:hostDelay.percentile(95)/1e6,event_loop_max_ms:hostDelay.max/1e6,...process.memoryUsage()};hostCpu=cpu;hostClock=now;hostLoop=loop;hostDelay.reset();return out;}
const run=arg('run')??'native-session-'+Date.now();if(!/^[a-z0-9-]+$/.test(run))throw Error('Invalid native run name');
const transferTrial=process.env.NWNANALOG_TRANSFER_TRIAL==='1';
if(transferTrial&&(!alloyLiveTrial||arg('server')!=='127.0.0.1:5135'||arg('detailed-profiling')!=='off'||arg('native-shadow-lights')!=='4'||
   !/^alloy-join-functional-gui39notice-dm-[a-z0-9]{1,24}$/.test(run)||process.env.NWNANALOG_ALLOY_DM_CHECK!=='1'||
   !/^[a-f0-9]{24}$/.test(process.env.NWNANALOG_ALLOY_DM_TRIAL??'')||process.env.NWNANALOG_ALLOY_HUD_CHECK!=='1'||
   process.env.NWNANALOG_ALLOY_FUNCTIONAL_CHECK!=='1'||Object.keys(process.env).some(key=>/^NWNANALOG_ALLOY_.*_CHECK$/.test(key)&&
    process.env[key]==='1'&&!['NWNANALOG_ALLOY_DM_CHECK','NWNANALOG_ALLOY_HUD_CHECK','NWNANALOG_ALLOY_FUNCTIONAL_CHECK'].includes(key))))
 throw Error('NWSync transfer requires the isolated functional DM trial on 127.0.0.1:5135');
const levelClassTrial=process.env.NWNANALOG_ALLOY_LEVEL_CHECK==='1';
if(levelClassTrial&&(!alloyLiveTrial||process.env.NWNANALOG_ALLOY_PLAYERS_PEER==='1'||process.env.NWNANALOG_ALLOY_SELF_PROFILE||
   !/^alloy-join-functional-gui39level-[a-z0-9][a-z0-9-]{0,41}$/.test(run)||
   !process.argv.includes('--server=127.0.0.1:5135')||arg('native-shadow-lights')!=='4'||
   arg('detailed-profiling')!=='off'||process.env.NWNANALOG_ALLOY_HUD_CHECK!=='1'||process.env.NWNANALOG_ALLOY_FUNCTIONAL_CHECK!=='1'||
   Object.entries(process.env).some(([key,value])=>value==='1'&&/^NWNANALOG_ALLOY_.*_CHECK$/.test(key)&&
    !['NWNANALOG_ALLOY_LEVEL_CHECK','NWNANALOG_ALLOY_HUD_CHECK','NWNANALOG_ALLOY_FUNCTIONAL_CHECK'].includes(key))))
 throw Error('Level Class and Cancel require a private, untimed DensePerf HUD trial on 5135');
const levelStockTrial=levelClassTrial&&run.includes('-stock-');
// The normal isolated check only cancels. A separate explicit stock
// run may finish the second disposable Wizard's review exactly once.
const levelSubmitTrial=process.env.NWNANALOG_ALLOY_LEVEL_SUBMIT==='1';
if(levelSubmitTrial&&(!levelStockTrial||!/^alloy-join-functional-gui39level-attributes-skills-summary-stock-submit-[a-z0-9]+$/.test(run)))
 throw Error('Level submission trial needs its own isolated stock Wizard run');
let reviewOwner=null,reviewWire=null;
const levelClassFile='../../FullDecomp/NwnRootInstall/data/lcv/wizard.bic';
const levelSchoolFile='../../FullDecomp/NwnRootInstall/data/lcv/fighter.bic';
const levelSchoolTrial=levelClassTrial&&run.includes('-attributes-skills-school-');
const levelFileForVisit=uploaded=>levelSchoolTrial&&uploaded===2?levelSchoolFile:levelClassFile;
let levelClassAccount;
const macroTrial=alloyLiveTrial&&process.env.NWNANALOG_ALLOY_MACRO_CHECK==='1';
if(macroTrial&&(!sheetTrial||!/^alloy-join-functional-gui39[a-z0-9-]+$/.test(run)||
   path.resolve(process.env.NWNANALOG_ALLOY_SELF_PROFILE??'')!==path.join(root,'.cache','alloy-host','trial-profiles',run)))
 throw Error('The macro check requires an isolated 5135 Wizard HUD trial and its own CX profile');
if(serverNuiFixture&&path.resolve(process.env.NWNANALOG_ALLOY_SELF_PROFILE??'')!==path.join(root,'.cache','alloy-host','trial-profiles',run))
 throw Error('Server NUI check requires a private CX profile for this run');
const fixtureHome=path.join(root,'runtime-logs',serverNuiFixture?'nui-trials':combatTextFixture?'combat-text-trials':playersFixture?'players-trials':journalModule?'journal-trials':effectFixture?'effect-icon-trials':'associate-inventory-trials',run);
if(hudFixture&&!/^alloy-join-functional-gui39[a-z0-9-]{1,48}$/.test(run))throw Error('Invalid isolated HUD trial name');
// Each server NUI run builds into a separate project so it can coexist with
// a client using the normal, loaded extension and its managed runtime.
const launchProject=serverNuiFixture?path.join(root,'.cache','alloy-host','nui56',run,'godot-client'):project;
function trialSource(file){
 const staged=serverNuiFixture&&(file.startsWith('../.cache/alloy-host/bin/')||file.startsWith('.cache/alloy/')||
   file.startsWith('.cache/native-kernel/')||file.startsWith('.cache/native-resource-index/')||
   (!file.startsWith('../')&&/\.(?:gd|gdextension|godot|tres|tscn)$/.test(file)));
 return path.join(staged?launchProject:project,file);
}
const reportsDirectory=portableData?path.join(portableData,'logs'):path.join(project,'reports');
const output=path.join(reportsDirectory,run+'.json'),nativeReport=path.join(reportsDirectory,run+'.native.json');
if(creationCheck&&process.env.NWN_CREATION_APPLY_DIAGNOSTIC==='1'&&(!debuggerCheck||engineRuntime!=='editor'))throw Error('Owned apply diagnostic requires the verified existing editor runtime under its debugger');
const creationApplyDiagnostic=creationCheck&&process.env.NWN_CREATION_APPLY_DIAGNOSTIC==='1'?new(require('./native-creation-apply-diagnostic.cjs').CreationApplyDiagnostic)(path.join(project,'reports',run+'.apply')):null;let creationStackWork=null,creationCpuWork=null;
const worldRadialCapture=actionWorldRadialCheck?new(require('./native-world-radial-capture.cjs').NativeWorldRadialCapture)(path.join(project,'reports',run+'.first-raw-world.json')):null;
let directPortal,directRawWire=null;
let session,lobby,browser,server,socket,native,temporary,timer,ending=false,authenticated=false,setupSession=null,snapshotGeneration=-1;
const creatorAdmissions=new WeakMap();
let nuiObserverVersion=0;
let nuiObserverHome,nuiObserverLogStart;
const nuiObserverModule='GodotNui427';
const nuiObserverAssetPins={
 [`server/modules/${nuiObserverModule}.mod`]:'ff66a25be69b5334fe7734f2729d597dda232814440361f654a697f123c79d6d',
 [`client/nwm/${nuiObserverModule}.nwm`]:'ff66a25be69b5334fe7734f2729d597dda232814440361f654a697f123c79d6d',
 'server/override/obs427_jui.jui':'5ec967fb9c94e1cd63dc71a254f87bc21e6d11971480d897cd79f01debee55e5',
 'client/override/obs427_jui.jui':'5ec967fb9c94e1cd63dc71a254f87bc21e6d11971480d897cd79f01debee55e5'
};
const usesNuiObserver=(privateMode)=>actionNuiObserverCheck?nuiObserverVersion===1:privateMode;
let catalogReady=false;
let settingsBroker,loginProfiles;
let localPlaying=false,localWork=null,localWalk=false,localWalkAt=0,localWalkProof=null;
let localWalkOrigin=null,localWalkGeneration=-1,authoritativeDistance=0;
let rawSerial=0,rawPending=null;
let firstWorldSnapshotWake=null;
let controlledSnapshotRequest=null,controlledSnapshotCallbackPending=false;
const controlledSnapshotWakeWork={enabled:true,requests:0,coalesced:0,scheduled:0,blocked:0,stale:0,flushed:0,normalPump:0,noChange:0,deliveries:[]};
let quickbarInventoryRevision=0;
let localCycleEnding=false,localJoinPending=false,localDisconnectedAt=0,staleProbeConnection=-1,lastRetiredConnection=-1;
const {rawWorldFrames}=require('./raw-world-frames.cjs');
const worldDeltas=new (require('./raw-world-deltas.cjs').RawWorldDeltas)();
const {RawWorldMotion,creatureReentryFrame}=require('./raw-world-motion.cjs');
const rawWorldMotion=new RawWorldMotion();
const rawWorldBridgeWork={sparsePlans:0,censusPlans:0,scannedRows:0,reconciledRows:0,projectedRows:0,encodedRows:0,upserts:0,removed:0};
const rawWorldBridgeTiming={profiledPlans:0,projectMs:0,encodeRowsMs:0,motionCompareMs:0,encodeHeaderMs:0,wireEncodeMs:0,socketEnqueueMs:0};
const rawBridgeClock=()=>performance.now();
function* profileRawWorldFrames(frames){
 while(true){
  const start=rawBridgeClock(),frame=frames.next();
  rawWorldBridgeTiming.wireEncodeMs+=rawBridgeClock()-start;
  if(frame.done)return;
  yield frame.value;
 }
}

const rawCombat=new (require('./raw-combat-events.cjs').RawCombatEvents)();
const rawVoice=new (require('./raw-voice-events.cjs').RawVoiceEvents)(rawCombat);
const rawScriptSounds=new (require('./raw-script-sounds.cjs').RawScriptSounds)(rawCombat);
const rawVisual=new (require('./raw-visual-events.cjs').RawVisualEvents)(rawCombat);
const visibilityIdentity=(world,actor)=>world.entityDisclosures.transportRow(actor,rawCombat.object(actor));
const rawTileVisibility=new (require('./raw-tile-visibility.cjs').RawTileVisibility)(visibilityIdentity);
const rawCreatureVisibilityPermission=new (require('./raw-creature-visibility-permission.cjs').RawCreatureVisibilityPermission)(visibilityIdentity);
const nativeTextEvents=new (require('./native-text-event-scope.cjs').NativeTextEventScope)(rawCombat);
const nativeClockBridge=new (require('./native-clock-bridge.cjs').NativeClockBridge)({
 send(frame,encodedLine){
  if(!socket||socket.destroyed||socket.writableEnded)return {status:'unavailable'};
  // false means queued backpressure, not an unwritten frame to retry.
  const writable=socket.write(encodedLine);loadingRecording?.frame(frame,encodedLine);
  return {status:'accepted',backpressure:!writable};
 },
 isCurrent:(current,connection)=>!ending&&current===session&&connection===lobby?.connection
});
let nativeClockOwner=null,nativeClockConnection=-1;
const entryPlayerArrivals=require('./native-entry-player-arrivals.cjs').createEntryPlayerArrivals();
const entryPlayerArrivalSessions=new WeakMap();
const report={rawWorldBridgeWork,rawWorldBridgeTiming,rawWorldMotionWork:rawWorldMotion.counts,success:false,protocolOnly:true,renderingPrepared:false,publicConnections:0,states:[],areas:[],diagnostics:[],scope:'Direct native world entry; gameplay/effects/UI migration incomplete'};
if(levelClassTrial)report.levelClassTrial={uploads:[],operations:[],begins:0,submits:0,exports:0};
report.entryPlayerArrivals=entryPlayerArrivals.receipts;
report.controlledSnapshotWake=controlledSnapshotWakeWork;
const sessionFailureJournal=require('./native-session-failure-journal.cjs').createSessionFailureJournal({report,append:line=>fs.appendFile(output.replace(/\.json$/,'.connection.jsonl'),line)});
const crashContext=require('./native-crash-context.cjs').createCrashContext({output,report});
const networkApplicationJournal=require('./native-network-application-journal.cjs').createNetworkApplicationJournal({output,report,
 isPreferenceScope:connection=>authenticated&&!ending&&connection===lobby.connection,
 isCurrent:(current,connection)=>authenticated&&!ending&&current!=null&&current===session&&current===lobby?.session&&!current.closed&&connection===lobby.connection});
const debugAssertJournal=require('./native-debug-assert-journal.cjs').createDebugAssertJournal({output,report,
 isPreferenceScope:connection=>authenticated&&!ending&&connection===lobby.connection,
 isCurrent:(current,connection)=>authenticated&&!ending&&current!=null&&current===session&&current===lobby?.session&&!current.closed&&connection===lobby.connection});
const creationBridge=(direction,kind,bytes,details={})=>{if(!creationCheck)return;report.creationBridgeTrace??={rows:[],dropped:0};const trace=report.creationBridgeTrace;if(trace.rows.length>=256){trace.dropped++;return;}trace.rows.push({direction,kind,bytes,at:Date.now(),ending,...details});};
const combatCheckLifecycle=actionCombatPresentationCheck?new(require('./native-combat-check-lifecycle.cjs').NativeCombatCheckLifecycle)():null;
const associateRecordLifecycle=actionAssociateRecordCheck?new(require('./native-combat-check-lifecycle.cjs').NativeCombatCheckLifecycle)():null;
const npcCombatLifecycle=actionNpcCombatCheck?new(require('./native-combat-check-lifecycle.cjs').NativeCombatCheckLifecycle)():null;
report.renderConfiguration=renderConfiguration.summary;
report.loadingPipeline=loadingPipeline.summary;
report.performanceConfiguration=performanceOptions;
if(headlessPlayersCheck)report.headlessUiScope={gameplayControls:true,authoritativeLocalOutcomes:true,admissionUi:false,characterPreviewUi:false,desktopSettings:false,pixels:false,scope:'Protocol admission to the owned loopback fixture followed by actual native gameplay UI. Graphical admission/preview/settings and pixels are separate acceptance.'};
let characterPreviewStore;
let localCharacterRoots=[];
report.requestedLocalCycles=localCycles;
report.localStreamAbortRequested=localStreamAbort;
const send=value=>{if(scriptFloatingCheck&&scriptFloatingHarness&&value.kind==='ui-protocol'){try{scriptFloatingHarness.delivered(value,session,lobby?.connection);}catch{scriptFloatingHarness.failure??='ScriptFloating Host observation failed';}}if(creationApplyDiagnostic&&['finish','finish-ack'].includes(value.kind))creationApplyDiagnostic.boundary('host',value.kind+':send-request',{connection:lobby?.connection??0,ending});if(value.kind==='lobby'){
 const state=value.state;value.localCharacterRoots=localCharacterRoots;
 report.lobbyStates??=[];
 if(report.lobbyStates.length<256)report.lobbyStates.push({connection:value.connection,phase:state.phase,busy:state.busy,error:state.error,canSelect:state.canSelect,connected:state.connected,at:Date.now()});
 }if(socket&&!socket.destroyed){const scoped={connection:lobby?.connection??0,...value};if(recordLoading&&scoped.kind==='setup')scoped.recordingDirectory=path.join(recordingDirectory,'catalog-'+(++recordingCatalog));const text=scoped.kind==='ui-protocol'&&scoped.message?.stockNuiNumbers!==undefined?nuiInboundNumbers.frameText(scoped):JSON.stringify(scoped,(_key,v)=>typeof v==='bigint'?{native64:String(v)}:v)+'\n';if(worldRadialCapture&&scoped.kind==='setup')worldRadialCapture.observeSetup(text);if(creationApplyDiagnostic&&scoped.kind==='setup')creationApplyDiagnostic.setupFrame(text);if(creationCheck){creationBridge('write',scoped.kind,Buffer.byteLength(text),{connection:scoped.connection,phase:scoped.state?.phase??null,queued:socket.writableLength});socket.write(text,error=>{creationBridge('flushed',scoped.kind,Buffer.byteLength(text),{connection:scoped.connection,error:error?.code??null,queued:socket?.writableLength??null});if(creationApplyDiagnostic&&['finish','finish-ack'].includes(scoped.kind))creationApplyDiagnostic.boundary('host',scoped.kind+':write-callback',{connection:scoped.connection,queued:socket?.writableLength,code:error?.code,ending});});}else socket.write(text);if(scoped.kind!=='arelith-door-skills')loadingRecording?.frame(scoped,text);}};
const sendForConnection=(connection,value)=>{
 // These frames can include a prior-consent token. Keep them on the private
 // authenticated socket, out of the loading recorder and diagnostic traces.
 if(value.kind==='cx-device'||value.kind==='cx-device-open'||value.kind==='cx-device-close'||value.kind==='cx-player-input'){
  if(!socket||socket.destroyed||socket.writableEnded)throw Error('Native CX device socket unavailable');
  socket.write(JSON.stringify({...value,connection})+'\n');
  return;
 }
 return send({...value,connection});
};
const cxDeviceOwner=(owner,connection)=>alloyRenderer&&authenticated&&!ending&&owner!=null&&
 owner===session&&owner===lobby.session&&!owner.closed&&owner.phase!=='transferring'&&
 Number.isSafeInteger(connection)&&connection===lobby.connection;
let cxDevice=null;
const generalWork=require('./native-general-work-host.cjs').createGeneralWorkHost({send,currentConnection:()=>lobby?.connection??0});
const rejectRetired=message=>{if(report.retiredCommands===undefined)report.retiredCommands=[];if(report.retiredCommands.length<64)report.retiredCommands.push({kind:message.kind,connection:message.connection,current:lobby.connection});};
const ownsConnection=message=>session&&!session.closed&&Number.isSafeInteger(message.connection)&&message.connection===lobby.connection;
const arelithDoorSkillObservers = new WeakMap();
const arelithDoorSkillRanks = new WeakMap();
const arelithDoorSkillIds = [9, 14];
const arelithDoorSkillSeedAgeMs = 15000;

function currentArelithSkillOwner(current,generation){
 const {world,peer}=current,areaId=world.areaId,actorId=world.localObjectId;
 const actor=world.registry.get(actorId);
 if(!authenticated||current.closed||current.areaGeneration!==generation||
    !['area-loading','playing'].includes(current.phase)||actor?.objectType!==5||
    actor.replicationRemoved||actor.destroyed||actor.areaId!==areaId)return null;
 const lifetime=world.entityDisclosures.token(actor);
 return lifetime===null?null:{generation,areaId,actorId,actor,world,peer,lifetime};
}

function ownsArelithSkillScope(owner,current,generation){
 return owner.generation===generation&&current.areaGeneration===generation&&
  current.world===owner.world&&current.peer===owner.peer&&
  owner.areaId===owner.world.areaId&&owner.actorId===owner.world.localObjectId&&
  owner.actor===owner.world.registry.get(owner.actorId)&&!owner.actor.destroyed&&
  owner.world.entityDisclosures.existingToken(owner.actor)===owner.lifetime;
}

function sendArelithDoorRanks(owner,ranks,send,seed=false){
 const skills=[],now=performance.now(),admission=owner.actor.clientSkillAdmission;
 for(const index of arelithDoorSkillIds){
  const rank=ranks.get(index);
  if(!rank)continue;
  const ageMs=Math.max(0,Math.floor(now-rank.at));
  const bit=1<<index;
  if((admission?.knownMask&bit)===0)continue;
  if((admission.mask&bit)!==0){
   if(ageMs<arelithDoorSkillSeedAgeMs)skills.push({index,value:rank.value,flag:true,ageMs});
  }else if(!seed){
   // Withdrawal is a new flag decision, independent of the rank's old age.
   skills.push({index,flag:false,ageMs:0});
  }
 }
 if(skills.length)send({kind:'arelith-door-skills',generation:owner.generation,areaId:owner.areaId,actorId:owner.actorId,skills});
}

function setArelithDoorSkillObserver(current,generation,areaId,actorId,enabled,send){
 if(!enabled){
  const owner=arelithDoorSkillObservers.get(current);
  if(owner&&owner.areaId===areaId&&owner.actorId===actorId&&ownsArelithSkillScope(owner,current,generation))arelithDoorSkillObservers.delete(current);
  return;
 }
 const owner=currentArelithSkillOwner(current,generation);
 if(!owner||current.phase!=='playing'||!current.areaReadySent||owner.areaId!==areaId||owner.actorId!==actorId)return;
 arelithDoorSkillObservers.set(current,owner);
 const cache=arelithDoorSkillRanks.get(current);
 if(cache&&ownsArelithSkillScope(cache.owner,current,generation))sendArelithDoorRanks(owner,cache.ranks,send,true);
}

function forwardArelithDoorSkills(current,generation,message,send){
 let observer=arelithDoorSkillObservers.get(current);
 if(observer&&(!authenticated||current.closed||current.phase!=='playing'||!current.areaReadySent||
    !ownsArelithSkillScope(observer,current,generation))){
  arelithDoorSkillObservers.delete(current);
  observer=null;
 }
 if(message.kind!=='object-updates'||message.complete!==true)return;
 // The panel is available only on Arelith. Other sessions do not scan
 // incoming updates for ranks before an observer is armed.
 const serverName=current.serverInfo?.serverName;
 if(!observer&&(typeof serverName!=='string'||!/^arelith(?: - |$)/i.test(serverName.trim())))return;
 const actorId=current.world.localObjectId;
 let cache=arelithDoorSkillRanks.get(current);
 if(cache&&!ownsArelithSkillScope(cache.owner,current,generation)){
  arelithDoorSkillRanks.delete(current);
  cache=null;
 }
 let changed=false;
 for(const row of message.records){
  if(row.id!==actorId)continue;
  if(row.action==='delete'){
   arelithDoorSkillRanks.delete(current);
   cache=null;
   changed=false;
   continue;
  }
  if(row.action==='player-state'&&Object.hasOwn(row.state,'skillFlags'))changed=true;
  if(row.action!=='inventory-stats'||(row.mask&128)===0)continue;
  for(const {index,value} of row.state.skills){
   if(!arelithDoorSkillIds.includes(index))continue;
   if(!cache){
    const owner=currentArelithSkillOwner(current,generation);
    if(!owner)return;
    cache={owner,ranks:new Map()};
    arelithDoorSkillRanks.set(current,cache);
   }
   cache.ranks.set(index,{value,at:performance.now()});
   changed=true;
  }
 }
 if(changed&&observer&&cache)sendArelithDoorRanks(observer,cache.ranks,send);
}
function receiveRawWorldMotion(message){
 if(!ending&&report.rawWorldMotionReceipts&&ownsConnection(message)&&message.generation===session.areaGeneration&&message.areaId===session.world.areaId)
  rawWorldMotion.receive(message);
}
function receiveSessionPingSample(message){
 if(alloyRenderer||ending||!ownsConnection(message)||message.generation!==session.areaGeneration||
  !session.peer?.window||typeof message.enabled!=='boolean')return;
 if(message.enabled&&(!Number.isSafeInteger(message.requestId)||message.requestId<=0||
  session.phase!=='playing'||!session.areaReadySent))return;
 const rttMs=session.peer.window.sampleRoundTrip(message.generation,message.enabled,performance.now());
 if(message.enabled)sendForConnection(message.connection,{kind:'session-ping-sample',generation:message.generation,
  requestId:message.requestId,rttMs});
}
function submitNativePlayerDmInput(message,owner,currentLobby,active){
 const hasPassword=Object.hasOwn(message,'password'),password=message.password;
 delete message.password;
 if(!active||!owner||!currentLobby||owner!==currentLobby.session||owner.closed||owner.phase!=='playing'||!owner.areaReadySent)return false;
 if(!Number.isSafeInteger(message.connection)||message.connection!==currentLobby.connection||
  message.generation!==owner.areaGeneration||message.areaId!==owner.world.areaId||message.actorId!==owner.world.localObjectId)return false;
 const scope={areaId:message.areaId,areaGeneration:message.generation,actorId:message.actorId};
 if(message.kind==='native-player-dm-login'){
  // The stock Debug DM field uses a 255-byte buffer including its terminator.
  if(typeof password!=='string'||password.length>254||password.includes('\0'))return false;
  return owner.requestPlayerDmLogin({...scope,password});
 }
 if(message.kind==='native-player-dm-logout'&&!hasPassword)return owner.requestPlayerDmLogout(scope);
 return false;
}
let developmentAssetWatcher=null;
async function finish(reason){
 crashContext.record('finish-request');
 if(ending)return;if(creationApplyDiagnostic)creationApplyDiagnostic.boundary('host','finish:start',{ending,success:report.success===true});ending=true;hostDelay.disable();clearInterval(timer);if(reason)report.failure=reason;
 developmentAssetWatcher?.stop();
 cxDevice?.retire(session);
 generalWork.close();
 if(levelSourceCheck&&levelSourceHarness){report.levelUpSourceObservations=levelSourceHarness.snapshot();if(!report.levelUpSourceObservations.bounded){report.success=false;report.failure??='Source level-up observation bounds were exceeded';}}
 if(scriptFloatingCheck&&scriptFloatingHarness)report.scriptFloatingObservations=scriptFloatingHarness.snapshot();
 report.nativeClockProtocol=nativeClockBridge.snapshot();
 if(nativeClockOwner){nativeClockBridge.retire(nativeClockOwner,nativeClockConnection);nativeClockOwner=null;nativeClockConnection=-1;}
 if(worldRadialCapture)report.firstRawCapture=await worldRadialCapture.settle();
 if(creationCpuWork)await creationCpuWork;
 if(creationStackWork)await creationStackWork;
 if(creationApplyDiagnostic)report.creationApplyDiagnostic=creationApplyDiagnostic.summary();
 try{cancellationSink?.close();}catch{}
 await directPortal?.dispose();
 if(directPortal)report.directPortal=directPortal.snapshot();
 await browser?.retire().catch(()=>{});
 await loginProfiles?.retire();
 if(lobbyParticipant){report.lobbyParticipant={...lobbyParticipant.snapshot(),metadata:lobbyParticipant.metadata};await lobbyParticipant.close().catch(()=>{});}
 lobbyParticipantAbort?.abort();await lobbyParticipantWork?.catch(()=>{});
 if(native&&native.exitCode===null){send({kind:'finish'});await new Promise(resolve=>{const timeout=setTimeout(resolve,5000);native.once('exit',()=>{clearTimeout(timeout);resolve();});});if(native.exitCode===null){report.forcedNativeStop=true;native.kill();}}
 if(barterPeer){report.barterPeer={...barterPeer.snapshot(),metadata:barterPeer.metadata};await barterPeer.close().catch(()=>{});}
 barterPeerAbort?.abort();await barterPeerWork?.catch(()=>{});
 if(scriptFloatingCheck)report.scriptFloatingEndScopeCurrent=Boolean(scriptFloatingHarness?.current(session,lobby?.connection));
 await session?.disconnect().catch(()=>{});
 settingsBroker?.close();
 if(characterPreviewStore){try{await characterPreviewStore.close();}catch{report.success=false;report.characterPreviewCleanupFailed=true;}report.characterPreviewStorage=characterPreviewStore.snapshot();}
 if(loadingRecording)report.loadingRecording=await loadingRecording.close({run,sourceSha256:report.sourceSha256,applicationCacheInitiallyEmpty:true,osAndDriverCacheCold:false});
 socket?.destroy();server?.close();
 if(temporary){
  if(recordLoading&&native?.exitCode!==null){try{const owned=await fs.realpath(temporary),prepared=await fs.realpath(path.join(temporary,'prepared'));if(path.dirname(prepared)!==owned||path.basename(prepared)!=='prepared'||!path.basename(owned).startsWith('nwn-native-session-'))throw Error('Prepared cache ownership differs');await fs.rm(prepared,{recursive:true});report.recordingPreparedCacheRemoved=true;}catch(error){if(error.code!=='ENOENT')report.recordingPreparedCacheCleanup=error.message;}}
  await fs.unlink(path.join(temporary,'ticket.json')).catch(()=>{});await fs.rmdir(temporary).catch(()=>{});
 }
 try{
  const value=JSON.parse(await fs.readFile(nativeReport,'utf8'));report.native={success:value.success,workersRemaining:value.workers_remaining,world:value.world,nativeCatalog:value.native_catalog,gameplayUi:value.gameplay_ui,runtimeFeatures:value.runtime_features};
  if(alloyLiveTrial&&value.protocol_disconnect)
   require('./alloy/session_link.cjs').recordLocalDisconnect(report,value);
  if(alloyRenderer){
   report.alloyRenderer=value.alloy_renderer===true;
   if(!report.alloyRenderer||value.custom_renderer===true){
    report.success=false;report.failure??='Requested Alloy renderer was not active';
   }
  }
  if(preMainTrial){
   const main=value.pre_main_check, entry=value.pregame_entry, stages=main?.stages, profile=main?.profile;
   report.preMainBrowser=preMainBrowser;
   if(loginTrial){
    const samples=main?.loginProfiles, options=main?.options?.profiles;
    let unchanged=false;
    try{await fs.access(path.join(process.env.NWN_DEVELOPMENT_DATA,'Roaming','nwn-model-viewer-research','client-settings.json'));}
    catch(error){if(error.code==='ENOENT')unchanged=true;}
    report.loginWindow={unchanged,mode:loginTrial,operations:loginOperations};
    report.loginWindowVerified=Boolean(unchanged&&loginOperations.join(',')==='open,close,open,close,open,close'&&
     options?.role===11&&options.client===(loginTrial==='locked')&&options.masked&&options.issued>0&&options.retired&&options.restored&&options.view<samples?.[0]?.view&&
     samples?.length===2&&samples[1].view>samples[0].view&&samples[0].from===10&&samples[1].from===21&&
     samples.every(s=>s.role===11&&s.masked&&s.issued>0&&s.dropdown>0&&s.retired&&s.restored&&s.legacyIdle&&
      (loginTrial==='locked'?s.disabled:s.draft&&s.keys&&s.choice)));
   }
   const sameSlots=(slots,expected)=>Array.isArray(slots)&&slots.length===expected.length&&slots.every((slot,i)=>slot===expected[i]);
   const notice=(n,ref,previous)=>n?.role===4&&n.model==='pnl_util_ok'&&n.view>previous&&n.scene>0&&n.issued>0&&
    sameSlots(n.labels,[0,1])&&n.ref===ref&&n.covered===(ref!==0)&&n.stale===true&&n.via===(ref===66104?'escape':'ok');
   const protectedHistory=main?.protectedHistory;
   const verifiedHistory=protectedHistory?.ack&&protectedHistory.rejected&&protectedHistory.limit&&protectedHistory.visits?.length===2&&
    protectedHistory.visits.every((p,i)=>p?.view>(i?protectedHistory.visits[0].view:main.listDirect.notice.view)&&
     p.role===5&&p.model==='pnl_util_ok_save'&&p.scene>0&&p.issued>0&&p.blank&&p.masked&&p.legacyIdle&&p.stale&&p.via===(i?'cancel':'escape'));
   const views=main?.serverLists,input=main?.listInput;
   const verifiedLists=Array.isArray(views)&&views.length>10&&views.every(v=>v.model==='pnl_srv_lst'&&v.legacyIdle&&
    v.issued>0&&v.scene>0&&v.view>v.retired&&v.labels>=15)&&views.some(v=>v.role===8&&v.types>1)&&
    views.some(v=>v.role===9&&v.count===40&&v.columns===6&&v.selected===0&&v.highlight>0&&v.attached===1)&&
    (!detailsTrial||views.some(v=>v.role===10&&v.count===1&&v.selected===0&&v.highlight>0&&v.attached===1))&&
    input?.sort&&input.types&&input.visibility&&input.disabled&&input.keyboard&&input.scroll&&input.arrows&&input.retiredPress&&input.pageSelection;
   const filters=main?.filters;
   const verifiedFilters=preMainBrowser.filterWrites===1&&preMainBrowser.filterPersisted&&filters?.legacyIdle&&
    filters.role===7&&filters.model==='pnl_opt_gen'&&filters.labels===6&&filters.issued>0&&filters.editor&&
    filters.cancel&&filters.escape&&filters.limit&&filters.applied&&filters.reopened&&filters.stale&&filters.x&&filters.filtered;
   const detail=main?.serverDetails;
   const verifiedDetails=detailsTrial?preMainBrowser.inspects===1&&preMainBrowser.extended&&detail?.role===6&&
    detail.model==='pnl_chr_genm'&&detail.scene>0&&detail.issued>0&&detail.labels===18&&detail.fields>=10&&detail.wheel&&
    detail.protected&&detail.legacyIdle&&detail.restored&&detail.retired&&detail.ordered&&detail.disabled&&detail.body>0&&detail.rail>0:
    preMainBrowser.inspects===0&&!preMainBrowser.extended;
   const verifiedProfile=profile?.ok===true&&profile.legacyIdle&&profile.invalidImport&&profile.unchanged&&profile.retired&&profile.role===3&&
    profile.view>main.view&&profile.scene>0&&profile.model==='pnl_vidopts'&&profile.issued>0&&sameSlots(profile.labels,[0,1,5,6,9,10])&&
    sameSlots(profile.hits,[0,1,2,3,4,10])&&sameSlots(profile.toggles,[true,false])&&profile.notices?.length===2&&
    notice(profile.notices[0],66256,profile.view)&&notice(profile.notices[1],66104,profile.notices[0].view)&&
    preMainBrowser.profiles===1&&preMainBrowser.joins===0&&preMainBrowser.saves===0&&entry?.checks?.profile&&entry.checks.profile_commit;
   const order=['admitted','disabled','hover','held','cancelled','gearHover','pressed','released','closed','resumed'];
   report.preMainVerified=!!(main?.success&&main.hintVertices>0&&main.controlsReleased&&main.focusReleased&&main.focused&&main.legacyIdle&&main.disabled&&main.cancelled&&main.hits?.length===7&&
    main.hits.every((v,i)=>v.slot===i)&&stages?.length===order.length&&stages.every((s,i)=>
     s.stage===order[i]&&s.mainGate&&!s.inModule&&s.gear?.visible&&s.gear.vertices>0&&!s.gear.shown&&
     s.main?.view===main.view&&s.main.issued>0&&s.main.controls?.length===7&&s.main.controls.every(c=>c.vertices>0)&&
     s.settings?.open===(i===6||i===7)&&s.settings.keyboard===s.settings.open&&(i===0||s.presents>stages[i-1].presents))&&
    main.controls?.retired&&main.controls.overlap&&main.controls.noise>0&&main.controls.top>0&&main.controls.hint>0&&main.controls.vertices>0&&
    main.controls.tabs?.length===4&&main.controls.tabs.every((t,i)=>t.page===[0,2,3,1][i]&&t.issued>0&&t.rows>0)&&
    main.video?.legacyIdle&&main.video.cancelled&&main.video.escaped&&main.video.stale&&main.video.unchanged&&
    main.video.rolledBack&&main.video.samples?.length===5&&main.video.samples.every(s=>
     s.owner==null&&s.issued>0&&s.count>0&&s.count===s.lines&&s.vertices>0)&&
    main.storage?.view>0&&main.storage.legacyIdle&&main.storage.retired&&
    main.options?.legacyIdle&&main.options.hiddenRejected&&main.options.xClosed&&main.options.issued>0&&main.options.view>main.view&&
    main.options.restored>main.options.view&&main.options.hits?.length===6&&main.options.labels?.length===7&&
    main.entry?.legacyIdle&&main.entry.offButton&&main.entry.hits===6&&main.entry.issued>0&&main.entry.hint>0&&
    verifiedProfile&&verifiedHistory&&verifiedDetails&&verifiedFilters&&verifiedLists&&(!loginTrial||report.loginWindowVerified)&&preMainBrowser.invalidStore&&
    preMainBrowser.repaired&&main?.openingFailure?.reopened&&main.openingFailure.retired&&main.openingFailure.issued>0&&main.openingFailure.returned&&[main.direct,main.listDirect].every(d=>d?.role===2&&d.legacyIdle&&d.hits===5&&d.issued>0&&d.fields&&d.masked&&d.glyphs===true&&d.cancelled)&&
    main.direct.view>profile.notices[1].view&&main.listDirect.view>main.direct.view&&notice(main.listDirect.notice,0,main.listDirect.view)&&
    main.listDirect.invalidPort&&entry?.success&&entry.checks.entry_covered&&entry.checks.entry_retired&&entry.checks.direct_released&&entry.checks.list_direct&&
    entry.checks.new_view&&entry.checks.menu_retired&&entry.checks.menu_under_options&&
    value.network_connections===0&&value.workers_remaining===0&&value.clean_exit&&value.protocol_finish_ack&&report.nativeExit===0);
   if(!report.preMainVerified){report.success=false;report.failure??='Incomplete CX pregame presentation, input or retirement';}
  }
  if(alloyLiveTrial){
   if(flightTrial&&(report.interactRequests!==5||value.alloy_live_check?.functional_only!==true||
      value.alloy_live_check?.visits?.[1]?.freeCamera?.interruptions?.success!==true)){
    report.success=false;
    report.failure??='Incomplete isolated free camera interruptions';
   }
   if(driveTrial){
    const visit=value.alloy_live_check?.visits?.[1],proof=visit?.cameraDrive;
    const stages=['forward','side','focus'];
    if(process.env.NWNANALOG_ALLOY_DRIVE_LOCK_CHECK==='1')stages.push('locked');
    if(process.env.NWNANALOG_ALLOY_DRIVE_FLIGHT_CHECK==='1')stages.push('flight');
    const sent=(report.driveSends??[]).filter(x=>x.connection===visit?.connection&&x.generation===visit?.epoch&&
     x.actorId===proof?.player&&x.lifetime===proof?.lifetime&&x.requestId>proof?.beforeRequest);
    const stops=sent.filter(x=>x.operation==='stop');
    report.driveVerified=proof?.success===true&&stops.length===stages.length&&
     !sent.some(x=>x.operation==='turn')&&stages.every((name,index)=>{
      const row=proof[name];
      return row?.stops===1&&stops[index].requestId===row.stopRequest&&row.sent<row.stopRequest&&
       sent.some(x=>x.operation==='drive'&&x.requestId===row.sent&&x.sequence===row.sequence&&x.heading===row.sentHeading);
     });
    if(!report.driveVerified){
     report.success=false;
     report.failure??='Incomplete isolated CX movement sends or releases';
    }
   }
   if(playersFixture){
    report.alloyPlayersCheck=value.alloy_live_check??null;
    report.playersVerified=require('./alloy/players_receipts.cjs').verifyPlayers(report,value);
     if(barterFixture)report.barterVerified=report.playersVerified;
    if(!report.playersVerified){
     report.success=false;
     report.failure??='Incomplete isolated CX Players roster, picks or release';
    }
   }else if(storeFixture){
    report.alloyStoreCheck=value.alloy_live_check??null;
    report.storeVerified=merchant.verifyStore(report,value);
    if(!report.storeVerified){
     report.success=false;
     report.failure??='Incomplete isolated CX merchant purchase, resale or release';
    }
   }else if(identifyFixture){
    report.alloyIdentifyCheck=value.alloy_live_check??null;
    report.identifyVerified=identify.verifyIdentify(report,value);
    if(!report.identifyVerified){
     report.success=false;
     report.failure??='Incomplete isolated CX Identify, paid examination or release';
    }
   }else if(serverNuiFixture){
    report.alloyServerNuiCheck=value.alloy_live_check??null;
    report.serverNuiVerified=serverNui.verify(report,value);
    if(!report.serverNuiVerified){
     report.success=false;
     report.failure??='Incomplete isolated server NUI wire receipts or retirement';
    }
   }else if(combatTextFixture){
    const trial=report.alloyCombatText=value.alloy_live_check??null,last=trial?.final,visit=trial?.visits?.[0];
    const proof=visit?.combatText,before=proof?.before,after=proof?.after,witness=proof?.witness;
    const positive=n=>Number.isSafeInteger(n)&&n>0;
    const matches=rows=>Array.isArray(rows)&&rows.length===1&&rows[0]?.actor===visit.controlled.id&&
     rows[0].connection===visit.connection&&rows[0].generation===visit.epoch;
    const drawn=(sample,kind)=>sample?.row?.kind===kind&&sample.row.id===witness[0]&&sample.row.nativeLifetime===witness[1]&&
     sample.row.knownLifetime===witness[2]&&sample.row.stack===0&&positive(sample.row.vertices)&&sample.row.vertices===sample.vertices&&
     positive(sample.present)&&sample.present<proof.expired&&positive(sample.draws)&&sample.draws>before.draws&&sample.draws<=after.draws;
    report.combatTextVerified=!!(trial?.success===true&&trial.kind==='combat-text'&&trial.functional_only===true&&trial.step==='disconnected'&&
     Array.isArray(trial.visits)&&trial.visits.length===1&&proof?.success===true&&proof.legacyIdle===true&&proof.staleRejected===true&&
     proof.requests===1&&proof.sent===1&&proof.damageBytes===11&&proof.promptBytes==='GODOT_FEEDBACK_PROMPT'.length&&proof.promptFont==='fnt_galahad14'&&
     Array.isArray(proof.scope)&&proof.scope.length===3&&proof.scope.every(Number.isSafeInteger)&&proof.scope[0]===visit.connection&&
     proof.scope[1]===visit.epoch&&visit.epoch===visit.generation&&proof.scope[2]===visit.area_id&&
     Array.isArray(witness)&&witness.length===3&&Number.isSafeInteger(witness[0])&&witness[0]===visit.controlled?.id&&positive(witness[1])&&positive(witness[2])&&
     matches(report.combatDamage)&&matches(report.combatPrompts)&&report.fixtureRequests===1&&
     [before,after].every(s=>s?.window===true&&s.enabled===true&&s.live===0&&s.pending===0&&s.overflow===0&&
      Array.isArray(s.rows)&&s.rows.length===0&&[s.draws,s.withdrawn,s.expired,s.submittedDamage,s.submittedBanners].every(n=>Number.isSafeInteger(n)&&n>=0))&&
     before.damage===0&&before.banners===0&&after.damage===1&&after.banners===1&&after.withdrawn===before.withdrawn&&after.expired===before.expired+2&&
     after.submittedDamage>before.submittedDamage&&after.submittedBanners>before.submittedBanners&&positive(proof.expired)&&
     drawn(proof.damage,'Damage')&&drawn(proof.banner,'Banner')&&
     report.endpoint==='127.0.0.1:5135'&&report.publicConnections===0&&last?.retired===1&&last.combatTextActive===false&&last.combatText===null&&last.nameplatesActive===false&&
     last.actors===0&&last.faults===0&&last.textures===0&&last.textureReferences===0&&!report.failure&&!value.failure&&
     value.success&&value.clean_exit&&value.protocol_finish_ack&&value.workers_remaining===0&&report.nativeExit===0&&!report.forcedNativeStop);
    if(!report.combatTextVerified){report.success=false;report.failure??='Incomplete live combat text, server receipts or teardown';}
   }else if(conversationFixture){
    report.conversationVerified=require('./alloy/conversation_receipts.cjs').verifyConversation(report,value);
    if(!report.conversationVerified){
     report.success=false;
     report.failure??='Incomplete isolated CX conversation, reply, abort or release';
    }
   }else if(journalFixture){
    const trial=report.alloyJournalCheck=value.alloy_live_check??null,last=trial?.final,panels=trial?.panels;
    const sends=report.alloyJournalSends??[],wire=report.alloyJournalWire??[],updates=report.alloyJournalUpdates??[];
    const area=report.areas?.[0],positive=n=>Number.isSafeInteger(n)&&n>0;
    const current=row=>area&&row.connection===area.connection&&row.generation===area.generation&&
     row.areaId===area.id&&row.actorId===trial?.actor;
    const exact=(list,expected)=>Array.isArray(list)&&list.length===expected.length&&expected.every((n,i)=>list[i]===n);
    const models=['ctl_btn_x','ctl_jnl_btn_tab','ctl_jnl_btn_tab2','ctl_jnl_btn_tab3'];
    const shell=Array.isArray(panels)&&panels.length===2&&panels.every((panel,index)=>
     panel?.owner===trial.actor&&positive(panel.lifetime)&&positive(panel.panel)&&positive(panel.scene)&&positive(panel.title)&&
     Number.isSafeInteger(panel.view)&&panel.view>=0&&positive(panel.presents)&&typeof panel.caption==='string'&&
     panel.caption.length>0&&panel.titleRef===10562&&panel.closed===true&&exact(panel.pages,index?[0,2]:[0,1,2,3,0])&&
     exact(panel.hits,index?[4,3,0]:[4,9,10,8,32,2,3,16,7,1,0])&&Array.isArray(panel.views)&&panel.views.length>=panel.pages.length&&
     panel.views[0]===panel.view&&panel.views.every((v,i)=>Number.isSafeInteger(v)&&(!i||v>panel.views[i-1]))&&
     Array.isArray(panel.buttons)&&panel.buttons.length===4&&panel.buttons.every((b,i)=>
      b?.index===i&&b.model===models[i]&&positive(b.button)&&b.parent===(i<2?panel.panel:panel.buttons[i-1].button)&&
      b.clip===(i===0?'up':i===1?'checkedup':'uncheckedup')))&&
     panels[1].lifetime>panels[0].lifetime&&panels[1].view>panels[0].view&&panels[1].panel!==panels[0].panel&&
     panels[1].scene!==panels[0].scene&&panels[1].moved===true;
    function journalEdit(panel,index,show){
     const note=show.notes,rail=show.rail;
     const owned=(n,notice=false)=>n?.model==='edit_jnl_348x408'&&n.parent===panel.panel&&positive(n.editor)&&positive(n.text)&&
      n.editor===note?.editor&&n.text===note?.text&&n.focus===true&&pictured(n.recipe)&&(notice?positive(n.notice)&&positive(n.noticeVertices):n.notice===0)&&
      n.viewport>0&&n.step>0;
     const full=n=>owned(n)&&n.length===61&&n.lines>=31&&n.vertices>0&&n.total>n.viewport;
     if(!owned(note)||!positive(rail?.bar)||rail.parent!==note.editor||!positive(rail.up)||!positive(rail.down)||!pictured(rail.thumbPart))return false;
     if(index===1)return full(note)&&full(panel.restored)&&note.text!==panels[0]?.end?.text;
     const {selected,rejected,home,clicked,end}=panel;
     return note.length===0&&owned(selected)&&selected.length===2&&selected.caret===1&&selected.anchor===2&&
      selected.vertices>0&&owned(rejected,true)&&rejected.caret===1&&rejected.anchor===2&&rejected.length===2&&
      panel.retained===note.text&&full(home)&&home.caret===0&&home.top===0&&
      full(clicked)&&positive(clicked.caret)&&clicked.caret<clicked.length&&clicked.anchor===-1&&full(end)&&end.caret===61&&end.top>0&&panel.saved===true;
    }
    const pictured=n=>Number.isSafeInteger(n)&&n>=0;
    function journalBody(panel,index){
     const pages=panel.pagesShown;
     if(!Array.isArray(pages)||pages.length!==panel.views.length)return false;
     const sorts=[],stages=[];
     for(const [i,show] of pages.entries()){
      const {page,body,rows,rail}=show??{};
      if(show?.view!==panel.views[i]||!(show.presents>=2)||!panel.pages.includes(page)||!body)return false;
      const control=(b,slot,model,parent,ref)=>b?.index===slot&&positive(b.button)&&positive(b.text)&&b.parent===parent&&
       b.model===model&&pictured(b.recipe)&&positive(b.vertices)&&b.labelRef===ref&&typeof b.caption==='string'&&b.caption.length>0;
      if(!control(body.messages,7,'ctl_btn_pre_116',panel.panel,-1)||body.messages.caption!=='Messages'||
         !Array.isArray(body.buttons)||body.buttons.length!==(page<2?3:0))return false;
      if(page<2){
       if(![0,1,2].includes(body.sort)||!body.buttons.every((b,j)=>control(b,8+j,'ctl_btn_xch',body.panel,[6325,154,6326][j])&&
          (body.sort===j?['checkedup','checkedhilite']:['uncheckedup','hilite']).includes(b.clip)))return false;
       if(page===0&&sorts.at(-1)!==body.sort)sorts.push(body.sort);
      }else if(body.sort!==-1)return false;
      if(page===2){
       if(body.panel!==0||rows!==null||!journalEdit(panel,index,show))return false;
       continue;
      }
      if(show.notes!==null||!positive(body.panel)||body.model!=='pnl_jnl_page1'||body.parent!==panel.panel||!pictured(body.recipe)||
         !positive(rows?.scene)||rows.scene===panel.scene||!positive(rows.camera)||!positive(rows.viewport)||
         rows.step!==36||rows.top!==0||!Array.isArray(rows.items)||!positive(rail?.bar)||rail.parent!==body.panel||
         !positive(rail.up)||!positive(rail.down)||!pictured(rail.thumbPart))return false;
      if(!rows.items.length){if(rows.total!==0)return false;continue;}
      if(index!==0||page>1||rows.items.length!==1)return false;
      const item=rows.items[0];
      if(item?.index!==0||item.model!=='ctl_jnl_questbtn'||!pictured(item.recipe)||!positive(item.button)||
         item.parent!==body.panel||!positive(item.title)||!positive(item.titleVertices)||item.link!==rows.total||
         item.titlePayload!==Buffer.from('NATIVE_JOURNAL_QUEST').toString('base64'))return false;
      if(item.unread!==(stages.length!==1)||!['encouraged','checkedup','hilite','checkedhilite'].includes(item.clip))return false;
      if(item.expanded===false){
       if(page!==0||item.link!==40||item.detail!==0||item.text!==0||item.textVertices!==0||item.textPayload!==''||item.height!==0)return false;
       stages.push(0);
      }else{
       if(item.expanded!==true||!positive(item.detail)||!positive(item.text)||!positive(item.textVertices)||
          !(item.height>0)||item.link!==Math.round(60+Math.min(1536,item.height))||typeof item.textPayload!=='string')return false;
       const match=/NATIVE_JOURNAL_STAGE_([123])$/.exec(Buffer.from(item.textPayload,'base64').toString('latin1'));
       if(!match||(page===1)!==(match[1]==='3'))return false;
       stages.push(Number(match[1]));
      }
     }
     const shown=pages.map(p=>p.page).filter((p,i)=>!i||p!==pages[i-1].page);
     return exact(shown,panel.pages)&&exact(sorts,index?[0]:[0,1,2,0])&&exact(stages,index?[]:[0,1,2,3]);
    }
    function journalWheel(){
     const steps=trial.wheel;
     if(!Array.isArray(steps))return false;
     const overflow=panels[0].pagesShown.filter(p=>p.rows&&p.rows.total>p.rows.viewport);
     if(report.journalOverflow===false)return steps.length===0&&overflow.length===0;
     if(report.journalOverflow!==true||steps.length!==3||overflow.length!==1)return false;
     const [start,down,up]=steps,{rows,view}=overflow[0];
     return steps.every(s=>s?.view===view&&s.scene===rows.scene&&positive(s.present)&&Number.isFinite(s.thumb)&&Number.isFinite(s.first))&&
      start.present<down.present&&down.present<up.present&&start.top===0&&up.top===0&&down.top===Math.min(rows.step*3,rows.total-rows.viewport)&&
      down.thumb>start.thumb&&up.thumb===start.thumb&&up.first===start.first&&Math.abs(start.first-down.first-down.top)<0.6&&
      Buffer.from(rows.items[0].textPayload,'base64').toString('latin1').endsWith('Journal scroll test\n'.repeat(30)+'NATIVE_JOURNAL_STAGE_2');
    }
    report.journalBodyVerified=!!(shell&&panels.every(journalBody)&&journalWheel());
    // The window subscribes before the open callback. The close callback
    // precedes unsubscribe. A page change must not emit another pair.
    report.journalWireVerified=!!(shell&&area?.generation===trial.generation&&sends.length===4&&wire.length===8&&
     sends.every((send,i)=>{
      const open=i%2===0,operation=open?10:11,subscription=wire[2*i+(open?0:1)],gui=wire[2*i+(open?1:0)];
      return current(send)&&send.sent===true&&send.open===open&&send.lifetime===panels[i>>1].lifetime&&
       current(subscription)&&subscription.kind==='subscription'&&subscription.operation===operation&&subscription.bytes===3&&
       current(gui)&&gui.kind==='gui'&&gui.event===operation&&gui.selection===0&&gui.targetId===0x7f000000&&
       gui.valid===true&&exact(gui.position,[0,0,0]);
     }));
    // Observe the applied original-server records, not the chat responses.
    const stages=[1,2,3,0];
    report.journalQuestVerified=!!(exact(trial?.states,stages)&&trial.fixtureRequests===4&&report.fixtureRequests===4&&
     updates.some(row=>current(row)&&row.request===0&&row.operation===9&&row.loaded&&row.entries===0)&&
     stages.every((state,i)=>updates.some(row=>current(row)&&row.request===i+1&&row.loaded&&row.state===state&&
      (state===0?row.operation===7&&row.entries===0:row.operation===6&&row.entries===1&&row.completed===(state===3)&&row.priority===3))));
    if(!report.journalBodyVerified||!report.journalWireVerified||!report.journalQuestVerified||report.endpoint!=='127.0.0.1:5135'||report.publicConnections!==0||
       trial.kind!=='journal'||trial.endpoint!==report.endpoint||trial.functional_only!==true||trial.step!=='disconnected'||
       trial.success!==true||trial.legacyIdle!==true||trial.stale!==true||trial.failure||
       last?.generation!==-1||last.journal!==null||last.textures!==0||last.actors!==0||last.tiles!==0||last.faults!==0||
       report.failure||value.failure||!value.success||!value.clean_exit||!value.protocol_finish_ack||value.workers_remaining!==0||
       report.nativeExit!==0||report.forcedNativeStop){
     report.success=false;report.failure??='Isolated journal, CX controls and rows, subscription, quest or teardown incomplete';
    }
   }else if(effectFixture){
    const trial=report.alloyEffectFixture=value.alloy_live_check??null,last=trial?.final;
    report.effectWireVerified=require('./alloy/effect_receipts.cjs').fixture(trial,report.alloyEffectUpdates);
    if(!report.effectWireVerified||report.endpoint!=='127.0.0.1:5135'||report.publicConnections!==0||
       trial.kind!=='effect-fixture'||trial.endpoint!==report.endpoint||!trial.functional_only||trial.step!=='disconnected'||
       trial.fixtureRequests!==1||report.fixtureRequests!==1||!trial.legacyIdle||trial.failure||
       last?.generation!==-1||last.effectBar!==null||last.partyPanel!==null||last.textures!==0||last.actors!==0||
       last.tiles!==0||last.faults!==0||report.failure||value.failure||!value.success||!value.clean_exit||
       !value.protocol_finish_ack||value.workers_remaining!==0||report.nativeExit!==0||report.forcedNativeStop){
     report.success=false;report.failure??='Isolated effect animation, server updates or teardown incomplete';
    }
   }else if(associateTrial){
    // This is a different original module. Never accept it as a DensePerf visit.
    const trial=report.alloyAssociateCheck=value.alloy_live_check??null;
    const wire=report.associateWire,owner=trial?.owner,last=trial?.final;
    const command=wire.findIndex(row=>row.kind==='command'&&row.command===-19&&row.owner===owner);
    const receipt=wire.findIndex(row=>row.kind==='receipt'&&row.open&&row.owner===owner&&row.actorId===trial?.actor&&
     row.receiptSerial===trial?.receipt&&row.serial===trial?.serial);
    // CX asks away and back on initial admission. PageDown must issue a new selection after page zero.
    const firstPage=wire.findIndex((row,i)=>i>receipt&&row.kind==='page'&&row.page===0&&!row.self);
    const page=wire.findIndex((row,i)=>i>firstPage&&row.kind==='page'&&row.page===1&&!row.self);
    const close=wire.findIndex(row=>row.kind==='window'&&!row.open&&row.owner===owner);
    report.associateWireVerified=command>=0&&receipt>command&&firstPage>receipt&&page>firstPage&&close>page;
    // Client acceptance only queues the request. Each physical 12/9 needs its
    // own subsequent authoritative backpack coordinates before the next action.
    const drag=trial?.playerMove;
    const moves=wire.flatMap((row,i)=>row.kind==='move'?[i]:[]);
    const cell=xy=>Array.isArray(xy)&&xy.length===2&&xy.every(n=>Number.isInteger(n)&&n>=0&&n<255);
    const matches=(row,xy)=>row.x===xy[0]&&row.y===xy[1];
    const moved=(start,end,from,to)=>{
     const packet=wire[start];
     return start<end&&packet.item===drag.item&&packet.destination===trial.actor&&packet.source?.owner===trial.actor&&
      matches(packet.source,from)&&matches(packet,to)&&wire.slice(start+1,end).some(row=>
       row.kind==='backpack'&&row.item===drag.item&&row.owner===trial.actor&&matches(row,to));
    };
    report.playerMoveWireVerified=moves.length===2&&drag?.restored===true&&Number.isInteger(drag.item)&&drag.item>0&&
     cell(drag.from)&&cell(drag.to)&&(drag.from[0]!==drag.to[0]||drag.from[1]!==drag.to[1])&&
     !report.associateCommandRejected&&wire.length<64&&!wire.some(row=>row.kind==='move-result'&&(!row.success||row.alternate||row.item!==drag.item))&&
     moved(moves[0],moves[1],drag.from,drag.to)&&moved(moves[1],command,drag.to,drag.from);
    // The inventory closes before the associate's own record opens. The
    // second open is retired by loss of master, not another page request.
    const sheet=trial?.associateSheet,pages=sheet?.pages,area=report.areas?.[0];
    const requests=wire.filter(row=>row.kind==='sheet'),sends=report.alloySheetSends??[];
    const positive=n=>Number.isSafeInteger(n)&&n>0;
    const menus=sheet?.menus;
    const hit=(menu,depth,slot)=>menu?.kind==='Creature'&&menu.depth===depth&&menu.target===owner&&
     menu.item===0&&menu.context===null&&positive(menu.vertices)&&positive(menu.actionIcons)&&
     Array.isArray(menu.points)&&menu.points.some(p=>p.slot===slot&&p.disabled===false&&p.child===(depth===1));
    report.associateMenuVerified=!!(Array.isArray(menus)&&menus.length===2&&menus.every((m,i)=>
     m?.origin==='portrait'&&m.opened===true&&m.focused===true&&m.owner===sheet.actor&&m.target===owner&&
     m.actorLifetime===sheet.actorLifetime&&m.targetLifetime===sheet.targetLifetime&&positive(m.member)&&
     positive(m.scene)&&positive(m.model)&&positive(m.request)&&(!i||m.request!==menus[0].request)&&
     hit(m.root,1,7)&&hit(m.child,2,0)));
    const playerClose=wire.findIndex((row,i)=>i>close&&row.kind==='window'&&!row.open&&row.owner===trial?.actor);
    // Both selection packets must target the disclosed henchman on the
    // matching tab, with successful, lifetime-checked dispatcher completions.
    const selections=report.alloySheetSelections??[],events=report.alloySheetWire??[];
    report.associateSheetSelectionsVerified=!!(area&&Array.isArray(pages)&&pages.length===4&&
     report.associateMenuVerified&&selections.length===2&&events.length===2&&[20,45].every((definition,i)=>{
      const shown=pages[i+1],selection=shown?.selection,click=selections[i],packet=events[i];
      return selection?.definition===definition&&positive(selection.descriptionBytes)&&positive(selection.presents)&&
       selection.dragBlocked===true&&selection.nativeDenied===true&&selection.view===shown.view&&
       selection.presents===shown.presents&&positive(selection.before)&&selection.before<shown.presents&&shown.rows===[19,1][i]&&shown.icons===shown.rows&&
       Array.isArray(shown.definitions)&&shown.definitions.length===shown.rows&&shown.definitions[0]===definition&&
       new Set(shown.definitions).size===shown.rows&&[click,packet].every(row=>row.connection===area.connection&&
        row.generation===area.generation&&row.areaId===area.id&&row.owner===sheet.actor&&row.subject===owner&&
        row.definition===definition)&&click.actorId===sheet.actor&&click.panel===['skill','feat'][i]&&
       click.sent===true&&click.open===true&&click.actorLifetime===sheet.actorLifetime&&
       click.subjectLifetime===sheet.targetLifetime&&packet.event===i+3&&packet.page===i+1&&packet.valid===true&&
       packet.position.length===3&&packet.position.every(n=>n===0);
     }));
    report.associateSheetVerified=!!(sheet&&sheet.actor===trial.actor&&sheet.target===owner&&
     positive(sheet.actorLifetime)&&positive(sheet.targetLifetime)&&area?.generation===trial.generation&&
     playerClose>close&&wire.indexOf(requests[0])>playerClose&&requests.length===5&&sends.length===5&&
     !wire.some(row=>row.kind==='shortcut')&&[0,1,2,-1,0].every((page,i)=>{
      const sent=sends[i],packet=requests[i];
      return packet.page===page&&packet.subject===owner&&sent.sent===true&&sent.page===page&&sent.open===(page!==-1)&&
       sent.actorId===sheet.actor&&sent.owner===sheet.actor&&sent.subject===owner&&
       sent.actorLifetime===sheet.actorLifetime&&sent.subjectLifetime===sheet.targetLifetime&&
       sent.connection===area.connection&&sent.areaId===area.id&&sent.generation===area.generation;
     })&&report.associateSheetSelectionsVerified&&[0,1,2,0].every((page,i)=>{
      const shown=pages[i];
      return shown?.owner===sheet.actor&&shown.subject===owner&&shown.page===page&&shown.level===false&&
       Number.isSafeInteger(shown.view)&&shown.view>=0&&(!i||shown.view>pages[i-1].view)&&
       positive(shown.panel)&&positive(shown.scene)&&positive(shown.presents)&&
       typeof shown.caption==='string'&&shown.caption.includes('Native Speaker')&&
       (i===3||shown.panel===pages[0].panel&&shown.scene===pages[0].scene)&&
       (page!==0||shown.rows===0&&shown.icons===6&&Array.isArray(shown.scores)&&shown.scores.length===6&&
        shown.scores.every((score,k)=>score===[12,12,12,10,10,10][k]));
     })&&pages[3].panel!==pages[2].panel&&pages[3].scene!==pages[2].scene&&
     sheet.closed===true&&sheet.retired===true&&sheet.protected===true&&sheet.stale===true&&
     trial.legacyIdle===true&&last?.characterSheet===null);
    const complete=report.associateWireVerified&&report.playerMoveWireVerified&&report.associateSheetVerified&&
     report.endpoint==='127.0.0.1:5135'&&report.publicConnections===0&&
     trial?.kind==='associate-inventory'&&trial.functional_only===true&&trial.step==='disconnected'&&trial.success===true&&
     trial.endpoint===report.endpoint&&Number.isSafeInteger(trial.actor)&&trial.actor!==owner&&trial.generation>=0&&
     trial.receipt>0&&trial.serial>0&&trial.view>0&&trial.view!==trial.playerView&&trial.readOnly===true&&
     trial.sword>0&&trial.sling>0&&trial.bullets>0&&trial.secondPage===1&&trial.fixtureRequests===2&&report.fixtureRequests===2&&
     trial.legacyIdle===true&&trial.closed===true&&trial.removed===true&&trial.playerPreserved===true&&
     last?.generation===-1&&last.faults===0&&last.inventory===null&&last.textures===0&&last.actors===0&&last.tiles===0;
    if(!complete||report.failure||value.failure||value.success!==true||value.clean_exit!==true||
       value.protocol_finish_ack!==true||value.workers_remaining!==0||report.nativeExit!==0||report.forcedNativeStop){
     report.success=false;report.failure??='Isolated associate inventory, record, wire or release check incomplete';
    }
   }else{
   report.alloyLiveCheck=value.alloy_live_check??null;
   const check=report.alloyLiveCheck,visits=check?.visits,last=check?.final;
   // Only an explicitly functional trial may omit measurements. Never infer the
   // trial type from a missing timer or a partially populated phase report.
   const functionalOnly=process.env.NWNANALOG_ALLOY_FUNCTIONAL_CHECK==='1';
   const timingFields=['wall_ms','window_ms','draw_ms','publication_ms','window_totals','profile','crowd'];
   const noMeasurements=row=>timingFields.every(key=>!Object.hasOwn(row,key));
   const trialMode=row=>functionalOnly
    ? row?.functional_only===true&&noMeasurements(row)&&!Object.hasOwn(row,'timing')
    : row?.functional_only===undefined||row.functional_only===false;
   const nativeMode=visit=>functionalOnly?visit?.timing===null&&noMeasurements(visit):visit?.timing!==null;
   // Each camera pass runs for at least 120 frames. The next visit starts
   // after the last world's retirement, even when its generation is reused.
   const requestedShadows=Number(arg('native-shadow-lights')??1);
   const lighting=visit=>{
    const s=visit.shadows,n=s?.requested,l=visit.lighting;
    return l?.latched===true&&l.ambient===true&&l.diffuse===true&&l.sun===true&&l.sunShadows===true&&
     s?.cascades===4&&Number.isSafeInteger(s.sunViews)&&s.sunViews>0&&s.sunFrames===visit.frames&&
     [l.ambientR,l.diffuseR,l.directionZ,l.radius,l.inverse,l.factor,l.dayDim].every(x=>Number.isFinite(x)&&x>0)&&
     visit.fogVerified===true&&l.fog===true&&l.followsPlayer===true&&visit.environmentVerified===true&&
     Number.isSafeInteger(l.areaFlags)&&l.areaFlags>=-2147483648&&l.areaFlags<=2147483647&&
     [l.windX,l.windY,l.windZ].every(Number.isFinite)&&[visit.startWorldMs,l.timeOfDay].every(t=>Number.isSafeInteger(t)&&t>=0)&&
     visit.startWorldMs!==l.timeOfDay&&
     [l.fogStart,l.fogEnd,l.fogAmount,l.fogR,l.fogG,l.fogB,l.near,l.far].every(Number.isFinite)&&
     l.fogStart<l.fogEnd&&l.near>0&&l.near<l.fogEnd&&l.fogEnd<=l.far&&
     l.dayDim<1&&Number.isInteger(n)&&n>=0&&n<=4&&n===requestedShadows&&visit.shadowMin===n&&
     Number.isSafeInteger(visit.shadowSamples)&&visit.shadowSamples>=120&&visit.cameraChecks===visit.shadowSamples&&
     visit.cameraFramesAtBudget===(n>0?visit.cameraChecks:0)&&
     [l.eyeX,l.eyeY,l.eyeZ,l.rotX,l.rotY,l.rotZ,l.rotW,l.verticalFov].every(Number.isFinite)&&
     Math.abs(Math.hypot(l.rotX,l.rotY,l.rotZ,l.rotW)-1)<0.001&&l.verticalFov>0&&l.verticalFov<180&&
     s.currentBound===n&&Number.isSafeInteger(s.departing)&&s.departing>=0&&Number.isSafeInteger(s.fadeReserve)&&
     s.departing<=s.fadeReserve&&s.boundMaps===n+s.departing&&visit.shadowLights===s.boundMaps&&
     visit.placeableLights===48&&visit.localLights===49&&visit.localOwners?.placed===48&&visit.localOwners.invalid===0&&
     Array.isArray(visit.localOwners.player)&&visit.localOwners.player.length===1&&
     visit.localOwners.player[0]?.program===302&&visit.localOwners.player[0].model==='fx_light_clr'&&
     (n===0?(visit.shadowLights===0&&s.boundMaps===0):
       (s.gatherActive===true&&s.staged>0&&s.areaViews>0&&s.areaDispatches>0&&s.areaDrawCalls>0));
   };
   const particles=p=>p&&['emitters','visible','liveEmitters','particles','gpuParticles','gpuGroups','additive','blended']
    .every(k=>Number.isSafeInteger(p[k])&&p[k]>0)&&p.emitters>=240&&p.gpuGroups>=2&&
    p.additive+p.blended===p.gpuParticles&&p.gpuParticles===p.particles&&p.missingTextures===0&&p.lostBirths===0;
   const mapped=visit=>{
    const m=visit.map;
    return m?.success===true&&m.marker===true&&Array.isArray(m.scope)&&m.scope.length===3&&
     [visit.controlled?.id,m.view,m.prior_view,m.tiles,m.explored,m.presents].every(Number.isSafeInteger)&&
     m.view>m.prior_view&&m.view>=0&&m.tiles===m.explored&&m.tiles>0&&m.tiles<=100&&m.presents>=2&&
     m.scope[0]===visit.generation&&m.scope[1]===visit.area_id&&m.scope[2]===visit.controlled.id;
   };
   const grassRendered=(g,tiles)=>g?.active===true&&g.enrolled===tiles&&g.materials===1&&g.ready===g.materials&&
    g.casters===true&&g.castLive===true&&Number.isSafeInteger(g.cascadeMask)&&g.cascadeMask>0&&g.cascadeMask<=15&&
    Number.isSafeInteger(g.sampledMask)&&g.sampledMask>0&&g.sampledMask<=15&&(g.sampledMask&g.cascadeMask)!==0&&
    Number.isSafeInteger(g.reuseFrames)&&g.reuseFrames>=0&&
    g.refused===0&&g.overflow===0&&g.capped===false&&
    [g.drawn,g.faces,g.resident,g.patches].every(n=>Number.isSafeInteger(n)&&n>0)&&
    Number.isFinite(g.scale)&&g.scale>0&&Number.isFinite(g.gain)&&g.gain>0&&
    (g.mode===2?g.procedural===true&&g.classified===g.materials&&g.kinds===15&&g.near>0&&g.ground===true:
     g.mode===1&&g.procedural===false&&g.cards>0&&g.near===0&&g.far===0);
   const switchedGrass=visit=>{
    const seq=visit?.grassChanges;
    if(!Array.isArray(seq)||seq.length!==4||!visit.grass)return false;
    const [fast,half,off,restored]=seq;
    return [fast,half,restored].every(g=>grassRendered(g,visit.tiles))&&fast.mode===1&&fast.scale===1&&
     half.mode===2&&half.scale===0.5&&half.gain===1&&off?.mode===0&&off.active===false&&off.patches===0&&
     off.casters===false&&off.ground===false&&off.cascadeMask===0&&off.sampledMask===0&&restored.mode===visit.grass.mode&&
     restored.scale===visit.grass.scale&&restored.gain===visit.grass.gain;
   };
   // castLive is CX's once-per-device log flag and survives area changes.
   const grassReleased=g=>g?.active===false&&g.casters===false&&g.ground===false&&g.pending===false&&g.cascadeMask===0&&g.sampledMask===0&&g.reuseFrames===0&&
    [g.materials,g.held,g.ready,g.classified,g.enrolled,g.faces,g.patches,g.resident,g.drawn,g.cards,g.near,g.far].every(n=>n===0);
   const rendered=(visit,index)=>visit?.faults===0&&nativeMode(visit)&&visit.skipped===0&&visit.retired===index&&particles(visit.particles)&&mapped(visit)&&
    grassRendered(visit.grass,visit.tiles)&&Number.isSafeInteger(visit.grassRefreshWait)&&
    visit.grassRefreshWait>=0&&visit.grassRefreshWait<=3&&visit.grass.reuseFrames>=visit.grassRefreshWait&&
    ['connection','generation','area_id','tiles','width','height','draws','frames','props','propParts','actors','pieces','actorParts','plt'].every(k=>Number.isSafeInteger(visit[k])&&visit[k]>0)&&
    visit.entryPresented===true&&visit.surfaceVisible===true&&visit.surfaceAligned===true&&
    visit.poseArmed===true&&visit.poseOwners===visit.pieces&&
    visit.tiles===100&&visit.props===80&&visit.renderWidth===visit.width&&visit.renderHeight===visit.height&&lighting(visit)&&
    visit.player===true&&visit.playingActors>0&&visit.controlled?.pieces>0&&visit.actorVerified===true&&
    Number.isFinite(visit.controlled.scale)&&visit.controlled.scale>0&&visit.controlled.opacity>0&&visit.controlled.opacity<=1&&
    Number.isFinite(visit.controlled.opacity)&&visit.controlled.hitAlpha===visit.controlled.opacity&&visit.actors===visit.publishedActors&&visit.actors>1&&visit.pieces>=visit.actors&&
    visit.actorParts>=visit.actors&&visit.plt>0&&visit.published===visit.props&&visit.frames>=120&&visit.presents===visit.frames&&Number.isFinite(visit.camera_degrees)&&
    visit.camera_degrees>=0.025*180/Math.PI&&visit.camera_degrees<=180;
   // An optional display trial needs all five transitions. The normal
   // launcher is independent of monitor count, identity and coordinates.
   const displayComplete=visit=>{
    if(process.env.NWNANALOG_ALLOY_DISPLAY_CHECK!=='1')return true;
    const start=visit?.windowStart,rows=visit?.windowChanges;
    if(!start||!Array.isArray(rows)||rows.length!==5)return false;
    const [move,max,full,hidden,restore]=rows;
    const visible=(row,stage)=>row?.stage===stage&&row.aligned===true&&row.visible===true&&row.faults===0&&
     Number.isSafeInteger(row.partyScene)&&row.partyScene>0&&Number.isSafeInteger(row.partyCamera)&&row.partyCamera>0&&
     row.mapHit==='pb_but_map'&&
     [row.screen,row.x,row.y,row.width,row.height,row.presents,row.stable].every(Number.isSafeInteger)&&
     row.screen>=0&&row.width>0&&row.height>0&&row.stable>=24&&row.presents>=row.stable&&row.shadows===requestedShadows;
    return visible(move,'move')&&visible(max,'maximize')&&visible(full,'fullscreen')&&visible(restore,'restore')&&
     (move.x!==start.x||move.y!==start.y)&&move.screen===max.screen&&max.screen===full.screen&&
     (max.width!==start.width||max.height!==start.height)&&hidden?.stage==='minimize'&&hidden.visible===false&&
     hidden.presents===0&&Number.isSafeInteger(hidden.stable)&&hidden.stable>=6&&hidden.mapHit===false&&
     ['partyScene','partyCamera'].every(key=>hidden[key]===full[key]&&restore[key]===full[key])&&
     ['screen','x','y','width','height'].every(key=>restore[key]===start[key]);
   };
   const movement=visits?.[0]?.walk;
   const walked=movement?.ground_hit===true&&Number.isSafeInteger(movement.presents)&&movement.presents>=2&&
    (functionalOnly?movement.walk_sun_frames:movement.sun_frames)===movement.presents&&movement.lit_frames===(requestedShadows>0?movement.presents:0)&&
    [movement.server_distance,movement.client_distance].every(d=>Number.isFinite(d)&&d>0.2&&d<2)&&
    Math.abs(movement.server_distance-movement.client_distance)<=0.05&&Number.isFinite(movement.alloy_distance)&&
    Math.abs(movement.server_distance-movement.alloy_distance)<=0.05&&Number.isSafeInteger(movement.joint_poses)&&
    movement.joint_poses>=2&&Array.isArray(movement.clips)&&movement.clips.some(c=>typeof c==='string'&&c.length>0);
   const first=visits?.[0],interaction=first?.interaction,travel=first?.travel;
   if(report.levelClassTrial){
    const e=report.levelClassTrial,owners=levelSchoolTrial?[first,check?.school_visit]:levelSubmitTrial?[first,visits?.[1]]:[first];
    const active=levelSchoolTrial?check?.school_visit:first,level=active?.levelClass;
    const attributes=level?.attributes,skills=level?.skills,feats=level?.feats,spells=level?.spells,domains=level?.domains,school=level?.school,associate=level?.associate;
    const summary=level?.summary,throughSummary=run.includes('-attributes-skills-summary-');
    const throughAssociate=throughSummary||run.includes('-attributes-skills-associate-');
    const shownChild=(parent,child,role)=>child?.view>parent.view&&child.role===role&&child.presents>0&&
      child.covered===true&&child.stale===true;
    report.levelClassVerified=!!(functionalOnly&&level?.success===true&&level.staleRejected===true&&
     (!levelStockTrial||e.stock===true&&(!run.includes('-feats-')||feats?.groupAvailable===true&&feats.emptyGroup===false&&feats.featLayer==='key'))&&
     (!levelSchoolTrial||active.retired===3&&active.tiles===100&&active.props===80&&active.faults===0&&active.skipped===0&&
      nativeMode(active)&&active.connection>visits[1].connection&&active.controlled?.id===level.actor&&
      active.partyPanel?.owner===level.actor&&active.partyPanel.presents>=2&&
      Object.hasOwn(active.partyPanel.buttons,'ctl_btn_pb_lvlup')&&level.hits?.ctl_btn_pb_lvlup===25&&
      level.centerLevel===true&&level.centerPortrait===false&&
      e.schoolFixture?.originalInputUnchanged&&e.schoolFixture.originalSha256===report.sourceSha256[levelSchoolFile]&&
      e.schoolFixture.onlyFieldChanged==='Experience'&&e.schoolFixture.installedFile==='fighter.bic'&&
      level.sourceClass===4&&level.sourceLevel===15&&level.recommended===4&&level.chosen===10&&skills?.success===true&&school?.success===true&&
      school.classLevel===1&&school.repeatStable===true&&attributes?.recommended===3&&
      school.normal===0&&school.bonus===0&&school.skillsStale===true&&school.staleRejected===true&&
      school.view>skills.view&&school.titleBytes>0&&school.presents>0&&school.helpBytes>0&&school.baselineProtected===true&&
      [school.first,school.second].every(i=>Number.isInteger(i)&&i>=0&&i<=8)&&school.first!==school.second&&
      school.generalBytes>0&&school.canRecommend===true&&school.recommendedBytes>0&&
      Number.isInteger(school.recommended)&&school.recommended>=0&&school.recommended<=8&&
      school.picks?.length===4&&[16+school.first,16+school.first,16+school.second,2].every((id,i)=>school.picks[i]===id))&&
     (!run.includes('-domains-')||skills?.success===true&&level.chosen===2&&level.recommended===10&&
      domains?.success===true&&domains.normal===0&&domains.bonus===0&&domains.skillsStale===true&&domains.staleRejected===true&&
      domains.view>skills.view&&domains.titleBytes>0&&domains.presents>0&&domains.rows>2&&domains.helpBytes>0&&
      Number.isInteger(domains.first)&&Number.isInteger(domains.second)&&domains.first!==domains.second&&
      domains.fullBlocked===true&&domains.removed===true&&domains.baselineProtected===true&&
      (domains.canRecommend===false||domains.canRecommend===true&&domains.recommended?.length===2&&
       domains.recommended[0]!==domains.recommended[1]))&&
     (!throughSummary||associate?.accepted===true&&summary?.success===true&&summary.role===36&&
      summary.view>associate.info.view&&summary.presents>0&&summary.titleRef===6373&&summary.titleBytes>0&&
      summary.inputBytes>0&&summary.text>0&&summary.list>0&&
      summary.associateStale===true&&summary.staleRejected===true&&summary.modal===true&&
      summary.lines>0&&summary.vertices>0&&summary.baselineProtected===true&&summary.submitted===false&&
      Number.isInteger(summary.hitDie)&&summary.hitDie>=1&&summary.hitDie<=255&&summary.covered===true&&
      summary.familiar===associate.id&&summary.serverAcknowledged===false&&
      summary.viewport>0&&summary.total>0&&summary.returnedTop===0&&
      (summary.scrollable===false&&summary.total<=summary.viewport||summary.scrollable===true&&summary.top>0))&&
     (!throughAssociate||level.sourceClass===10&&level.sourceLevel===15&&attributes?.recommended===3&&
      spells?.accepted===true&&spells.spent===2&&spells.added?.length===2&&spells.added[0]!==spells.added[1]&&
      associate?.success===true&&associate.spellsStale===true&&associate.classLevel===16&&
      associate.view>spells.view&&associate.staleRejected===true&&associate.presents>0&&associate.titleBytes>0&&
      Number.isInteger(associate.id)&&associate.id>=0&&Number.isInteger(associate.index)&&
      associate.index>=0&&associate.index<associate.rows&&associate.templateResource?.length>0&&
      associate.initialSerial<associate.previewSerial&&associate.previewSerial<associate.returnedSerial&&
      associate.recordVertices>0&&associate.nameEdited===true&&associate.baselineProtected===true&&
      associate.tabs?.join(',')==='17,18,19,16'&&associate.pageCounts?.length===3&&
      associate.pageCounts[0]>0&&associate.descriptions?.length>0&&associate.descriptions.every(n=>n>0)&&
      shownChild(associate,associate.info,32)&&associate.info.inputBytes>0&&associate.info.vertices>0&&
      associate.info.returnedView===associate.view)&&
     (!(run.includes('-spells-')||throughAssociate)||skills?.success===true&&level.chosen===10&&level.recommended===level.chosen&&
      spells?.success===true&&spells.normal===0&&spells.bonus===0&&spells.skillsStale===true&&spells.staleRejected===true&&
      spells.view>skills.view&&spells.titleBytes>0&&spells.presents>0&&spells.available>0&&spells.known===0&&
      Number.isInteger(spells.level)&&spells.level>=0&&spells.level<10&&Number.isInteger(spells.id)&&spells.id>=0&&
      spells.remaining>0&&spells.afterGrant===spells.remaining-1&&spells.afterRemove===spells.remaining&&
      spells.baselineCount>0&&spells.baselineProtected===true&&spells.granted===true&&spells.removed===true&&
      shownChild(spells,spells.info,26)&&spells.info.inputBytes>0&&spells.info.vertices>0&&spells.info.returnedView===spells.view)&&
     (!run.includes('-feats-')||skills?.success===true&&level.chosen===4&&feats?.success===true&&
      feats.view>skills.view&&feats.skillsStale===true&&feats.staleRejected===true&&
      feats.presents>0&&feats.titleBytes>0&&feats.bonus>0&&feats.available>0&&feats.known>0&&
      Number.isInteger(feats.id)&&feats.id>=0&&feats.granted===true&&feats.removed===true&&feats.baselineProtected===true&&
      shownChild(feats,feats.info,26)&&feats.info.inputBytes>0&&feats.info.vertices>0&&
      (feats.groupAvailable===false||feats.groupAvailable===true&&shownChild(feats,feats.group,27)&&
       feats.group.view>feats.info.view&&feats.group.count>0&&feats.group.lines===feats.group.count&&
       (feats.emptyGroup?feats.blankRows?.length===feats.group.count&&feats.group.cancelled===true&&
        feats.group.inputBytes===0&&feats.group.vertices===0&&!feats.group.clipped:
        feats.group.clipped&&feats.group.inputBytes>0&&feats.group.vertices>0&&feats.group.selected>=0&&feats.group.selected<feats.group.count)))&&
     (!run.includes('-skills-')||attributes?.success===true&&skills?.success===true&&
      skills.view>attributes.view&&skills.attributesStale===true&&skills.staleRejected===true&&
      skills.titleBytes>0&&skills.title?.context===skills.title?.prefixed&&
      skills.title?.expected===skills.titleBytes&&skills.rows>0&&skills.helpBytes>0&&skills.cost>0&&skills.baselineProtected===true&&
      skills.spentRank===skills.baseRank+1&&skills.refundedRank===skills.baseRank&&
      skills.spentPoints+skills.cost===skills.beforePoints&&skills.refundedPoints===skills.beforePoints&&
      (!skills.canRecommend||skills.recommendedPoints+skills.recommendedSpent===skills.beforePoints))&&
     level.actor===(levelSchoolTrial?active.partyPanel?.owner:first.partyInput?.owner)&&level.rows>0&&level.refused!==level.eligible&&report.publicConnections===0&&
     (!run.includes('-attributes-')||attributes?.success===true&&attributes.classStale===true&&
      attributes.duplicateBlocked===true&&attributes.wrongRefundBlocked===true&&attributes.staleRejected===true&&
      attributes.help===true&&attributes.helpBytes>0&&attributes.presents>0&&attributes.view>level.view&&
      Number.isInteger(attributes.ability)&&attributes.ability>=0&&attributes.ability<6&&
      (attributes.canRecommend===false||Number.isInteger(attributes.recommended)&&attributes.recommended>=0&&attributes.recommended<6)&&
      attributes.allocated===attributes.before+1&&attributes.refunded===attributes.before)&&
     report.endpoint==='127.0.0.1:5135'&&e.uploads.length===2+Number(levelSchoolTrial)&&e.uploads.every((c,i)=>c===(i===2?active:visits?.[i])?.connection)&&
     e.fixture?.originalInputUnchanged&&e.fixture.originalSha256===report.sourceSha256[levelClassFile]&&
     e.begins===owners.length&&e.submits===Number(levelSubmitTrial)&&e.exports===0&&!report.nativeExportRequests&&
     e.operations.length===2*owners.length&&
     owners.every((owner,i)=>{
      const begin=e.operations[2*i],last=e.operations[2*i+1],proof=owner?.levelClass;
      if(!proof?.success||!proof.staleRejected||proof.actor!==owner.controlled.id||
         begin.operation!=='begin'||begin.connection!==owner.connection||begin.generation!==owner.generation||
         begin.connection!==last.connection||begin.generation!==last.generation||
         begin.token!==proof.token||begin.token!==last.token||!(begin.token>0))return false;
      if(!levelSubmitTrial||i===0)return last.operation==='cancel'&&last.sent===true&&proof.cancelled===true;
      const sent=proof.submit,review=proof.summary;
      return last.operation==='submit'&&last.accepted===true&&owner.connection>first.connection&&
       proof.cancelled===false&&proof.sourceLevel===15&&proof.sourceClass===10&&proof.chosen===10&&
       proof.associate?.accepted===true&&review?.success===true&&review.submitted===true&&review.modal===true&&
       review.serverAcknowledged===false&&review.staleRejected===true&&review.role===36&&review.vertices>0&&
       sent?.classId===10&&sent.before===15&&sent.after===16&&sent.proposalReady===true&&sent.clicked===true&&
       sent.pending===true&&sent.advanced===true&&sent.replyRetired===true&&sent.editorClosed===true;
     }));
    if(!report.levelClassVerified)report.failure??='Incomplete isolated Level Up transaction proof';
   }
   const npc=first?.actor_pick;
   const pickedActor=npc?.same_owner===true&&Number.isSafeInteger(npc.id)&&npc.id>0&&
    Number.isFinite(npc.distance)&&npc.distance>=0.1&&Number.isFinite(npc.leg)&&npc.leg>=0&&npc.leg<=0.55&&
    Number.isFinite(npc.torso)&&npc.torso>=0.8&&npc.torso<=1.65;
   const examined=interaction?.resident===true&&Number.isSafeInteger(interaction.picked)&&interaction.picked>0&&
    interaction.picked===interaction.examined;
   const highlights=first?.highlights,hover=highlights?.hover,tab=highlights?.tab;
   const glowWorlds=[first,travel,visits?.[1]],start=highlights?.axisFirst,changed=highlights?.axisChanged;
   const nativeGlow=glowWorlds.every(v=>Number.isSafeInteger(v?.worldScene)&&v.worldScene>0&&
    v.glow?.scene===v.worldScene&&(!functionalOnly||v.glow.rejectedOwners===2))&&
    new Set(glowWorlds.map(v=>v.worldScene)).size===3;
   const highlighted=nativeGlow&&highlights?.detached===true&&highlights.scene===first.worldScene&&
    highlights.cleared===true&&highlights.picked===interaction?.picked&&
    [hover,tab].every(g=>g?.scene===first.worldScene&&g.texture==='fxpa_dot02')&&
    [start,changed].every(g=>Number.isFinite(g?.axis)&&g.axis>0&&g.quads===hover.quads&&Number.isSafeInteger(g.present))&&
    changed.present>start.present&&changed.axis!==start.axis&&
    hover?.roots===1&&hover.resident===true&&Number.isSafeInteger(hover.quads)&&hover.quads>0&&
    tab?.resident===true&&Number.isSafeInteger(tab.roots)&&tab.roots>=2&&Number.isSafeInteger(tab.quads)&&tab.quads>=2;
   const pick=first?.trigger_pick,exit=report.alloyTriggerSends?.[0];
   report.alloyAreaCheck=require('./alloy/session_link.cjs').checkAreaVisits(report,value);
   if(traceHudTravel)report.alloyBackpackCheck=require('./alloy/session_link.cjs').checkBackpackVisits(report,value);
   const traveled=report.alloyAreaCheck.complete&&Number.isSafeInteger(first?.trigger)&&first.trigger>0&&pick?.id===first.trigger&&
    report.alloyTriggerSends?.length===1&&exit?.sent===true&&exit.targetId===pick.id&&
    exit.connection===first.connection&&exit.areaId===first.area_id&&exit.generation===first.generation&&
    Number.isInteger(exit.sequence)&&exit.sequence>=0&&exit.sequence<=255&&
    Array.isArray(exit.position)&&exit.position.length===3&&Array.isArray(pick.destination)&&pick.destination.length===3&&
    exit.position.every((x,i)=>Number.isFinite(x)&&x===pick.destination[i])&&rendered(travel,1)&&
    travel.connection===first.connection&&travel.generation>first.generation&&travel.area_id!==first.area_id;
   const phaseComplete=phase=>{
    const n=phase?.window_presents;
    if(!(trialMode(phase)&&Number.isSafeInteger(n)&&Number.isSafeInteger(phase.frames)&&phase.frames>=2&&n>=phase.frames&&
     phase.player_frames===n&&Number.isFinite(phase.max_position_error)&&phase.max_position_error>=0&&phase.max_position_error<=0.001&&
     Number.isFinite(phase.max_facing_error_deg)&&phase.max_facing_error_deg>=0&&phase.max_facing_error_deg<=0.05&&
     phase.grass_frames===n&&Number.isSafeInteger(phase.end_particles)&&phase.end_particles>0&&
     phase.shadow_min===requestedShadows&&phase.point_frames===(requestedShadows>0?n:0)&&
     Number.isSafeInteger(phase.instances_min)&&Number.isSafeInteger(phase.instances_max)&&
     phase.instances_min>0&&phase.instances_max>=phase.instances_min))return false;
    if(functionalOnly)return phase.sun_frames===n;
    return phase.window_totals?.gpu_frames===n&&Number.isFinite(phase.window_ms)&&phase.window_ms>0&&
     ['wall_ms','draw_ms','publication_ms'].every(field=>['mean','p95','p99'].every(k=>{
      const x=phase[field]?.[k];return Number.isFinite(x)&&x>0;
     })&&phase[field].p95<=phase[field].p99);
   };
   const swept=phase=>phase?.peak_degrees>1&&phase.end_degrees>=0&&phase.end_degrees<phase.peak_degrees*0.5;
   const phasesComplete=trialMode(check)&&(!functionalOnly||nativeMode(last))&&
    ['idle','walk','orbit','busy'].every(k=>phaseComplete(first?.[k]))&&
    first.idle.frames===120&&first.orbit.frames===120&&swept(first.orbit)&&swept(first.busy)&&
    first.busy.frames>=15&&[first.busy.server_distance,first.busy.display_distance].every(d=>d>=2.75&&d<3.5);
   const data=value.data_retirement;
   const released=data?.pending===0&&data.waiting_frames===0&&data.submitted===data.completed&&
    [data.submitted,data.deferred,data.worker_payloads,data.shutdown_payloads,data.min_release_frames]
     .every(n=>Number.isSafeInteger(n)&&n>=0)&&data.submitted>0&&data.worker_payloads>0&&
    data.min_release_frames>=2&&data.deferred===data.worker_payloads+data.shutdown_payloads;
   const target=first?.spell_preview,replacement=target?.replacement,off=target?.disabled;
   const targetFields=['type','shape','spell','feat','flags','origin','sizeX','sizeY','range','r','g','b','a'];
   const noTarget=p=>p?.active===false&&[...targetFields,'x','y','z'].every(k=>p[k]===0);
   const previewed=target?.cleared===true&&Number.isSafeInteger(first.worldCamera)&&first.worldCamera>0&&
    [target,replacement,off].every(p=>p?.uploaded===true&&p.camera===first.worldCamera&&p.scene===first.worldScene&&
     Number.isSafeInteger(p.presents)&&p.presents>0)&&target.presents<replacement.presents&&replacement.presents<off.presents&&
    [target,replacement].every(p=>p.active===true&&p.type===2&&Number.isSafeInteger(p.spell)&&p.spell>=0&&
     [1,2,3,4].includes(p.shape)&&[...targetFields,'x','y','z'].every(k=>Number.isFinite(p[k]))&&p.sizeX>0&&p.a>0)&&
    targetFields.every(k=>target[k]===replacement[k])&&
    Math.hypot(target.x-replacement.x,target.y-replacement.y,target.z-replacement.z)>=0.25&&noTarget(off)&&
    last?.worldCamera===0&&noTarget(last.targetPreview)&&last.targetPreview.camera===0&&last.targetPreview.scene===0&&
    last.targetPreview.uploaded===false;
   const itemCheck=process.env.NWNANALOG_ALLOY_ITEM_CHECK==='1',itemVisit=check?.item_visit,cleric=itemVisit?.cleric;
   const itemComplete=itemCheck?functionalOnly&&itemVisit?.retired===3&&itemVisit.faults===0&&nativeMode(itemVisit)&&
    Number.isSafeInteger(itemVisit.connection)&&itemVisit.connection>visits?.[1]?.connection&&
    Number.isSafeInteger(itemVisit.generation)&&itemVisit.generation>0&&itemVisit.epoch===itemVisit.generation&&
    itemVisit.area_id===first.area_id&&itemVisit.skipped===0&&itemVisit.tiles===100&&
    !visits?.some(v=>v.connection===itemVisit.connection)&&cleric?.active===true&&cleric.items>=4&&cleric.spellRows>0&&
    cleric.hits?.length===12&&Array.isArray(cleric.buttons)&&cleric.buttons.some(b=>b.index===4&&b.item>0&&b.second>0&&b.icon==='')&&
    ['is_resurrec','is_flmstrike'].every((name,i)=>cleric.buttons.some(b=>b.index===5+i&&b.item>0&&b.second===0&&
     b.param===0xff0000&&b.icon===name&&b.recorded===true)):itemVisit===undefined;
   const chatComplete=!chatTrial||[first,first?.travel,visits?.[1]].every(v=>{
    const c=v?.chatInput;
    return c?.cancelled===true&&c.godotArt===false&&c.quickbarBlocked&&c.quickbarRestored&&c.sent===0&&
     c.staleRejected&&c.unsupportedKey&&c.completion?.[0]>0&&c.completion[1]>0&&c.completion[2]>1&&c.focusEvents===2&&c.length===1&&c.textCommands>0&&c.skinCommands>0&&c.delivered>0&&c.lines>=c.delivered;
   })&&first.chatInput.channelLabels===63&&first.chatInput.settingsCancelled&&first.chatInput.travelTyping&&first.travel.chatInput.travelReleased&&first.chatInput.view===first.travel.chatInput.view&&first.chatInput.view!==visits[1].chatInput.view&&
    (!selfTellCheck||report.selfTell?.echoes>0&&visits[1].chatInput.tell?.sent===1&&visits[1].chatInput.tell?.lines>0&&visits[1].chatInput.tell.portraits>0);
   const rejoined=visits?.[1],queue=rejoined?.actionQueueCheck,sends=report.alloyActionQueueSends;
   const queueComplete=process.env.NWNANALOG_ALLOY_ACTION_QUEUE_CHECK!=='1'||(
    functionalOnly&&queue?.success===true&&queue.pending===true&&queue.withdrawn===true&&queue.staleRejected===true&&queue.picked===0&&
    queue.type===0&&queue.remaining>1&&queue.owner===rejoined.controlled.id&&sends?.length===1&&sends[0].sent===true&&
    sends[0].connection===rejoined.connection&&sends[0].generation===rejoined.generation&&sends[0].areaId===rejoined.area_id&&
    sends[0].actorId===queue.owner&&sends[0].clientKnownLifetime===queue.lifetime&&sends[0].widgetSerial===queue.serial&&
    sends[0].actionId===queue.type&&sends[0].groupId===queue.group&&sends[0].requestId===queue.request);
   const lights=queue?.lights;
   const lightsComplete=process.env.NWNANALOG_ALLOY_QUEUED_LIGHT_CHECK!=='1'||(
    process.env.NWNANALOG_ALLOY_ACTION_QUEUE_CHECK==='1'&&lights?.success===true&&lights.before-lights.after===2&&
    lights.first<lights.both&&lights.both<lights.promoted&&lights.icons?.length===2&&
    lights.icons.every(icon=>icon.toLowerCase()==='is_light')&&lights.states?.length===4&&
    lights.states.every((rows,i)=>rows.length===[1,2,1,0][i]&&rows.every(row=>row.type===4&&row.spell===100&&
     !row.special&&row.target===queue.owner))&&lights.states[1][0].group!==lights.states[1][1].group&&
    lights.states[1][0].widgetSerial===lights.states[0][0].widgetSerial&&lights.states[1][1].widgetSerial===lights.states[2][0].widgetSerial);
   const effect=rejoined?.effectBarCheck,clicks=report.alloyEffectSends;
   const effectComplete=process.env.NWNANALOG_ALLOY_EFFECT_CHECK!=='1'||(
    functionalOnly&&effect?.success===true&&effect.owner===rejoined.controlled.id&&effect.generation===rejoined.epoch&&
    effect.spell===78&&effect.usesBefore-effect.usesAfter===1&&effect.id===25&&Number.isSafeInteger(effect.serial)&&effect.serial>=0&&
    effect.icon?.toLowerCase()==='ief_haste'&&effect.presents>0&&effect.tooltip?.success===true&&effect.clicked===true&&
    effect.slot>=0&&effect.picked===effect.slot&&clicks?.length===1&&clicks[0].sent===true&&clicks[0].actorId===effect.owner&&
    clicks[0].effectId===effect.id&&clicks[0].effectSerial===effect.serial&&clicks[0].clientKnownLifetime===effect.lifetime&&
    clicks[0].connection===rejoined.connection&&clicks[0].generation===rejoined.generation&&clicks[0].areaId===rejoined.area_id&&
    last?.effectBar===null);
   const expiryComplete=process.env.NWNANALOG_ALLOY_EFFECT_LIFETIME_CHECK!=='1'||(
    process.env.NWNANALOG_ALLOY_EFFECT_CHECK==='1'&&require('./alloy/effect_receipts.cjs').denseExpiry(rejoined,report.alloyEffectUpdates));
   if(sheetTrial){
    const sheet=first?.characterSheet,owner=first?.controlled?.id;
    const exact=(values,expected)=>Array.isArray(values)&&values.length===expected.length&&expected.every((v,i)=>values[i]===v);
    const sent=(report.alloySheetSends??[]).filter(row=>row.connection===first?.connection&&
     row.generation===first.generation&&row.areaId===first.area_id);
    report.sheetWireVerified=exact(sent.map(row=>row.page),[0,1,2,0,-1])&&sent.every((row,i)=>
     row.sent===true&&row.open===(i<4)&&row.actorId===owner&&row.owner===owner&&row.subject===owner&&
     Number.isSafeInteger(row.actorLifetime)&&row.actorLifetime>0&&row.actorLifetime===row.subjectLifetime&&row.actorLifetime===sent[0].actorLifetime);
    const abilities=['str','dex','con','int','wis','cha'];
    const fields=['racealignclass','lstrength','ldexterity','lconstitution','lintelligence','lwisdom','lcharisma',
     ...abilities.flatMap(k=>[k+'stat',k+'mod']),'armorclass','hitpoints','lac','lhp','experience','nextlevel'];
    const resident=n=>Number.isSafeInteger(n)&&n>=0;
    // A new stats view after the two list pages must own fresh CX objects.
    const ids=new Set();
    const fresh=id=>Number.isSafeInteger(id)&&id!==0&&!ids.has(id)&&ids.add(id);
    const stats=body=>{
     if(!body||!fresh(body.page)||body.parent!==sheet.panel||body.model!=='pnl_chrsht_char'||body.level!==null||
        body.portrait!==sheet.portrait||!resident(body.portraitPart)||!resident(body.portraitRecipe)||
        !Array.isArray(body.icons)||body.icons.length!==abilities.length||
        !Array.isArray(body.fields)||body.fields.length!==fields.length)return false;
     const needed=new Set(fields);
     return abilities.every(k=>{
      const icon=body.icons.find(row=>row?.hook===k+'icon');
      return icon&&fresh(icon.button)&&icon.parent===body.page&&icon.model==='gui_icon_1x1m'&&
       icon.icon==='gui_chrsht_'+k&&resident(icon.recipe);
     })&&body.fields.every(f=>f&&needed.delete(f.hook)&&fresh(f.object)&&typeof f.text==='string'&&f.text.trim().length>0&&
      Number.isSafeInteger(f.vertices)&&f.vertices>0&&Array.isArray(f.color)&&f.color.length===3&&
      f.color.every(n=>Number.isFinite(n)&&n>=0&&n<=1));
    };
    const art=first?.sheetArt;
    report.sheetStatisticsVerified=!!(fresh(sheet?.panel)&&typeof sheet.portrait==='string'&&sheet.portrait.length>0&&
     art?.portrait===sheet.portrait&&Array.isArray(art.existing)&&art.existing.length===2&&
     Array.isArray(art.requests)&&art.requests.length===0&&
     sheet.staleCharacter===true&&Array.isArray(sheet.statistics)&&sheet.statistics.length===4&&
     stats(sheet.statistics[0])&&sheet.statistics[1]===null&&sheet.statistics[2]===null&&stats(sheet.statistics[3])&&
     Array.isArray(sheet.coverage)&&sheet.coverage.length===2&&sheet.coverage.every(row=>
      ['armorClass','experience','nextExperience','currentHP','maximumHP'].every(k=>typeof row?.[k]==='boolean')));
    const details=sheet?.details;
    const receipt=body=>{
     const d=body?.details,rail=d?.scrollbar;
     if(!d||!fresh(d.list)||!fresh(d.text)||d.parent!==body.page||d.model!=='ctl_chrsht_lstbx'||
        ![d.scene,d.camera].every(n=>Number.isSafeInteger(n)&&n!==0)||d.step!==20||d.top!==0||
        !['ttf fnt_default 14','ttf fnt_default_hr 16'].includes(d.font)||
        !Number.isFinite(d.total)||!Number.isFinite(d.viewport)||d.viewport<=0||d.total<=0||
        !Number.isSafeInteger(d.lines)||d.lines<8||!Number.isSafeInteger(d.visibleLines)||d.visibleLines<1||d.visibleLines>d.lines||
        !Number.isSafeInteger(d.vertices)||d.vertices<=0||typeof d.payload!=='string'||
        !rail||rail.parent!==d.list||!fresh(rail.up)||!fresh(rail.down)||!fresh(rail.bar)||!resident(rail.thumbPart)||
        !['up','down'].includes(rail.upClip)||!['up','down'].includes(rail.downClip))return false;
     // CX reports the joined native document. Match the raw RGB tag, a
     // nonempty localised label and its terminator before any field value.
     const bytes=Buffer.from(d.payload,'base64');
     if(bytes.length!==d.inputBytes||bytes.toString('base64')!==d.payload||bytes.includes(0))return false;
     const lines=bytes.toString('latin1').split('\n');
     return lines.length>8&&lines.filter(row=>/^<c\xaa\xaa\xaa>.+: <\/c>/.test(row)).length>=8;
    };
    const motion=()=>{
     const samples=details.samples;
     if(!Array.isArray(samples)||samples.length!==4||!Array.isArray(details.hits)||
        details.hits.length!==3||details.hits[0]!==9||details.hits[2]!==9)return false;
     const [start,wheel,arrow,end]=samples;
     const fonts=details.fonts;
     if(!Array.isArray(fonts)||fonts.length!==2||!fonts.every((f,i)=>f&&fresh(f.document)&&
        Number.isSafeInteger(f.view)&&f.view>(i?fonts[0].view:end?.view)&&f.view<sheet.views[1]&&
        Number.isSafeInteger(f.vertices)&&f.vertices>0&&['ttf fnt_default 14','ttf fnt_default_hr 16'].includes(f.name))||
        fonts[0].name===fonts[1].name||fonts[1].name!==sheet.statistics[0].details.font)return false;
     if(!samples.every(row=>row&&row.view===start.view&&row.document===start.document&&row.height===start.height&&
        row.total===start.total&&row.step===20&&Number.isSafeInteger(row.vertices)&&row.vertices>0&&
        [row.thumbY,row.top,row.height,row.total].every(Number.isFinite)))return false;
     const max=start.total-start.height,afterWheel=Math.min(max,3*start.step);
     const which=max-afterWheel<1?13:14,afterArrow=Math.max(0,Math.min(max,wheel.top+(which===14?20:-20)));
     return start.height>0&&max>0&&Number.isFinite(details.resizedHeight)&&details.resizedHeight>0&&Number.isSafeInteger(start.view)&&start.view>=sheet.views[0]&&start.view<sheet.views[1]&&
      Number.isSafeInteger(start.document)&&start.document!==0&&start.document!==sheet.statistics[3].details.text&&
      (start.view!==sheet.views[0]||start.document===sheet.statistics[0].details.text)&&
      Math.abs(start.height-details.resizedHeight-20)<0.1&&start.top===0&&end.top===0&&
      details.hits[1]===which&&Math.abs(wheel.top-afterWheel)<=0.6&&Math.abs(arrow.top-afterArrow)<=0.6&&
      wheel.thumbY>start.thumbY&&(which===14?arrow.thumbY>wheel.thumbY:arrow.thumbY<wheel.thumbY)&&Math.abs(end.thumbY-start.thumbY)<0.1;
    };
    report.sheetDetailsVerified=!!(report.sheetStatisticsVerified&&details?.stalePage===true&&details.staleClose===true&&
     details.detached===true&&Array.isArray(sheet.views)&&receipt(sheet.statistics[0])&&receipt(sheet.statistics[3])&&motion());
    const selectSends=report.alloySheetSelections,selectWire=report.alloySheetWire;
    const docOwner=(doc,page)=>{
     const bar=doc?.scrollbar;
     return doc&&doc.model==='ctl_chrsht_desc'&&doc.parent===page&&doc.font==='ttf fnt_maintext 17'&&
      [doc.text,doc.list,doc.camera,doc.scene].every(n=>Number.isSafeInteger(n)&&n!==0)&&
      doc.step===20&&doc.top===0&&Number.isFinite(doc.viewport)&&doc.viewport>0&&bar&&bar.parent===doc.list&&
      resident(bar.thumbPart)&&['up','down'].includes(bar.upClip)&&['up','down'].includes(bar.downClip);
    };
    const disclosed=(doc,page)=>{
     if(!docOwner(doc,page)||typeof doc.payload!=='string'||!doc.payload||!fresh(doc.text)||!fresh(doc.list)||
        !fresh(doc.scrollbar.bar)||!fresh(doc.scrollbar.up)||!fresh(doc.scrollbar.down))return false;
     const bytes=Buffer.from(doc.payload,'base64');
     return !bytes.includes(0)&&bytes.length===doc.inputBytes&&bytes.toString('base64')===doc.payload&&
      Number.isFinite(doc.total)&&doc.total>0&&Number.isSafeInteger(doc.vertices)&&doc.vertices>0&&
      Number.isSafeInteger(doc.lines)&&Number.isSafeInteger(doc.visibleLines)&&doc.visibleLines>0&&doc.lines>=doc.visibleLines;
    };
    const selection=(row,i)=>{
     const kind=i+1,click=selectSends[i],packet=selectWire[i],doc=row?.description,blank=row?.initial,again=row?.restored;
     if(!row||row.view!==sheet.views[kind]||row.kind!==kind||row.hit!==9||row.stale!==true||row.staleClose!==true||
        row.parent!==sheet.panel||row.model!=='pnl_chrsht_skils'||!fresh(row.page)||!resident(row.entry)||!resident(row.definition)||
        !docOwner(blank,row.page)||blank.payload!==''||blank.inputBytes!==0||!disclosed(doc,row.page)||
        !['scene','camera','list','text'].every(k=>blank[k]===doc[k])||
        !again||!fresh(again.page)||!Number.isSafeInteger(again.view)||again.view<=row.view||again.view>=sheet.views[kind+1]||
        again.stale!==true||again.entry!==row.entry||again.definition!==row.definition||!disclosed(again.description,again.page)||
        again.description.payload!==doc.payload||again.description.scene===doc.scene||again.description.camera===doc.camera)return false;
     if(!click||!packet||![click,packet].every(x=>x.connection===first.connection&&x.generation===first.generation&&
        x.areaId===first.area_id&&x.owner===owner&&x.subject===owner&&x.definition===row.definition)||
        click.actorId!==owner||click.panel!==['skill','feat'][i]||click.sent!==true||click.open!==true||
        click.actorLifetime!==sent[0].actorLifetime||click.subjectLifetime!==sent[0].subjectLifetime||
        packet.event!==i+3||packet.valid!==true||!exact(packet.position,[0,0,0]))return false;
     if(!Array.isArray(row.scroll))return false;
     const amount=Math.min(doc.total-doc.viewport,doc.step*3);
     if(amount<1)return row.scroll.length===0;
     return row.scroll.length===2&&row.scroll.every((s,n)=>s?.text===doc.text&&Number.isSafeInteger(s.vertices)&&s.vertices>0&&
      Number.isFinite(s.top)&&Math.abs(s.top-(n?0:amount))<=0.6);
    };
    report.sheetEntriesVerified=!!(report.sheetWireVerified&&report.sheetDetailsVerified&&
     Array.isArray(selectWire)&&selectWire.length===2&&Array.isArray(selectSends)&&selectSends.length===2&&
     Array.isArray(sheet.entries)&&sheet.entries.length===2&&sheet.entries.every(selection)&&
     sheet.entries.some(row=>row.scroll.length===2));
    const rowSet=(tab,view)=>{
     const {roster:list,rows}=view,{inputs,visible}=tab.rowInput;
     if(!list||list.model!=='ctl_chr_btnlstbx'||list.parent!==view.page||!fresh(list.list)||
        ![list.scene,list.camera].every(id=>Number.isSafeInteger(id)&&id!==0)||
        ![list.step,list.viewport,list.total].every(Number.isFinite)||Math.abs(list.step-36)>0.1||
        list.top!==0||list.viewport<=0||list.total<=0||!Array.isArray(rows)||rows.length!==inputs.length)return false;
     const bar=list.scrollbar;
     if(bar===null?list.total-list.viewport>=1:(!bar||bar.parent!==list.list||!fresh(bar.bar)||!fresh(bar.up)||
        !fresh(bar.down)||!resident(bar.thumbPart)||!['up','down'].includes(bar.upClip)||!['up','down'].includes(bar.downClip)))return false;
     return rows.every((row,i)=>{
      const input=inputs[i],shown=visible.includes(i),skill=tab.kind===1;
      if(!input||!row||row.entry!==i||!resident(input.definition)||row.definition!==input.definition||
         (i===tab.entry&&row.definition!==tab.definition)||!fresh(row.button)||row.parent!==(i?rows[i-1].button:list.list)||
         row.model!==(skill?'ctl_chr_btn_skil':'ctl_chr_btn_feat')||row.clip!==(i===tab.entry?'checkedup':'uncheckedup')||
         typeof input.name!=='string'||!input.name||row.name!==input.name||!fresh(row.nameText)||
         !resident(row.nameVertices)||(shown&&!row.nameVertices)||typeof input.icon!=='string'||
         input.canDrag!==(!skill||input.value>0))return false;
      if(skill){
       if(!Number.isSafeInteger(input.value)||row.value!==String(input.value)||!fresh(row.valueText)||
          !resident(row.valueVertices)||(shown&&!row.valueVertices))return false;
      }else if(input.value!==null||row.value!==''||row.valueText!==0||row.valueVertices!==0)return false;
      if(input.icon===''||input.icon==='****')return row.image===0&&row.icon===''&&row.recipe===-1;
      return fresh(row.image)&&row.imageModel==='gui_icon_1x1s'&&typeof row.icon==='string'&&
       row.icon.toLowerCase()===input.icon.toLowerCase()&&(resident(row.recipe)||(!shown&&row.recipe===-1));
     });
    };
    const rowInput=tab=>{
     const state=tab.rowInput;
     if(!state||!Array.isArray(state.inputs)||!state.inputs.length||!Array.isArray(state.visible)||
        !state.visible.includes(tab.entry)||!state.visible.every(i=>resident(i)&&i<state.inputs.length)||
        new Set(state.visible).size!==state.visible.length||state.pick!==32+tab.entry||typeof state.overChat!=='boolean'||
        state.refreshRejected!==true||state.switchRejected!==true||state.closeRejected!==true||
        !rowSet(tab,tab)||!rowSet(tab,tab.restored)||tab.roster.scene===tab.restored.roster.scene||
        tab.roster.camera===tab.restored.roster.camera||!state.visible.some(i=>tab.rows[i].image!==0))return false;
     const drag=state.drag?.data,binding=state.drag?.binding;
     if(state.inputs.some(row=>row.canDrag)){
      if(drag?.kind!=='record-entry'||!resident(drag.viewId)||!resident(drag.entryId)||!state.inputs[drag.entryId]?.canDrag||
         binding?.type!==tab.kind+2||binding.intParam!==state.inputs[drag.entryId].definition)return false;
     }else if(drag||binding)return false;
     const moves=state.wheel,list=tab.roster,amount=Math.min(list.total-list.viewport,list.step*3);
     if(!Array.isArray(moves))return false;
     if(amount<1)return moves.length===0;
     return moves.length===2&&moves.every((m,i)=>m&&m.view===tab.view&&resident(m.slot-32)&&m.slot-32<tab.rows.length&&
      typeof m.overChat==='boolean'&&[m.thumb,m.first,m.top].every(Number.isFinite)&&Math.abs(m.top-(i?0:amount))<=0.6)&&
      moves[0].thumb>moves[1].thumb&&Math.abs(moves[1].first-moves[0].first-moves[0].top)<=0.6;
    };
    report.sheetRowsVerified=!!(report.sheetEntriesVerified&&sheet.entries.every(rowInput)&&
     sheet.entries.some(row=>row.rowInput.wheel.length===2)&&sheet.entries.some(row=>row.rowInput.drag?.data));
    // Compare the pressed row and the two actual cursor presentations
    // with both the client-owned slot updates and the outgoing 30/2 packets.
    const drops=report.alloySheetDrops,dropWire=report.alloySheetDropWire;
    const dragProof=(tab,i)=>{
     const {cursor,drop,inputs,visible}=tab.rowInput;
     if(!cursor||!resident(cursor.entry)||!visible.includes(cursor.entry)||cursor.pick!==32+cursor.entry||
        cursor.view!==tab.view||cursor.cancelled!==true||cursor.retired!==true||cursor.commands!==0||
        !Array.isArray(cursor.samples)||cursor.samples.length!==2)return false;
     const row=tab.rows[cursor.entry],input=inputs[cursor.entry];
     if(!row||!input?.canDrag||cursor.definition!==row.definition||!row.image)return false;
     const [a,b]=cursor.samples;
     if(!cursor.samples.every(m=>m&&m.entry===cursor.entry&&m.row===row.button&&m.definition===row.definition&&
        m.sceneName==='sceneGUI_MouseOverlay'&&m.front===true&&m.model==='gui_icon_1x1l'&&
        [m.scene,m.camera,m.image,m.presents].every(n=>Number.isSafeInteger(n)&&n>0)&&
        m.scene!==tab.roster.scene&&m.camera!==tab.roster.camera&&m.image!==row.image&&resident(m.recipe)&&
        typeof m.icon==='string'&&m.icon.toLowerCase()===row.icon.toLowerCase()&&resident(m.x)&&resident(m.y)&&exact(m.at,[m.x,m.y]))||
        !fresh(a.image)||a.scene!==b.scene||a.camera!==b.camera||a.image!==b.image||b.presents<=a.presents||
        (a.x===b.x&&a.y===b.y))return false;
     if(!drop||!resident(drop.index)||drop.index<12||drop.index>=24||drop.type!==tab.kind+2||
        drop.definition!==row.definition||drop.commands!==2||drop.clean!==true||
        !resident(drop.releasedAt)||!resident(drop.presentedAt)||drop.presentedAt<=drop.releasedAt||
        ![drop.before,drop.assigned,drop.restored].every(resident)||drop.before>=drop.assigned||drop.assigned>=drop.restored||
        !resident(drop.icons?.[0])||!exact(drop.icons,[drop.icons[0],drop.icons[0]+1,drop.icons[0]]))return false;
     return [0,1].every(n=>{
      const sent=drops[i*2+n],wire=dropWire[i*2+n];
      return sent?.sent===true&&wire?.valid===true&&[sent,wire].every(v=>v.connection===first.connection&&
       v.generation===first.generation&&v.areaId===first.area_id&&v.owner===owner&&v.page===tab.kind&&
       v.index===drop.index&&v.type===(n?0:drop.type)&&v.definition===(n?null:drop.definition));
     });
    };
    report.sheetDragVerified=!!(report.sheetRowsVerified&&Array.isArray(drops)&&drops.length===4&&
     Array.isArray(dropWire)&&dropWire.length===4&&sheet.entries.every(dragProof));
    const verified=Number.isSafeInteger(owner)&&sheet?.owner===owner&&sheet.subject===owner&&
     [sheet.scene,sheet.camera].every(id=>Number.isSafeInteger(id)&&id!==0)&&typeof sheet.caption==='string'&&sheet.caption.length>0&&
     exact(sheet.models,['pnl_chrsht','ctl_btn_x','ctl_chr_btn_tab1','ctl_chr_btn_tab2','ctl_chr_btn_tab3','ctl_chrsht_resiz'])&&
     exact(sheet.pages,[0,1,2,0])&&exact(sheet.picks,[4,2,3,1,0])&&sheet.titleHit===true&&sheet.superseded===3&&
     Array.isArray(sheet.views)&&sheet.views.length===4&&sheet.views.every((v,i)=>Number.isSafeInteger(v)&&v>=0&&(!i||v>sheet.views[i-1]))&&
     Array.isArray(sheet.presents)&&sheet.presents.length===4&&sheet.presents.every(n=>Number.isSafeInteger(n)&&n>0)&&
     Number.isFinite(sheet.height)&&sheet.height>20&&sheet.resizedHeight===sheet.height-20&&sheet.restoredHeight===sheet.height&&
     sheet.closed===true&&sheet.stale===true&&sheet.detached===true&&last?.characterSheet===null;
    if(!verified||!report.sheetWireVerified||!report.sheetStatisticsVerified||!report.sheetDetailsVerified||
       !report.sheetEntriesVerified||!report.sheetRowsVerified||!report.sheetDragVerified)
     report.failure??='Incomplete character sheet, rows, cursor, shortcut drop, descriptions, scrolling, page requests or release';
   }
   if(macroTrial){
    report.macroVerified=require('./alloy/macro_receipts.cjs').verified(first,report);
    if(!report.macroVerified)report.failure??='Incomplete native macro edit, server character export or restoration';
   }
   if(voiceMenuTrial){
    const proof=rejoined?.voiceMenu,events=report.alloyVoiceSends;
    const expected=[['open',0],['dismiss',0],['open',0],['select',87],['select',68,4]];
    report.voiceMenuVerified=!!(functionalOnly&&proof?.success&&proof.legacyIdle&&proof.staleRejected&&proof.staleClickRejected&&proof.released&&proof.requests===1&&proof.received===1&&
     proof.bubble?.vertices>0&&proof.expired>proof.presented&&proof.events?.length===expected.length&&
     proof.first?.rows?.length===5&&proof.first.vertices>0&&proof.dismissed?.open===false&&proof.reopened?.vertices>0&&
     proof.branch?.rows?.length===9&&proof.branch.vertices>0&&proof.hovered?.hover===proof.row&&
     proof.hovered?.rows?.[proof.row]?.key===68&&proof.closed?.open===false&&proof.closed?.vertices===0&&events?.length===expected.length&&
     expected.every(([operation,selection,sound],i)=>{
      const row=events[i];
      return row.operation===operation&&row.selection===selection&&row.quickChat===sound&&row.open===(operation!=='dismiss')&&
       row.actorId===rejoined.controlled?.id&&row.generation===rejoined.epoch&&row.connection===rejoined.connection&&row.areaId===rejoined.area_id;
     }));
   }
   if(optionsGearTrial){
    const expected=['idle','options','confirmation','cancelled','controls','returned','hover','pressed','released','closed','reopened','held','interrupted','newParent','staleRelease','resumed','dismissed'];
    const admissions=[first,travel,rejoined];
    report.optionsGearVerified=!!(functionalOnly&&admissions.every(v=>{
     const p=v?.optionsGear, keys=p?.controls, samples=keys?.samples;
     const controls=keys?.capture&&keys.cancelled&&keys.escaped&&keys.legacyIdle&&keys.stale&&keys.unchanged&&
      keys.hotbars===36&&keys.row>=36&&keys.wheel>0&&keys.pending?.key===75&&keys.pending.modifiers===2&&
      keys.caption?.length>0&&keys.vertices>0&&keys.resized&&keys.hint>0&&keys.picks===keys.row&&keys.pages?.length===3&&keys.pages.every(n=>n>0)&&
      keys.hits?.length===5&&keys.hits.every((n,i)=>n===[2,3,1,32+keys.row,5][i])&&
      samples?.length===5&&samples.every((s,i)=>s.page===[0,1,1,1,0][i]&&s.owner===p.owner&&s.scene>0&&s.camera>0&&s.issued>0&&
       s.presents>=2&&s.tabVertices?.length===4&&s.tabVertices.every(n=>n>0)&&s.count>0&&(!s.page||s.count===keys.row+1)&&
       (i===2||i===3?s.top>0:s.top===0)&&(i===4?s.view!==samples[0].view:s.view===samples[0].view));
     const video=p?.video, modes=video?.samples;
     const resolution=video?.legacyIdle&&video.cancelled&&video.escaped&&video.stale&&video.unchanged&&video.rolledBack&&
      video.hits?.length===3&&video.row>=0&&video.hits[0]===32+video.row&&[4,5].includes(video.hits[1])&&video.hits[2]===2&&
      modes?.length===5&&video.wheel===Number(modes[0].total>modes[0].viewport)&&modes.every((s,i)=>
       s.owner===p.owner&&s.scene>0&&s.camera>0&&s.model==='pnl_con_vid_mode'&&s.issued>0&&s.vertices>0&&s.presents>=2&&
       s.count===modes[0].count&&s.count===s.lines&&s.count>video.row&&s.step>0&&s.viewport>0&&!s.pending&&
       (i===1&&video.wheel?s.top>0:s.top===0)&&(i===4?s.view!==modes[0].view:s.view===modes[0].view)&&
       (i===2||i===3?s.selected===32+video.row:s.selected===modes[0].selected))&&
      modes[0].scale===modes[4].scale&&modes[2].scale!==modes[3].scale;
     const game=p?.gameMenuAdmission, prior=p?.stages?.[3];
     const handoff=game?.parentReleased&&game.inputPolicy?.length===2&&game.inputPolicy.includes(false)&&
      game.inputPolicy.includes(true)&&game.staleRejected&&game.escaped&&game.unchanged&&
      prior?.pick===1&&game.retired===prior.panel?.view&&game.restored>0&&game.restored!==game.retired;
     const buttons=p?.disabledHits?.length===2&&p.disabledHits[0]===5&&p.disabledHits[1]===6&&
      p.closeHits?.length===2&&p.closeHits[0]===0&&p.closeHits[1]===8;
     return buttons&&handoff&&resolution&&controls&&p?.success&&p.owner===v.controlled?.id&&p.generation===v.epoch&&p.childVerified&&p.earlyEscapeRejected&&p.retiredRejected&&p.released&&p.loadHover?.vertices>0&&p.loadHover?.model==='options'&&
      p.stages?.length===expected.length&&p.stages.every((s,i)=>{
       const parent=['options','cancelled','returned','hover','pressed','reopened','held','newParent','staleRelease'].includes(s.stage);
       const open=['pressed','released','held','interrupted','newParent','staleRelease','resumed'].includes(s.stage);
       return s.stage===expected[i]&&s.parent===parent&&s.child===(s.stage==='controls')&&
        s.legacyIdle&&s.disabledHost&&(s.stage!=='returned'||s.controls)&&s.confirmation===(s.stage==='confirmation')&&
        (parent||s.confirmation?s.panel?.owner===p.owner&&s.panel.presents>=2&&s.panel.kind===Number(s.confirmation):s.panel===null)&&
        s.gear.active===(s.parent||s.child||s.confirmation)&&s.gear.shown===parent&&s.gear.visible===parent&&
        (parent?s.gear.vertices>0&&s.resume:s.gear.vertices===0)&&
        (s.stage!=='hover'||s.gear.hover)&&s.settings.open===open&&s.settings.keyboard===open&&
        s.settings.suppress===open&&(open?s.settings.vertices>0:s.settings.vertices===0);
      });
    })&&new Set(admissions.map(v=>v.optionsGear.view)).size===3&&
     new Set(admissions.flatMap(v=>v.optionsGear.controls.samples.map(s=>s.view))).size===6&&
     new Set(admissions.flatMap(v=>v.optionsGear.video.samples.map(s=>s.view))).size===6&&
     check?.final?.keysPanel===null&&check?.final?.videoPanel===null);
   }
   if(connectTrial){
    const rows=check?.connectStatus, cancellations=report.connectCancellations;
    const positive=id=>Number.isSafeInteger(id)&&id>0;
    report.connectVerified=!!(functionalOnly&&report.endpoint==='127.0.0.1:5135'&&report.publicConnections===0&&
     Array.isArray(cancellations)&&cancellations.length===2&&Array.isArray(rows)&&rows.length===4&&
     Array.isArray(check.connectPending)&&check.connectPending.length===4&&
     rows.every((p,i)=>p&&check.connectPending[i]===p.connection-1&&p.role===12&&p.model==='pnl_connectstat'&&p.legacyIdle&&p.retired&&p.stale&&
      [p.scene,p.camera,p.panel,p.view,p.presents,p.connection,p.issued].every(positive)&&
      (!i||p.view>rows[i-1].view&&p.connection>rows[i-1].connection)&&p.pending===false&&p.pick===1&&
      Array.isArray(p.controls)&&p.controls.length===2&&p.controls.every((c,j)=>c?.slot===[1,3][j]&&
       positive(c.button)&&positive(c.text)&&c.model===['ctl_btn_pre_176','editsvrstat'][j]&&
       c.parent===p.panel&&c.drawn===true&&c.visible===true)&&
      (i<2?p.cancel===['button','escape'][i]&&p.outsideIgnored===true&&p.returned===p.connection+1&&
       cancellations[i]?.connection===p.connection&&cancellations[i].returned===p.returned&&
       cancellations[i].cleared===true&&cancellations[i].peerReleased===true:
       p.connection===visits?.[i-2]?.connection&&p.cancel===undefined)));
    const verifiedRecordTabs=proof=>proof?.restored===true&&proof.unchanged===true&&
     Array.isArray(proof.tabs)&&proof.tabs.join(',')==='17,18,19,16'&&
     (proof.summaryRetained===undefined||proof.summaryRetained===true)&&
     Array.isArray(proof.pages)&&proof.pages.length===3&&proof.pages.every((p,i)=>
      p?.page===i+1&&Number.isSafeInteger(p.index)&&p.index>=0&&p.index<p.count&&p.slot===1000000+p.index&&
      Number.isSafeInteger(p.definition)&&p.definition>=0&&
      [p.count,p.body,p.list,p.button,p.text,p.bytes,p.vertices].every(positive));
    const verifiedLobbyPages=(proof,connection)=>{
     const server=proof?.server,wire=report.chooserPageWire?.find(v=>v.connection===connection);
     return proof?.restored===true&&proof.unchanged===true&&Array.isArray(proof.picks)&&
      proof.picks.join(',')==='10,11,9,11,9'&&Array.isArray(proof.pages)&&proof.pages.join(',')==='1,2,0,2,0'&&
      server?.extended===true&&server.running===true&&
      [server.panel,server.text,server.scene,server.camera,server.vertices,server.lines,server.bytes].every(positive)&&
      Array.isArray(proof.rosters)&&proof.rosters.length===2&&proof.rosters[0].list!==proof.rosters[1].list&&
      proof.rosters.every(r=>r?.count===0&&r.clipped===false&&[r.list,r.scene,r.camera,r.step,r.rail].every(positive))&&
      Array.isArray(proof.returns)&&proof.returns.length===2&&proof.returns.every(positive)&&proof.returns[0]!==proof.returns[1]&&
      wire?.sent.join(',')==='1,2,1,2'&&wire.received===0&&wire.closedBeforePlay===true&&wire.extended===true;
    };
    const verifiedGender=(g,first,last)=>{
     if(![0,1].includes(g?.original)||g.chosen!==1-g.original||!g.cancelled||!g.reopened||!g.accepted||
        !g.legacyIdle||!g.stale||!Array.isArray(g.picks)||g.picks.join(',')!==[10,g.chosen,3,10,g.chosen,2].join(',')||
        !Array.isArray(g.visits)||g.visits.length!==2||g.visits[1]?.returnedView!==last)return false;
     return g.visits.every((v,index)=>v?.role===16&&v.model==='pnl_chr_genm'&&v.selected===g.chosen&&
      v.checks===(1<<g.chosen)&&v.helpTitle===445+g.chosen&&v.helpDescription===199+g.chosen&&
      v.view>(index===0?first:g.visits[0].returnedView)&&v.returnedView>v.view&&
      [v.view,v.scene,v.camera,v.panel,v.presents,v.issued,v.inputBytes,v.vertices,v.helpScene,v.helpCamera,
       v.list,v.text,v.returnedView].every(positive));
    };
    const verifiedChoiceRow=(v,role,count)=>v?.role===role&&v.model==='pnl_chr_genm'&&v.count===count&&
      Number.isSafeInteger(v.index)&&v.index>=0&&v.index<v.count&&Number.isSafeInteger(v.id)&&v.id>=0&&
      (v.hasIcon===true?positive(v.image)&&Number.isSafeInteger(v.recipe)&&v.recipe>=0:v.hasIcon===false&&v.image===0&&v.recipe===-1)&&
      [v.view,v.scene,v.camera,v.panel,v.issued,v.presents,v.count,v.list,v.listScene,v.listCamera,
       v.button,v.nameText,v.nameVertices,v.helpScene,v.helpCamera,v.helpList,v.text,v.inputBytes,v.vertices].every(positive);
    const verifiedClass=(c,first,last)=>{
     if(!c?.cancelled||!c.reopened||!c.general||!c.accepted||!c.alignment||!c.stale||!c.legacyIdle||
        c.recommended!==4||!positive(c.generalBytes)||!positive(c.generalVertices)||!positive(c.rowsChecked)||
        !Number.isSafeInteger(c.iconsBound)||c.iconsBound<0||c.iconsBound>c.rowsChecked||
        !Number.isSafeInteger(c.disabledCount)||c.disabledCount<0||c.disabledCount>=c.rowsChecked||
        !Number.isSafeInteger(c.original)||c.id===c.original||c.id===c.recommended||
        !Array.isArray(c.visits)||c.visits.length!==2||c.visits[1]?.returnedView!==last)return false;
     const d=c.disabled, picks=[3,2,4];
     if(c.disabledCount){
      if(!verifiedChoiceRow(d,20,c.rowsChecked)||!d.okDenied||d.view!==c.visits[0]?.view||
         d.id===c.id||d.id===c.recommended||!Number.isSafeInteger(d.top)||d.top<0)return false;
      picks.push(1000+d.index);
     }else if(d!==undefined)return false;
     picks.push(1,3,1000+c.index,0);
     return Array.isArray(c.picks)&&c.picks.join(',')===picks.join(',')&&
      c.visits.every((v,i)=>verifiedChoiceRow(v,20,c.rowsChecked)&&v.id===(i?c.id:c.recommended)&&(!i||v.index===c.index)&&
       v.view>(i?c.visits[0].returnedView:first)&&positive(v.returnedView)&&v.returnedView>v.view);
    };
    const verifiedRace=(r,first,last)=>{
     const edit=r?.subrace;
     if(!r?.cancelled||!r.reopened||!r.general||!r.accepted||!r.portrait||!r.stale||!r.legacyIdle||
        r.recommended!==6||!positive(r.generalBytes)||!positive(r.generalVertices)||!positive(r.rowsChecked)||
        !Number.isSafeInteger(r.iconsBound)||r.iconsBound<0||r.iconsBound>r.rowsChecked||
        !Number.isSafeInteger(r.original)||r.original<0||!Number.isSafeInteger(r.id)||r.id<0||r.id===r.original||
        r.id===r.recommended||!Number.isSafeInteger(r.index)||r.index<0||
        !Array.isArray(r.picks)||r.picks.join(',')!==[7,2,4,1,7,1000+r.index,3,3,1,0].join(',')||
        !Array.isArray(r.visits)||r.visits.length!==2||r.visits[1]?.returnedView!==last)return false;
     return r.visits.every((v,i)=>verifiedChoiceRow(v,17,r.rowsChecked)&&v.id===(i?r.id:r.recommended)&&(!i||v.index===r.index)&&
      v.view>(i?r.visits[0].returnedView:first)&&positive(v.returnedView)&&v.returnedView>v.view)&&
      edit?.role===18&&edit.model==='pnl_util_ok'&&edit.edited&&edit.cancelled&&edit.unchanged&&edit.stale&&
      edit.view>r.visits[1].view&&edit.view<edit.returnedView&&edit.returnedView<last&&
      [edit.view,edit.scene,edit.camera,edit.panel,edit.issued,edit.presents,edit.edit,edit.message,edit.returnedView].every(positive);
    };
    const verifiedSubrace=(p,join)=>{
     const s=p.subraceOK;
     if(join===0)return s===undefined&&p.raceView===p.choiceView;
     return s?.role===18&&s.model==='pnl_util_ok'&&s.raceRole===17&&s.raceView>p.raceView&&
      s.view>s.raceView&&s.returnedView>s.view&&s.returnedView===p.choiceView&&s.id===p.race.id&&
      s.index===p.race.index&&Array.isArray(s.picks)&&s.picks.join(',')==='7,3,3,0'&&
      [s.raceView,s.view,s.returnedView,s.scene,s.camera,s.panel,s.presents,s.issued,s.edit,s.message].every(positive)&&
      s.limit===20&&s.full===20&&s.blocked===20&&s.backspace===19&&s.refilled===20&&s.unchanged&&s.accepted&&s.stale;
    };
    const verifiedPortrait=(p,first,last)=>{
     const s=p?.scroll, valid=n=>Number.isSafeInteger(n)&&n>=0;
     if(!positive(p?.count)||!p.cancelled||!p.reopened||!p.stalePress||!p.accepted||!p.legacyIdle||!p.stale||!p.classEnabled||
        !Array.isArray(p.visits)||p.visits.length!==2||p.visits[1]?.returnedView!==last||
        !Array.isArray(p.picks)||p.picks.join(',')!==[6,1000+p.visits[0]?.slot,1,6,1000+p.visits[1]?.slot,0].join(',')||
        !Array.isArray(p.summary)||!p.summary.length||!p.summary.every(part=>valid(part?.part)&&valid(part.recipe))||
        !s?.restored||s.step!==107||s.slot!==0||!positive(s.button)||s.before!==0||
        !(p.count>=18?positive(s.top)&&positive(s.after):s.top===0&&s.after===s.before))return false;
     return p.visits.every((v,i)=>v?.role===19&&v.view>(i?p.visits[0].returnedView:first)&&v.returnedView>v.view&&
      v.pool===Math.min(24,p.count)&&valid(v.slot)&&v.slot<v.pool&&v.index===v.slot&&
      [v.view,v.returnedView,v.panel,v.scene,v.camera,v.issued,v.presents,v.list,v.gridScene,v.gridCamera,
       v.rail,v.button,v.texture,v.preview,v.previewTexture].every(positive)&&
      [v.part,v.recipe,v.previewPart,v.previewRecipe].every(valid));
    };
    const verifiedAlignment=(a,first,last,classId)=>{
     const choice=n=>Number.isSafeInteger(n)&&n>=0&&n<9;
     if(!a?.cancelled||!a.reopened||!a.stale||!a.accepted||!a.legacyIdle||!a.abilities||!a.help||
        a.classId!==classId||![a.original,a.chosen,a.recommended].every(choice)||a.original===a.chosen||
        (a.disabled===-1?![2,10].includes(classId)||a.disabledDenied:!choice(a.disabled)||!a.disabledDenied)||
        a.chosen===a.disabled||a.chosen===a.recommended||![a.recommendBytes,a.generalBytes,a.generalVertices].every(positive)||
        ![15,50,85].includes(a.goodEvil)||![15,50,85].includes(a.lawChaos)||
        !Array.isArray(a.visits)||a.visits.length!==2||a.visits[1]?.returnedView!==last||!Array.isArray(a.picks))return false;
     const chosen=16+a.chosen, disabled=16+a.disabled;
     return a.picks.join(',')===[0,chosen,2,chosen,4,...(a.disabled===-1?[]:[disabled]),1,0,chosen,0].join(',')&&
      a.visits.every((v,i)=>v?.role===21&&v.view>(i?a.visits[0].returnedView:first)&&v.returnedView>v.view&&
       v.checks===(1<<chosen)&&(v.enabled&v.checks)!==0&&
       (a.disabled===-1?v.enabled===(7|(511<<16))&&v.disabledButton===0:
        (v.enabled&(1<<disabled))===0&&positive(v.disabledButton)&&v.button!==v.disabledButton)&&
       [v.view,v.returnedView,v.scene,v.camera,v.panel,v.issued,v.presents,v.button,
        v.helpTitle,v.helpDescription,v.helpScene,v.helpCamera,v.helpList,v.text,v.inputBytes,v.vertices].every(positive));
    };
    const verifiedAttributes=(a,first,last,classId)=>{
     if(!a?.disabledDenied||!a.edited||!a.cancelled||!a.retained||!a.reopened||!a.helpRetained||!a.recommended||
        !a.accepted||!a.packages||!a.stale||!a.legacyIdle||a.classId!==classId||
        !Number.isSafeInteger(a.index)||a.index<0||a.index>=6||![a.raw,a.points,a.cost,a.generalBytes].every(positive)||
        a.raised!==a.raw+1||a.remaining!==a.points-a.cost||a.remaining<0||a.refunded!==a.points||a.restored!==a.raw||
        !Array.isArray(a.visits)||a.visits.length!==2||a.visits[1]?.returnedView!==last||!Array.isArray(a.picks))return false;
     const index=a.index, held=a.repeat;
     if(!held?.released||!held.restored||!positive(held.count)||held.count<2||held.count>a.points||
        !positive(held.spent)||held.spent>a.points||!Array.isArray(held.refunds)||held.refunds.length!==held.count||
        !held.refunds.every(positive)||held.refunds.reduce((sum,n)=>sum+n,0)!==held.spent)return false;
     const refunds=Array(held.count).fill(15+index);
     return a.picks.join(',')===[1,0,9+index,21+index,...refunds,21+index,1,1,15+index,4,32+index,2,0].join(',')&&
      a.visits.every((v,i)=>v?.role===22&&v.view>(i?a.visits[0].returnedView:first)&&v.returnedView>v.view&&
       (v.enabled&1)===(i||a.remaining===0?1:0)&&
       [v.view,v.returnedView,v.scene,v.camera,v.panel,v.issued,v.presents,v.enabled,v.button,
        v.pointsText,v.costText,v.valueText,v.helpTitle,v.helpDescription,v.helpScene,v.helpCamera,v.helpList,
        v.text,v.inputBytes,v.vertices].every(positive));
    };
    const verifiedPackages=(p,first,last,classId,join)=>{
     const count=n=>Number.isSafeInteger(n)&&n>=0;
     if(!p?.prepared||!p.cancelled||!p.reopened||!p.accepted||!p.customize||!p.stale||!p.legacyIdle||
        p.classId!==classId||p.requests!==2+join||!positive(p.count)||!count(p.index)||p.index>=p.count||
        !count(p.id)||!count(p.recommended)||((p.index===0)!==(p.id===p.recommended))||
        !positive(p.generalBytes)||!positive(p.generalVertices)||!positive(p.tables)||
        ![p.skills,p.feats,p.equipment,p.known].every(count)||typeof p.preparing!=='boolean'||
        typeof p.synchronous!=='boolean'||p.synchronous===p.preparing||
        typeof p.busyPresented!=='boolean'||(p.busyPresented&&!p.preparing)||
        !Array.isArray(p.visits)||p.visits.length!==2||p.visits[1]?.returnedView!==last||!Array.isArray(p.picks))return false;
     const row=1000+p.index;
     if(join===1?(!positive(p.interrupt?.waiting)||!p.interrupt.duplicateDenied||!p.interrupt.retired):p.interrupt!==undefined)return false;
     return p.picks.join(',')===[5,row,2,4,...(join?[0,0]:[]),1,5,row,0].join(',')&&
      p.visits.every((v,i)=>verifiedChoiceRow(v,23,p.count)&&v.id===p.id&&v.index===p.index&&
       v.view>(i?p.visits[0].returnedView:first)&&positive(v.returnedView)&&v.returnedView>v.view&&
       (v.enabled&15)===15&&!v.hasIcon);
    };
    const verifiedSkills=(s,first,last,p,accepted)=>{
     if(!verifiedChoiceRow(s,24,s?.count)||(accepted?!s.accepted:!s.cancelled)||!s.restored||!s.stale||!s.legacyIdle||
        s.classId!==p.classId||s.packageId!==p.id||s.packageView<=first||s.view<=s.packageView||
        s.returnedView!==last||last<=s.view||s.requests!==1||s.enabled!==7||s.rank!==1||
        s.remaining!==s.points-s.cost||s.remaining<0||s.refunded!==s.points||s.recommended!==p.skills||
        s.spent>s.points||!Array.isArray(s.picks))return false;
     const row=s.index;
     return s.picks.join(',')===[5,1000+p.index,3,1000+row,3000+row,2000+row,2,accepted?0:1].join(',')&&
      [s.packageView,last,s.rankBox,s.rankText,s.rankVertices,s.up,s.down,s.pointsText,s.costText,
       s.helpTitle,s.helpDescription,s.generalBytes,s.generalVertices,s.points,s.cost,s.spent,s.recommended].every(positive);
    };
    const verifiedFeatPopup=(v,role,parent,last)=>v?.role===role&&v.model==='pnl_cg_spinfo'&&v.covered&&v.stale&&
      v.returnedView===parent&&v.view>parent&&v.view<last&&[v.view,v.scene,v.camera,v.panel,v.presents,
       v.issued,v.list,v.text,v.inputBytes,v.vertices,v.lines].every(positive);
    const verifiedFeatPopups=(p,f)=>{
     if(!verifiedFeatPopup(p?.info,26,f.view,f.returnedView)||!verifiedFeatPopup(p.group,27,f.view,f.returnedView)||
        p.group.view<=p.info.view||!positive(p.info.image)||!Number.isSafeInteger(p.info.recipe)||p.info.recipe<0||
        !p.group.blockedBeforePresent||!positive(p.group.count)||p.group.count<2||p.group.selected!==p.choice||p.choice>=p.group.count||
        p.family>=f.available.count||p.removedIndex!==f.known.index||p.afterAdd!==f.remaining-1||
        !p.removed||!p.unchanged||!Array.isArray(p.picks))return false;
     return [p.family,p.groupId,p.choice,p.id,p.removedIndex].every(n=>Number.isSafeInteger(n)&&n>=0)&&
      p.picks.join(',')===[300000+f.available.index,0,200000+p.family,1000+p.choice,0,500000+p.removedIndex].join(',');
    };
    const verifiedFeatRow=r=>Number.isSafeInteger(r?.id)&&r.id>=0&&Number.isSafeInteger(r.index)&&
      r.index>=0&&r.index<r.count&&r.hasIcon===true&&Number.isSafeInteger(r.recipe)&&r.recipe>=0&&
      Number.isSafeInteger(r.scrolls)&&r.scrolls>=0&&[r.count,r.list,r.scene,r.camera,r.step,r.button,
       r.nameText,r.nameVertices,r.image,r.arrow,r.info].every(positive);
    const verifiedFeats=(f,last)=>{
     if(f?.role!==25||f.model!=='pnl_chr_genm'||f.returnedView!==last||last<=f.view||f.enabled!==14||
        !f.added||!f.removed||!f.accepted||!f.restored||!f.stale||!f.legacyIdle||f.requests!==1||
        f.afterAdd!==f.remaining-1||f.afterRecommend!==f.remaining-f.recommended||f.afterRecommend<0||
        !verifiedFeatRow(f.available)||!verifiedFeatRow(f.known)||!Array.isArray(f.picks))return false;
     const a=f.available,k=f.known,d=f.denied;
     return d?.slot===500000&&positive(d.arrow)&&Number.isSafeInteger(d.id)&&d.id>=0&&d.unchanged&&
      verifiedFeatPopups(f.popups,f)&&a.id===k.id&&a.list!==k.list&&k.index+1===k.count&&
      f.picks.join(',')===[100000+a.index,200000+a.index,400000+k.index,500000+k.index,2,0].join(',')&&
      [f.view,last,f.scene,f.camera,f.panel,f.issued,f.presents,f.remainingText,f.remaining,f.recommended].every(positive);
    };
    const verifiedSpells=(s,last,p)=>{
     if(s?.role!==28||s.model!=='pnl_chr_genm'||s.classId!==p.classId||s.packageId!==p.id||
        s.returnedView!==last||last<=s.view||!s.cancelled||!s.restored||!s.stale||!s.legacyIdle||
        !s.added||!s.removed||!s.disabled||!s.unchanged||s.requests!==2||s.tabCount!==10||
        ![s.level,s.disabledLevel].every(n=>Number.isSafeInteger(n)&&n>=0&&n<10)||
        !positive(s.tabMask)||s.tabMask>=1024||!(s.tabMask&(1<<s.level))||(s.tabMask&(1<<s.disabledLevel))||
        s.enabled!==(14|(s.tabMask<<12))||s.afterAdd!==s.remaining-1||
        s.afterRecommend!==0||!positive(s.recommended)||s.recommended<s.remaining||
        !verifiedFeatRow(s.available)||!verifiedFeatRow(s.known)||!Array.isArray(s.picks)||
        s.residentTabs!==10||![s.available,s.known,s.info].every(r=>positive(r?.texture)&&r.resident===true)||
        !verifiedFeatPopup(s.info,26,s.view,last)||!positive(s.info.image)||
        ![s.info.recipe,s.levelRecipe].every(n=>Number.isSafeInteger(n)&&n>=0))return false;
     const a=s.available,k=s.known;
     return a.id===k.id&&a.list!==k.list&&k.index+1===k.count&&
      s.picks.join(',')===[12+s.disabledLevel,12+s.level,100000+a.index,300000+a.index,0,
       200000+a.index,400000+k.index,500000+k.index,2,1].join(',')&&
      [s.view,last,s.scene,s.camera,s.panel,s.issued,s.presents,s.levelButton,s.levelTexture,s.remainingText,s.remaining].every(positive);
    };
    const verifiedSpellCommit=(c,s,last,p)=>{
     if(c?.role!==28||c.classId!==s.classId||c.packageId!==p.id||c.returnedView!==last||last<=c.view||
        c.requests!==2||c.known!==s.recommended||c.memorized!==0||c.books!==10||!c.accepted||
        !c.customize||!c.stale||!c.retired||!c.unchanged||!Array.isArray(c.picks)||
        ![c.views,c.issued,c.presents].every(seq=>Array.isArray(seq)&&seq.length===4&&seq.every(positive)))return false;
     return c.view===c.views[3]&&c.views.every((v,i)=>v>(i?c.views[i-1]:s.returnedView))&&
      c.picks.join(',')===[5,1000+p.index,3,2,0,2,0,2,0].join(',')&&
      [c.scene,c.camera,c.panel,c.view,last].every(positive);
    };
    const verifiedDomains=(d,first,last,p)=>{
     const id=n=>Number.isSafeInteger(n)&&n>=0&&n<255;
     if(d?.role!==29||d.model!=='pnl_chr_genm'||d.classId!==2||p.classId!==d.classId||
        d.packageId!==p.id||d.returnedView!==last||last<=d.view||!d.added||!d.removed||
        !d.denied||!d.cancelled||!d.restored||!d.stale||!d.legacyIdle||!Array.isArray(d.picks)||
        ![d.views,d.issued,d.presents].every(seq=>Array.isArray(seq)&&seq.length===3&&seq.every(positive))||
        !d.views.every((v,i)=>v>(i?d.views[i-1]:first))||d.view<=d.views[2]||
        !Array.isArray(d.recommended)||d.recommended.length!==2||!d.recommended.every(id)||
        d.recommended[0]===d.recommended[1]||!id(d.blocked)||d.recommended.includes(d.blocked))return false;
     const row=d.manual;
     return id(row?.id)&&id(row.index)&&row.index<d.count&&row.resident===true&&
      Number.isSafeInteger(row.recipe)&&row.recipe>=0&&
      d.picks.join(',')===[5,1000+p.index,3,2,0,2,0,1000+row.id,2000+row.id,
       1000+row.id,3000+row.id,2,2000+d.blocked,1].join(',')&&
      [d.view,last,d.scene,d.camera,d.panel,d.draws,d.frames,d.list,d.listScene,d.listCamera,d.count,
       d.helpList,d.helpTitle,d.helpDescription,d.text,d.inputBytes,d.vertices,d.generalBytes,d.generalVertices,
       row.nameText,row.nameVertices,row.button,row.image,row.texture,row.add,row.remove].every(positive);
    };
    const verifiedDomainCommit=(c,d,last,p)=>{
     if(c?.role!==29||c.model!==d.model||c.classId!==d.classId||c.packageId!==d.packageId||
        c.count!==d.count||c.returnedView!==last||last<=c.view||!c.accepted||!c.customize||!c.stale||
        !c.retired||!c.unchanged||!Array.isArray(c.picks)||!Array.isArray(c.recommended)||
        c.recommended.length!==2||!c.recommended.every((id,i)=>id===d.recommended[i])||
        !Array.isArray(c.granted)||c.granted.length!==2||!c.granted.every(id=>Number.isSafeInteger(id)&&id>=0&&id<65535)||
        ![c.views,c.issued,c.presents].every(seq=>Array.isArray(seq)&&seq.length===3&&seq.every(positive)))return false;
     return c.views.every((v,i)=>v>(i?c.views[i-1]:d.returnedView))&&c.view>c.views[2]&&
      c.picks.join(',')===[5,1000+p.index,3,2,0,2,0,2,0].join(',')&&
      [c.view,c.scene,c.camera,c.panel,c.draws,c.frames,c.list,c.listScene,c.listCamera,last].every(positive);
    };
    const verifiedSchool=(s,first,last,p,accept)=>{
     const familiar=accept&&['1','cancel'].includes(process.env.NWNANALOG_ALLOY_CREATION_FAMILIAR_CHECK);
     const valid=n=>Number.isSafeInteger(n)&&n>=0&&n<9;
     if(s?.role!==30||s.model!=='pnl_chr_genm'||s.classId!==10||p.classId!==s.classId||
        s.packageId!==p.id||s.returnedView!==last||last<=s.view||!s.stale||!s.legacyIdle||
        s.initial!==0||!valid(s.recommended)||!valid(s.chosen)||s.chosen===0||s.chosen===s.recommended||
        s.enabled!==(7|(511<<16))||s.checks!==(1<<(16+s.chosen))||!Array.isArray(s.picks)||
        ![s.views,s.issued,s.presents].every(seq=>Array.isArray(seq)&&seq.length===3&&seq.every(positive))||
        !s.views.every((v,i)=>v>(i?s.views[i-1]:first))||s.view<=s.views[2]||
        ![s.view,s.scene,s.camera,s.panel,s.draws,s.frames,s.button,s.helpTitle,s.helpDescription,
          s.helpList,s.text,s.inputBytes,s.vertices,s.generalBytes,s.generalVertices,last].every(positive)||
        s.picks.join(',')!==[5,1000+p.index,3,2,0,2,0,16+s.chosen,...(familiar?[0,2,0]:[accept?0:2,1])].join(','))return false;
     if(!accept)return s.cancelled&&s.restored&&s.recommendedHelp&&!s.accepted&&s.spells===undefined;
     const b=s.spells;
     if(!s.accepted||!s.unchanged||!s.retired||s.cancelled||b?.role!==28||b.view<=s.view||b.view>=last||
        b.requests!==2||b.slots!==10||!b.stale||![b.view,b.scene,b.camera,b.panel,b.issued,b.presents].every(positive))return false;
     if(!familiar)return b.cancelled&&!b.accepted&&s.familiar===undefined;
     return b.accepted&&!b.cancelled&&positive(b.known)&&Number.isSafeInteger(b.memorized)&&b.memorized>=0&&
      verifiedAssociate(s.familiar,b.view,last,p,true);
    };
    const verifiedAssociate=(a,first,last,p,accept)=>{
     const index=n=>Number.isSafeInteger(n)&&n>=0;
     const v=a?.preview, familiar=p.classId===10;
     if(a?.role!==31||a.model!=='pnl_chr_genm'||a.classId!==p.classId||(!familiar&&p.classId!==3)||
        a.packageId!==p.id||a.returnedView!==last||last<=a.view||!a.edited||!a.stale||!a.legacyIdle||
        !positive(a.count)||!index(a.index)||a.index>=a.count||!index(a.id)||!Array.isArray(a.picks)||
        !v||!index(v.portrait)||v.serial<=v.initial||
        ![a.view,a.scene,a.camera,a.panel,a.draws,a.frames,a.list,a.listScene,a.listCamera,a.button,a.nameText,
          a.nameVertices,a.edit,v.initial,v.serial,v.scene,v.camera,v.panel,v.title,v.fields,last].every(positive))return false;
     if(familiar){
      if(!accept||a.arcane!==1||a.view<=first)return false;
     }else if(![a.views,a.issued,a.presents].every(seq=>Array.isArray(seq)&&seq.length===3&&seq.every(positive))||
              !a.views.every((n,i)=>n>(i?a.views[i-1]:first))||a.view<=a.views[2])return false;
     const picks=familiar?[1000+a.index]:[5,1000+p.index,3,2,0,2,0,1000+a.index];
     if(familiar&&process.env.NWNANALOG_ALLOY_CREATION_FAMILIAR_CHECK==='cancel')return a.cancelled&&!a.accepted&&
      a.picks.join(',')===[...picks,3,1].join(',')&&!a.customize&&a.unchanged&&a.retired&&a.generated&&a.generateSlot===2;
     if(accept)return a.picks.join(',')===[...picks,3,0].join(',')&&a.accepted&&a.customize&&a.unchanged&&
      a.retired&&a.generated&&a.generateSlot===2&&!a.cancelled&&a.help===undefined;
     const h=a.help,s=a.skills;
     return a.picks.join(',')===[...picks,100000+a.index,0,3,1].join(',')&&a.cancelled&&a.restored&&!a.accepted&&
      h?.role===32&&h.model==='pnl_util_ok'&&h.view>a.view&&h.view<last&&h.covered&&h.stale&&
      Array.isArray(a.tabs)&&a.tabs.join(',')==='17,16'&&s&&
      [h.view,h.scene,h.camera,h.panel,h.issued,h.presents,h.text,h.inputBytes,h.vertices,
       s.scene,s.camera,s.list,s.count].every(positive);
    };
    const verifiedAppearance=(a,first,last)=>{
     const batch=values=>Array.isArray(values)&&values.length===4&&values.every(positive);
     return !!a&&a.previous===first&&positive(a.view)&&a.view>first&&a.returnedView===last&&last>a.view&&
      [a.panel,a.scene,a.camera,a.viewer,a.lens,a.outfits,a.board].every(positive)&&a.viewer!==a.scene&&a.lens!==a.camera&&
      typeof a.model==='string'&&a.model.startsWith('sceneGUI_guiModelView')&&Number.isFinite(a.angle)&&a.angle>0&&
      [a.head,a.initial,a.prior,a.clothing,a.skin,a.selected,a.skinned,a.palettes].every(n=>Number.isSafeInteger(n)&&n>=0)&&
      a.initial!==a.head&&a.clothing<a.outfits&&a.prior<a.outfits&&(a.outfits===1||a.prior!==a.clothing)&&
      a.selected===(a.skin===1?2:1)&&a.palettes===a.skinned&&
      JSON.stringify(a.picks)==='[8,19,23,24,28,1]'&&batch(a.revisions)&&batch(a.pieces)&&batch(a.issued)&&
      a.revisions.every((v,i,r)=>!i||v>r[i-1])&&a.legacyIdle===true&&a.stale===true&&a.cancelled===true&&a.unchanged===true;
    };
    const verifiedInformation=(i,first,last,accept)=>{
     return !!i&&i.previous===first&&i.role===34&&i.accept===accept&&i.play===accept&&
      [i.appearance,i.view,i.popup,i.panel,i.issued,i.scene,i.camera,i.voices,i.list,i.button,i.glyphs,i.lines,i.vertices,i.returnedView].every(positive)&&
      first<i.appearance&&i.appearance<i.view&&i.view<i.popup&&i.popup<last&&i.returnedView===last&&
      Array.isArray(i.documents)&&i.documents.length===4&&i.documents.every(positive)&&new Set(i.documents).size===4&&
      Number.isSafeInteger(i.serial)&&i.serial>=0&&positive(i.generated)&&i.generated>i.serial&&
      i.voices>1&&Number.isSafeInteger(i.original)&&i.original>=-1&&i.original<i.voices&&
      Number.isSafeInteger(i.chosen)&&i.chosen>=0&&i.chosen<i.voices&&i.chosen!==i.original&&
      Number.isSafeInteger(i.voice)&&i.voice>=0&&i.voice<=65535&&i.sample===true&&i.lines>=2&&
      i.legacyIdle===true&&i.released===true&&i.stale===true&&i.restored===true&&
      JSON.stringify(i.picks)===JSON.stringify([8,0,2,1000+i.chosen,3,4,5,6,7,3,0,accept?0:1]);
    };
    const verifiedPackageChoices=(p,join)=>{
     const {associate,associateOK,domains,domainsOK,school,schoolOK,feats,spells,spellsOK,packages,skills,finalView}=p;
     const preview=join===0&&process.env.NWNANALOG_ALLOY_CREATION_CLASS==='3'&&process.env.NWNANALOG_ALLOY_APPEARANCE_CHECK==='1';
     const info=preview&&process.env.NWNANALOG_ALLOY_INFORMATION_CHECK==='1';
     if(!preview&&p.appearance!==undefined||!info&&(p.information!==undefined||p.informationOK!==undefined))return false;
     if(join===0&&process.env.NWNANALOG_ALLOY_CREATION_CLASS==='3')return domains===undefined&&domainsOK===undefined&&
      school===undefined&&schoolOK===undefined&&feats===undefined&&spells===undefined&&spellsOK===undefined&&
      verifiedAssociate(associate,skills.returnedView,associate?.returnedView,packages,false)&&
      verifiedAssociate(associateOK,associate.returnedView,preview?p.appearance?.previous:finalView,packages,true)&&
      (!preview||verifiedAppearance(p.appearance,associateOK.returnedView,info?p.information?.previous:finalView))&&
      (!info||verifiedInformation(p.information,p.appearance.returnedView,p.informationOK?.previous,false)&&
       verifiedInformation(p.informationOK,p.information.returnedView,finalView,true));
     if(associate!==undefined||associateOK!==undefined)return false;
     if(join===1)return packages.classId===1&&domains===undefined&&domainsOK===undefined&&
      school===undefined&&schoolOK===undefined&&verifiedFeats(feats,spells?.view)&&
      verifiedSpells(spells,spells?.returnedView,packages)&&verifiedSpellCommit(spellsOK,spells,finalView,packages);
     if(join!==0||feats!==undefined||spells!==undefined||spellsOK!==undefined)return false;
     if(process.env.NWNANALOG_ALLOY_CREATION_CLASS==='10')return domains===undefined&&domainsOK===undefined&&
      verifiedSchool(school,skills.returnedView,school?.returnedView,packages,false)&&
      verifiedSchool(schoolOK,school.returnedView,finalView,packages,true)&&
      schoolOK.recommended===school.recommended&&schoolOK.chosen===school.chosen;
     return school===undefined&&schoolOK===undefined&&verifiedDomains(domains,skills.returnedView,domains?.returnedView,packages)&&
      verifiedDomainCommit(domainsOK,domains,finalView,packages);
    };
    const verifiedCreation=(p,view,connection,join)=>{
     const pair=report.chooserDrafts?.find(d=>d.connection===connection);
     return report.chooserDrafts?.length===2&&pair?.began&&pair.cancelled&&pair.draft===p?.draft&&
      p.role===15&&p.model==='pnl_chr_genm'&&p.view>view&&p.returnedView>p.finalView&&
      verifiedGender(p.gender,p.view,p.genderView)&&verifiedRace(p.race,p.genderView,p.raceView)&&verifiedSubrace(p,join)&&
      verifiedPortrait(p.portrait,p.choiceView,p.portraitView)&&verifiedClass(p.classChoice,p.portraitView,p.classView)&&
      verifiedAlignment(p.alignment,p.classView,p.alignmentView,p.classChoice.id)&&
      verifiedAttributes(p.attributes,p.alignmentView,p.attributesView,p.classChoice.id)&&
      verifiedPackages(p.packages,p.attributesView,p.packagesView,p.classChoice.id,join)&&
      verifiedSkills(p.skills,p.packagesView,join?p.feats?.view:p.skills?.returnedView,p.packages,join===1)&&
      verifiedPackageChoices(p,join)&&
      [p.draft,p.view,p.returnedView,p.scene,p.camera,p.panel,p.presents,p.issued,p.record?.panel,
       p.record?.body,p.record?.title].every(positive)&&p.record.icons===6&&p.record.fields===25&&
      Array.isArray(p.picks)&&p.picks.join(',')==='0,2,2'&&p.outside&&p.playDisabled&&p.staleChooser&&
      p.stale&&p.restored&&p.unchanged&&p.legacyIdle&&!report.nativeCreation&&!report.nativeExportRequests;
    };
    const verifiedLoading=(panels,areas,final)=>{
     if(!Array.isArray(panels)||!Array.isArray(areas)||areas.length!==3||!areas.every(positive)||
        final?.loadingRetired!==panels.length||final.loadingPanelUp!==false||final.loadingShown!==false||final.loading!=null)return false;
     let next=0,last=0,prior=0;
     for(const p of panels){
      if(!p||!Number.isSafeInteger(p.owner)||!p.owner||!Number.isSafeInteger(p.epoch)||p.retired!==prior++||
       ![p.scene,p.camera,p.panel,p.bar,p.cancel].every(positive)||new Set([p.panel,p.bar,p.cancel]).size!==3||
       p.model!=='pnl_loadscreen'||p.barModel!=='ctl_loadstatus'||p.labels!==3||
       !p.opened||!p.legacyIdle||!p.panelUp||!p.barMatched||!p.released||!p.barCleared||
       p.compact!==false||!Number.isSafeInteger(p.updates)||p.updates<0)return false;
      if(p.owner>0){
       if(p.owner<=last||p.world)return false;
       last=p.owner;
      }
      if(p.updates===0){
       if(p.presents!==0||p.issued!==0||p.only||p.world||p.hit)return false;
      }else if(!positive(p.issued)||!positive(p.presents)||p.clip!=='percentage'||
        !Number.isFinite(p.input)||p.input<0||p.input>100||!Number.isFinite(p.percent)||
        Math.abs(p.input-p.percent)>0.001||p.engineStatus!==p.percent||
        !Number.isFinite(p.sample)||!Number.isFinite(p.length)||p.length<=0||
        Math.abs(p.sample-p.engineStatus/30)>0.0001||
        !p.world&&(!p.only||!positive(p.submissions)))return false;
      if(p.epoch===-2){if(p.world)return false;continue;}
      if(p.epoch!==areas[next])return false;
      if(p.owner<0){
       if(p.owner!==-1-p.epoch||!p.world||!p.ready||!p.hit||!p.releaseOutside||
          !positive(p.detailVertices)||!positive(p.detailVisible))return false;
       ++next;
      }
     }
     return next===areas.length;
    };
    if(process.env.NWNANALOG_ALLOY_LOADING_CHECK==='1'){
     report.loadingVerified=verifiedLoading(check?.loadingPanels,[visits?.[0]?.epoch,visits?.[0]?.travel?.epoch,visits?.[1]?.epoch],last);
    }
    const splashMode=process.env.NWNANALOG_ALLOY_SPLASH_CHECK;
    if(splashMode){
     const s=check?.startupSplash;
     report.splashVerified=!!(s&&s.mode===splashMode&&s.model==='load_legal'&&s.legacyIdle&&s.guarded&&
       s.drawn&&s.released&&[s.view,s.scene,s.camera,s.panel,s.issued,s.textures,s.menuIssued].every(positive)&&
       (splashMode==='full'?s.opaque&&s.shared:splashMode==='click'&&s.skipped&&!s.shared)&&
       last?.startupSplash===null);
    }
    const picks=report.chooserAdmissions;
    report.chooserVerified=!!(report.connectVerified&&Array.isArray(check?.choosers)&&check.choosers.length===2&&
     Array.isArray(picks)&&picks.length===2&&check.choosers.every((p,i)=>{
      const c=p?.confirm,r=p?.row,a=picks[i],join=rows[i+2],sheet=p?.record;
      return p?.role===13&&p.model==='pnl_pre_playmod'&&p.view===join.chooserView&&p.view>(join.waitingView??join.view)&&
       p.connection===join.connection&&p.legacyIdle&&p.ack&&p.preview&&p.play&&p.stale&&p.retired&&
       [p.scene,p.camera,p.panel,p.view,p.issued,p.presents,p.count,p.requestId].every(positive)&&
       p.index>=0&&Number.isSafeInteger(p.index)&&p.index<p.count&&p.slot===1000+p.index&&p.pregenerated&&
       Number.isSafeInteger(p.wheel)&&p.wheel>=0&&Array.isArray(p.picks)&&
       p.picks.join(',')===(p.filterClick?'5,':'')+p.slot+',3'&&
       r?.index===p.index&&r.model==='ctl_pre_btn_char'&&r.clip==='checkedup'&&r.portrait&&
       [r.nameText,r.nameVertices,r.captionText,r.captionVertices,r.button].every(positive)&&r.recipe>=0&&
       verifiedCreation(p.creation,p.view,p.connection,i)&&verifiedLobbyPages(p.lobbyPages,p.connection)&&verifiedRecordTabs(p.recordTabs)&&sheet?.accepted&&sheet.clipped&&sheet.icons===6&&sheet.tabs===4&&sheet.fields>=24&&sheet.fields<=25&&
       [sheet.scene,sheet.panel,sheet.body,sheet.title,sheet.portrait,sheet.vertices,sheet.lines,sheet.viewport].every(positive)&&
       (sheet.total<=sheet.viewport||sheet.top>0&&p.detailWheel>0)&&
       c?.role===14&&positive(c.presents)&&positive(c.issued)&&c.view>p.view&&c.dismiss===['escape','cancel'][i]&&
       c.covered&&c.stale&&c.unchanged&&a?.connection===p.connection&&a.requestId===p.requestId&&a.installed&&a.preview;
     }));
   }
   const complete=(!traceHudTravel||report.alloyBackpackCheck.complete)&&(!connectTrial||report.chooserVerified&&report.loadingVerified!==false&&report.splashVerified!==false)&&(!optionsGearTrial||report.optionsGearVerified)&&(!voiceMenuTrial||report.voiceMenuVerified)&&expiryComplete&&effectComplete&&lightsComplete&&queueComplete&&chatComplete&&itemComplete&&released&&displayComplete(first)&&walked&&pickedActor&&previewed&&examined&&highlighted&&traveled&&phasesComplete&&check?.success===true&&!check.failure&&check.step==='disconnected'&&
    Number.isSafeInteger(check.screen)&&check.screen>=0&&
    Array.isArray(visits)&&visits.length===2&&rendered(first,0)&&rendered(visits[1],2)&&switchedGrass(visits[1])&&visits[0].connection!==visits[1].connection&&
    grassReleased(last?.grass)&&last?.glow?.roots===0&&last.glow.quads===0&&last.glow.resident===false&&
    last.worldScene===0&&last.glow.scene===0&&last.glow.texture===''&&last.glow.axis===0&&
    last.particles?.emitters===0&&last.particles.liveEmitters===0&&last.particles.particles===0&&
    last.particles.gpuParticles===0&&last.particles.gpuGroups===0&&
    last.retired===visits.length+1+Number(itemCheck)+Number(levelSchoolTrial)&&last.generation===-1&&last.tiles===0&&last.textures===0&&last.actors===0&&last.actorParts===0&&last.pieces===0&&last.plt===0&&
    last.props===0&&last.propParts===0&&last.placeableLights===0&&last.surfaceVisible===false&&last.poseOwners===0&&
    last.shadows?.boundMaps===0&&last.shadows.currentBound===0&&last.shadows.departing===0&&last.shadows.cascades===0&&last.faults===0;
   if(!complete||report.failure||value.failure||value.success!==true||value.clean_exit!==true||
      value.protocol_finish_ack!==true||value.workers_remaining!==0||report.nativeExit!==0||report.forcedNativeStop){
    report.success=false;report.failure??='Alloy live check or clean shutdown was incomplete';
   }
   }
  }
  if(denseRendererTrial){
   // A normal close from the menu can succeed without completing the trial.
   const check=value.dense_renderer_check??null,visits=check?.visits,custom=process.argv.includes('--custom-renderer');
   report.denseRendererCheck=check;
   const walk=visits?.[0]?.walk;
   // The first visit issues one 1.5-unit click. Compare settled displacements in world units.
   const walked=walk?.success===true&&Number.isSafeInteger(walk.frames)&&walk.frames>0&&
    [walk.server_distance,walk.display_distance].every(d=>Number.isFinite(d)&&d>0.2&&d<2)&&
    Math.abs(walk.server_distance-walk.display_distance)<=0.25;
   const first=visits?.[0],travel=first?.travel;
   const orbit=first?.orbit;
   const turned=orbit?.success===true&&orbit.frames===120&&Number.isSafeInteger(orbit.changed_frames)&&
    orbit.changed_frames>=100&&orbit.changed_frames<=orbit.frames&&Number.isFinite(orbit.peak_degrees)&&
    orbit.peak_degrees>=1&&orbit.peak_degrees<=180&&Number.isFinite(orbit.end_degrees)&&
    orbit.end_degrees>=0&&orbit.end_degrees<orbit.peak_degrees*0.5&&
    ['mean','p95','p99'].every(k=>Number.isFinite(orbit.wall_ms?.[k])&&orbit.wall_ms[k]>0);
   // Only intervals with observed actor displacement AND a camera turn count.
   // Preserve the actual population and shadow range for matched comparisons.
   const busy=first?.busy;
   const combined=busy?.success===true&&Number.isSafeInteger(busy.frames)&&busy.frames>=15&&
    Number.isSafeInteger(busy.moving_frames)&&busy.moving_frames>=busy.frames&&
    [busy.server_distance,busy.display_distance].every(d=>Number.isFinite(d)&&Math.abs(d-3)<=0.25)&&
    Math.abs(busy.server_distance-busy.display_distance)<=0.25&&
    Number.isFinite(busy.peak_degrees)&&busy.peak_degrees>=1&&busy.peak_degrees<=180&&
    Number.isFinite(busy.end_degrees)&&busy.end_degrees>=0&&busy.end_degrees<busy.peak_degrees*0.5&&
    [busy.instances_min,busy.instances_max,busy.shadow_min,busy.shadow_max].every(Number.isSafeInteger)&&
    busy.instances_min>0&&busy.instances_max>=busy.instances_min&&busy.shadow_min>=0&&
    busy.shadow_max>=busy.shadow_min&&busy.shadow_max<=4&&
    ['mean','p95','p99'].every(k=>Number.isFinite(busy.wall_ms?.[k])&&busy.wall_ms[k]>0)&&
    (!first.particles?.enabled||[busy.particle_members,busy.particle_draws,busy.particle_vertices,busy.particle_generations]
     .every(n=>Number.isSafeInteger(n)&&n>0));
   const interaction=first?.interaction;
   const tab=interaction?.tab;
   const tabVerified=tab?.success===true&&tab.cleared===true&&
    [tab.eligible,tab.marked,tab.owners,tab.parts].every(Number.isSafeInteger)&&
    tab.eligible>=tab.marked&&tab.marked>=tab.owners&&tab.owners>=2&&tab.parts>=tab.owners&&
    (!custom||(tab.rejected_stale===true&&Number.isSafeInteger(tab.rgb_pixels)&&tab.rgb_pixels>0));
   const examined=tabVerified&&interaction?.success===true&&interaction.cleared===true&&
    Number.isSafeInteger(interaction.picked)&&interaction.picked>=0&&interaction.picked===interaction.hovered&&
    interaction.picked===interaction.examined&&Number.isSafeInteger(interaction.parts)&&interaction.parts>0&&
    (!custom||(interaction.rejected_stale===true&&Number.isSafeInteger(interaction.rgb_pixels)&&interaction.rgb_pixels>0));
   const particles=visit=>{
    const p=visit?.particles;
    if(!p||p.custom!==custom||typeof p.enabled!=='boolean')return false;
    if(!p.enabled)return true;
    const positive=key=>Number.isSafeInteger(p[key])&&p[key]>0;
    return ['members','draws','vertices','generation'].every(positive)&&
     (!custom||visit.draw?.particle_stream===true&&positive('rgb_pixels'));
   };
   const grass=visit=>{
    const g=visit?.grass;
    if(!g||![0,1,2].includes(g.mode)||!Number.isFinite(g.density)||g.density<0||g.enabled!==(g.mode!==0&&g.density>0))return false;
    if(!custom||!g.enabled)return true;
    return [g.rgb_pixels,visit.draw?.grass_draws,visit.draw?.grass_vertices].every(n=>Number.isSafeInteger(n)&&n>0);
   };
   const mapped=visit=>{
    const map=visit.map;
    return map?.success===true&&map.marker===true&&
     [visit.epoch,visit.area_id,visit.controlled_id,map.view,map.prior_view,map.tiles,map.explored].every(Number.isSafeInteger)&&
     map.view>map.prior_view&&map.view>=0&&map.tiles===map.explored&&map.tiles>0&&map.tiles<=100&&
     Array.isArray(map.scope)&&map.scope.length===3&&map.scope[0]===visit.epoch&&map.scope[1]===visit.area_id&&
     map.scope[2]===visit.controlled_id&&visit.controlled_id>=0;
   };
   const rendered=visit=>Number.isSafeInteger(visit?.connection)&&visit.disabled_3d===custom&&
    mapped(visit)&&particles(visit)&&grass(visit)&&
    (!custom||visit.draw?.player===true&&['tiles','placeables','draws','actors','actor_parts'].every(key=>Number.isSafeInteger(visit.draw[key])&&visit.draw[key]>0));
   const changedArea=travel?.success===true&&travel.connection===first.connection&&
    [first.epoch,travel.epoch,first.area_id,travel.area_id].every(Number.isSafeInteger)&&
    travel.epoch>first.epoch&&travel.area_id!==first.area_id&&rendered(travel);
   const complete=walked&&turned&&combined&&examined&&changedArea&&check?.success===true&&!check.failure&&check.step==='disconnected'&&check.screen===Number(nativeScreen)&&
    check.custom===custom&&(value.custom_renderer===true)===custom&&Array.isArray(visits)&&visits.length===2&&
    visits.every(rendered)&&
    visits[0].connection!==visits[1].connection;
   if(!complete||report.failure||value.failure||value.success!==true||value.clean_exit!==true||value.protocol_finish_ack!==true||
      value.workers_remaining!==0||report.nativeExit!==0||report.forcedNativeStop){
    report.success=false;report.failure??='DensePerf renderer trial or clean shutdown was incomplete';
   }
  }
  if(value.runtime_features?.valid===false){report.success=false;report.failure='Native feature configuration rejected: '+(value.runtime_features.errors??[]).join('; ');if(startupFeatureManifest){startupFeatureManifest.nativeStartup=value.runtime_features;startupFeatureManifest.verification={status:'rejected',errors:value.runtime_features.errors??[]};await fs.writeFile(output.replace(/\.json$/,'.startup.json'),JSON.stringify(startupFeatureManifest,null,2)+'\n');}}
  if(directHandoffCheck){await directHandoffHarness.flushDiagnostics();directHandoffHarness.terminal({nativeExit:report.nativeExit,disconnected:!session||session.closed===true,workersRemaining:value.workers_remaining,forcedStop:Boolean(report.forcedNativeStop)});report.directHandoff=directHandoffHarness.snapshot();report.directHandoffProof=directHandoffHarness.evaluate();if(!report.directHandoffProof.success||!value.success||value.protocol_finish_ack!==true||report.failure){report.success=false;report.failure??='Current direct-route handoff evidence rejected';}directHandoffHarness.close();}
  if(creationApplyDiagnostic){report.creationNativeRuntimeTrace=value.creation_runtime_trace??null;if(!require('./native-creation-apply-diagnostic.cjs').runtimeTraceReady(report.creationNativeRuntimeTrace)){report.success=false;report.failure??='Owned native diagnostic trace did not retain valid armed evidence';}}
  if(movieTrial){
   const movie=report.movie=value.startup_movie;
   if(!movie?.released||!movie.legacyIdle||!movie.workerGone||!movie.clips?.some(c=>c.maxPcm>0)||movie.retired!==4||movie.clips?.length!==4||movie.drawn<8||
      !(movie.menuIssued>0)||value.workers_remaining!==0||value.protocol_finish_ack!==true){
    report.success=false;
    report.failure??=value.failure??'Incomplete CX startup movie lifetime';
   }
  }
  if(menuExitCheck){report.menuExitCheck=value.menu_exit_check;report.success=report.success&&value.menu_exit_check?.success===true&&value.clean_exit===true&&value.gameplay_success===false;}
  if(actionCheck&&(!report.actions?.success||!report.exportedCharacter||!creationCheck&&!headlessPlayersCheck&&!report.characterPreviewProof?.success))report.success=false;
 if(actionNuiObserverCheck&&nuiObserverLogStart&&report.actions?.success){
  const log=nuiObserverLogStart.file;
  const bytes=await fs.realpath(log)===log&&(await fs.stat(log)).size<=4194304?await fs.readFile(log):Buffer.alloc(0);
  const sameLog=bytes.length<=4194304&&crypto.createHash('sha256').update(bytes.subarray(0,nuiObserverLogStart.offset)).digest('hex')===nuiObserverLogStart.sha256;
  const marks=sameLog?(bytes.subarray(nuiObserverLogStart.offset).toString('utf8').match(/\bNWN427_(?:RESOURCE_REQUEST|OPEN_BINDS|UNKNOWN_RECEIVED|UNKNOWN_REAL|CLOSE)\b/g)??[]):[];
  const expected=['NWN427_RESOURCE_REQUEST','NWN427_OPEN_BINDS',...(nuiObserverVersion===1?['NWN427_UNKNOWN_RECEIVED','NWN427_UNKNOWN_REAL']:[]),'NWN427_CLOSE'];
  report.nuiObserverServerCallbacks={success:marks.length===expected.length&&marks.every((marker,index)=>marker===expected[index]),markers:marks};
  if(!report.nuiObserverServerCallbacks.success){report.success=false;report.failure??='Owned original-server NUI callback sequence was not verified';}
 }
  if(actionAssociateRecordCheck){
   const {NativeMessageReader}=await import('../../src/native_message.js');
   const target=report.actions?.checks?.find(row=>row.passed&&row.label==='Authoritative owned associate retains its source Record target')?.details?.targetId;
   report.associateRecordLifecycle=associateRecordLifecycle.result(value,report.nativeExit);
   report.associateRecordServerProof=require('./native-associate-record-proof.cjs').associateRecordProof({wire:report.associateRecordWireSent,target,actions:report.actions?.success===true&&report.associateRecordIdentityPreflight?.distinct===true,lifecycle:report.associateRecordLifecycle.success},NativeMessageReader);
   if(!report.associateRecordServerProof.success||report.failure){report.success=false;report.failure??='Composed original-server target Record outcome/lifecycle was not verified';}
  }
  if(actionQuickbarCheck&&!report.quickbarMacroPersistence?.success){report.success=false;report.failure??='Original-server macro QBList persistence was not verified';}
  if(actionNpcCombatCheck){
   report.npcCombatLifecycle=npcCombatLifecycle.result(value,report.nativeExit);
   report.npcCombatServerProof=require('./native-npc-combat-proof.cjs').npcCombatProof({received:report.npcCombatReceived,stimuli:report.npcCombatStimuli,actions:report.actions,lifecycle:report.npcCombatLifecycle.success});
   if(!report.npcCombatServerProof.success||!report.npcCombatIdentityPreflight?.distinct||!report.actionCharacter?.uploadedUnchanged||report.actionCharacter.originalSha256!==report.actionCharacter.uploadedSha256||report.failure){report.success=false;report.failure??='Original NPC attack/model/facing/stop outcome, exact PC upload, participant audit or completion lifecycle was not verified';}
  }
  if(actionPolymorphCheck){
   const {NativeMessageReader}=await import('../../src/native_message.js'),wire=report.polymorphWireSent??[],events=report.polymorphAppearanceEvents??[];
   for(const row of wire){const bytes=Uint8Array.from(row.bytes),reader=new NativeMessageReader(1);reader.setReadMessage(bytes.subarray(3),bytes.length-3,0xffffffff,1);row.actorId=reader.readObjectIdClient();row.valid=reader.messageReadOverflow()===0&&reader.messageReadUnderflow()===0;delete row.bytes;}
   const baseline=wire[0]?.beforeAppearance,form=report.actionFixture.appearance;
   report.polymorphServerProof={success:wire.length===3&&wire.every(row=>row.valid&&row.actorId===row.controlledId)&&Number.isInteger(baseline)&&baseline!==form&&wire[1].beforeAppearance===form&&wire[2].beforeAppearance===form&&events.some(row=>row.appearance===baseline&&row.at>=wire[1].at&&row.at<wire[2].at),baseline,form,wire,events,source:'Decoded original Input6/30 actor packets, actual original-server appearance updates and native physical-control/query assertions. There is no synthetic cancel acknowledgment.'};
   if(!report.polymorphServerProof.success){report.success=false;report.failure??='Original-server shape/reversion outcomes were not verified';}
  }
  if(actionCombatPresentationCheck){
   report.combatPresentationLifecycle=combatCheckLifecycle.result(value,report.nativeExit);
   if(!report.combatPresentationLifecycle.success||report.failure){report.success=false;report.failure??='Owned combat completion/ACK lifecycle was not verified';}
   const {NativeMessageReader}=await import('../../src/native_message.js'),wire=report.combatPresentationWireSent??[];
   for(const row of wire){const bytes=Uint8Array.from(row.bytes),reader=new NativeMessageReader(1);reader.setReadMessage(bytes.subarray(3),bytes.length-3,0xffffffff,1);if(row.minor===18){row.spellId=reader.readDword();row.classIndex=reader.readByte();row.domainLevel=reader.readByte();row.metamagic=reader.readByte();row.flags=reader.readByte();if(row.flags&1)row.targetId=reader.readObjectIdClient();if(row.flags&2)row.position=[reader.readFloat(),reader.readFloat(),reader.readFloat()];row.targetType=reader.readWord();}else if(row.minor===20){row.actionId=reader.readWord();row.groupId=reader.readWord();}else row.targetId=reader.readObjectIdClient();row.valid=reader.messageReadOverflow()===0&&reader.messageReadUnderflow()===0;delete row.bytes;}
   const cast=wire.find(row=>row.minor===18&&row.valid&&row.spellId===100&&Number.isInteger(row.targetId)&&row.targetId!==0x7f000000),attack=cast?wire.find(row=>row.minor===2&&row.valid&&row.targetId===cast.targetId&&row.at>=cast.at):null,cancel=attack?wire.find(row=>row.minor===20&&row.valid&&row.actionId===3&&row.at>=attack.at):null,received=report.combatPresentationReceived??[];
   const actualCast=Boolean(cast)&&received.some(row=>row.cast?.spell===100&&row.cast?.target===cast.targetId&&row.at>=cast.at),actualAttack=Boolean(attack)&&received.some(row=>row.attacks>0&&row.at>=attack.at);
   report.combatPresentationServerProof={success:Boolean(cast&&attack&&cancel&&actualCast&&actualAttack&&report.actions?.success),wire,received,source:'Actual native spellbook/world target input; decoded6/18,6/2,6/20 and original-server cast/attack records, consumed preparation/private native pose/facing/cancel assertions. No GPU/pixel/full-combat claim.'};
   if(!report.combatPresentationServerProof.success){report.success=false;report.failure??='Original-server combat presentation outcomes were not verified';}
  }
  if(actionWorldRadialCheck){
   const {NativeMessageReader}=await import('../../src/native_message.js'),wire=report.worldRadialWireSent??[];
   for(const row of wire){const bytes=Uint8Array.from(row.bytes),reader=new NativeMessageReader(1);reader.setReadMessage(bytes.subarray(3),bytes.length-3,0xffffffff,1);if(row.minor===20){row.actionId=reader.readWord();row.groupId=reader.readWord();}else row.targetId=reader.readObjectIdClient();row.valid=reader.messageReadOverflow()===0&&reader.messageReadUnderflow()===0;delete row.bytes;}
   const talk=wire.find(row=>row.minor===8&&row.valid&&row.targetId!==0x7f000000),attack=wire.find(row=>row.minor===2&&row.valid&&row.targetId===talk?.targetId&&row.at>=talk.at),cancel=wire.find(row=>row.valid&&row.at>=attack?.at&&(row.minor===2&&row.targetId===0x7f000000||row.minor===20&&row.actionId===3));
   const outcome=report.actions?.checks?.find(row=>row.passed&&row.label==='Original server retires the attack queue after physical native cancellation');
   report.worldRadialServerProof={success:Boolean(talk&&attack&&cancel&&outcome),wire,source:'Physical native target Talk/Attack and eligible Disengage or actual queue cancellation, exact decoded6/8,6/2,6/20 packets and received original-server dialog/feedback/action queue retirement. No synthetic gameplay acknowledgment; unexercised Disengage UI is recorded explicitly.'};
   if(!report.worldRadialServerProof.success){report.success=false;report.failure??='Original-server world radial outcomes were not verified';}
  }
  if(actionQuickbarCheck){
   const {NativeMessageReader}=await import('../../src/native_message.js'),requests=[];
   for(const wire of report.quickbarWireSent??[])if(wire.major===12&&wire.complete){const bytes=Uint8Array.from(wire.bytes),reader=new NativeMessageReader(1);reader.setReadMessage(bytes.subarray(3),bytes.length-3,0xffffffff,1);const itemId=reader.readObjectIdClient(),destinationId=reader.readObjectIdClient(),slot=wire.minor===1?reader.readDword():undefined;requests.push({at:wire.at,minor:wire.minor,itemId,destinationId,slot});}
   const trace=report.quickbarItemTrace??[],rows=[];
   for(const id of quickbarTestItemIds){const request=requests.find(row=>row.itemId===id&&row.minor===7),removed=trace.find(row=>row.kind==='inventory-result'&&row.itemId===id&&row.minor===7&&row.success===true&&!row.alternate&&row.at>=request?.at),restore=requests.find(row=>row.itemId===id&&row.minor===1&&row.at>=removed?.at),attached=trace.find(row=>row.kind==='inventory-result'&&row.itemId===id&&row.minor===1&&row.success===true&&!row.alternate&&row.at>=restore?.at),preflight=trace.find(row=>row.direction==='client-preflight'&&row.item?.id===id&&row.operation==='unequip'),slot=preflight?.item?.inventoryEquipmentSlot;
    rows.push({itemId:id,slot,success:Boolean(request&&removed&&restore&&attached&&Number.isInteger(slot)&&removed.itemState?.equipmentOwnerId==null&&removed.itemState?.equippedSlots.length===0&&attached.itemState?.equipmentOwnerId===preflight.item.equipmentOwnerId&&attached.itemState?.equippedSlots.includes(slot)&&restore.slot===slot),unequipSendToResultMs:removed&&request?removed.at-request.at:null,equipSendToResultMs:attached&&restore?attached.at-restore.at:null,unequipState:removed?.itemState,equipState:attached?.itemState});}
   report.quickbarItemServerProof={success:rows.length===1&&rows.every(row=>row.success)&&!(report.commandErrors??[]).some(row=>row.kind==='item-action'),rows,requests,source:'Exact original-server12/7 and12/1 responses matched by itemID/order to decoded outgoing native packets and post-receive canonical equipment state; no repository coordinates inferred'};
   if(!report.quickbarItemServerProof.success){report.success=false;report.failure??='Original-server item-specific equipment/cache outcomes were not verified';}
   const associateRequests=[];
   for(const wire of report.quickbarWireSent??[])if(wire.major===6&&wire.minor===27&&wire.complete){const bytes=Uint8Array.from(wire.bytes),reader=new NativeMessageReader(1);reader.setReadMessage(bytes.subarray(3),bytes.length-3,0xffffffff,1);associateRequests.push({at:wire.at,targetId:reader.readObjectIdClient(),command:reader.readInt()});}
   const windowRequests=[];
   for(const wire of report.quickbarWireSent??[])if(wire.major===13&&[1,2].includes(wire.minor)&&wire.complete){const bytes=Uint8Array.from(wire.bytes),reader=new NativeMessageReader(1);reader.setReadMessage(bytes.subarray(3),bytes.length-3,0xffffffff,1);windowRequests.push(wire.minor===1?{at:wire.at,minor:1,open:reader.readBool()!==0,ownerId:reader.readObjectIdClient()}:{at:wire.at,minor:2,panel:reader.readByte(),self:reader.readBool()!==0});}
   const associate=associateRequests.find(row=>row.command===-19),opened=(report.quickbarAssociateWindows??[]).find(row=>row.open&&row.ownerId===associate?.targetId&&row.at>=associate?.at),presented=report.actions?.checks?.find(row=>row.passed&&row.label==='Canonical and actual alternate inventory retain the received associate owner'),paged=report.actions?.checks?.find(row=>row.passed&&row.label==='Actual original alternate page controls present the current received second-page row'),page=windowRequests.find(row=>row.minor===2&&row.panel===1&&!row.self&&row.at>=opened?.at),close=windowRequests.find(row=>row.minor===1&&!row.open&&row.ownerId===associate?.targetId&&row.at>=page?.at);
   report.quickbarAssociateServerProof={success:Boolean(associate&&opened&&presented&&presented.details?.speakerId===associate.targetId&&paged&&page&&close),requests:associateRequests,opened,presented,paged,windowRequests,sendToWindowMs:associate&&opened?opened.at-associate.at:null,inventoryEvents:report.quickbarAssociateInventory??[],source:'Decoded outgoing6/27 signed command/target, actual original server13/1 owner and lower r/i disclosure, current native alternate row/page view, original self=false13/2 and exact-owner13/1 close notification. Close/layout reflection are client-owned, not server acknowledgments.'};
   if(!report.quickbarAssociateServerProof.success){report.success=false;report.failure??='Original-server bound associate inventory outcome was not verified';}
  }
  if(actionLobbyPagesCheck&&!report.lobbyPages?.success)report.success=false;
  if(actionLocalDeleteCheck&&!report.localDelete?.success)report.success=false;
  if(levelSourceCheck&&(!report.levelUpSourceProof?.success||report.levelUpSourceProof.sourceOnly!==true||!report.levelUpSourceFixture?.originalInputUnchanged||!report.levelUpSourceExport))report.success=false;
  if(scriptFloatingCheck&&!report.scriptFloatingProof?.success)report.success=false;
  if(scriptFloatingVisual&&(!report.visualReady||!report.visualFinished||!value.success||value.workers_remaining!==0||value.protocol_finish_ack!==true||report.forcedNativeStop)){report.success=false;report.failure??='Distinct visual inspection lifecycle was incomplete';}
  if(scriptFloatingVisual){report.native.movementAcceptance=false;report.native.pixelAcceptance=false;report.native.performanceAcceptance=false;}
  if(creationCheck&&(!report.creationProof?.success||!(creationReconnectFrom?report.creationReconnectSelection?.success&&!report.nativeCreation:report.nativeCreation?.nativeGenerated)||!report.creationPostAdmissionExportComplete||!report.exportedCharacter?.classes?.some(row=>row.level===1)))report.success=false;
  if(creationCheck&&report.creationProof?.expected){const e=report.creationProof.expected,c=report.exportedCharacter;if(!c?.classes.some(row=>row.id===e.classId&&row.level===1&&row.domain1===(e.domains?.[0]??null)&&row.domain2===(e.domains?.[1]??null)&&row.school===e.school)||!e.known.every(id=>c.known[e.classId]?.includes(id))||!e.feats.every(id=>c.feats.includes(id)))report.success=false;}
  if(creationCheck&&report.creationProof?.expected&&'skills'in report.creationProof.expected){const expected=report.creationProof.expected.skills,actual=report.exportedCharacter?.skills;report.creationSkillRanksMatch=Array.isArray(expected)&&Array.isArray(actual)&&expected.length===actual.length&&expected.every((rank,index)=>rank===actual[index]);if(!report.creationSkillRanksMatch)report.success=false;}
  if(creationCheck&&report.creationProof?.expected&&'gender'in report.creationProof.expected){report.creationGenderMatch=Number.isInteger(report.creationProof.expected.gender)&&report.creationProof.expected.gender===report.exportedCharacter?.gender;if(!report.creationGenderMatch)report.success=false;}
  if(creationCheck&&report.creationProof?.expected&&'goodEvil'in report.creationProof.expected){const e=report.creationProof.expected,c=report.exportedCharacter;report.creationAlignmentMatch=Number.isInteger(e.goodEvil)&&Number.isInteger(e.lawChaos)&&e.goodEvil===c?.goodEvil&&e.lawChaos===c?.lawChaos;if(!report.creationAlignmentMatch)report.success=false;}
  if(creationCheck&&report.creationProof?.expected&&'abilities'in report.creationProof.expected){const expected=report.creationProof.expected.abilities,actual=report.exportedCharacter?.abilities;report.creationAbilityScoresMatch=Array.isArray(expected)&&Array.isArray(actual)&&expected.length===6&&actual.length===6&&expected.every((score,index)=>Number.isInteger(score)&&score===actual[index]);if(!report.creationAbilityScoresMatch)report.success=false;}
  if(creationCheck&&report.creationProof?.expected&&'race'in report.creationProof.expected){const e=report.creationProof.expected,c=report.exportedCharacter;report.creationRaceMatch=Number.isInteger(e.race)&&e.race===c?.race&&e.subrace===c?.subrace&&e.age===c?.age&&e.appearance===c?.appearance&&e.biography===c?.biography;if(!report.creationRaceMatch)report.success=false;}
  if(creationCheck&&report.creationProof?.expected){report.creationTailExportProof=require('./native-creation-export-proof.cjs').compare(report.creationProof.expected,report.creationExportDetails??{});if(!report.creationTailExportProof.success)report.success=false;}
  if(creationCheck&&report.creationProof?.expected){report.creationHpProof=require('./native-creation-hp-proof.cjs').compare(report.creationProof.expected.hitpoints,report.nativeCreation?.hitpoints??null,report.creationExportHitpoints??null,Boolean(creationReconnectFrom),report.creationAuthoritativeHitpoints??null);if(!report.creationHpProof.success){report.success=false;report.failure??='Uploaded/exported original HP cache fields or SHORT types differ';}}
  if(creationCheck&&arg('creation-class')==='cleric'&&report.creationProof?.expected){const classProof=require('./native-creation-class-proof.cjs'),expected=report.creationProof.expected;report.creationDivineClassProof={source:creationReconnectFrom?null:classProof.verifySource(report.nativeCreation?.classFields,expected),exported:classProof.verifyExport(report.creationExportClassFields,expected)};if(!creationReconnectFrom&&!report.creationDivineClassProof.source.success||!report.creationDivineClassProof.exported.success){report.success=false;report.failure??='Cleric source/export class/domain/divine field proof differs';}}
  if(creationCheck){report.creationWireProof=require('./native-creation-wire-proof.cjs').creationWireProof({wire:report.creationWireSent,vault:Boolean(creationDirectory),reconnect:Boolean(creationReconnectFrom),selection:report.creationReconnectSelection});if(!report.creationWireProof.success){report.success=false;report.failure??='Original creation/selection transport subtype was not verified';}}
  if(localCheck&&!directHandoffCheck&&!recordLoading&&!scriptFloatingOwned&&(!value.success||value.workers_remaining!==0||!value.protocol_finish_ack||!(report.localWalkDistance>0.2)||!(report.authoritativeDistance>0.2&&report.authoritativeDistance<2)))report.success=false;
  if(scriptFloatingCheck){report.scriptFloatingNativeExit=scriptFloatingHarness.nativeExit(value,report.scriptFloatingEndScopeCurrent);report.native.gameplaySuccess=value.gameplay_success;report.native.movementAcceptance=false;report.native.pixelAcceptance=false;if(!report.scriptFloatingNativeExit.success){report.success=false;report.failure??='Dedicated ScriptFloating native lifecycle/readiness proof rejected';}}
  if(localCheck&&recordLoading&&(!value.playable||!value.object_visuals_complete||value.workers_remaining!==0||!value.protocol_finish_ack||!report.loadingRecording?.complete||!report.loadingCheck))report.success=false;
  if(localCancelCheck&&(!report.cancelCheck?.peerClosed||report.cancelCheck.elapsedMs>1000||value.session_cancel_probes!==1))report.success=false;
  const expectedRetirements=localCycles-1+(localStreamAbort?1:0);
  if(localCheck&&!directHandoffCheck&&!recordLoading&&((report.localCycles?.length??0)!==localCycles||localStreamAbort&&(report.localAbortedCycles?.length??0)!==1||localCycles>1&&((value.stale_input_probes??0)!==expectedRetirements||(value.stale_session_messages??0)<4*expectedRetirements||(report.retiredCommands??[]).filter(row=>row.kind==='walk').length!==expectedRetirements)))report.success=false;
 }catch{report.success=false;report.failure??='Native result is unavailable';}
 if(/SCRIPT ERROR|^ERROR:|ObjectDB instances leaked|resources still in use/m.test(report.engineErrors??'')){report.success=false;report.failure??='Native engine or lifetime errors';}
 if(debuggerCheck){const debug=await fs.readFile(path.join(project,'reports',run+'.cdb.log'),'utf8').catch(()=>'');report.debuggerArmed=/^NATIVE_SESSION_ARMED\r?$/m.test(debug);report.nativeException=/^NATIVE_SESSION_EXCEPTION\r?$/m.test(debug);if(!report.debuggerArmed||report.nativeException){report.success=false;report.failure??='Native debugger evidence failed';}}
 report.sourceUnchanged=true;for(const[file,digest]of Object.entries(report.sourceSha256??{}))if(crypto.createHash('sha256').update(await fs.readFile(trialSource(file))).digest('hex')!==digest)report.sourceUnchanged=false;
 if(!report.sourceUnchanged){report.success=false;report.failure??='Native sources changed during the check';}
 if(characterPreviewStore&&(!characterPreviewStore.closed||characterPreviewStore.files.size||report.characterPreviewCleanupFailed))report.success=false;
 report.loadedProtocolModules=[...loaded].filter(file=>file.startsWith(root+path.sep)).map(file=>path.relative(root,file).replaceAll('\\','/')).sort();
 report.unpinnedProtocolModules=report.loadedProtocolModules.filter(file=>!Object.hasOwn(report.sourceSha256??{},path.relative(project,path.join(root,file)).replaceAll('\\','/')));
 if(localCheck&&report.unpinnedProtocolModules.length){report.success=false;report.failure??='Observed protocol modules lacked an initial source pin';}
 await sessionFailureJournal.settled();
 await crashContext.close();
 await networkApplicationJournal.close();
 await debugAssertJournal.close();
 if(creationApplyDiagnostic){creationApplyDiagnostic.boundary('host','report:write',{ending,success:report.success===true});report.creationApplyDiagnostic=creationApplyDiagnostic.summary();}await fs.writeFile(output,JSON.stringify(report,null,2)+'\n',{flag:'wx'});console.log(JSON.stringify({success:report.success,failure:report.failure,report:output}));process.exit(report.success?0:1);
}
(async()=>{
 const chunks=[];let inputBytes=0;for await(const chunk of process.stdin){inputBytes+=chunk.length;if(inputBytes>65536)throw Error('Private native startup request exceeds bound');chunks.push(chunk);}
 let startup;try{startup=JSON.parse(Buffer.concat(chunks).toString('utf8'));}finally{for(const chunk of chunks)chunk.fill(0);}
 if(loginTrial){
  const trial=process.env.NWN_DEVELOPMENT_DATA;
  if(!trial||path.dirname(trial)!==path.join(root,'.cache','alloy-host','trial-profiles')||
     !path.basename(trial).startsWith('login-')||startup.settingsDirectory!==path.join(trial,'Roaming','nwn-model-viewer-research')||
     !startup.userDirectory.startsWith(path.join(trial,'Documents')+path.sep)||startup.cdKey||startup.barterPeerCdKey||
     startup.settings.hasSavedCdKey||startup.settings.hasLegacyCdKey||startup.settings.activeProfileId||startup.settings.loginProfiles.length)
   throw Error('Offline login check expected a new empty profile directory');
 }
 let savedKey=startup.cdKey??'';delete startup.cdKey;
 if(actionAssociateRecordCheck){
  const auditPath=await fs.realpath(associateRecordAudit),ownedRoot=await fs.realpath(path.join(project,'.cache/associate-record-gui-server-tests'));
  if(!auditPath.startsWith(ownedRoot+path.sep)||path.basename(auditPath)!=='auth-config-audit.json'||(await fs.stat(auditPath)).size>65536)throw Error('Associate Record audit escapes its owned evidence');
  const audit=JSON.parse(await fs.readFile(auditPath,'utf8')),reference=audit.records?.find(row=>row.label==='accepted_npc14')?.participantPublicTagHash;
  if(!/^[a-f0-9]{64}$/.test(reference??''))throw Error('Associate Record reference identity is unavailable');
  const {publicCdKey}=await import('../../electron/network_login_identity.mjs');
  const publicId=publicCdKey(savedKey);if(publicId.length!==8)throw Error('Associate Record protected participant identity is unavailable');
  const publicIdentityHash=crypto.createHash('sha256').update(publicId).digest('hex');
  report.associateRecordIdentityPreflight={distinct:publicIdentityHash!==reference,publicIdentityHash,referenceMainPublicIdentityHash:reference};
  if(!report.associateRecordIdentityPreflight.distinct)throw Error('Associate Record explicit participant matches the busy reference identity');
 }
 if(actionNpcCombatCheck){
  const auditPath=await fs.realpath(npcCombatAudit),ownedRoot=await fs.realpath(path.join(project,'.cache/associate-record-gui-server-tests'));
  if(!auditPath.startsWith(ownedRoot+path.sep)||path.basename(auditPath)!=='auth-config-audit.json'||(await fs.stat(auditPath)).size>65536)throw Error('NPC combat audit escapes its owned evidence');
  const audit=JSON.parse(await fs.readFile(auditPath,'utf8')),reference=audit.records?.find(row=>row.label==='accepted_npc14')?.participantPublicTagHash;
  if(!/^[a-f0-9]{64}$/.test(reference??''))throw Error('NPC combat reference identity is unavailable');
  const {publicCdKey}=await import('../../electron/network_login_identity.mjs');
  const publicId=publicCdKey(savedKey);if(publicId.length!==8)throw Error('NPC combat protected participant identity is unavailable');
  const publicIdentityHash=crypto.createHash('sha256').update(publicId).digest('hex');
  report.npcCombatIdentityPreflight={distinct:publicIdentityHash!==reference,publicIdentityHash,referenceMainPublicIdentityHash:reference};
  if(!report.npcCombatIdentityPreflight.distinct)throw Error('NPC combat explicit participant matches the busy reference identity');
 }
 let barterPeerKey=startup.barterPeerCdKey??'';delete startup.barterPeerCdKey;
 if(barterPeerKey&&!playersPeer&&(!actionCheck||!actionBarterCheck&&!actionLobbyPagesCheck))throw Error('Participant credentials require an owned two-participant test');
 if(recordLoading){const parent=localCheck?os.tmpdir():path.join(startup.settingsDirectory,'native-loading-recordings');await fs.mkdir(parent,{recursive:true});recordingDirectory=await fs.mkdtemp(path.join(parent,localCheck?'nwn-native-loading-recording-':'capture-'));const {NativeLoadingRecording}=await import('./native-loading-recording.mjs');loadingRecording=new NativeLoadingRecording(recordingDirectory);report.recordingDirectory=recordingDirectory;console.log('NATIVE LOADING RECORDING: '+recordingDirectory);}
 let associateReader;
 if(hudFixture){
  const fixture=serverNuiFixture?'GodotNui6':combatTextFixture?'GodotFeedback1':playersFixture?'GodotPlayers8':journalModule?'GodotJournal2':effectFixture?'GodotBuffs1':'GodotQuick3';
  const hash=serverNuiModelFixture?'78af972547f2161a123f0fd70b528ebdf353efd6d943d1472e8abeff4ed18a4d':
   serverNuiLookFixture?'43526dc8bce8bff07e62fc42ee0e8753f762419f48e47516953eb95e8d2c0b1d':
   serverNuiItemFixture?'f173d0448bd5614f0b13a94d88ffee5c1766b8e82826786898900892275b07aa':
   serverNuiFixture?'71623937f71bf943c8437faaeb130280251f2327b2636f4da614a6fc70bd869b':
   combatTextFixture?'0923e003ef612d80e5b1423661b05ab6492cbc4ff95edf7e9857751b3fe2a237':playersFixture?'fb7b70f447e09ecdc292abd498bf71ce1f68bbc936ba23c14bb12e7fc78be451':
   conversationFixture&&process.env.NWNANALOG_ALLOY_CONVERSATION_VARIANT==='overflow'?'9b5c86df0a8feca67449bfbcafa9a6d53e83e36e2a7b7a3aa95a1bc9b3334215':
   conversationFixture&&process.env.NWNANALOG_ALLOY_CONVERSATION_VARIANT==='end'?'765e05c9957aefe60a9a0a4048284e6a6dca7c234dcbd1505912412f9c045aab':
   journalFixture&&process.env.NWNANALOG_ALLOY_JOURNAL_OVERFLOW==='1'?'a0ffa191009eafe2636f4ea48a869a024a459cf1828143eacff7695e42a5b1fd':
   storeFixture&&process.env.NWNANALOG_ALLOY_STORE_STACK==='1'?'78c3df1ddaa021129891a02d0c05c1a9517a5dc63a1d35473b17e6553eeb8048':
   storeFixture&&process.env.NWNANALOG_ALLOY_STORE_RESTRICTED==='1'?'d8a7448fef03b49cd6aa6dae02a8eb74df2cb5de59f5666584ac9a6dccbb2ec4':
   journalModule?'534bd3868fe3bf8c751e215a7ac3ae12df5aa21857490b8157ea5a3a6cd88f0e':
   effectFixture?'4ca09495e6a6f39602061ced22c5088ad17598738f5b2a2af430cbc4dcc0b5cc':
   'b586c212c5f7c77a2d17accd3754cb3991efceb2cf523fae7a3b9af26007e490';
  for(const name of ['modules/'+fixture+'.mod','client/nwm/'+fixture+'.nwm']){
   const file=path.join(fixtureHome,name);
   if(await fs.realpath(file)!==file||crypto.createHash('sha256').update(await fs.readFile(file)).digest('hex')!==hash)
    throw Error('Expected the isolated authored '+fixture+' module in both catalogs');
  }
  if(serverNuiFixture)for(const dir of ['override','client/override']){
   const file=path.join(fixtureHome,dir,'godot_nui_jui.jui');
   if(await fs.realpath(file)!==file||crypto.createHash('sha256').update(await fs.readFile(file)).digest('hex')!==
      '0681dda6631d46b142c472b081fe9f5e8d3507193641694025521e4cd72595c8')
    throw Error('Unexpected isolated server NUI resource');
  }
  if(serverNuiItemFixture)Object.assign(report,{serverNuiItemFixture,serverNuiItemModuleSha256:hash});
  if(serverNuiLookFixture)report.serverNuiLookFixture=true;
  if(serverNuiModelFixture)report.serverNuiModelFixture=true;
   if(serverNuiTravel)report.serverNuiTravel=true;
  if(serverNuiModelFixture && process.env.NWNANALOG_NUI_TRIAL_FOCUS==='1')report.serverNuiFocusTrial=true;
  if(playersFixture){
   if(playersPeer&&!barterPeerKey)throw Error('Missing isolated test participant');
   Object.assign(report,{playersPeer,invitationFixture,playersCommands:[],playersActions:[],playersEvents:[]});
    if(barterFixture){
     report.barterFixture=true;
     barterTrial=require('./alloy/barter_receipts.cjs').create(report,message=>{
      if(!ending&&lobby.connection===message.connection)send(message);
     });
    }
   if(invitationFixture)Object.assign(report,{invitationCase,playersInvites:[],playersMembership:[]});
  }
  if(journalFixture)report.journalOverflow=hash==='a0ffa191009eafe2636f4ea48a869a024a459cf1828143eacff7695e42a5b1fd';
  startup.userDirectory=path.join(fixtureHome,'client');
  startup.settingsDirectory=startup.userDirectory;
  startup.settings={...startup.settings,modsDirectory:path.join(startup.userDirectory,'workshop'),disabledMods:[]};
  if(associateTrial){
   associateReader=(await import('../../src/native_message.js')).NativeMessageReader;
   report.associateWire=[];
  }
 }
 if(interactTrial){
  if(!/^alloy-join-functional-gui39interact46gear39state46-[a-z0-9-]{1,16}$/.test(run)||hudFixture||chatTrial||
     !process.argv.includes('--server=127.0.0.1:5135')||process.env.NWNANALOG_ALLOY_FUNCTIONAL_CHECK!=='1'||
     (!flightTrial&&process.env.NWNANALOG_ALLOY_TAB_TARGET_CHECK!=='1'))throw Error('Expected isolated Interact state trial');
  if(flightTrial&&path.resolve(process.env.NWNANALOG_ALLOY_SELF_PROFILE??'')!==path.join(root,'.cache','alloy-host','trial-profiles',run))
   throw Error('Flight requires its own private CX profile');
  const home=path.join(root,'runtime-logs','interact-trials',run);
  const hash=flightTrial?'822370bfd2812e134f4d5e984919b0de36cb034b336a74a6d52840da53533cfe':
   cameraAttachTrial?'c33ba392fec3632baf4acfb2a72803f64b31e8c89988b65c66d56e2911d93722':'fcf8ecabb6781e99067ac6f6f700a09e3dc497d69b238a684720405b8090c718';
  if(cameraAttachTrial)report.cameraAttachments=[];
  for(const name of ['modules/DensePerf.mod','client/nwm/DensePerf.nwm']){
   const file=path.join(home,name);
   if(await fs.realpath(file)!==file||crypto.createHash('sha256').update(await fs.readFile(file)).digest('hex')!==hash)
    throw Error('Expected the isolated Interact fixture in both catalogs');
  }
  startup.userDirectory=path.join(home,'client');
  startup.settingsDirectory=startup.userDirectory;
  startup.settings={...startup.settings,modsDirectory:path.join(startup.userDirectory,'workshop'),disabledMods:[]};
  report.interactRequests=0;
 }
 if(directHandoffCheck){directHandoffFixture=await(await import('./native-direct-handoff-fixture.mjs')).read(directHandoffMode.directory);startup.userDirectory=directHandoffFixture.clientDirectory;startup.settingsDirectory=startup.userDirectory;startup.settings={...startup.settings,modsDirectory:path.join(startup.userDirectory,'workshop'),disabledMods:[]};}
 if(creationDirectory){report.creationVaultFixture=await require('./native-creation-vault-fixture.cjs').read(creationDirectory);startup.userDirectory=path.join(report.creationVaultFixture.directory,'client');startup.settingsDirectory=startup.userDirectory;startup.settings={...startup.settings,modsDirectory:path.join(startup.userDirectory,'workshop'),disabledMods:[]};await fs.mkdir(startup.userDirectory,{recursive:true});}
 if(creationReconnectFrom){const file=await fs.realpath(creationReconnectFrom),reports=await fs.realpath(path.join(project,'reports'));if(!file.startsWith(reports+path.sep)||!/^native-creation-[a-z0-9-]+\.json$/.test(path.basename(file))||(await fs.stat(file)).size>16*1024*1024)throw Error('Creation reconnect reference escapes its explicit accepted report');const bytes=await fs.readFile(file),previous=JSON.parse(bytes);if(!previous.success||!previous.creationProof?.success||!previous.creationTailExportProof?.success||!previous.creationPostAdmissionExportComplete||previous.endpoint!=='127.0.0.1:5129'||previous.creationVaultFixture?.descriptorSha256!==report.creationVaultFixture.descriptorSha256)throw Error('Creation reconnect reference is not accepted from this exact original vault');report.creationReconnectReference={file,sha256:crypto.createHash('sha256').update(bytes).digest('hex')};}
 if(levelStockTrial){
  // Use only the installed game files when testing original feat choices.
  // The normal trial still exercises enabled client archives against DensePerf.
  const base=path.join(root,'.cache','alloy-host','level-resources');
  await fs.mkdir(base,{recursive:true});
  const client=path.join(base,run);
  await fs.mkdir(client);
  startup.userDirectory=client;
  startup.settingsDirectory=client;
  startup.settings={...startup.settings,modsDirectory:path.join(client,'workshop'),disabledMods:[]};
  report.levelClassTrial.stock=true;
 }
 if(levelSourceCheck){
  const fixture=await require('./native-level-up-source-server.cjs').read(levelSourceDirectory),client=path.join(fixture.directory,'client');await fs.mkdir(client,{recursive:true});startup.userDirectory=client;startup.settingsDirectory=client;startup.settings={...startup.settings,modsDirectory:path.join(client,'workshop'),disabledMods:[]};report.levelUpSourceServerFixture=fixture;
  const recipe=(await import('./native-level-up-source-fixture.mjs')).levelSourceCase(levelSourceName);levelSourceHarness=new(require('./native-level-up-source-check.cjs').SourceLevelUpCheck)(recipe);
 }
 if(scriptFloatingOwned){
  const fixture=await(await import('./native-script-floating-server.mjs')).read(scriptFloatingDirectory),client=path.join(fixture.directory,'client');await fs.mkdir(client,{recursive:true});startup.userDirectory=client;startup.settingsDirectory=client;startup.settings={...startup.settings,modsDirectory:path.join(client,'workshop'),disabledMods:[]};report.scriptFloatingServerFixture=fixture;
  const {decodeServerGameMessage}=await import('../../src/network_game_messages.js');if(scriptFloatingCheck)scriptFloatingHarness=new(ordinarySpeechCheck?require('./native-ordinary-speech-capture.cjs').OrdinarySpeechCapture:require('./native-script-floating-capture.cjs').ScriptFloatingCapture)(decodeServerGameMessage,rawCombat);
 }
 if(actionCheck){
  let actionsHome;
  if(actionNuiObserverCheck){
   const audit=await fs.realpath(path.join(project,'.cache/stock-options-audit'));
   nuiObserverHome=actionsHome=await fs.realpath(actionNuiObserverFixture);
   if(path.dirname(actionsHome)!==audit||!/^stock-427-hosted-[a-z0-9-]+$/.test(path.basename(actionsHome)))throw Error('NUI observer fixture escapes its owned acceptance directory');
   for(const [name,expected] of Object.entries(nuiObserverAssetPins)){
    const file=path.join(actionsHome,name);
    if(await fs.realpath(file)!==file||crypto.createHash('sha256').update(await fs.readFile(file)).digest('hex')!==expected)throw Error('NUI observer fixture resource ownership changed');
   }
  }else if(actionAssociateRecordCheck){
   actionsHome=await fs.realpath(associateRecordHome);const ownedRoot=await fs.realpath(path.join(project,'.cache/associate-record-live-tests'));
   if(!actionsHome.startsWith(ownedRoot+path.sep)||path.basename(actionsHome)!=='server')throw Error('Associate Record fixture escapes its owned acceptance directory');
  }else ({actionsHome}=await import('./native-actions-fixture.mjs'));
  startup.userDirectory=path.join(actionsHome,'client');startup.settingsDirectory=path.join(actionsHome,'client');startup.settings={...startup.settings,modsDirectory:path.join(actionsHome,'client/workshop'),disabledMods:[]};report.actionFixture=JSON.parse(await fs.readFile(path.join(actionsHome,'fixture.json')));
  if(actionNuiObserverCheck&&(report.actionFixture.module!==nuiObserverModule||report.actionFixture.host!=='127.0.0.1'||report.actionFixture.port!==localPort))throw Error('NUI observer check requires its exact authored fixture');
  if(actionNpcCombatCheck){
   if(report.actionFixture.module!=='GodotCombatNpc1'||report.actionFixture.port!==5125||report.actionFixture.npcCombat?.canonicalClassesUnchanged!==true||report.actionFixture.npcCombat?.pcUnchanged!==true)throw Error('NPC combat requires its exact owned fixture');
   for(const file of ['modules/GodotCombatNpc1.mod','client/nwm/GodotCombatNpc1.nwm'])if(crypto.createHash('sha256').update(await fs.readFile(path.join(actionsHome,file))).digest('hex')!==report.actionFixture.sha256)throw Error('NPC original-server and native catalog module bytes differ');
   report.npcCombatFixtureDirectory=actionsHome;
  }
  if(actionAssociateRecordCheck){
   const fixture=report.actionFixture;
   if(fixture.module!=='AssocRecordGui'||fixture.port!==5127||fixture.rows?.skill?.customized!==1||fixture.rows.skill.unchanged!==3||fixture.rows?.feat?.customized!==3||fixture.rows.feat.unchanged!==4||fixture.proficiency?.id!==45)throw Error('Associate Record requires its exact authored target-GUI fixture');
   for(const file of ['modules/AssocRecordGui.mod','client/nwm/AssocRecordGui.nwm'])if(crypto.createHash('sha256').update(await fs.readFile(path.join(actionsHome,file))).digest('hex')!==fixture.sha256)throw Error('Associate Record original-server and native catalog bytes differ');
   report.associateRecordFixtureDirectory=actionsHome;
  }
 }
 settingsBroker=require('./settings-client.cjs').createSettingsClient({initial:startup.settings,onStatus:value=>{startup.settings=value;},fallbackKey:()=>savedKey});
 const settings=require('./settings-client.cjs').credentialSettings(settingsBroker,()=>startup.settings,()=>savedKey,{fixedResources:actionCheck||levelSourceCheck||scriptFloatingOwned||serverNuiFixture||levelStockTrial});
 if(playersPeer){
  // Two local clients must represent different players. Do not record
  // either account, identity or key in the trial report.
  const {publicCdKey}=await import('../../electron/network_login_identity.mjs');
  const distinct=publicCdKey(await settings.cdKey())!==publicCdKey(barterPeerKey);
  report.playersIdentity={distinct};
  if(!distinct)throw Error('The two Players trial participants have the same public identity');
 }
 report.bootStage='loading-protocol-modules';const startupStatus=setInterval(()=>{void fs.writeFile(output.replace(/\.json$/,'.startup.json'),JSON.stringify({bootStage:report.bootStage,loaded:[...loaded].map(file=>path.relative(root,file))}));},2000);startupStatus.unref();
 for(const file of [output,nativeReport,...(creationApplyDiagnostic?[nativeReport+'.phases.jsonl',nativeReport+'.runtime.jsonl']:[])]){try{await fs.access(file);throw Error('Native report already exists');}catch(error){if(error.code!=='ENOENT')throw error;}}
 const {NativeCharacterPreviewStore}=await import('./native-character-preview-store.mjs');characterPreviewStore=await new NativeCharacterPreviewStore(path.join(portableData?path.join(portableData,'sessions'):path.join(root,'runtime-logs'),'native-character-previews',run)).open();
 const {NativeCommandPump}=await import('./native-command-pump.mjs');
 const {createCxDeviceLink,isCxCommand}=await import('./alloy/cx_device_link.mjs');
 if(alloyRenderer)cxDevice=createCxDeviceLink({current:cxDeviceOwner,send:sendForConnection});
 const {guiPanelEventForHost,guiPanelHeaderForHost}=await import('../../src/network_gui_panel_access.js');
 const {playerRosterHeader}=await import('../../src/network_player_roster.js');
 const materialShaderParamBytes=alloyRenderer?(await import('../../src/object_visual_data.js')).materialShaderParamBytes:null;
 const {NativeDirectPortal}=await import('./native-direct-portal.mjs');
 const {NativeDirectHandoffHostCheck}=require('./native-direct-handoff-host-check.cjs');
 const handoffCharacterProof=directHandoffCheck?await import('./native-handoff-character-proof.mjs'):null;
 const {NativeLobby}=await import('./native-lobby.mjs'),{ServerBrowserService}=await import('./server-browser-service.mjs'),{ServerBrowserStore}=await import('./server-browser-store.mjs'),{nativeSessionEndpointPolicy,parseAllowedServer}=await import('./server-endpoint.mjs'),{queryNetworkServer,fetchNetworkServerList}=await import('../../electron/server_browser.mjs'),{createInstalledNetworkSession}=await import('../../electron/installed_network_session.mjs');
 const {NetworkCharacterVault}=await import('../../electron/network_character_vault.mjs');
 report.bootStage='reading-protected-settings';
 if(!portableData){
 const sourceFiles=['tools/native-handoff-character-proof.mjs','tools/native-direct-handoff-recovery.cjs','tools/native-direct-handoff-host-check.cjs','tools/native-direct-handoff-capture.cjs','tools/native-direct-handoff-fixture.mjs','tools/native-direct-handoff-query.mjs','tools/native-direct-portal.mjs','tools/portal-adoption.mjs','tools/native-direct-handoff-mode.cjs','native_live_world.gd','native_session_world.gd','tools/native-session-host.cjs','tools/native-session-bootstrap.cjs','tools/raw-world-frames.cjs','tools/raw-world-deltas.cjs','tools/raw-combat-events.cjs','systems/native_level_up.gd','systems/native_game_desktop.gd','systems/native_ui_art.gd','systems/native_render_settings.gd','systems/native_main_menu.gd','systems/draggable_panel.gd','systems/native_gameplay_ui.gd','systems/native_inventory.gd','systems/bridge_frames.gd','systems/model_rigs.gd','systems/model_reference_state.gd','systems/particle_surface.gd','systems/entity_registry.gd','systems/native_interaction_policy.gd','systems/native_hud.gd','systems/world_input.gd'];
 if(directHandoffCheck)sourceFiles.push('tools/test-native-direct-handoff.ps1','tests/native_direct_handoff_world.gd','tests/native_direct_handoff_probe.gd');
 sourceFiles.push('project.godot','tools/native-window-screen.ps1','tools/settings-broker.cjs','tools/settings-client.cjs','tools/login-profile-service.mjs','../electron/client_settings.mjs');
 sourceFiles.push('tools/native-dialog-input.mjs','tools/native-correction-fixture.mjs');
 sourceFiles.push('tools/activity-input.mjs');
 sourceFiles.push('tools/native-network-message-names.json');
 sourceFiles.push('../src/network_dm_debug_info.js','../src/network_dm_creator.js','../src/dm_creator_tree.js','tools/native-dm-creator-tree.mjs','../src/network_dm_placement.js','tools/native-dm-creator-placement.mjs','../src/network_player_dm.js');
 sourceFiles.push('tools/native-debug-assert-journal.cjs');
 sourceFiles.push('tools/native-loading-recording.mjs','tools/native-loading-writer.mjs');
 for(const file of ['tools/raw-visual-events.cjs','tools/native-effects-fixture.mjs','tools/native-particle-crowd-fixture.mjs','tools/native-ranged-fixture.mjs','tools/native-parry-fixture.mjs','tools/native-special-attack-fixture.mjs','systems/native_keyboard.gd','systems/native_item_icons.gd','systems/native_ui_skin.gd','systems/camera_controller.gd','systems/area_environment.gd'])if(!sourceFiles.includes(file))sourceFiles.push(file);
 for(const file of await fs.readdir(path.join(project,'systems')))if(file.endsWith('.gd')&&!sourceFiles.includes('systems/'+file))sourceFiles.push('systems/'+file);
 sourceFiles.push('tools/native-lobby-participant.mjs','tools/native-command-pump.mjs','tools/native-lobby.mjs','tools/native-character-preview-store.mjs','systems/native_character_preview.gd','tools/server-browser-service.mjs','../electron/network_abort.mjs','../electron/network_peer.mjs','../electron/installed_network_session.mjs','../electron/server_browser.mjs','tools/skill-input.mjs','tools/native-actions-fixture.mjs','systems/native_data/feedback_descriptors.json','../electron/network_game_session.mjs');
 if(actionNuiObserverCheck)sourceFiles.push('tests/native_live_nui_observer_probe.gd',...['fixture.json',...Object.keys(nuiObserverAssetPins)].map(name=>path.relative(project,path.join(nuiObserverHome,name)).split(path.sep).join('/')));
 if(levelSourceCheck)sourceFiles.push('tests/native_live_level_up_source_probe.gd','tests/native_creation_source_live_probe.gd','tools/native-level-up-source-check.cjs','tools/native-level-up-source-proof.cjs','tools/native-level-up-snapshot-evidence.cjs','tools/native-level-up-source-fixture.mjs','tools/native-level-up-source-server.cjs','tools/query-native-level-up-source-server.mjs','tools/test-native-level-up-source-live.ps1','tools/native-level-up-no-build.ps1',path.relative(project,path.join(levelSourceDirectory,'fixture.json')).split(path.sep).join('/'));
 if(scriptFloatingCheck)sourceFiles.push('tests/native_script_floating_world.gd','tests/native_live_script_floating_probe.gd','tools/native-script-floating-capture.cjs','tools/native-script-floating-server.mjs','tools/query-native-script-floating-server.mjs','tools/test-native-script-floating-live.ps1','tools/native-level-up-no-build.ps1','tools/native-text-event-scope.cjs','join-native.ps1',path.relative(project,path.join(scriptFloatingDirectory,'fixture.json')).split(path.sep).join('/'));
 if(scriptFloatingVisual)sourceFiles.push('tests/native_ordinary_speech_visual_world.gd','tests/native_ordinary_speech_visual_probe.gd','tools/native-ordinary-speech-visual-mode.cjs','tools/native-ordinary-speech-visual.test.cjs','tools/test-native-ordinary-speech-visual.ps1','tools/native-script-floating-server.mjs','tools/query-native-script-floating-server.mjs','tools/native-level-up-no-build.ps1','join-native.ps1',path.relative(project,path.join(scriptFloatingDirectory,'fixture.json')).split(path.sep).join('/'));
 if(ordinarySpeechCheck)sourceFiles.push('tests/native_live_ordinary_speech_probe.gd','tests/native_live_composed_text_probe.gd','tools/native-ordinary-speech-capture.cjs','tools/test-native-ordinary-speech-live.ps1');
 if(scriptFloatingOwned)for(const file of ['modules/ScriptFloat1.mod','client/nwm/ScriptFloat1.nwm'])sourceFiles.push(path.relative(project,path.join(scriptFloatingDirectory,file)).replaceAll('\\','/'));
 if(levelSourceCheck)for(const file of await fs.readdir(path.join(project,'systems/client_api')))if(file.endsWith('.gd'))sourceFiles.push('systems/client_api/'+file);
 if(actionQuickbarCheck)sourceFiles.push('tests/native_live_quickbar_probe.gd','tests/native_live_associate_quickbar_probe.gd','tests/native_quickbar_associate_server_fixture.mjs','../src/network_emote_input.js','../src/native_message.js','../src/network_associate_input.js','../src/network_quickbar.js','../src/gff.js','../src/network_equipment_cache.js','../src/network_inventory_response.js');
 if(actionPolymorphCheck)sourceFiles.push('tests/native_live_polymorph_probe.gd','tests/native_polymorph_server_fixture.mjs','../src/network_polymorph_input.js','../src/native_message.js');
 if(actionWorldRadialCheck)sourceFiles.push('tests/native_live_world_radial_probe.gd','tests/native_live_quickbar_probe.gd','tools/native-world-radial-capture.cjs','../src/network_player_requests.js','../src/native_message.js');
 if(actionCombatPresentationCheck)sourceFiles.push('tests/native_live_combat_presentation_probe.gd','tests/native_live_world_radial_probe.gd','tests/native_live_quickbar_probe.gd','tools/native-combat-check-lifecycle.cjs','../src/network_spell_input.js','../src/native_message.js');
 if(actionNpcCombatCheck)sourceFiles.push(path.relative(project,npcCombatAudit).split(path.sep).join('/'),'tests/native_live_npc_combat_probe.gd','tests/native_live_quickbar_probe.gd','tests/native_npc_combat_server_fixture.mjs','tools/native-npc-combat-proof.cjs','tools/native-npc-combat-character.cjs','tools/native-combat-check-lifecycle.cjs');
 if(actionAssociateRecordCheck)sourceFiles.push(path.relative(project,associateRecordAudit).split(path.sep).join('/'),'tests/native_live_associate_record_probe.gd','tests/native_live_world_radial_probe.gd','tests/native_live_quickbar_probe.gd','tests/native_associate_record_gui_fixture.mjs','tests/native_associate_record_server_fixture.mjs','tools/test-native-associate-record-live.ps1','tools/native-associate-record-proof.cjs','tools/native-associate-record-pin.cjs','tools/native-combat-check-lifecycle.cjs','../src/network_hud_input.js','../src/native_message.js');
 // Browser behavior is split across imported policy/store/filter/sort modules.
 // Pin those dependencies too; hashing only the service cannot certify them.
 sourceFiles.push('tools/server-browser-store.mjs','tools/server-browser-filters.mjs','tools/server-browser-sort.mjs','tools/server-endpoint.mjs','tools/local-protocol.cjs','../src/server_discovery.js','../src/gff_text.js');
 sourceFiles.push('tools/private-login.cjs','../src/network_barter.js','../src/network_world.js','../src/network_game_messages.js');
 sourceFiles.push('tools/native-character-preview-proof.cjs');
 sourceFiles.push('tools/native-local-character-files.mjs');
 sourceFiles.push('tools/native-local-character-discovery.mjs','../electron/workshop_content.mjs');
 sourceFiles.push('../src/network_map_input.js','../src/network_area.js','../src/network_hud_messages.js','tools/native-map-fixture.mjs','tools/native-journal-fixture.mjs');
 sourceFiles.push('../src/network_party_input.js','../src/network_party.js');
 sourceFiles.push('tools/native-players-fixture.mjs','../src/network_hud_input.js','tools/chat-input.mjs','../src/network_chat_input.js');
 sourceFiles.push('tools/native-hud-fixture.mjs');
 if(actionCheck)sourceFiles.push('tools/test-native-actions.ps1','tests/native_live_actions_probe.gd','tests/native_live_hud_probe.gd','tests/native_live_item_tooltip_probe.gd');
 sourceFiles.push('systems/server_store.gd');
 for(const file of ['../src/network_item_text_bubble.js','systems/native_item_tooltip.gd','systems/inventory_slot.gd','systems/native_barter_slot.gd','systems/server_inventory.gd','systems/native_barter.gd','systems/native_barter_view.gd','systems/native_nameplate.gd'])if(!sourceFiles.includes(file))sourceFiles.push(file);
 if(actionBarterCheck||playersPeer)sourceFiles.push('tools/native-barter-peer.mjs');
 for(const directory of ['native_data','native_render'])for(const file of await fs.readdir(path.join(project,'systems',directory)))if(file.endsWith('.gd'))sourceFiles.push('systems/'+directory+'/'+file);
 sourceFiles.push('systems/character_lobby.gd','systems/native_character_lobby.gd');
 sourceFiles.push('tools/native-engine-runtime.cjs','tools/native-performance-runtime.cjs','client-runtime-lock.json','tools/ensure-client-runtime.ps1','tools/prepare-release-test.ps1','tools/prepare-release-pack.gd','native/engine_patches/animation-mixer-batch-position-rotation.patch','native/engine_patches/pack-runtime-mesh-storage-properties.patch','tools/perf140/render/godot-rd-thread-return.patch');
 report.compiledParticlesRequested=process.env.NWN_PARTICLE_KERNEL!=='gd';
 if(process.argv.includes('--custom-renderer')){
  for(const file of await fs.readdir(path.join(project,'tools/custom-renderer'))){
   if(/^(admitted_.+\.gd|live_check\.gd|terrain_reader\.(cpp|gdextension)|custom_(terrain|actor_packet|rd_batch)\.hpp|ensure-terrain-reader\.ps1)$/.test(file))sourceFiles.push('tools/custom-renderer/'+file);
  }
  sourceFiles.push('.cache/custom-renderer/terrain-reader-v2.dll');
 }
 if(macroTrial)sourceFiles.push('tools/alloy/macro_receipts.cjs','../src/network_quickbar.js');
 if(playersFixture)sourceFiles.push('tools/alloy/players_receipts.cjs');
 if(barterFixture)sourceFiles.push('tools/alloy/barter_receipts.cjs');
 if(invitationFixture)sourceFiles.push('tools/alloy/invitation_receipts.cjs');
 if(storeFixture)sourceFiles.push('tools/alloy/store_receipts.cjs','../src/network_store.js','../src/network_examine.js','../src/network_player_requests.js');
 if(alloyRenderer)sourceFiles.push('../src/object_visual_data.js');
 if(serverNuiFixture)sourceFiles.push('tools/alloy/nui_receipts.cjs','../src/network_nui.js');
 if(serverNuiItemFixture)sourceFiles.push('tools/alloy/nui_item_fixture.mjs');
 if(identifyFixture)sourceFiles.push('tools/alloy/identify_receipts.cjs','../src/network_store.js','../src/network_examine.js','../src/network_player_requests.js');
 if(alloyLiveTrial&&(effectFixture||process.env.NWNANALOG_ALLOY_EFFECT_LIFETIME_CHECK==='1'))
  sourceFiles.push('tools/alloy/effect_receipts.cjs');
 if(levelClassTrial)sourceFiles.push('tools/native-level-up-source-fixture.mjs',levelClassFile);
 if(levelSchoolTrial)sourceFiles.push(levelSchoolFile);
 if(denseRendererTrial||alloyLiveTrial)sourceFiles.push('tools/dense_crowd.gd','tools/dense_target.gd');
 if(alloyRenderer){
  sourceFiles.push('tools/alloy/alloy.cpp','tools/alloy/alloy.gdextension','tools/alloy/live_world.gd',
   'tools/alloy/ensure-alloy.ps1','tools/alloy/gui-runtime.json','tools/alloy/build_gui_runtime.py',
   'tools/alloy/gui_truetype.cpp','tools/alloy/gui_truetype.def','.cache/alloy/alloy.dll');
  for(const file of await fs.readdir(path.join(project,'tools/alloy'))){
   if(file.endsWith('.gd')&&!sourceFiles.includes('tools/alloy/'+file))sourceFiles.push('tools/alloy/'+file);
  }
  const host='../alloy-host',bin='../.cache/alloy-host/bin/NWNAnalog.AlloyHost/release_win-x64';
  sourceFiles.push(host+'/nui/context.c');
  if(serverNuiFixture)sourceFiles.push('tools/alloy/stage-nui-check.ps1');
  for(const dir of [host,bin]){
   for(const entry of await fs.readdir(path.join(dir===bin?launchProject:project,dir),{withFileTypes:true})){
    if(entry.isFile()&&(dir===host?/\.(cs|csproj|ps1|lock\.json)$/:/\.(dll|deps\.json|runtimeconfig\.json)$/).test(entry.name))
     sourceFiles.push(dir+'/'+entry.name);
   }
  }
 }
 if(denseRendererTrial)for(const name of ['live_check.gd','live_interaction_check.gd','live_map_check.gd']){
  const file='tools/custom-renderer/'+name;
  if(!sourceFiles.includes(file))sourceFiles.push(file);
 }
 if(report.compiledParticlesRequested)sourceFiles.push('native/particle_kernel.cpp','native/particle_simulation.hpp','native/particle_kernel.gdextension','tools/build-particle-kernel.ps1','tools/ensure-particle-kernel.ps1','join-native.ps1','.cache/native-kernel/nwn-particle-kernel.dll','.cache/native-kernel/build-manifest.json');
 if(report.compiledParticlesRequested)for(const file of await fs.readdir(path.join(project,'native')))if(file.endsWith('.hpp')&&!sourceFiles.includes('native/'+file))sourceFiles.push('native/'+file);
 // Include the observed initial module graph, not only the legacy hand list.
 if(creationCheck)for(const file of ['tools/native-creation-apply-diagnostic.cjs','tools/native-creation-socket-trace.cjs','tools/break-owned-creation-native.ps1','tools/native-creation-owned-identity.ps1','tools/native-creation-class-proof.cjs','tools/native-creation-reconnect-mode.ps1','tools/test-native-creation-vault-reconnect.ps1','tools/native-creation-hp-proof.cjs','tools/native-creation-hp-owner.cjs','tools/native-creation-export-proof.cjs','tools/native-creation-wire-proof.cjs','tools/native-creation-completion.cjs','tools/test-native-creation-full-live.ps1','tools/test-native-creation-vault-live.ps1','tests/native_creation_live_probe.gd','tests/native_creation_source_live_probe.gd','tests/native_creation_cleric_live_probe.gd'])if(!sourceFiles.includes(file))sourceFiles.push(file);
 if(creationDirectory)sourceFiles.push('tools/native-creation-vault-fixture.cjs',path.relative(project,path.join(creationDirectory,'fixture.json')).replaceAll('\\','/'));
 if(creationReconnectFrom)sourceFiles.push(path.relative(project,report.creationReconnectReference.file).replaceAll('\\','/'));
 for(const file of loaded)if(file.startsWith(root+path.sep)){const relative=path.relative(project,file).replaceAll('\\','/');if(!sourceFiles.includes(relative))sourceFiles.push(relative);}
 // Owned checks also pin potential lazy protocol imports before they execute.
 // This has no polling/rendering effect and does not expand normal launch IO.
 if(localCheck)sourceFiles.push('tools/native-stock-log-runtime.cjs','tools/native-stock-tracy-runtime.cjs','tools/native-crash-context.cjs');
 if(localCheck){const pinDirectory=async directory=>{for(const entry of await fs.readdir(directory,{withFileTypes:true})){const file=path.join(directory,entry.name);if(entry.isSymbolicLink())throw Error('Linked protocol source cannot be pinned');if(entry.isDirectory())await pinDirectory(file);else if(/\.(?:js|mjs|cjs)$/.test(entry.name)){const relative=path.relative(project,file).replaceAll('\\','/');if(!sourceFiles.includes(relative))sourceFiles.push(relative);}}};for(const directory of ['src','electron'])await pinDirectory(path.join(root,directory));}
 report.sourceSha256={};for(const file of sourceFiles)report.sourceSha256[file]=crypto.createHash('sha256').update(await fs.readFile(trialSource(file))).digest('hex');
 }
 const install=portableData?startup.install:path.resolve(root,'../FullDecomp/NwnRootInstall'),userDirectory=startup.userDirectory;
 if(!path.isAbsolute(install)||!path.isAbsolute(userDirectory))throw Error('Invalid game or Documents folder');
 let activeLanguage='en',legacyCodepage=0;
 const selectedServer=arg('server')?parseAllowedServer(arg('server')):null;
 const loopbackEndpoint=localCheck
  ?{host:'127.0.0.1',port:localPort}
  :localOnly&&selectedServer?.host==='127.0.0.1'?selectedServer:undefined;
 const policy=nativeSessionEndpointPolicy({isolated:localOnly||localCheck||menuCheck||startupFeatureCheck,loopbackEndpoint});
 const developmentData=process.env.NWN_DEVELOPMENT_DATA;
 const trialProfile=path.join(root,'.cache','alloy-host','trial-profiles',run);
 const cacheDirectory=transferTrial?path.join(trialProfile,'server-content'):portableData?path.join(portableData,'cache','nwsync'):developmentData&&path.isAbsolute(developmentData)?path.join(developmentData,'server-content'):path.join(userDirectory,'replacement-client/server-content');
 const nativeDirectory=transferTrial?'':path.join(userDirectory,'nwsync');
 let transfer=null;
 if(transferTrial){
  // Require the launcher-owned cold cache once. Rejoining reuses only this trial's downloads.
  const file=path.join(trialProfile,'transfer.json');
  if(await fs.realpath(file)!==file||await fs.realpath(cacheDirectory)!==cacheDirectory||
     (await fs.readdir(cacheDirectory)).length)throw Error('NWSync transfer requires a fresh private cache');
  transfer=JSON.parse((await fs.readFile(file,'utf8')).replace(/^\uFEFF/,''));
  if(transfer?.hash!=='f0d2810094a755f78d8032139b82c0c63eb71890'||transfer.entries!==13||
     typeof transfer.cacheDirectory!=='string'||!path.isAbsolute(transfer.cacheDirectory)||path.resolve(transfer.cacheDirectory)!==cacheDirectory||
     typeof transfer.url!=='string'||!/^http:\/\/127\.0\.0\.1:[1-9]\d{0,4}\/$/.test(transfer.url)||
     new URL(transfer.url).href!==transfer.url)throw Error('Unexpected private NWSync transfer fixture');
 }
 const {NWSyncReader}=await import('../../electron/nwsync_reader.mjs');
 const {ModProfiles}=await import('../../electron/mod_profiles.mjs');
 const modProfiles=preferences=>new ModProfiles({settingsDirectory:startup.settingsDirectory,userDirectory,
  modsDirectory:preferences.modsDirectory,disabledMods:preferences.disabledMods??[]});
 const activeModPlan=async preferences=>{
  try{return await modProfiles(preferences).plan();}
  catch{report.modProfileError='Saved mod profile could not be read. Original resource order remains active.';return null;}
 };
 let modProfilesBusy=false,developmentWatchRequest=0;
 const applySqliteTrace=value=>{
  if(!value||typeof value!=='object'||!NWSyncReader.configureSqliteTrace(value,reportsDirectory,()=>{
   report.sqliteTraceHelperUnavailable=true;
  }))throw Error('Invalid or unavailable native SQLite trace configuration');
 };
 // The renderer trial is scoped to the selected DensePerf loopback server.
 if(scriptFloatingOwned||denseRendererTrial||alloyLiveTrial)policy.allowed.delete('127.0.0.1:5121');
 if(directHandoffCheck){policy.allowed.clear();for(const target of directHandoffFixture.servers)policy.allowed.add(target.host+':'+target.port);}
 const vault=new NetworkCharacterVault(path.join(startup.settingsDirectory,'network-characters')),localCatalog=new Map();
 const sourceDescriptor=current=>{
  const archives=[],nwsync=[],seen=new Set(),groups=new Map();
  for(const entry of [...current.resourceResult.resolved].reverse()){
   if(entry.kind==='nwsync'){nwsync.unshift({hash:entry.name,cacheDirectory,nativeDirectory,helper:path.join(root,'tooling/native/content-reader/nwn-content-reader.exe')});continue;}
   if(!['nwm','hak'].includes(entry.kind))continue;
   if(typeof entry.resource!=='string')throw Error('This server archive has no native file-backed resource location');
   const key=path.resolve(entry.resource).toLowerCase();if(seen.has(key))continue;seen.add(key);
   const base=entry.kind==='nwm'?23000000:path.dirname(entry.resource).toLowerCase()===path.join(userDirectory,'hak').toLowerCase()?31000000:30000000,order=groups.get(base)??0;groups.set(base,order+1);
   archives.push({path:path.resolve(entry.resource),priority:base+order});
  }
  if(transferTrial&&(nwsync.length!==1||nwsync[0].hash!==transfer.hash))throw Error('Missing private NWSync transfer manifest');
  const tlk=current.resourceResult.resolved.find(entry=>entry.kind==='tlk');
  const config=sessionConfigs.get(current),descriptor={install,language:activeLanguage,archives,nwsync,customTlk:tlk?{name:tlk.name,path:typeof tlk.resource==='string'?tlk.resource:null}:null,profileDirectory:config?.userDirectory??userDirectory,modsDirectory:config?.modsDirectory??startup.settings.modsDirectory,disabledMods:config?.disabledMods??startup.settings.disabledMods};
  if(transferTrial)descriptor.rawCacheDirectory=''; // Avoid the shared decoded NWSync byte cache as well.
  if(config?.modProfilePlan)descriptor.modProfilePlan=config.modProfilePlan;if(creationCheck)report.creationResourceSources=structuredClone(descriptor);return descriptor;
 };
 const creationSelectionCodec=creationCheck?await import('../../src/network_character_selection.js'):null;
 const SheetReader=sheetTrial?(await import('../../src/native_message.js')).NativeMessageReader:associateReader;
 const JournalReader=journalFixture||conversationFixture?(await import('../../src/native_message.js')).NativeMessageReader:null;
 const ServerNuiReader=serverNuiFixture?(await import('../../src/native_message.js')).NativeMessageReader:null;
 const readNuiJson=serverNuiFixture?(await import('../../src/network_nui.js')).readNuiJson:null;
 const IdentifyReader=identifyFixture||storeFixture?(await import('../../src/native_message.js')).NativeMessageReader:null;
 const sessionConfigs=new WeakMap(),sessionPersistence=new WeakMap();
 let uiScalePercent,chatSwearFilterEnabled,gameObjectCacheBits;
 let inventoryReopen=null,interruptedInventoryReopen=null;
 const clearInventoryReopen=(keepExpected=false)=>{
  if(!keepExpected||inventoryReopen)interruptedInventoryReopen=keepExpected?inventoryReopen:null;
  inventoryReopen=null;
 };
 const currentInventoryReopen=refresh=>refresh?.owner===session&&refresh.connection===lobby.connection&&session.primaryInventoryReopenCurrent(refresh.scope);
 const finishInventoryReopen=refresh=>{
  if(!refresh||inventoryReopen!==refresh)return;
  inventoryReopen=null;
  if(currentInventoryReopen(refresh)){
   sendForConnection(refresh.connection,{kind:'ui-protocol',generation:refresh.scope.areaGeneration,message:
    {kind:'inventory-command-result',requestId:refresh.requestId,inventoryRole:'primary',accepted:true}});
  }
 };
 const validUiScalePercent=value=>Number.isInteger(value)&&value>=0&&value<=1600;
 const setGameObjectCacheBits=value=>{
  if(value===undefined)return;
  if(!Number.isInteger(value)||value<12||value>20)throw Error('Invalid game object cache size');
  gameObjectCacheBits=value;
 };
 const macro=macroTrial?require('./alloy/macro_receipts.cjs').trial(report):null;
 const rememberVaultId=current=>{const state=sessionPersistence.get(current);if(state&&lobby.session===current&&lobby.connection===state.connection)state.vaultId=lobby.vaultId??state.vaultId;return state?.vaultId??null;};
 const retirePresentation=(current,connection)=>{
  if(current?.nativeCxDevice)cxDevice.retire(current);
  if(current){networkApplicationJournal.retire(current);debugAssertJournal.retire(current);}
  if(current&&nativeClockOwner===current){nativeClockBridge.retire(current,nativeClockConnection);nativeClockOwner=null;nativeClockConnection=-1;}
  if(session!==current)return;
  controlledSnapshotRequest=null;
  session=null;setupSession=null;catalogReady=false;rawPending=null;clearInventoryReopen();worldDeltas.reset();rawWorldMotion.reset();snapshotGeneration=-1;sendForConnection(connection,{kind:'session-reset'});
 };
 const attach=(current,connection)=>{
  const send=value=>sendForConnection(connection,value);
  const entryPlayerArrival=entryPlayerArrivals.attach(connection);
  entryPlayerArrivalSessions.set(current,entryPlayerArrival);
  current.nativeEntryArrivalIngress=entryPlayerArrival.peerIngress;
  current.nativeEntryArrivalDelivery=(owner,message,ingress)=>{
   if(!ending&&owner===session&&lobby.connection===connection)entryPlayerArrival.delivery(owner,message,ingress);
  };
  current.nativeEntryArrivalAreaReady=entryPlayerArrival.areaReadyPeerObserver;
  const ownsPrivateNui=enabled=>nuiInboundNumbers.current({enabled,authenticated,ending,session,lobby,owner:current,connection});
  if(usesNuiObserver(privateNuiInboundNumbers))current.preserveNuiInboundNumbers=()=>ownsPrivateNui(usesNuiObserver(privateNuiInboundNumbers));
  if(usesNuiObserver(privateNuiLayoutRecovery))current.nativeNuiLayoutRecovery=()=>ownsPrivateNui(usesNuiObserver(privateNuiLayoutRecovery));
  current.captureNuiDestroySerial=alloyRenderer;
  current.world.cxInventory=alloyRenderer;
  current.characterPreviewEncoder=bytes=>characterPreviewStore.encode(bytes);
  if(levelClassTrial){
   const evidence=report.levelClassTrial;
   // Only the current installed test character's upload gets the XP grant.
   // The chooser preview still reads and stores the original bytes.
   const select=current.selectCharacter.bind(current);
   current.selectCharacter=async(original,options)=>{
    const source=levelFileForVisit(evidence.uploads.length),name=path.basename(source);
    const row=localCatalog.get('installed:'+name),file=path.join(install,'data/lcv',name);
    const school=source===levelSchoolFile;
    const owns=()=>!ending&&current===session&&current===lobby.session&&connection===lobby.connection&&
     lobby.selectable()&&lobby.selected===row?.key&&lobby.endpoint.host==='127.0.0.1'&&lobby.endpoint.port===5135;
    if(options!==undefined||!owns()||row?.source!=='installed'||row.storageSource!=='installed'||path.resolve(row.file)!==file||
       !current.resolver||evidence.uploads.includes(connection)||evidence.uploads.length>=2+Number(levelSchoolTrial))
     throw Error('Level Class requires its exact installed character on the current private session');
    const {xpOnlyLevelSourceCharacter}=await import('./native-level-up-source-fixture.mjs');
    const {parse2da}=await import('../../src/area.js'),{decodeResourceText}=await import('../../src/resource_archive.js');
    const xp=parse2da(decodeResourceText(await current.resolver.getResource('exptable',2017)));
    const fixture=xpOnlyLevelSourceCharacter(original,xp,school?'school-new-class':'wizard-multiclass');
    try{
     if(!owns()||fixture.metadata.originalSha256!==row.nativeFile.sha256||
        fixture.metadata.originalSha256!==report.sourceSha256[source]||
        (lobby.preview&&fixture.metadata.originalSha256!==lobby.preview.sha256)||
        !fixture.metadata.originalInputUnchanged||fixture.metadata.onlyFieldChanged!=='Experience'||
        (!school&&evidence.fixture&&fixture.metadata.uploadedSha256!==evidence.fixture.uploadedSha256))
      throw Error('Level Class upload diverged from the original admission');
     if(school)evidence.schoolFixture=fixture.metadata;
     else evidence.fixture=fixture.metadata;
     const result=await select(fixture.bytes);
     evidence.uploads.push(connection);
     return result;
    }finally{fixture.bytes.fill(0);}
   };
   const sendGame=current.peer.sendGameMessage.bind(current.peer);
   current.peer.sendGameMessage=async(bytes,...options)=>{
    if(bytes[0]===112){
     if(bytes[1]===29&&bytes[2]===0){
      evidence.submits++;
      if(!levelSubmitTrial||reviewWire!==current||current!==session||current!==lobby.session||connection!==lobby.connection||
         evidence.submits!==1||evidence.uploads[1]!==connection||current.world.players.size!==1||ending)
       throw Error('Level submission forbidden outside the second Wizard review');
      reviewWire=null;
     }
     if(bytes[1]===6&&bytes[2]===31){evidence.exports++;throw Error('Character export forbidden during Class and Cancel');}
    }
    const sent=await sendGame(bytes,...options);
    if(bytes[0]===112&&bytes[1]===29&&bytes[2]===4)evidence.begins++;
    return sent;
   };
  }
  if(directHandoffCheck)current.on('portal-ready',next=>{try{directHandoffHarness.ready({previous:current,next});}catch(error){directHandoffHarness.fail(error.message);}});
  controlledSnapshotRequest=null;
  session=current;setupSession=null;catalogReady=false;snapshotGeneration=-1;rawPending=null;clearInventoryReopen();worldDeltas.reset();rawWorldMotion.reset();send({kind:'session-reset'});
  // The dedicated clock listener binds before the later UI listener below,
  // and before Session.connect can deliver its first accepted packet.
  nativeClockOwner=current;nativeClockConnection=connection;report.nativeClockAttach=nativeClockBridge.attach(current,connection);
  if(scriptFloatingCheck)current.peer.on('message',bytes=>{if(ending||session!==current||lobby.connection!==connection)return;try{scriptFloatingHarness.packet(current,connection,bytes);}catch{scriptFloatingHarness.failure??='ScriptFloating original packet observation failed';}});
  if(localCheck){localPlaying=false;localWork=null;localWalk=false;localWalkAt=0;localWalkProof=null;localWalkOrigin=null;localWalkGeneration=-1;authoritativeDistance=0;localCycleEnding=false;report.firstPlayable=null;report.movementWhileStreaming=null;report.nativeChooserReady=null;report.characterPreviewProof=null;}
  if(creationCheck){const originalSend=current.peer.sendGameMessage.bind(current.peer);report.creationWireSent=[];current.peer.sendGameMessage=async(bytes,...options)=>{if(bytes[0]===112&&bytes[1]===2&&[1,2,14,17,19].includes(bytes[2])){if(report.creationWireSent.length>=8)throw Error('Owned creation wire evidence exceeded its bound');const row={at:Date.now(),major:bytes[1],minor:bytes[2],bytes:bytes.length,sha256:crypto.createHash('sha256').update(bytes).digest('hex')};if([2,14,17].includes(bytes[2])){const selected=current.selectedServerCharacter;row.source=selected?.source;row.resref=selected?.resref;row.generation=current.characterListGeneration;if(selected){const canonical=creationSelectionCodec.serverCharacterPlayRequest(selected);row.canonical=Buffer.from(bytes).equals(Buffer.from(canonical));}else row.canonical=false;}report.creationWireSent.push(row);}return originalSend(bytes,...options);};}
  if(connectTrial){
   // Only count successful sends belonging to this exact isolated join.
   const wire={connection,sent:[],received:0};
   (report.chooserPageWire??=[]).push(wire);
   const originalSend=current.peer.sendGameMessage.bind(current.peer);
   current.peer.sendGameMessage=async(bytes,...options)=>{
    const minor=bytes.length===3&&bytes[0]===112&&bytes[1]===49?bytes[2]:null;
    const result=await originalSend(bytes,...options);
    if(minor!==null)wire.sent.push(minor);
    return result;
   };
  }
  if(actionLobbyPagesCheck){
   report.lobbyPageWire={sent:[],received:[]};const originalSend=current.peer.sendGameMessage.bind(current.peer);
   current.peer.sendGameMessage=async(bytes,...options)=>{if(bytes[0]===112&&bytes[1]===49&&[1,2].includes(bytes[2]))report.lobbyPageWire.sent.push([...bytes]);return originalSend(bytes,...options);};
  }
  if(storeFixture)merchant.attach(report,current,connection,IdentifyReader);
  if(identifyFixture)identify.attach(report,current,connection,IdentifyReader);
  if(serverNuiFixture)serverNui.attach(report,current,connection,ServerNuiReader,readNuiJson,
   ()=>!ending&&current===session&&connection===lobby.connection);
  if(conversationFixture)require('./alloy/conversation_receipts.cjs').attach(report,current,connection,JournalReader);
  if(journalFixture){
   const originalSend=current.peer.sendGameMessage.bind(current.peer);
   current.peer.sendGameMessage=(bytes,...options)=>{
    const scope={connection,generation:current.areaGeneration,areaId:current.world.areaId,actorId:current.world.localObjectId};
    if(bytes[0]===112&&bytes[1]===28&&[10,11].includes(bytes[2]))
     (report.alloyJournalWire??=[]).push({...scope,kind:'subscription',operation:bytes[2],bytes:bytes.length});
    if(bytes[0]===112&&bytes[1]===53&&bytes[2]===1){
     const reader=new JournalReader(1);
     if(reader.setReadMessage(bytes.subarray(3),bytes.length-3,0xffffffff,1)===1){
      const event=reader.readWord();
      if(event===10||event===11){
       const selection=reader.readWord(),targetId=reader.readObjectIdClient(),position=[reader.readFloat(),reader.readFloat(),reader.readFloat()];
       (report.alloyJournalWire??=[]).push({...scope,kind:'gui',event,selection,targetId,position,
        valid:reader.messageReadOverflow()===0&&reader.messageReadUnderflow()===0});
      }
     }
    }
    return originalSend(bytes,...options);
   };
  }
  if(associateTrial){
   const originalSend=current.peer.sendGameMessage.bind(current.peer);
   current.peer.sendGameMessage=async(bytes,...options)=>{
    const major=bytes[1],minor=bytes[2];
    if(bytes[0]===112&&major===30&&minor===2&&report.associateWire.some(row=>row.kind==='sheet'))
     report.associateWire.push({kind:'shortcut'});
    if(bytes[0]===112&&(major===6&&minor===27||major===13&&(minor===1||minor===2)||major===12&&minor===9||major===21&&minor===1)){
     const reader=new associateReader(1);
     reader.setReadMessage(bytes.subarray(3),bytes.length-3,0xffffffff,1);
     const entry=major===12?{kind:'move',item:reader.readObjectIdClient(),destination:reader.readObjectIdClient(),x:reader.readByte(),y:reader.readByte()}
      :major===21?{kind:'sheet',page:reader.readByte()<<24>>24,subject:reader.readObjectIdClient()}
      :major===6?{kind:'command',owner:reader.readObjectIdClient(),command:reader.readInt()}
      :minor===1?{kind:'window',open:reader.readBool()!==0,owner:reader.readObjectIdClient()}
      :{kind:'page',page:reader.readByte(),self:reader.readBool()!==0};
     if(report.associateWire.length>=64||reader.messageReadOverflow()||reader.messageReadUnderflow())
      throw Error('Invalid associate inventory wire evidence');
     if(entry.kind==='move'){
      const object=current.world.registry.get(entry.item),loc=object?.inventoryLocation;
      if(loc?.channel==='R'&&object.inventoryLocationStatus==='current')
       entry.source={owner:loc.ownerId,x:loc.x,y:loc.y};
     }
     report.associateWire.push(entry);
    }
    return originalSend(bytes,...options);
   };
  }
  if(actionQuickbarCheck){
   const originalSend=current.peer.sendGameMessage.bind(current.peer);report.quickbarWireSent=[];
   current.peer.sendGameMessage=async(bytes,...options)=>{if(bytes[0]===112&&(bytes[1]===12&&[1,7].includes(bytes[2])||bytes[1]===30&&bytes[2]===2||bytes[1]===6&&bytes[2]===27||bytes[1]===13&&[1,2].includes(bytes[2]))&&report.quickbarWireSent.length<64)report.quickbarWireSent.push({at:Date.now(),major:bytes[1],minor:bytes[2],bytes:[...bytes.subarray(0,512)],complete:bytes.length<=512});return originalSend(bytes,...options);};
  }
  if(actionPolymorphCheck){
   const originalSend=current.peer.sendGameMessage.bind(current.peer);report.polymorphWireSent=[];
   current.peer.sendGameMessage=async(bytes,...options)=>{if(bytes[0]===112&&bytes[1]===6&&bytes[2]===30&&report.polymorphWireSent.length<16)report.polymorphWireSent.push({at:Date.now(),controlledId:current.world.localObjectId,beforeAppearance:current.world.registry.get(current.world.localObjectId)?.appearance?.appearance,bytes:[...bytes]});return originalSend(bytes,...options);};
  }
  if(actionWorldRadialCheck){
   const originalSend=current.peer.sendGameMessage.bind(current.peer);report.worldRadialWireSent=[];
   current.peer.sendGameMessage=async(bytes,...options)=>{if(bytes[0]===112&&bytes[1]===6&&[2,8,20].includes(bytes[2])&&report.worldRadialWireSent.length<32)report.worldRadialWireSent.push({at:Date.now(),minor:bytes[2],controlledId:current.world.localObjectId,bytes:[...bytes]});return originalSend(bytes,...options);};
  }
  if(actionCombatPresentationCheck){
   const originalSend=current.peer.sendGameMessage.bind(current.peer);report.combatPresentationWireSent=[];
   current.peer.sendGameMessage=async(bytes,...options)=>{if(bytes[0]===112&&bytes[1]===6&&[2,18,20].includes(bytes[2])&&report.combatPresentationWireSent.length<32)report.combatPresentationWireSent.push({at:Date.now(),minor:bytes[2],controlledId:current.world.localObjectId,bytes:[...bytes]});return originalSend(bytes,...options);};
  }
  if(sheetTrial||associateTrial){
   // Both trials inspect native GUI selections. Only the player may bind shortcuts.
   // Completed session requests are recorded independently.
   const originalSend=current.peer.sendGameMessage.bind(current.peer);
   current.peer.sendGameMessage=(bytes,...options)=>{
    const page=report.alloySheetSends?.at(-1)?.page;
    if(sheetTrial&&(page===1||page===2)&&bytes[0]===112&&bytes[1]===30&&bytes[2]===2){
     const reader=new SheetReader(1);
     if(reader.setReadMessage(bytes.subarray(3),bytes.length-3,0xffffffff,1)===1){
      const index=reader.readByte(),type=reader.readByte(),definition=type===3||type===4?reader.readInt():null;
      (report.alloySheetDropWire??=[]).push({connection,generation:current.areaGeneration,areaId:current.world.areaId,
       owner:current.world.localObjectId,page,index,type,definition,valid:reader.messageReadOverflow()===0&&reader.messageReadUnderflow()===0});
     }
    }
    if(bytes[0]===112&&bytes[1]===53&&bytes[2]===1){
     const reader=new SheetReader(1);
     if(reader.setReadMessage(bytes.subarray(3),bytes.length-3,0xffffffff,1)===1){
      const event=reader.readWord();
      if(event===3||event===4){
       const definition=reader.readWord(),subject=reader.readObjectIdClient(),position=[reader.readFloat(),reader.readFloat(),reader.readFloat()];
       (report.alloySheetWire??=[]).push({connection,generation:current.areaGeneration,areaId:current.world.areaId,
        owner:current.world.localObjectId,event,definition,subject,position,...(associateTrial?{page}:{}),
        valid:reader.messageReadOverflow()===0&&reader.messageReadUnderflow()===0});
      }
     }
    }
    return originalSend(bytes,...options);
   };
  }
  if(actionAssociateRecordCheck){
   const originalSend=current.peer.sendGameMessage.bind(current.peer);report.associateRecordWireSent=[];
   current.peer.sendGameMessage=async(bytes,...options)=>{if(bytes[0]===112&&(bytes[1]===21&&bytes[2]===1||bytes[1]===53&&bytes[2]===1)&&report.associateRecordWireSent.length<96)report.associateRecordWireSent.push({at:Date.now(),major:bytes[1],minor:bytes[2],controlledId:current.world.localObjectId,bytes:[...bytes]});return originalSend(bytes,...options);};
  }
  current.on('state',state=>{if(ending||current!==session||connection!==lobby.connection)return;
   if(controlledSnapshotRequest&&state.phase==='playing')retryControlledSnapshotWake();if(levelSourceCheck){try{levelSourceHarness.observe(current,connection);}catch{levelSourceHarness.failure??='Received class observation was incomplete';}}if(['playing','area-loading'].includes(state.phase))lobby.creating=false;report.states.push({connection,phase:state.phase});crashContext.phase(state.phase,connection);});
  current.on('message',({message,areaGeneration,nuiLayoutSerial})=>{if(ending||current!==session||connection!==lobby.connection)return;if(levelSourceCheck){try{levelSourceHarness.disclosure(current,connection,message);}catch{levelSourceHarness.failure??='Received disclosure observation was incomplete';}}
   if(levelClassTrial&&current.world.players.size>1){void finish('Level Class requires a solo server');return;}
   if(inventoryReopen?.owner===current)current.observePrimaryInventoryReopen(inventoryReopen.scope,message,areaGeneration);
   if(traceHudTravel&&message.kind==='examine'&&message.type==='item'&&message.inventoryAdmission!==undefined){
    const replies=report.alloyInventoryExamines??=[];
    replies.push({connection,generation:areaGeneration,areaId:current.world.areaId,actorId:message.actorId,
     actorLifetime:message.actorLifetime,item:message.targetId,admission:message.inventoryAdmission});
   }
   if(message.kind==='object-updates'&&report.alloyTriggerSends?.length&&traceHudTravel){
    require('./alloy/session_link.cjs').observeExit(report.alloyTriggerSends.at(-1),current.world,connection,areaGeneration,message.records);
   }
   // Keep the last inventory changes alongside the action journal. Record
   // identifiers and cell changes only, never item text or packet contents.
   if(message.kind==='object-updates'&&message.records?.some(row=>row.action==='inventory')){
    const rows=[];
    let total=0;
    for(const row of message.records){
     if(row.action!=='inventory'||!['I','R','C'].includes(row.channel))continue;
     total++;
     if(rows.length<32)rows.push({channel:row.channel,op:row.operation,id:row.id,x:row.x,y:row.y,slot:row.slot,stack:row.stackSize??row.item?.stackSize});
    }
    if(total){
     const history=report.inventoryReceipts??=[];
     if(history.length>=128)history.shift();
     const views=current.world.inventories;
     history.push({at:Date.now(),connection,areaGeneration,actor:current.world.localObjectId,
      container:current.world.containers.get('C'),receipt:views.get('C')?.receipt,
      combinedRequest:current.combinedInventoryRequest,complete:message.complete,
      counts:['I','R','C'].map(channel=>views.get(channel)?.entries?.length??0),total,rows});
    }
   }
   if(storeFixture)merchant.receive(report,current,connection,message);
   if(identifyFixture)identify.receive(report,current,connection,message);
   if(journalFixture&&message.kind==='journal'&&[6,7,9].includes(message.operation)){
    const journal=current.world.journal,quest=journal.entries.get('native_journal');
    (report.alloyJournalUpdates??=[]).push({connection,generation:areaGeneration,areaId:current.world.areaId,
     actorId:current.world.localObjectId,operation:message.operation,request:report.fixtureRequests??0,
     loaded:journal.loaded,entries:journal.entries.size,state:quest?.state??0,completed:!!quest?.completed,priority:quest?.priority});
   }
   if(associateTrial&&message.kind==='inventory-result'&&message.operation==='move'&&report.associateWire.length<64)
    report.associateWire.push({kind:'move-result',item:message.itemId,minor:message.minor,success:message.success,alternate:message.alternate});
   if(associateTrial&&message.kind==='object-updates'){
    const move=report.associateWire.findLast(row=>row.kind==='move');
    if(move)for(const row of message.records??[]){
     if(row.action!=='inventory'||row.channel!=='R'||row.id!==move.item||!['M','A'].includes(row.operation))continue;
     const item=current.world.registry.get(row.id),loc=item?.inventoryLocation;
     if(report.associateWire.length<64&&item?.inventoryLocationStatus==='current'&&loc?.channel==='R'&&loc.x===row.x&&loc.y===row.y)
      report.associateWire.push({kind:'backpack',operation:row.operation,item:row.id,owner:loc.ownerId,x:row.x,y:row.y});
    }
   }
   if(associateTrial&&message.kind==='inventory-window-status'&&report.associateWire.length<64){
    const {receiptSerial,serial,actorId}=current.world.inventoryWindows.snapshot().alternate;
    report.associateWire.push({kind:'receipt',owner:message.ownerId,open:message.open,receiptSerial,serial,actorId});
   }
   if(actionQuickbarCheck&&message.kind==='inventory-window-status'){report.quickbarAssociateWindows??=[];if(report.quickbarAssociateWindows.length<32)report.quickbarAssociateWindows.push({at:Date.now(),...structuredClone(message),windows:current.world.inventoryWindows.snapshot()});report.quickbarInventoryTimings??=[];if(report.quickbarInventoryTimings.length<128)report.quickbarInventoryTimings.push({phase:'accepted-window-message',at:Date.now(),owner:message.ownerId,open:message.open});}
   if(actionQuickbarCheck&&message.kind==='object-updates'&&message.records?.some(row=>row.action==='inventory'&&['r','i'].includes(row.channel))){quickbarInventoryRevision++;report.quickbarInventoryTimings??=[];if(report.quickbarInventoryTimings.length<128)report.quickbarInventoryTimings.push({phase:'accepted-inventory-message',at:Date.now(),revision:quickbarInventoryRevision});}
   if(actionQuickbarCheck&&message.kind==='object-updates')for(const row of message.records??[])if(row.action==='inventory'&&['r','i'].includes(row.channel)){report.quickbarAssociateInventory??=[];if(report.quickbarAssociateInventory.length<64)report.quickbarAssociateInventory.push({at:Date.now(),id:row.id,operation:row.operation,channel:row.channel,slot:row.slot,x:row.x,y:row.y,panel:row.panel,pageCount:row.pageCount,ownerId:current.world.inventories.get(row.channel)?.ownerId,entries:current.world.inventories.get(row.channel)?.entries?.length});}
   if(actionPolymorphCheck&&message.kind==='object-updates')for(const row of message.records??[])if(row.action==='appearance'&&row.id===current.world.localObjectId&&row.state?.appearance!==undefined){report.polymorphAppearanceEvents??=[];if(report.polymorphAppearanceEvents.length<32)report.polymorphAppearanceEvents.push({at:Date.now(),id:row.id,appearance:row.state.appearance,areaGeneration});}
   if(actionCombatPresentationCheck&&message.kind==='object-updates')for(const row of message.records??[])if(row.id===current.world.localObjectId&&row.state&&(row.state.animation!==undefined||row.state.facingTarget!==undefined)){report.combatPresentationReceived??=[];if(report.combatPresentationReceived.length<96)report.combatPresentationReceived.push({at:Date.now(),id:row.id,animation:row.state.animation,cast:row.state.cast,attacks:row.state.attacks?.length??0,facingTarget:row.state.facingTarget,pathCount:row.state.path?.length});}
   if(actionNpcCombatCheck&&message.kind==='object-updates')for(const row of message.records??[]){const object=current.world.registry.get(row.id);if(object?.objectType===5&&!object.replicationRemoved&&row.state&&(row.state.animation!==undefined||row.state.facingTarget!==undefined)){report.npcCombatReceived??=[];if(report.npcCombatReceived.length<128)report.npcCombatReceived.push({at:Date.now(),id:row.id,nativeLifetime:rawCombat.identity(object),generation:areaGeneration,areaId:current.world.areaId,animation:row.state.animation,attacks:structuredClone(row.state.attacks??[]),facingTarget:row.state.facingTarget,pathCount:row.state.path?.length,classesDisclosed:Object.hasOwn(object.replicated?.stats??{},'classes')});}}
   if(playersPeer&&report.playersPartner&&areaGeneration===report.playersSolo.generation){
    if(barterFixture)barterTrial.receive(current.world,message);
    if(invitationFixture&&message.kind==='party-invite-notice'&&message.major===36&&message.minor===3&&
       report.playersInvites.length<16){
     const {serial,name}=current.world.partyInviteNotice;
     if(name===message.name)report.playersInvites.push({serial,name});
    }
    if(message.kind==='player-attitude'&&message.playerId===report.playersPartner.playerId&&
       (report.playersAttitudes?.length??0)<64){
     const {sourcePlayerId,playerId,likes,own}=message;
     (report.playersAttitudes??=[]).push({sourcePlayerId,playerId,likes,own,step:report.playersPartner.operations.length});
    }
    if(message.kind==='player-list-delete'&&message.playerId===report.playersPartner.playerId&&
       !current.world.players.has(message.playerId))report.playersPartner.removed=true;
    // The module's SendMessageToPC replies arrive as server feedback.
    if(message.kind==='combat-feedback'&&report.playersEvents.length<96){
     const text=message.data?.strings?.[0]?.text;
     if(typeof text==='string'&&/^NATIVE_PLAYERS_GUI_(?:(?:TYPE|INT):-?\d+|TARGET:(?:NativeBarterPartner)?)$/.test(text))
      report.playersEvents.push(text);
    }
   }
   if(connectTrial&&message.kind==='server-character-player'&&current===session&&connection===lobby.connection){
    report.chooserPageWire.find(w=>w.connection===connection).received++;
   }
   if(actionLobbyPagesCheck&&message.kind==='server-character-player'&&current===session&&connection===lobby.connection)report.lobbyPageWire.received.push({present:message.present,id:message.character.id,classes:message.character.classes??[]});
   if(actionPlayersCheck&&message.kind==='object-updates')for(const row of message.records){const misc=row.state?.light;if(misc?.field270!==undefined){report.captionTrace??=[];if(report.captionTrace.length>=64)report.captionTrace.shift();report.captionTrace.push({at:Date.now(),id:row.id,mode:misc.field270,text:String(misc.field278??'').slice(0,256)});}}
   if(actionBarterCheck&&(message.kind.startsWith('barter-')||message.kind==='object-updates'&&message.records.some(row=>row.action==='inventory'))){
    report.barterTrace??=[];if(report.barterTrace.length>=160)report.barterTrace.shift();
    report.barterTrace.push({kind:message.kind,...(message.kind==='object-updates'?{records:message.records.filter(row=>row.action==='inventory').map(({channel,operation,id,x,y,slot})=>({channel,operation,id,x,y,slot}))}:{message}),actorId:current.world.localObjectId,open:current.world.barter?.open,repositories:Object.fromEntries(['R','I','A','B'].map(channel=>[channel,(current.world.inventories.get(channel)?.entries??[]).map(row=>({id:row.id,channel:current.world.registry.get(row.id)?.inventoryLocation?.channel,ownerId:current.world.registry.get(row.id)?.inventoryLocation?.ownerId}))]))});
   }
   if(actionCheck){report.actionEventCounts??={};report.actionEventCounts[message.kind]=(report.actionEventCounts[message.kind]??0)+1;if(['spell-feedback','combat-feedback','server-speech','safe-projectile'].includes(message.kind)){report.actionProtocol??=[];if(report.actionProtocol.length>=128)report.actionProtocol.shift();report.actionProtocol.push(structuredClone(message));}}
   if(actionQuickbarCheck&&message.kind.startsWith('dialog-')){report.quickbarDialogTimeline??=[];if(report.quickbarDialogTimeline.length<64)report.quickbarDialogTimeline.push({at:Date.now(),direction:'server',kind:message.kind,entryId:message.entryId,firstCount:message.firstCount,secondCount:message.secondCount,replyCount:message.replies?.length});}
   if(actionQuickbarCheck&&quickbarTestItemIds.size){
    report.quickbarItemTrace??=[];
    if(message.kind==='object-updates')for(const row of message.records??[])if((quickbarTestItemIds.has(row.id)||row.action==='inventory'&&row.channel==='I')&&report.quickbarItemTrace.length<128)report.quickbarItemTrace.push({at:Date.now(),direction:'server',kind:row.action,id:row.id,channel:row.channel,operation:row.operation,slot:row.slot,remove:row.remove,items:[...quickbarTestItemIds].map(id=>quickbarTestItemState(current.world,id))});
    if(message.kind==='inventory-result'&&report.quickbarItemTrace.length<128)report.quickbarItemTrace.push({at:Date.now(),direction:'server',...structuredClone(message),itemState:quickbarTestItemState(current.world,message.itemId)});
   }
   if((effectFixture||alloyLiveTrial&&process.env.NWNANALOG_ALLOY_EFFECT_LIFETIME_CHECK==='1')&&message.kind==='object-updates'){
    for(const row of message.records??[])if(row.action==='player-state'&&row.id===current.world.localObjectId&&row.state?.effectIcons){
     const icons=row.state.effectIcons;
     if(icons.added.length||icons.removed.length)(report.alloyEffectUpdates??=[]).push({
      connection,generation:areaGeneration,areaId:current.world.areaId,actorId:row.id,...structuredClone(icons),
      serials:structuredClone(current.world.registry.get(row.id)?.playerState?.effectIconSerials??{})
     });
    }
   }
   if(actionRadialCheck&&message.kind==='object-updates')for(const row of message.records??[])if(row.action==='player-state'&&row.state?.playerFlags!==undefined){report.radialActivityFlags??=[];if(report.radialActivityFlags.length<64)report.radialActivityFlags.push({id:row.id,flags:row.state.playerFlags});}
   if(current!==session||connection!==lobby.connection||ending)return;
   forwardArelithDoorSkills(current,areaGeneration,message,send);
   if(message.kind==='client-area')wakeFirstWorldSnapshot(current,connection,areaGeneration);
   if(message.kind==='client-area')controlledSnapshotRequest=null;
   else if(message.kind==='object-control'&&message.major===5&&message.minor===2){
    observeControlledSnapshotAssignment(current,connection,areaGeneration,message.objectId);
   }else if(controlledSnapshotRequest&&message.kind==='object-updates')retryControlledSnapshotWake();
   // The clock bridge has already published D/A in record order. Give scene
   // owners the new disclosure before any dependent data from this packet.
   if(selfTellCheck&&message.kind==='server-speech'&&message.channel===4&&message.text?.text==='cxcheck'&&
      message.objectId===current.world.localObjectId&&report.selfTell?.connection===connection&&
      report.selfTell?.generation===areaGeneration&&report.selfTell?.actorId===message.objectId)report.selfTell.echoes++;
   const creatureReentry=creatureReentryFrame(current.world,areaGeneration,connection,message,rawCombat);
   if(creatureReentry)send(creatureReentry);
   let nativeTextEvent=null;try{nativeTextEvent=nativeTextEvents.capture(current.world,message,areaGeneration,connection);}catch{report.nativeTextEventCaptureFailures=Math.min(65535,(report.nativeTextEventCaptureFailures??0)+1);}
   if(combatTextFixture&&report.fixtureRequests===1){
    const actor=current.world.localObjectId;
    if(message.kind==='damage-feedback'&&message.targetId===actor&&message.damage[8]===3)
     (report.combatDamage??=[]).push({actor,connection,generation:areaGeneration});
    if(message.kind==='combat-feedback'&&message.type===94&&nativeTextEvent?.source?.id===actor&&
       message.data.objects?.[0]===actor&&message.data.strings?.[0]?.text==='GODOT_FEEDBACK_PROMPT')
     (report.combatPrompts??=[]).push({actor,connection,generation:areaGeneration,serial:nativeTextEvent.serial});
   }
   for(const frame of rawTileVisibility.frames(current.world,message,areaGeneration,connection))send(frame);
   for(const frame of rawCreatureVisibilityPermission.frames(current.world,message,areaGeneration,connection))send(frame);
   if(message.kind==='voice-play'||message.kind==='quick-chat'){const frame=rawVoice.frame(current.world,message,areaGeneration,connection,nativeTextEvent);if(frame)send(frame);}
   if(message.kind==='script-sound'){const frame=rawScriptSounds.frame(current.world,message,areaGeneration,connection);if(frame)send(frame);}
   if(message.kind==='sound-object'&&areaGeneration>0&&Number.isInteger(current.world.areaId)){
    const {operation,objectId}=message;
    const source=current.world.registry.get(objectId),areaId=current.world.areaId;
    if(operation===7?!source:(source?.objectType===16&&source.areaId===areaId)){
     send({kind:'raw-area-audio',generation:areaGeneration,areaId,command:{placedSound:{operation,objectId,sound:source?.state}}});
    }
   }
   if(message.kind==='ambient-command'&&areaGeneration>0&&Number.isInteger(current.world.areaId))send({kind:'raw-area-audio',generation:areaGeneration,areaId:current.world.areaId,command:message});
   if(message.kind==='area-weather'&&areaGeneration>0&&Number.isInteger(current.world.areaId))send({kind:'raw-area-audio',generation:areaGeneration,areaId:current.world.areaId,command:{weather:message.weather}});
   if(message.kind==='area-static-lighting'&&areaGeneration>0&&Number.isInteger(current.world.areaId)){
    // Placeable on/off state follows the normal object snapshot. Tile changes
    // belong to the active grid, which can outlive many of those snapshots.
    const tiles=current.world.acceptedAreaLightTiles(message);
    if(tiles?.length)send({kind:'raw-area-tile-lights',generation:areaGeneration,areaId:current.world.areaId,tiles});
   }
   if(message.kind==='area-shadow-direction'&&areaGeneration>0&&message.areaId===current.world.areaId)send({kind:'raw-area-shadow-direction',generation:areaGeneration,areaId:message.areaId,role:message.role,direction:message.direction,durationSeconds:message.durationSeconds});
   if(message.kind==='module-pause-state')send({kind:'raw-area-audio-pause',mask:message.mask,value:message.value});
   if(message.kind==='stock-group-selection'&&current.world.module)sendForConnection(connection,{
    kind:'raw-stock-group-selection',generation:areaGeneration,areaId:current.world.areaId,operation:message.operation,objectIds:message.objectIds
   });
   if(cameraAttachTrial&&message.kind==='camera-attach')
    report.cameraAttachments.push({connection,areaGeneration,objectId:message.objectId,findClearView:message.findClearView,controlled:current.world.localObjectId});
   if(message.kind==='camera-mode')send({kind:'raw-camera-mode',mode:message.mode,generation:areaGeneration});
   if(message.kind==='cutscene-mode')send({kind:'raw-camera-cutscene',enabled:message.enabled});
   if(['camera-limits','camera-lock','camera-flags','camera-height','camera-location','camera-store','camera-restore','camera-attach'].includes(message.kind))
    send({kind:'raw-camera-constraints',command:message,generation:areaGeneration});
   if(message.kind==='audio-stream'&&current.resourceResult?.ready)send(message);
   if(message.kind==='resource-override'){
    sendForConnection(connection,message);
    const records=report.resourceOverrides??=[];
    if(records.length<64)records.push({connection,phase:current.phase,areaGeneration,operation:message.operation,resourceType:message.resourceType,source:message.source,replacement:message.replacement});
   }
   if(['object-updates','object-visual','area-visual','safe-projectile'].includes(message.kind)){const frame=rawVisual.frame(current.world,areaGeneration,connection,message);if(frame){send(frame);report.rawVisualEvents=(report.rawVisualEvents??0)+frame.events.length;}}
   if(message.kind==='gui-panel-disabled'||message.kind==='gui-panel-popup'){const event=guiPanelEventForHost(current.world,message,areaGeneration);if(event)send({kind:'ui-protocol',generation:areaGeneration,message:{kind:'gui-panel-access-event',event}});}
   if(message.kind==='inventory-window-status')send({kind:'ui-protocol',generation:areaGeneration,message:{...message,windows:current.world.inventoryWindows.snapshot()}});
   if(message.kind==='dm-area-debug-info')send({kind:'ui-protocol',generation:areaGeneration,message});
   if (message.major === 33 && [1,2,3,6,7].includes(message.minor))
    sendForConnection(connection,{kind:'ui-protocol',generation:areaGeneration,message});
   if(message.kind.startsWith('nui-')){
    const serial=message.kind==='nui-create'||nuiLayoutSerial!==undefined?current.world.nui.windows.get(message.token)?.serial:undefined;
    const recovery=nuiLayoutSerial!==undefined?{serial:nuiLayoutSerial,current:current.nativeNuiLayoutRecovery?.()===true,generation:current.areaGeneration}:undefined;
    const frame=alloyRenderer
     ?nuiInboundNumbers.alloyProtocolFrame(message,areaGeneration,current.world.nui.windows,recovery)
     :nuiInboundNumbers.protocolFrame(message,areaGeneration,serial,current.preserveNuiInboundNumbers?.()===true,recovery);
    if(frame)send(frame);
   }
   if(message.kind.startsWith('barter-'))send({kind:'ui-protocol',generation:areaGeneration,message:{...message,nativeBarterSerial:current.world.barter?.serial??0,nativeBarterRevision:current.world.barter?.revision??0}});
    else if(message.kind==='dialog-close'&&message.major===20&&message.minor===5)
     send({kind:'ui-protocol',generation:areaGeneration,message,wireDialogClose:true});
    else if(['combat-feedback','spell-feedback','skill-feedback','counterspell-feedback','damage-feedback','attack-feedback','initiative-feedback','server-speech','dialog-entry','dialog-replies','dialog-selected','dialog-close','examine','custom-token','tlk-overrides','inventory-result','inventory-ack','level-up-classes','level-up-available','level-up-result','store-open','store-close','store-transaction'].includes(message.kind)){
     const nativeFloatyTargets=alloyRenderer&&nativeTextEvents.floatyTargets(current.world,message,areaGeneration,connection);
     send({kind:'ui-protocol',generation:areaGeneration,message:nativeFloatyTargets?{...message,nativeFloatyTargets}:nativeTextEvent?{...message,nativeTextEvent}:message});
    }
   if(message.kind==='object-updates'){const frame=rawCombat.frame(current.world,areaGeneration,connection);if(frame){send(frame);report.rawCombatEvents=(report.rawCombatEvents??0)+frame.events.length;}}
   if(message.kind==='whirlwind-attack'){const frame=rawCombat.whirlwind(current.world,areaGeneration,connection,message);if(frame){send(frame);report.rawCombatEvents=(report.rawCombatEvents??0)+frame.events.length;}}
   if(snapshotGeneration!==areaGeneration||message.kind!=='object-updates')return;
   const records=rawWorldMotion.records(current.world,connection,areaGeneration,creatureReentry,
    report.rawWorldMotionReceipts,worldDeltas.base,rawCombat);
   if(actionCorrectionCheck)for(const record of records){if(record.id!==current.world.localObjectId||!record.changes.position)continue;report.correctionWirePositions??=[];if(report.correctionWirePositions.length>=16)report.correctionWirePositions.shift();report.correctionWirePositions.push({revision:record.revision,position:record.changes.position});}
   if(records.length)send({kind:'movement',areaId:current.world.areaId,generation:areaGeneration,records});
  });
 };
 const attachLiveSession=(current,connection)=>{
  attach(current,connection);
  lobby.attach(current,connection);
  if(alloyRenderer)cxDevice.attach(current,connection);
  networkApplicationJournal.attach(current,connection);
  debugAssertJournal.attach(current,connection);
 };
 const createSession=async(request,connection,{signal,owned=()=>!ending&&connection===lobby.connection}={})=>{
  const {nativeVaultId=null,...options}=request,state={connection,vaultId:nativeVaultId};
  if(transferTrial){
   if(options.host!=='127.0.0.1'||options.port!==5135||options.cacheDirectory!==cacheDirectory)
    throw Error('NWSync transfer escaped the private DM session');
   options.reuseInstalledNWSync=false;
  }
   const created=await createInstalledNetworkSession({...options,language:activeLanguage,legacyCodepage,gameObjectCacheBits,stockMovementSequence:true,signal,runGeneralWork:generalWork.available()?generalWork.run:null,onServerQueryDebugNetwork:networkApplicationJournal.observeServerQuery(connection,owned),onDiagnostic:d=>{if(report.diagnostics.length<128)report.diagnostics.push(d);sessionFailureJournal.record(d,connection);},persistCharacter:async message=>{
    if(levelClassTrial){report.levelClassTrial.exports++;throw Error('Private Level Class cannot save character data');}
    // Trial exports never enter the vault. Only the two owned Wizard replies are admitted.
    if(macroTrial){
     const {parseGff}=await import('../../src/gff.js');
     return macro.exported(created.session,connection,lobby,parseGff(message.data,'BIC ').root);
    }
    if(directHandoffCheck){if(!directHandoffHarness.exported(created.session,connection,message.data))throw Error('Unexpected owned direct export');return{id:'native-direct-handoff',name:'Original handoff fixture'};}
    if(!actionCheck&&!creationCheck&&!levelSourceCheck&&!scriptFloatingOwned){rememberVaultId(created.session);const saved=await vault.save(message,{id:state.vaultId});state.vaultId=saved.id;return saved;}
    const {parseGff}=await import('../../src/gff.js'),c=parseGff(message.data,'BIC ').root;
    report.exportedCharacter={sha256:crypto.createHash('sha256').update(message.data).digest('hex'),gender:c.Gender,goodEvil:c.GoodEvil,lawChaos:c.LawfulChaotic,race:c.Race,subrace:c.Subrace,age:c.Age,appearance:c.Appearance_Type,biography:c.Description?.entries?.[0]?.text??'',classes:c.ClassList.map(v=>({id:v.Class,level:v.ClassLevel,domain1:v.Domain1??null,domain2:v.Domain2??null,school:v.School??null})),abilities:['Str','Dex','Con','Int','Wis','Cha'].map(k=>c[k]),skills:(c.SkillList??[]).map(v=>v.Rank),feats:(c.FeatList??[]).map(v=>v.Feat),known:Object.fromEntries(c.ClassList.map(v=>[v.Class,Array.from({length:10},(_,l)=>v['KnownList'+l]??[]).flat().map(s=>s.Spell)]))};
    if(levelSourceCheck&&levelSourceHarness.exportOwner){const {getGffStructType,getGffFieldTypes}=await import('../../src/gff.js');levelSourceHarness.exported(created.session,connection,c,getGffStructType,getGffFieldTypes);const file=run+'.level-source-export.bic';await fs.writeFile(path.join(project,'reports',file),message.data,{flag:'wx'});report.levelUpSourceExport={file,sha256:report.exportedCharacter.sha256};}
    if(creationCheck){const {getGffStructType,getGffFieldTypes}=await import('../../src/gff.js');report.creationExportDetails=require('./native-creation-export-proof.cjs').snapshot(c,getGffStructType,getGffFieldTypes);report.creationExportHitpoints=require('./native-creation-hp-proof.cjs').snapshot(c,getGffFieldTypes);if(arg('creation-class')==='cleric')report.creationExportClassFields=require('./native-creation-class-proof.cjs').snapshot(c,getGffStructType,getGffFieldTypes);report.creationAuthoritativeHitpoints=require('./native-creation-hp-owner.cjs').witness(creationHpOwner,created.session,session,connection,Boolean(report.creationPostAdmissionExportRequested));report.creationExports??=[];if(report.creationExports.length>=8)throw Error('Owned creation export evidence exceeded its finite bound');const file=run+'.export'+(report.creationExports.length?'-'+report.creationExports.length:'')+'.bic';await fs.writeFile(path.join(project,'reports',file),message.data,{flag:'wx'});report.creationExports.push({file,sha256:report.exportedCharacter.sha256,at:Date.now(),postAdmissionRequested:Boolean(report.creationPostAdmissionExportRequested)});}
    if(actionQuickbarCheck){const row=c.QBList?.[35],canonical={QBObjectType:row?.QBObjectType,QBCommandLabel:row?.QBCommandLabel,QBCommandLine:row?.QBCommandLine};report.quickbarExportHistory??=[];if(report.quickbarExportHistory.length<4)report.quickbarExportHistory.push({at:Date.now(),sha256:report.exportedCharacter.sha256,count:c.QBList?.length??0,slot35:canonical});if(report.quickbarMacroExportRequested&&!report.quickbarMacroPersistence)report.quickbarMacroPersistence={success:Array.isArray(c.QBList)&&c.QBList.length===36&&row?.QBObjectType===18&&row.QBCommandLabel==='Native macro'&&row.QBCommandLine==='/tk NATIVE_QUICKBAR_MACRO_ACK',sha256:report.exportedCharacter.sha256,count:c.QBList?.length??0,slot35:canonical,source:'Original-server character-export BIC QBList before scratch-slot restoration; not the client-owned layout mirror'};}
    return{id:'native-local-actions',name:'Local actions fixture'};
   }});
  if(signal?.aborted||!owned()){await created.session.disconnect();throw Error('Cancelled native session preparation');}
  if(transferTrial){
   const {resources,serverInfo}=created.session;
   if(serverInfo?.serverName!=='Private DM Creator Trial'||serverInfo.playerCount!==0||
      resources.sourcePolicy?.reuseInstalledNWSync!==false){
    await created.session.disconnect();
    throw Error('NWSync transfer requires the isolated DM server and cache');
   }
   // Validate the actual advertisement before the ordinary resource owner can fetch anything.
   const findManifest=resources.findManifest;
   resources.findManifest=async(hash,context)=>{
    const ad=context?.advertisement;
    if(hash!==transfer.hash||ad?.hash!==hash||ad.manifests.length||
       (ad.url!==transfer.url&&ad.url!==transfer.url.slice(0,-1)))throw Error('Unexpected NWSync transfer advertisement');
    const manifest=await findManifest(hash,context);
    if(manifest.entries.length!==transfer.entries)throw Error('Unexpected NWSync transfer contents');
    return manifest;
   };
  }
  // Only resource/login metadata crosses handoffs. Identity is cloned by the
  // policy-checked coordinator; private credentials and source pins are absent.
  const config={};for(const key of ['install','name','userDirectory','cacheDirectory','modsDirectory','disabledMods','reuseInstalledNWSync','modProfilePlan'])if(options[key]!==undefined)config[key]=structuredClone(options[key]);
  sessionConfigs.set(created.session,Object.freeze(config));sessionPersistence.set(created.session,state);
  created.session.deferNuiResources=true;
  if(uiScalePercent!==undefined)await created.session.setUiScalePercent(uiScalePercent);
  if(chatSwearFilterEnabled!==undefined)await created.session.setChatSwearFilterDeviceProperty(chatSwearFilterEnabled);
  return created;
 };
 const {readCatalogCharacter}=await import('./native-local-character-files.mjs');
 lobby=new NativeLobby({listLocal:async()=>{localCatalog.clear();const status=await settings.status(),{discoverLocalCharacterFiles}=await import('./native-local-character-discovery.mjs');const discovered=await discoverLocalCharacterFiles({install,profileDirectory:userDirectory,modsDirectory:status.modsDirectory,disabledMods:status.disabledMods}),rows=discovered.rows;localCharacterRoots=[...discovered.roots,path.join(vault.directory,'blobs')];if(!localCheck)for(const entry of await vault.list())rows.push({key:'vault:'+entry.id,label:entry.name+' (saved)',source:'vault',vaultId:entry.id,file:path.join(vault.directory,'blobs',entry.sha256+'.bic'),catalogStem:entry.id});const {localCharacterFile}=await import('./native-local-character-files.mjs');for(const row of rows){row.nativeFile=await localCharacterFile(row.file);if(row.storageSource)row.nativeFile.storageSource=row.storageSource;localCatalog.set(row.key,row);}report.localDiscovery={rows:rows.length,roots:localCharacterRoots.length,profile:rows.filter(row=>row.source==='local').length,workshop:rows.filter(row=>row.source==='workshop').length};return rows;},readLocal:async (key,expectedFile)=>{const row=localCatalog.get(key);if(!row)throw Error('Unknown local character');if(directHandoffCheck){if(key!=='installed:wizard.bic'||path.resolve(row.file)!==path.join(install,'data/lcv/wizard.bic'))throw Error('Direct handoff installed character identity differs');const bytes=await fs.readFile(row.file);directHandoffHarness.readCharacter(session,lobby.connection,key,bytes);return bytes;}if(scriptFloatingOwned){if(key!=='installed:wizard.bic'||path.resolve(row.file)!==path.join(install,'data/lcv/wizard.bic'))throw Error('ScriptFloating installed Wizard identity differs');const bytes=await fs.readFile(row.file);report.scriptFloatingInstalledCharacter={sha256:crypto.createHash('sha256').update(bytes).digest('hex'),bytes:bytes.length,unchanged:true};return bytes;}if(levelSourceCheck){const recipe=levelSourceHarness.recipe;if(key!==checkedCharacterKey||path.resolve(row.file)!==path.join(install,'data/lcv',recipe.file)||!session?.resolver||session.closed)throw Error('Owned source level-up installed file/scope differs');const original=await fs.readFile(row.file),{parse2da}=await import('../../src/area.js'),{decodeResourceText}=await import('../../src/resource_archive.js'),xp=parse2da(decodeResourceText(await session.resolver.getResource('exptable',2017))),fixture=(await import('./native-level-up-source-fixture.mjs')).xpOnlyLevelSourceCharacter(original,xp,levelSourceName);report.levelUpSourceFixture=fixture.metadata;return fixture.bytes;}if(actionNpcCombatCheck){const fixture=require('./native-npc-combat-character.cjs').exactNpcCharacter(await fs.readFile(row.file));report.actionCharacter=fixture.metadata;return fixture.bytes;}if(actionCheck){const input=await fs.readFile(row.file),fixture=await(await import('./native-actions-fixture.mjs')).actionTestCharacter(input,{rangedWeapon});report.actionCharacter=fixture.metadata;
  if(radialCaster!=='standard'){const spellFixture=await(await import('./native-radial-spell-fixture.mjs')).radialSpellCharacter(fixture.bytes,radialCaster);fixture.bytes=spellFixture.bytes;fixture.metadata.radial=spellFixture.metadata;fixture.metadata.uploadedSha256=spellFixture.metadata.uploadedSha256;}
  const {parseGff}=await import('../../src/gff.js'),c=parseGff(fixture.bytes,'BIC ').root;
  report.characterPreviewExpected={sha256:fixture.metadata.uploadedSha256,abilities:Object.fromEntries(['Str','Dex','Con','Int','Wis','Cha'].filter(k=>Number.isInteger(c[k])).map(k=>[k,c[k]])),classes:c.ClassList.filter(v=>Number.isInteger(v.Class)&&Number.isInteger(v.ClassLevel)).map(v=>({id:v.Class,level:v.ClassLevel})),skill_count:(c.SkillList??[]).filter(v=>Number.isInteger(v.Rank)).length,feat_count:(c.FeatList??[]).filter(v=>Number.isInteger(v.Feat)).length,spell_count:c.ClassList.flatMap(v=>Array.from({length:10},(_,level)=>v['KnownList'+level]??[]).flat()).filter(v=>Number.isInteger(v.Spell)).length};
  return fixture.bytes;}return readCatalogCharacter(row,{vault,expectedFile});},resolveName:async value=>value?.text??value?.entries?.[0]?.text??'',publish:send,
  connect:async(connection,details,{signal}={})=>{
   signal?.throwIfAborted();
   if(menuCheck||startupFeatureCheck)throw Error('Network connections forbidden in startup checks');
   const endpoint=policy.require(details),credentials={...details.credentials};lobby.endpoint=endpoint;report.endpoint=`${endpoint.host}:${endpoint.port}`;if(!credentials.cdKey)credentials.cdKey=await settings.cdKey();
   let pin;
   if(actionNuiObserverCheck){
    if(endpoint.host!=='127.0.0.1'||endpoint.port!==localPort)throw Error('NUI observer check requires its owned loopback game peer');
    const log=path.join(nuiObserverHome,'server','logs','nwengineLog.txt');
    if(await fs.realpath(log)!==log||(await fs.stat(log)).size>4194304)throw Error('NUI observer identity log escapes its owned fixture');
    const bytes=await fs.readFile(log),contents=bytes.toString('utf8');
    pin=contents.match(/cryptographic public identity is: ([A-Za-z0-9+/=]+)/)?.[1];
    if(!pin||!contents.includes('Loading Module: '+nuiObserverModule))throw Error('NUI observer check requires its exact running original server');
    nuiObserverLogStart={file:log,offset:bytes.length,sha256:crypto.createHash('sha256').update(bytes).digest('hex')};
    report.nuiObserverServerIdentity={fileSha256:nuiObserverLogStart.sha256,identitySha256:crypto.createHash('sha256').update(Buffer.from(pin,'base64')).digest('hex')};
   }
   if(actionCheck){if((!headlessPlayersCheck&&!report.nativeAdmission?.success)||details.name!=='GodotNativeLocalTest')throw Error('Owned action admission must pass through the native profile and Direct Connect controls');report.nativeAdmissionIdentity={name:details.name,...endpoint,admission:headlessPlayersCheck?'headless-protocol':'native-controls'};}
   const status=await settings.status();signal?.throwIfAborted();
   // Keep the same private catalog after settings refresh and rejoin.
   if((serverNuiFixture||levelStockTrial) && (status.modsDirectory!==path.join(userDirectory,'workshop') ||
       !Array.isArray(status.disabledMods) || status.disabledMods.length))
    throw Error('Isolated resource selection changed at connection');
   const modProfilePlan=localCheck||levelStockTrial?null:await activeModPlan(status);
   signal?.throwIfAborted();
   const created=await createSession({install,...endpoint,name:details.name,credentials,userDirectory,cacheDirectory,modsDirectory:status.modsDirectory,disabledMods:status.disabledMods,modProfilePlan},connection,{signal});
   if(signal?.aborted||connection!==lobby.connection){await created.session.disconnect();throw Error('Cancelled native connection');}
   lobby.previewAccountScope=crypto.createHash('sha256').update(JSON.stringify([created.session.identity.publicKey,created.metadata.name])).digest('hex');
   if(levelClassTrial){
    const info=created.session.serverInfo;
    if(endpoint.host!=='127.0.0.1'||endpoint.port!==5135||info?.serverName!=='DensePerf Renderer Trial'||
       info.playerCount!==0||created.session.localVaultAllowed!==true||
       (levelClassAccount&&levelClassAccount!==lobby.previewAccountScope)){
     await created.session.disconnect();
     throw Error('Expected the empty local-vault RendererTrial with the same private login');
    }
    levelClassAccount=lobby.previewAccountScope;
   }
   attachLiveSession(created.session,connection);directPortal.bind(created.session,connection);report.publicConnections+=endpoint.host==='127.0.0.1'?0:1;
   if(!pin&&(localCheck||localOnly)&&endpoint.host==='127.0.0.1'&&endpoint.port===localPort){if(directHandoffCheck){const source=await(await import('./native-direct-handoff-fixture.mjs')).identityPin(directHandoffMode.directory,endpoint);pin=source.pin;}else if(scriptFloatingOwned){const source=await(await import('./native-script-floating-server.mjs')).pin(scriptFloatingDirectory);pin=source.pin;report.scriptFloatingServerIdentity={fileSha256:source.fileSha256,identitySha256:source.identitySha256,descriptorSha256:source.descriptorSha256};}else if(levelSourceCheck){const source=await require('./native-level-up-source-server.cjs').pin(levelSourceDirectory);pin=source.pin;report.levelUpSourceServerIdentity={fileSha256:source.fileSha256,identitySha256:source.identitySha256,descriptorSha256:source.descriptorSha256};}else if(creationDirectory){const source=await require('./native-creation-vault-fixture.cjs').pin(creationDirectory);pin=source.pin;report.creationServerIdentitySource={path:path.relative(root,source.sourcePath).replaceAll('\\','/'),fileSha256:source.fileSha256,identitySha256:source.identitySha256,descriptorSha256:source.descriptorSha256};}else if(actionAssociateRecordCheck){const source=await require('./native-associate-record-pin.cjs').readAssociateRecordServerPin(report.associateRecordFixtureDirectory);pin=source.pin;report.associateRecordServerIdentitySource={path:path.relative(root,source.sourcePath).split(path.sep).join('/'),fileSha256:source.fileSha256,identitySha256:source.identitySha256};}else{const log=await fs.readFile(path.join(root,actionCheck?'runtime-logs/native-playability-actions-server/logs/nwengineLog.txt':'runtime-logs/local-multiplayer-server/logs/nwengineLog.txt'),'utf8');pin=log.match(/cryptographic public identity is: ([A-Za-z0-9+/=]+)/)?.[1];if(!pin)throw Error('Owned local server identity is unavailable');}}
   if(signal?.aborted||connection!==lobby.connection){await created.session.disconnect();return;}
   const connecting=created.session.connect({...endpoint,metadata:created.metadata,timeout:45000,...(pin?{expectedServerPublicKey:Buffer.from(pin,'base64')}:{})});
   if(localCancelCheck&&cancellationStage===1){setTimeout(()=>{if(connection===lobby.connection&&!created.session.closed){cancellationSentAt=performance.now();send({kind:'probe-session-cancel'});}},100);}
   await connecting;
  },disconnect:async options=>{
   const retiring=options.targetSession;
   rememberVaultId(retiring);retirePresentation(retiring,lobby.connection);
   try{if(options.saveCharacter&&retiring&&!retiring.closed&&['playing','area-loading'].includes(retiring.phase))await retiring.exportCharacter();}
   catch{throw Error('Disconnected, but the character could not be saved.');}
   finally{await retiring?.disconnect();localDisconnectedAt=Date.now();}
  },save:()=>{const current=lobby.session;rememberVaultId(current);return current.exportCharacter();}});
 directPortal=new NativeDirectPortal({lobby,policy,isCurrent:(current,connection)=>!ending&&session===current&&lobby.connection===connection,
  configFor:current=>{const config=sessionConfigs.get(current);return config?{...structuredClone(config),nativeVaultId:rememberVaultId(current)}:null;},
  prepare:async(request,connection,owned,signal)=>{const current=session,from=lobby.connection,next=await createSession(request,connection,{owned,signal});try{if(directHandoffCheck){const pin=await(await import('./native-direct-handoff-fixture.mjs')).identityPin(directHandoffMode.directory,request);next.expectedServerPublicKey=Buffer.from(pin.pin,'base64');directHandoffHarness.preparing({current,connection:from,next,endpoint:request});}return next;}catch(error){await next.session.disconnect();throw error;}},
  retire:async context=>{const{previous,to,current,signal}=context;signal.throwIfAborted();if(!current())throw Error('Retired native portal source');retirePresentation(previous,to);if(directHandoffCheck)await directHandoffHarness.retire(context);},
  install:(next,connection,previous)=>{if(directHandoffCheck)directHandoffHarness.install({previous,next,connection});const origin=sessionPersistence.get(previous),destination=sessionPersistence.get(next.session);if(origin&&destination)destination.vaultId=origin.vaultId??destination.vaultId;attachLiveSession(next.session,connection);report.publicConnections+=lobby.endpoint.host==='127.0.0.1'?0:1;},
  resetFailed:(current,connection,previous)=>{if(lobby.connection!==connection||session!==current&&session!==previous)return;retirePresentation(session,connection);},
  onEvent:event=>{if(directHandoffCheck)directHandoffHarness.transferevent(event);report.portalEvents??=[];if(report.portalEvents.length>=128)report.portalEvents.shift();report.portalEvents.push({...event,at:Date.now()});}
 });
 if(directHandoffCheck)directHandoffHarness=new NativeDirectHandoffHostCheck({canonicalCharacterContinuity:true,compareCharacterChain:handoffCharacterProof.compareHandoffCharacterChain,compareRetryCharacter:handoffCharacterProof.compareHandoffCharacters,progressDiagnostics:true,fixture:directHandoffFixture,scenario:directHandoffMode.scenario,send,finish:reason=>void finish(reason),getScope:()=>({session,lobby,catalogReady,rawSerial,portalState:directPortal.snapshot(),rawPending:Boolean(rawPending),rawPendingSerial:rawPending?.serial,rawPendingGeneration:rawPending?.generation,pendingCommands:commandPump.tasks.size,lastCommandKind:report.lastCommandKind,socketBytesWritten:socket?.bytesWritten,socketWritableLength:socket?.writableLength,socketBytesRead:socket?.bytesRead,socketDestroyed:socket?.destroyed,...(directRawWire??{})}),rawCombat,characterDigest:bytes=>handoffCharacterProof.readHandoffCharacter(bytes)});
 const queryLegacyServer=options=>queryNetworkServer({...options,legacyCodepage,runGeneralWork:generalWork.available()?generalWork.run:null,onDebugNetwork:networkApplicationJournal.observeServerQuery(lobby.connection)});
 lobby.inspectServer=async({endpoint,signal})=>{const target=policy.require(endpoint);return queryLegacyServer({...target,signal,extended:true});};
 const noticeTrial=alloyLiveTrial&&process.argv.includes('--server=127.0.0.1:5135')&&
  run.startsWith('alloy-join-functional-gui39notice-')&&process.env.NWNANALOG_ALLOY_FUNCTIONAL_CHECK==='1';
 const hudHome=levelStockTrial?startup.settingsDirectory:
  levelClassTrial||noticeTrial?await fs.mkdtemp(path.join(project,'reports',run+'.hud-')):null;
 const browserPath=path.join(hudHome??(loginTrial?startup.settingsDirectory:preMainTrial?path.join(root,'.cache','alloy-host','trial-profiles',run):startup.settingsDirectory),'native-server-browser.json');
 if(preMainTrial){
  try{await fs.access(browserPath);throw Error('Offline browser trial requires a fresh directory');}
  catch(e){if(e.code!=='ENOENT')throw e;}
 }
 const store=new ServerBrowserStore(browserPath,preMainTrial?{
  importLegacy:async()=>({history:[
   {host:'127.0.0.1',port:5121,serverName:'00 Offline menu check',moduleName:'Menu check',passwordRequired:true,playerCount:2,maximumPlayers:4,minimumLevel:1,maximumLevel:40,pvpSetting:1},
   ...Array.from({length:39},(_,i)=>({host:'127.0.0.1',port:5300+i,serverName:i===1?'Archive 1'.padEnd(256,'X'):'Archive '+i+(i===0?' 🧪':''),moduleName:i===0?'Archive 🧪':'Archive',
    playerCount:1,maximumPlayers:8,minimumLevel:1,maximumLevel:40,pvpSetting:1}))],
   favorites:detailsTrial?[{host:'127.0.0.1',port:5135}]:[]})
 }:undefined);
 const browserQuery=preMainTrial?async options=>{
  if(!detailsTrial||preMainBrowser.inspects!==1||preMainBrowser.extended||options.extended!==true||
     options.host!=='127.0.0.1'||options.port!==5135)throw Error('Unexpected menu check server query');
  const reply=await queryLegacyServer(options);
  if(reply.host!=='127.0.0.1'||reply.port!==5135||reply.extendedReceived!==true||reply.serverName!=='DensePerf Renderer Trial'||
     !reply.passwordRequired||!reply.moduleName)throw Error('Missing protected DensePerf extended metadata');
  preMainBrowser.extended=true;
  return reply;
 }:queryLegacyServer;
 browser=new ServerBrowserService({lobby,policy,store,query:browserQuery,discover:fetchNetworkServerList,settings:()=>settings.status(),send,playerName:arg('player-name')??null});
 const {LoginProfileService}=await import('./login-profile-service.mjs');
 loginProfiles=new LoginProfileService({store:settings,connection:()=>lobby.connection,locked:()=>localCheck||actionCheck||creationCheck||(menuCheck&&loginTrial!=='draft')||!lobby.snapshot().canJoin||browser.busy,send,onChange:status=>browser.adoptLoginProfile(status)});
 if(selectedServer)browser.lastAttempt={...selectedServer,name:arg('player-name')??(await browser.store.load()).profileDefault};
 function nearbyInteractionReceipt(message,sent,text){
  const {kind,connection,generation,areaId,actorId,targetId,nearbyRequestId:requestId}=message;
  if((kind!=='interact'&&kind!=='pickup')||!Number.isSafeInteger(requestId)||requestId<1||
     !session||connection!==lobby.connection||generation!==session.areaGeneration||areaId!==session.world.areaId||
     actorId!==session.world.localObjectId)return;
  // Local host admission only. Actual gameplay feedback still uses stock messages.
  send({kind:'nearby-interaction-result',connection,generation,areaId,actorId,targetId,requestId,sent,text});
 }
 let lastTellNotice = -Infinity;
 // The command captures the dispatching session for the life of its await.
 // Inspect the host's current owner separately after a cancellation.
 const joinCleared=()=>!lobby.session&&!session&&!lobby.joinWork&&lobby.phase==='menu'&&!lobby.busy;
 async function command(message,sessionAtDispatch=session,sendAtDispatch=send,scanSignal){
  if(isCxCommand(message.kind))return cxDevice.dispatch(sessionAtDispatch,message);
  if(message.kind==='native-player-dm-login'||message.kind==='native-player-dm-logout'){
   await submitNativePlayerDmInput(message,sessionAtDispatch,lobby,authenticated&&!ending&&ownsConnection(message));
   return;
  }
  loadingRecording?.acknowledgement(message);
  if(message.kind==='catalog-ready'&&message.nativeView)loadingRecording?.view(message.nativeView);
  const session=sessionAtDispatch;
  const send=value=>sendAtDispatch({connection:message.connection??lobby.connection,...value});
  report.lastCommandKind=message.kind;
  if(authenticated)crashContext.action(message,lobby.connection);
  if(authenticated&&message.kind==='login-profile-input'){
   if(levelClassTrial)throw Error('Profile access forbidden during Level Class');
   if(loginTrial){
    if(!['open','close'].includes(message.operation)||'values' in message||'profileId' in message){
     void finish('Only opening and closing the isolated profile panel is allowed');
     return;
    }
    loginOperations.push(message.operation);
   }
   await loginProfiles.command(message);return;
  }
  if(!authenticated){
   if(message.kind!=='hello'||message.token!==token)throw Error('Native session handshake failed');
   if(actionNuiObserverCheck){
    if(actionNuiObserverVersion==='1'&&message.nuiObserverVersion!==1)throw Error('NUI observer v1 requires the paired native JUI helper');
    nuiObserverVersion=Number(actionNuiObserverVersion);
    report.nuiObserverCheck={version:nuiObserverVersion,helperOffered:message.nuiObserverVersion===1};
   }else if(privateNuiInboundNumbers&&privateNuiLayoutRecovery&&message.nuiObserverVersion===1)nuiObserverVersion=1;
   if(message.language!==undefined){
    if(!['en','de','fr','es','it','pl','jp','kr','cn'].includes(message.language))throw Error('Invalid native session language');
    activeLanguage=message.language;
   }
   if(message.legacyCodepage!==undefined){
    if(![0,1250,1251,1252].includes(message.legacyCodepage))throw new Error('Invalid native text codepage');
    legacyCodepage=message.legacyCodepage;
   }
   if(message.guiScalePercent!==undefined){
    if(!validUiScalePercent(message.guiScalePercent))throw Error('Invalid native UI scale property');
    uiScalePercent=message.guiScalePercent;
   }
   if(message.debugNetwork!==undefined&&typeof message.debugNetwork!=='boolean')throw Error('Invalid native Debug Network property');
   if(message.debugAssert!==undefined&&typeof message.debugAssert!=='boolean')throw Error('Invalid native Debug Assert property');
   if(message.chatSwearFilterEnabled!==undefined){
    if(typeof message.chatSwearFilterEnabled!=='boolean')throw Error('Invalid native chat swear-filter property');
    chatSwearFilterEnabled=message.chatSwearFilterEnabled;
   }
   if(message.sqliteTrace!==undefined)applySqliteTrace(message.sqliteTrace);
   setGameObjectCacheBits(message.gameObjectCacheBits);
   authenticated=true;
   generalWork.negotiate(message.generalWorkVersion);
   if(message.debugNetwork===true)networkApplicationJournal.setPreference(session,message.connection,true);
   if(message.debugAssert===true)debugAssertJournal.setPreference(session,message.connection,true);
   report.rawWorldAreaReuse=message.runtimeFeatures?.raw_world_area_reuse===true;
   report.rawWorldMotionReceipts=message.runtimeFeatures?.raw_world_motion_receipts===true;
   if(startupFeatureManifest){startupFeatureManifest.nativeStartup=message.runtimeFeatures;startupFeatureManifest.verification=featureManifest.verifyNativeObservation(startupFeatureManifest,message.runtimeFeatures);await fs.writeFile(output.replace(/\.json$/,'.startup.json'),JSON.stringify(startupFeatureManifest,null,2)+'\n');if(startupFeatureManifest.verification.status==='rejected'){void finish('Native startup feature verification failed: '+startupFeatureManifest.verification.errors.join('; '));return;}}
   lobby.emit();report.startupSurface=localCheck?'browser':'main-menu';send({kind:localCheck?'browser-open':'main-menu-open',nuiObserverVersion});return;
  }
  if(message.kind==='chat-tell-notification'){
   if(alloyRenderer)throw Error('The Godot Tell notification path is unavailable in Alloy mode');
   const {connection,generation,areaId,requestId}=message;
   const current=()=>!ending&&ownsConnection(message)&&session===lobby.session&&
    session.phase==='playing'&&session.areaReadySent&&generation===session.areaGeneration&&areaId===session.world.areaId;
   if(!current()||!Number.isSafeInteger(requestId)||requestId<1)return;
   const now=performance.now();
   if(now-lastTellNotice<3000)return;
   lastTellNotice=now;
   // This local route forwards neither game chat text nor identity.
   const shown=!headless&&await requestChatTellNotice();
   if(current())send({kind:'chat-tell-notification-result',connection,generation,areaId,requestId,shown});
   return;
  }
  if(message.kind==='device-ui-scale'){
   if(message.connection!==lobby.connection)return;
   if(!validUiScalePercent(message.guiScalePercent))throw Error('Invalid native UI scale property');
   uiScalePercent=message.guiScalePercent;
   if(session===lobby.session&&session&&!session.closed)await session.setUiScalePercent(uiScalePercent);
   return;
  }
  if(message.kind==='device-chat-swear-filter'){
   if(message.connection!==lobby.connection)return;
   if(typeof message.enabled!=='boolean')throw Error('Invalid native chat swear-filter property');
   chatSwearFilterEnabled=message.enabled;
   if(session===lobby.session&&session&&!session.closed)await session.setChatSwearFilterDeviceProperty(chatSwearFilterEnabled);
   return;
  }
  if(message.kind==='sqlite-trace-config'){
   if(message.connection===lobby.connection)applySqliteTrace(message);
   return;
  }
  if(message.kind==='game-object-cache-config'){
   if(message.connection===lobby.connection)setGameObjectCacheBits(message.gameObjectCacheBits);
   return;
  }
  if(message.kind==='stock-debug-network'){
   networkApplicationJournal.setPreference(session,message.connection,message.enabled);
   return;
  }
  if(message.kind==='stock-debug-assert'){
   debugAssertJournal.setPreference(session,message.connection,message.enabled);
   return;
  }
  if(message.kind==='debug-assert-event'){
   debugAssertJournal.acceptNativeScene(message.connection,message.site);
   return;
  }
  if(message.kind==='development-assets-watch'){
   if(!Number.isSafeInteger(message.requestId)||message.requestId<=0||typeof message.directory!=='string'||message.directory.length>1024)return;
   if(message.requestId<=developmentWatchRequest)return;
   developmentWatchRequest=message.requestId;
   const reply={kind:'development-assets-watch-result',requestId:message.requestId};
   try{
    if(!message.directory){developmentAssetWatcher?.stop();send({...reply,directory:'',files:[]});return;}
    if(menuCheck||startupFeatureCheck||localCheck)throw Error('Asset watching is unavailable in isolated client checks.');
    if(!developmentAssetWatcher){
     const {DevelopmentAssetWatcher}=await import('../../electron/development_asset_watcher.mjs');
     if(ending||message.requestId!==developmentWatchRequest)return;
     developmentAssetWatcher??=new DevelopmentAssetWatcher(notification=>{
      // Folder watching is local and can outlive the connection that enabled it.
      if(!ending)sendForConnection(lobby.connection,notification);
     });
    }
    const watched=await developmentAssetWatcher.watch(message.directory);
    if(!ending&&message.requestId===developmentWatchRequest)send({...reply,...watched});
   }catch(error){send({...reply,error:String(error.message).slice(0,350)});}
   return;
  }
  if(['mod-profiles-list','mod-profiles-save','mod-profiles-reset'].includes(message.kind)){
   if(!Number.isSafeInteger(message.requestId)||message.requestId<=0)return;
   const reply={kind:'mod-profiles-result',requestId:message.requestId};
   if(modProfilesBusy){send({...reply,error:'A mod profile request is already running.'});return;}
   modProfilesBusy=true;
   try{
    const service=modProfiles(await settings.status());
    const result=message.kind==='mod-profiles-list'?await service.status()
     :message.kind==='mod-profiles-save'?await service.save(message.value):await service.reset();
    send({...reply,result});
   }catch(error){send({...reply,error:String(error.message).slice(0,350)});}
   finally{modProfilesBusy=false;}
   return;
  }
  if(message.kind==='stock-player-name'){
   if(message.connection!==lobby.connection)return;
   const reply={kind:'stock-player-name-result',requestId:message.requestId};
   try{
    require('./local-protocol.cjs').validateCommand(message,{connection:lobby.connection});
    const name=message.operation==='save'?await browser.saveDefaultPlayerName(message.name):(await browser.store.load()).profileDefault;
    send({...reply,accepted:true,name});
   }catch{send({...reply,accepted:false,text:message.operation==='save'?'Could not save the default player name.':'Could not read the default player name.'});}
   return;
  }
  if(authenticated&&directHandoffHarness?.command(message,session,message.connection??lobby.connection))return;
  if(directHandoffCheck&&message.kind==='browser-observed'){report.browserReady=true;void directHandoffHarness.boot().catch(error=>directHandoffHarness.fail(error.message));return;}
  if(message.kind==='main-menu-observed'){
   if(startupFeatureManifest){startupFeatureManifest.nativeStartup=message.runtimeFeatures;startupFeatureManifest.verification=featureManifest.verifyNativeObservation(startupFeatureManifest,message.runtimeFeatures,{requireObservedThread:true});await fs.writeFile(output.replace(/\.json$/,'.startup.json'),JSON.stringify(startupFeatureManifest,null,2)+'\n');if(startupFeatureManifest.verification.status==='rejected'){void finish('Native startup feature verification failed: '+startupFeatureManifest.verification.errors.join('; '));return;}}
   report.startupMainMenu={ready:message.ready,mainVisible:message.mainVisible,browserHidden:message.browserHidden,lobbyHidden:message.lobbyHidden};
   if(startupFeatureCheck&&!menuCheckFinishing){menuCheckFinishing=true;if(!message.ready||!message.browserHidden||!message.lobbyHidden){void finish('Headless startup ownership/readiness check failed');return;}report.headlessStartupScope='Logical menu readiness and capability handshake; headless visibility/pixels are not graphical acceptance';send({kind:'finish'});return;}
   if(menuCheck&&!menuCheckFinishing){menuCheckFinishing=true;if(!message.ready||!message.mainVisible||!message.browserHidden||!message.lobbyHidden){void finish('Native startup did not show Main Menu');return;}send({kind:menuExitCheck?'probe-original-menu-exit':'finish-menu-check'});}return;
  }
  if(message.kind==='browser-observed'){report.browserReady=true;if(menuCheck&&!menuCheckFinishing){menuCheckFinishing=true;send({kind:'finish-menu-check'});}else if(!menuCheck&&localCheck&&!session){
   if(headlessPlayersCheck){if(!localAdmissionPending){localAdmissionPending=true;send({kind:'browser-closed',connection:lobby.connection});await lobby.join({connection:lobby.connection,details:{host:'127.0.0.1',port:localPort,name:'GodotNativeLocalTest',credentials:{password:''}}});if(lobby.error)void finish('Headless local protocol admission failed: '+lobby.error);}return;}
   if(actionCheck){if(!localAdmissionPending){localAdmissionPending=true;send({kind:'probe-native-admission',host:'127.0.0.1',port:localPort});}return;}
   if(localCancelCheck&&cancellationStage===0){
    cancellationStage=1;cancellationSink=require('node:dgram').createSocket('udp4');await new Promise((resolve,reject)=>{cancellationSink.once('error',reject);cancellationSink.bind(0,'127.0.0.1',resolve);});policy.allowed.add('127.0.0.1:'+cancellationSink.address().port);
    send({kind:'browser-closed',connection:lobby.connection});await lobby.join({connection:lobby.connection,details:{host:'127.0.0.1',port:cancellationSink.address().port,name:'GodotCancelLocalTest',credentials:{password:''}}});return;
   }
   if(localCancelCheck&&cancellationStage!==2)return;
   send({kind:'browser-closed',connection:lobby.connection});await lobby.join({connection:lobby.connection,details:{host:'127.0.0.1',port:localPort,name:'GodotNativeLocalTest',credentials:{password:''}}});if(lobby.error)void finish('Local admission failed: '+lobby.error);}return;}
  if(message.kind==='browser-input'){
   if(preMainTrial){
    // Only the ordinary final, unsaved profile commit may leave the chooser.
    // The invalid profile and endpoint cases must be rejected locally.
    if(message.operation==='open'&&preMainBrowser.filterPersisted){
     // Reject an invalid file on the second visit, then repair only
     // this test file and reopen through the very same store.
     const invalid=browserPath+'.invalid';
     if(!preMainBrowser.invalidStore){
      await fs.writeFile(invalid,'{}',{flag:'wx'});
      browser.store=new ServerBrowserStore(invalid);
      preMainBrowser.invalidStore=true;
     }else{
      if(preMainBrowser.repaired||browser.store.file!==invalid||await fs.readFile(invalid,'utf8')!=='{}')
       throw Error('Unexpected browser store during isolated reopen');
      await fs.copyFile(browserPath,invalid);
      preMainBrowser.repaired=true;
     }
    }
    if(message.operation==='join')preMainBrowser.joins++;
    if(message.operation==='profile'){
     preMainBrowser.profiles++;
     if(message.values?.saveDefault!==false)preMainBrowser.saves++;
    }
    if(message.operation==='inspect'){
     const row=browser.view?.entries.get(message.entryId);
     if(!detailsTrial||++preMainBrowser.inspects!==1||message.direct!==false||!message.values||Object.keys(message.values).length||
        browser.tab!=='Favorites'||browser.selected!=='127.0.0.1:5135'||row?.host!=='127.0.0.1'||row.port!==5135){
      void finish('Unexpected inspection in the isolated browser check');
      return;
     }
    }
    if(message.operation==='advanced-filter'&&(
       ++preMainBrowser.filterWrites!==1||browser.tab!=='Internet'||!trialFilter(message.values)||browser.store.file!==browserPath)){
     void finish('Unexpected filter change in the isolated browser check');
     return;
    }
    if(['details-step','favorite','refresh'].includes(message.operation)){
     void finish('Unexpected network or storage operation in the isolated browser check');
     return;
    }
    if(preMainBrowser.joins||preMainBrowser.saves||preMainBrowser.profiles>1){
     void finish('Unexpected join, profile save or repeat submission in offline menu check');
     return;
    }
   }
   if(message.operation==='join'&&loginProfiles.busy){browser.status='Wait for the login profile to finish saving';await browser.render();return;}
   await browser.command(message);
   if(preMainTrial&&message.operation==='advanced-filter'){
    const persisted=await new ServerBrowserStore(browserPath).load();
    preMainBrowser.filterPersisted=trialFilter(persisted.browserFilters);
   }
   return;
  }
  if(message.kind==='native-admission-proof'){if(!actionCheck||message.connection!==lobby.connection)throw Error('Native admission proof is not owned');report.nativeAdmission=message;if(!message.success)void finish('Native admission UI check failed');return;}
  if(message.kind==='native-chooser-ready'){
   if(!localCheck||!ownsConnection(message)||!lobby.selectable()||typeof message.key!=='string'||!message.key||message.key!==lobby.selected||message.key!==message.firstKey||message.unadmitted!==true)throw Error('Native chooser readiness is not owned');
   lobby.row({connection:message.connection,key:message.key});
   report.nativeChooserReady={...message,success:true};return;
  }
  if(message.kind==='native-character-preview-proof'){
   if(!actionCheck)throw Error('Native preview proof requires the owned action fixture');
   if(!ownsConnection(message)||!lobby.selectable()||message.key!==lobby.selected||message.sha256!==lobby.preview?.sha256){report.staleCharacterPreviewProofs=(report.staleCharacterPreviewProofs??0)+1;return;}
   const valid=previewProofMatches(message,{connection:lobby.connection,key:lobby.selected,sha256:lobby.preview?.sha256},report.characterPreviewExpected);
   report.characterPreviewProof={...message,success:Boolean(valid)};if(!valid)void finish('Native preview did not match the owned BIC');return;
  }
  if(message.kind==='test-lobby-participant'){
   if(!actionLobbyPagesCheck||!ownsConnection(message)||!lobby.selectable())throw Error('Roster participant command is not owned');
   if(message.operation==='start'){
    if(lobbyParticipantWork||!barterPeerKey)throw Error('Owned roster participant credentials or startup are unavailable');
    const connection=lobby.connection,key=barterPeerKey;barterPeerKey='';lobbyParticipantAbort=new AbortController();
    lobbyParticipantWork=(async()=>{try{
     const participant=await(await import('./native-lobby-participant.mjs')).startNativeLobbyParticipant({install,userDirectory:path.join(userDirectory,'roster-participant'),cdKey:key,signal:lobbyParticipantAbort.signal});
     if(ending||lobby.connection!==connection){await participant.close();return;}lobbyParticipant=participant;send({kind:'test-lobby-participant-status',value:participant.snapshot()});
    }catch(error){if(!ending&&lobby.connection===connection){send({kind:'test-lobby-participant-status',value:{ready:false,error:error.message}});void finish(error.message);}}})();return;
   }
   if(message.operation==='close'&&lobbyParticipant){await lobbyParticipant.close();send({kind:'test-lobby-participant-status',value:lobbyParticipant.snapshot()});return;}
   throw Error('Invalid owned roster participant operation');
  }
  if(message.kind==='native-lobby-pages-proof'){
   if(!actionLobbyPagesCheck||!ownsConnection(message)||report.lobbyPages)throw Error('Roster proof is not owned');
   report.lobbyPages=message;const wire=report.lobbyPageWire??{};
   const valid=message.success&&message.checks?.length===18&&message.checks.every(row=>row.passed)&&wire.received?.some(row=>row.present&&row.id===message.rosterId)&&wire.received?.some(row=>!row.present&&row.id===message.rosterId)&&wire.sent?.some(row=>row[2]===1)&&wire.sent?.some(row=>row[2]===2)&&lobbyParticipant?.snapshot().closed&&!session.characterSubmitted&&session.world.registry.objects.size===0;
   report.lobbyPageAuthoritative={success:Boolean(valid),observerSubmitted:Boolean(session.characterSubmitted),observerWorldObjects:session.world.registry.objects.size};
   if(!valid){report.lobbyPages.success=false;void finish('Native live roster proof failed');}return;
  }
  if(message.kind==='native-local-delete-proof'){
   if(!actionLocalDeleteCheck||!ownsConnection(message)||!lobby.selectable()||report.localDelete)throw Error('Local Delete proof is not owned');
   const refresh=report.localDeleteRefresh??[];
   const valid=message.success&&Array.isArray(message.checks)&&message.checks.length>=18&&message.checks.every(row=>row.passed)&&refresh.length===2&&refresh.every(row=>row.accepted&&row.absent&&!row.listed)&&!session.characterSubmitted&&session.world.registry.objects.size===0;
   report.localDelete={...message,success:Boolean(valid),observerSubmitted:Boolean(session.characterSubmitted),observerWorldObjects:session.world.registry.objects.size};
   if(!valid)void finish('Native live Delete/refresh proof failed');return;
  }
  if(message.kind==='lobby-page'){await lobby.setPage(message);return;}
  if(message.kind==='lobby-choose'){await lobby.choose(message);return;}
  if(message.kind==='lobby-local-refresh'){
   if(connectTrial)throw Error('Unexpected character mutation during isolated cancellation checks');
   const row=actionLocalDeleteCheck?lobby.locals.get(message.key):null;await lobby.refreshLocal(message);
   if(actionLocalDeleteCheck){
    const expected=['local:nwn_delete_a.bic','local:nwn_delete_b.bic'];
    if(!expected.includes(message.key)||!row?.nativeFile?.path)throw Error('Unexpected owned Delete fixture');
    const wanted=path.join(userDirectory,'localvault',message.key.slice(6));
    if(path.resolve(row.nativeFile.path)!==path.resolve(wanted))throw Error('Owned Delete fixture path mismatch');
    let absent=false;try{await fs.access(wanted);}catch(e){if(e.code!=='ENOENT')throw e;absent=true;}
    (report.localDeleteRefresh??=[]).push({key:message.key,requestId:message.requestId,accepted:lobby.localRefreshAck?.requestId===message.requestId&&lobby.localRefreshAck?.accepted!==false,absent,listed:lobby.locals.has(message.key)});
   }return;
  }
  if(message.kind==='lobby-play'){
   if(connectTrial){
    const draft=report.chooserDrafts?.find(d=>d.connection===message.connection);
    if(!draft?.began||!draft.cancelled||lobby.creating||session.characterSubmitted||session.characterUploaded)
     throw Error('The isolated chooser must cancel its untouched draft before Play');
    const wire=report.chooserPageWire.find(w=>w.connection===message.connection);
    // Play would close the subscription itself, hiding a missing tab close.
    wire.closedBeforePlay=!!(lobby.connection===message.connection&&session===lobby.session&&!session.closed&&
     session.lobbyPlayersOpen===false&&lobby.pageIndex===0&&!session.characterSubmitted&&
     session.world.registry.objects.size===0&&!lobby.players.size&&!lobby.pageError);
    wire.extended=!!(lobby.serverDetails?.extendedReceived&&lobby.serverStatus===2&&!lobby.infoController);
    const selection=lobby.selectionAck,source=lobby.locals.get(message.key)?.nativeFile;
    (report.chooserAdmissions??=[]).push({connection:message.connection,
     requestId:selection?.connection===message.connection&&selection.key===message.key?selection.requestId:null,
     installed:message.key==='installed:wizard.bic'&&source?.storageSource==='installed',
     preview:lobby.preview?.format==='native-bic-file-v1'&&lobby.preview.sha256===source?.sha256&&lobby.preview.bytes===source?.bytes});
   }
   if(levelClassTrial&&message.key!=='installed:'+path.basename(levelFileForVisit(report.levelClassTrial.uploads.length)))
    throw Error('Unexpected Level Class character');
   await lobby.play(message);return;
  }
  if(levelClassTrial&&(message.kind==='lobby-export'||message.kind==='lobby-disconnect'&&message.saveCharacter!==false))
   throw Error('Private Level Up must leave without saving');
  if(message.kind==='lobby-disconnect'){lobby.requireOwner(message);if(lobby.cancelling||typeof message.saveCharacter!=='boolean')throw Error('Invalid disconnect request');rememberVaultId(lobby.session);const cleanup=directPortal.cancel(lobby.session,message.connection),leaving=lobby.leave(message);await Promise.all([cleanup,leaving]);return;}
  if(message.kind==='lobby-export'&&connectTrial)throw Error('Export is forbidden during the isolated chooser trial');
  if(message.kind==='lobby-export'){report.nativeExportRequests=(report.nativeExportRequests??0)+1;if(actionQuickbarCheck&&session?.world.quickbar[35]?.type===18)report.quickbarMacroExportRequested={at:Date.now(),index:35};await lobby.export(message);return;}
  if(message.kind==='lobby-cancel-join'){
   lobby.requireOwner(message);if(!lobby.snapshot().canCancelJoin)throw Error('No connection attempt to cancel');const retiring=session,connection=lobby.connection,cleanup=directPortal.cancel(lobby.session,connection),leaving=lobby.cancelJoin(message);await Promise.all([cleanup,leaving]);
   if(connectTrial||transferTrial)(report.connectCancellations??=[]).push({connection,returned:lobby.connection,
    cleared:joinCleared(),
    peerReleased:!retiring||retiring.peer.closed===true});
   if(localCancelCheck&&lobby.connection===connection+1&&cancellationStage===1){report.cancelCheck={elapsedMs:performance.now()-cancellationSentAt,peerClosed:retiring?.peer.closed===true};cancellationStage=2;cancellationSink.close();cancellationSink=null;}
   return;
  }
  if(message.kind==='lobby-join'){send({kind:'browser-open'});return;}
  if(message.kind==='creation-source-phase'||message.kind==='creation-native-phase'){if(creationApplyDiagnostic&&ownsConnection(message))creationApplyDiagnostic.record('native',message);return;}
  if(message.kind==='creation-proof'){if(!creationCheck||!ownsConnection(message))return;if(creationApplyDiagnostic)creationApplyDiagnostic.record('native',{kind:message.kind,phase:'Source controls completed',checks:message.checks,connection:message.connection});report.creationProof=message;if(creationReconnectFrom)report.creationReconnectSelection=message.reconnectSelection??{success:false};if(!message.success)void finish('Native character creation probe failed: '+JSON.stringify(message.failures));return;}
  if(message.kind.startsWith('native-creation-')){
   if(levelClassTrial)throw Error('Character creation forbidden during Level Class');
   if(!ownsConnection(message))throw Error('Character creation belongs to a retired connection');
   if(connectTrial){
    const pair=(report.chooserDrafts??=[]).find(d=>d.connection===message.connection);
    const begin=message.kind==='native-creation-begin',cancel=message.kind==='native-creation-cancel';
    if(session.characterSubmitted||session.characterUploaded||lobby.pageIndex||(!begin&&!cancel)||
       (begin&&(lobby.creating||pair))||(cancel&&(!lobby.creating||!pair?.began||pair.cancelled||pair.draft!==message.draft)))
     throw Error('Only one New and matching Cancel are permitted per isolated chooser connection');
   }
   // Capture the requesting draft before any asynchronous character upload.
   // A reply must never inherit a replacement global session/draft identity.
   const creationOwner=session,creationReply={kind:'native-creation-result',connection:message.connection,draft:message.draft,operation:message.kind};
   try{
    if(!Number.isSafeInteger(message.draft)||message.draft<1)throw Error('Character creation draft is unavailable');
    if(message.kind==='native-creation-begin'){if(!lobby.selectable()||!session.resourceResult?.ready)throw Error('Character creation is not available');
     if(connectTrial)report.chooserDrafts.push({connection:message.connection,draft:message.draft,began:true,cancelled:false});
     lobby.creating=true;lobby.emit();}
    else if(message.kind==='native-creation-cancel'){if(session.characterUploaded||session.characterSubmitted)throw Error('Character is already submitted');
     if(connectTrial)report.chooserDrafts.find(d=>d.connection===message.connection).cancelled=true;
     lobby.creating=false;lobby.emit();}
    else if(message.kind==='native-creation-submit'){
     if(!lobby.creating||!lobby.selectable()||typeof message.data!=='string'||message.data.length>4*1024*1024)throw Error('Character submission is stale or too large');
     const bytes=Buffer.from(message.data,'base64');try{if(bytes.toString('base64')!==message.data)throw Error('Invalid character encoding');report.nativeCreation={bytes:bytes.length,sha256:crypto.createHash('sha256').update(bytes).digest('hex'),nativeGenerated:true};if(creationCheck){const {parseGff,getGffFieldTypes,getGffStructType}=await import('../../src/gff.js');const creationRoot=parseGff(bytes,'BIC ').root;report.nativeCreation.hitpoints=require('./native-creation-hp-proof.cjs').snapshot(creationRoot,getGffFieldTypes);if(arg('creation-class')==='cleric'){const classProof=require('./native-creation-class-proof.cjs');report.nativeCreation.classFields=classProof.snapshot(creationRoot,getGffStructType,getGffFieldTypes);report.nativeCreation.classShape=classProof.verifySource(report.nativeCreation.classFields);if(!report.nativeCreation.classShape.success)throw Error('Native Cleric upload field shape differs from original first-level writer');}}await creationOwner.selectCharacter(bytes,{createOnServer:creationOwner.localVaultAllowed!==true});}finally{bytes.fill(0);}
    }else throw Error('Unsupported native character operation');
    send({...creationReply,accepted:true});
   }catch(error){send({...creationReply,accepted:false,text:error.message});}return;
  }
  if(message.kind==='catalog-ready'){
   if(!ownsConnection(message)){rejectRetired(message);return;}
   catalogReady=true;
   report.catalogReady=true;
   wakeFirstWorldSnapshot(session,lobby.connection,session.areaGeneration);
   retryControlledSnapshotWake();
   return;
  }
  if(message.kind==='raw-world-motion-accepted'){receiveRawWorldMotion(message);return;}
  if(message.kind==='raw-world-accepted'){
   if(creationApplyDiagnostic)creationApplyDiagnostic.accepted(message);
   if(!ownsConnection(message)){rejectRetired(message);return;}
   if(rawPending?.serial===message.serial&&rawPending.generation===message.generation&&worldDeltas.acknowledge(message)){
    receiveRawWorldMotion(message);
    if(actionQuickbarCheck&&rawPending.inventoryRevision>0){report.quickbarInventoryTimings??=[];if(report.quickbarInventoryTimings.length<128)report.quickbarInventoryTimings.push({phase:'raw-world-ack',at:Date.now(),serial:rawPending.serial,revision:rawPending.inventoryRevision});}
    const committedReopen=rawPending.inventoryReopen;
    rawPending=null;
    finishInventoryReopen(committedReopen);
    wakeFirstWorldSnapshot(session,lobby.connection,session.areaGeneration);
    retryControlledSnapshotWake();
   }
   return;
  }
  if(message.kind==='finished'){if(message.connection!==lobby.connection){rejectRetired(message);return;}if(creationApplyDiagnostic)creationApplyDiagnostic.boundary('native','finished:received',{connection:message.connection,success:message.success===true,ending});combatCheckLifecycle?.mark('finished',message.connection,message.success===true);associateRecordLifecycle?.mark('finished',message.connection,message.success===true);npcCombatLifecycle?.mark('finished',message.connection,message.success===true);send({kind:'finish-ack'});combatCheckLifecycle?.mark('ack-sent',message.connection);associateRecordLifecycle?.mark('ack-sent',message.connection);npcCombatLifecycle?.mark('ack-sent',message.connection);report.success=menuCheck?Boolean(message.success&&(menuExitCheck?report.startupMainMenu?.ready:report.browserReady)&&report.publicConnections===0):Boolean(message.success);return;}
  if(message.kind==='level-source-progress'){if(!levelSourceCheck||!ownsConnection(message)||message.generation!==session.areaGeneration||message.areaId!==session.world.areaId||message.actorId!==session.world.localObjectId)throw Error('Source level-up progress scope retired');if(!Number.isSafeInteger(message.checks)||message.checks<0||message.checks>1024||typeof message.phase!=='string'||message.phase.length>160||typeof message.success!=='boolean')throw Error('Source level-up progress exceeds schema');report.levelUpSourceProgress={at:Date.now(),checks:message.checks,phase:message.phase,success:message.success};await fs.writeFile(output.replace(/\.json$/,'.level-source-progress.json'),JSON.stringify(report.levelUpSourceProgress));return;}
  if(['ordinary-speech-visual-ready','ordinary-speech-visual-sample','ordinary-speech-visual-finished'].includes(message.kind)){
   if(!scriptFloatingVisual)throw Error('Visual observation requires its distinct mode');
   const observation=require('./native-ordinary-speech-visual-mode.cjs').payload(message,session,lobby.connection);
   if(message.seconds!==visualMode.seconds)throw Error('Visual hold differs from reviewed duration');
   if(message.kind==='ordinary-speech-visual-ready'){if(report.visualReady)throw Error('Duplicate visual readiness');report.visualReady=observation;console.log('NATIVE_LOCAL_VISUAL_READY '+JSON.stringify(observation));}
   else if(!report.visualReady)throw Error('Visual observation precedes readiness');
   if(message.kind==='ordinary-speech-visual-sample'){report.visualSamples??=[];if(report.visualSamples.length>=180)throw Error('Visual sample bound exceeded');report.visualSamples.push(observation);}
   await fs.writeFile(output.replace(/\.json$/,'.visual.json'),JSON.stringify({ready:report.visualReady,last:observation},null,2)+'\n');
   if(message.kind==='ordinary-speech-visual-finished'){if(message.elapsedMs<visualMode.seconds*1000)throw Error('Visual hold ended early');report.visualFinished=observation;report.localCycles=[{connection:lobby.connection,generation:session.areaGeneration,visualInspection:true,movementAcceptance:false}];localCycleEnding=true;send({kind:'finish'});}
   return;
  }
  if(message.kind==='script-floating-finished'){if(!scriptFloatingCheck||!ownsConnection(message)||message.scope?.connection!==lobby.connection||message.scope?.generation!==session.areaGeneration||message.scope?.areaId!==session.world.areaId)throw Error('ScriptFloating completion scope retired');if(Buffer.byteLength(JSON.stringify(message))>65536)throw Error('ScriptFloating completion exceeds64KiB');report.scriptFloatingProof=scriptFloatingHarness.finish(message);if(!report.scriptFloatingProof.success){void finish('Original ScriptFloating received/native proof rejected');return;}report.localCycles=[{connection:lobby.connection,generation:session.areaGeneration,scriptFloatingCheck:true,movementAcceptance:false}];localCycleEnding=true;send({kind:'finish'});return;}
  if(message.kind==='level-source-finished'){if(!levelSourceCheck||!ownsConnection(message)||message.generation!==session.areaGeneration||message.areaId!==session.world.areaId||message.actorId!==session.world.localObjectId)throw Error('Source level-up completion scope retired');report.levelUpSourceInput=message;if(!message.success){void finish('Actual source level-up controls rejected: '+JSON.stringify(message.failures));return;}try{levelSourceHarness.prepare(message,session,lobby.connection);await session.exportCharacter();report.levelUpSourceProof=levelSourceHarness.finish(session,lobby.connection);if(!report.levelUpSourceProof.success)throw Error('Original source level-up received/export proof differs');report.localWalkDistance=localWalkProof.nativeDistance;report.authoritativeDistance=localWalkProof.serverDistance;report.localCycles=[{connection:lobby.connection,generation:session.areaGeneration,levelSourceCheck:true}];localCycleEnding=true;send({kind:'finish'});}catch(error){void finish(error.message);}return;}
  if(message.kind==='actions-progress'){if(actionCheck&&ownsConnection(message)){report.actionProgress??=[];report.actionProgress.push(message);await fs.writeFile(output.replace(/\.json$/,'.progress.json'),JSON.stringify({last:message,checks:report.actionProgress},null,2));}return;}
  if(message.kind==='actions-finished'){if(!actionCheck||!ownsConnection(message))return;report.actions=message;combatCheckLifecycle?.mark('actions-complete',message.connection,message.success===true);associateRecordLifecycle?.mark('actions-complete',message.connection,message.success===true);npcCombatLifecycle?.mark('actions-complete',message.connection,message.success===true);if(!message.success){void finish('Native UI action checks failed: '+JSON.stringify(message.failures));return;}await session.exportCharacter();combatCheckLifecycle?.mark('export-complete',message.connection,Boolean(report.exportedCharacter));associateRecordLifecycle?.mark('export-complete',message.connection,Boolean(report.exportedCharacter));npcCombatLifecycle?.mark('export-complete',message.connection,Boolean(report.exportedCharacter));report.localWalkDistance=localWalkProof.nativeDistance;report.authoritativeDistance=localWalkProof.serverDistance;report.localCycles=[{connection:lobby.connection,generation:session.areaGeneration,actionCheck:true}];localCycleEnding=true;combatCheckLifecycle?.mark('finish-sent',message.connection);associateRecordLifecycle?.mark('finish-sent',message.connection);npcCombatLifecycle?.mark('finish-sent',message.connection);send({kind:'finish'});return;}
  if(message.kind==='native-desktop-proof'){if(!localCheck||!ownsConnection(message))return;report.desktopProof=message;if(!message.success)throw Error('Native gameplay desktop probe failed');return;}
  if(message.kind==='render-settings-proof'){if(!localCheck||!ownsConnection(message))return;if(!message.opened||!message.paused||!message.restored||message.emitters<1||message.objects_before!==message.objects_after)throw Error('Native graphics settings probe failed');report.renderSettingsProof=message;return;}
  if(message.kind==='observed'){
   receiveRawWorldMotion(message);
   if(message.nativeView)loadingRecording?.view(message.nativeView);
   if(!ownsConnection(message)){rejectRetired(message);return;}
   report.lastObservation=message;setHostProfiling(Boolean(message.frame_profile?.enabled!==false&&message.frame_profile?.metrics));
   if(startupFeatureManifest){const scopeKey=[message.connection,message.generation,message.areaId].join('/');if(scopeKey!==featureWorldScope&&message.state?.ready&&message.generation===session?.areaGeneration&&message.areaId===session?.world?.areaId){featureWorldScope=scopeKey;startupFeatureManifest.worldSelections=featureManifest.worldSelection(message.state,{connection:message.connection,generation:message.generation,areaId:message.areaId});startupFeatureManifest.worldVerification=featureManifest.verifyWorldSelection(startupFeatureManifest,startupFeatureManifest.worldSelections);await fs.writeFile(output.replace(/\.json$/,'.startup.json'),JSON.stringify(startupFeatureManifest,null,2)+'\n');if(startupFeatureManifest.worldVerification.status==='rejected'){void finish('Native world feature verification failed: '+startupFeatureManifest.worldVerification.errors.join('; '));return;}}}
   const observationAt=Date.now();
   if(message.frame_profile?.enabled!==false&&message.frame_profile?.metrics&&cadenceProfileDue(observationAt,profileAt,message.native_ticks_ms,profileNativeAt,steadyObservation)){
    profileAt=observationAt;profileNativeAt=message.native_ticks_ms;const state=message.state??{},particles=state.native_particles??{};
    const sample={protocol_output:message.protocol_output,record_selection:message.record_selection,render_configuration:renderConfiguration.summary,particle_configuration:{presentation:renderConfiguration.summary.particle_presentation,lighting:renderConfiguration.summary.particle_lighting},protocol_host:hostMetrics(),particle_visibility:message.particle_visibility,ui_startup:message.ui_startup,at:profileAt,connection:message.connection,generation:message.generation,areaId:message.areaId,fps:message.fps,ready:state.ready,pending_batches:state.pending_batches,entities:state.entities,desired:state.desired,tiles:state.terrain?.rendered_tiles,particles:Object.fromEntries(['emitters','simulated','active','vertices','failed','culled_emitters','currently_culled'].map(key=>[key,particles[key]])),shared_particles:state.native_particle_stream??null,frame_profile:message.frame_profile};
    // Session totals. Successive samples delimit the recorded workload.
    sample.raw_world_bridge={work:{...rawWorldBridgeWork},timing:{...rawWorldBridgeTiming},motion_receipts:{...rawWorldMotion.counts}};
    if(message.state_schema==='steady-profile-v1')sample.observation_state_schema=message.state_schema;
    if(message.profile_presentation)sample.profile_presentation=message.profile_presentation;
    if(Number.isFinite(message.native_ticks_ms))sample.native_ticks_ms=message.native_ticks_ms;
    if(message.area_lighting)sample.area_lighting=message.area_lighting;
    if(state.focus_lighting)sample.focus_lighting=state.focus_lighting;
    if(state.point_shadows)sample.point_shadows=state.point_shadows;
    if(state.placeable_lights)sample.placeable_lights=state.placeable_lights;
    loadingRecording?.baseline(sample);
    await fs.appendFile(path.join(project,'reports',run+'.performance.jsonl'),JSON.stringify(sample)+'\n');
   }
   if(directHandoffCheck)return;
   // Visual inspection has its own current-source readiness and never enters generic movement/picking.
   if(scriptFloatingVisual){
    if(!localCycleEnding&&!actionsProbeSent&&catalogReady&&!rawPending&&session.phase==='playing'&&message.generation===session.areaGeneration&&message.areaId===session.world.areaId&&message.nativeProcessId===native?.pid&&message.state.ready===true&&message.state.object_visuals_complete===true&&message.state.pending_batches===0&&message.state.entities+message.state.hidden===message.state.desired){actionsProbeSent=true;send({kind:'probe-ordinary-speech-visual',generation:session.areaGeneration,areaId:session.world.areaId,seconds:visualMode.seconds});}
    return;
   }
   // Dedicated received-script validation has no movement/picking claim.
   if(scriptFloatingCheck){
    if(!localCycleEnding&&!actionsProbeSent&&catalogReady&&!rawPending&&session.phase==='playing'&&message.generation===session.areaGeneration&&message.areaId===session.world.areaId&&message.nativeProcessId===native?.pid&&message.state.ready===true&&message.state.object_visuals_complete===true&&message.state.pending_batches===0&&message.state.entities+message.state.hidden===message.state.desired){
     try{report.scriptFloatingReady=scriptFloatingHarness.ready(session,lobby.connection,message);actionsProbeSent=true;send({kind:'probe-script-floating'});}catch{void finish('Actual current ScriptFloating world/source readiness was rejected');}
    }
    return;
   }
   if(localCheck&&recordLoading){
    if(!localCycleEnding&&message.state.ready&&message.state.object_visuals_complete&&message.state.native_references?.pending===0&&catalogReady){
     report.loadingSettledAt??=Date.now();if(Date.now()-report.loadingSettledAt>2000){report.loadingCheck={world:message.state,scope:'Original localhost Prelude native loading/recording only; no movement, UI action or FPS acceptance'};localCycleEnding=true;send({kind:'finish'});}
    }return;
   }
   if(localCheck&&message.state.ready&&!localCycleEnding){
    if(lastRetiredConnection>=0&&staleProbeConnection!==lobby.connection){
     staleProbeConnection=lobby.connection;const p=session.world.registry.get(session.world.localObjectId)?.replicated?.position;
     send({kind:'session-reset',connection:lastRetiredConnection});send({kind:'setup',connection:lastRetiredConnection});send({kind:'raw-world-begin',connection:lastRetiredConnection,serial:0,generation:1});send({kind:'ui-protocol',connection:lastRetiredConnection,generation:1,message:{kind:'dialog-close'}});
     if(p)send({kind:'probe-stale-world-input',oldConnection:lastRetiredConnection,position:p});
    }
    if(localStreamAbort&&!report.localAbortedCycles?.length&&message.state.pending_batches>0&&message.state.entities+message.state.hidden<message.state.desired){
     report.localAbortedCycles=[{connection:lobby.connection,generation:session.areaGeneration,nativeProcessId:message.nativeProcessId,state:message.state}];lastRetiredConnection=lobby.connection;localCycleEnding=true;send({kind:'probe-session-disconnect'});return;
    }
    if(!localWalk){
     const p=session.world.registry.get(session.world.localObjectId)?.replicated?.position;
     if(p){localWalk=true;localWalkAt=Date.now();localWalkOrigin=p.slice();localWalkGeneration=session.areaGeneration;report.firstPlayable={entities:message.state.entities,desired:message.state.desired,pendingBatches:message.state.pending_batches,playableMs:message.state.playable_ms};send({kind:'probe-walk',generation:session.areaGeneration,position:[p[0]+(actionCheck?-1.5:1.5),p[1],p[2]]});}
    }else{
     if(message.controlledDistance>0.05&&authoritativeDistance>0.05&&message.state.entities+message.state.hidden<message.state.desired&&!report.movementWhileStreaming)report.movementWhileStreaming={nativeDistance:message.controlledDistance,serverDistance:authoritativeDistance,entities:message.state.entities,desired:message.state.desired,pendingBatches:message.state.pending_batches};
     if(!localWalkProof&&message.controlledDistance>0.2&&authoritativeDistance>0.2&&authoritativeDistance<2&&Date.now()-localWalkAt>3000&&message.state.pending_batches===0&&message.state.entities+message.state.hidden===message.state.desired)localWalkProof={nativeDistance:message.controlledDistance,serverDistance:authoritativeDistance};
     if(localWalkProof){
      if(creationCheck){
       if(!report.creationPostAdmissionExportRequested){const owner=session;creationHpOwner=require('./native-creation-hp-owner.cjs').capture(owner,lobby.connection);const scope=creationHpOwner.scope;report.creationPostAdmissionExportRequested={at:Date.now(),...scope};await owner.exportCharacter();require('./native-creation-hp-owner.cjs').assertCurrent(creationHpOwner,session,lobby.connection);report.creationPostAdmissionExportComplete=true;creationCompletion.exported(scope);return;}
       if(!report.creationPostAdmissionExportComplete)return;
       const completion=creationCompletion.observe(message,{rawPending:Boolean(rawPending)});report.creationCompletion=creationCompletion.snapshot();if(!completion.ready)return;
       localCycleEnding=true;report.localWalkDistance=localWalkProof.nativeDistance;report.authoritativeDistance=localWalkProof.serverDistance;report.localCycles=[{connection:lobby.connection,generation:session.areaGeneration,creationCheck:true,areaId:session.world.areaId,nativeDistance:localWalkProof.nativeDistance,serverDistance:localWalkProof.serverDistance}];send({kind:'finish'});return;
      }
      if(levelSourceCheck){if(!actionsProbeSent){actionsProbeSent=true;send({kind:'probe-level-source'});}return;}
      if(headlessPlayersCheck){if(!actionsProbeSent){actionsProbeSent=true;send({kind:'probe-live-actions'});}return;}
      if(!report.renderSettingsProof){if(!settingsProbeSent){settingsProbeSent=true;send({kind:'probe-render-settings'});}return;}
      if(!report.desktopProof){if(!desktopProbeSent){desktopProbeSent=true;send({kind:'probe-native-desktop'});}return;}
      if(actionCheck){if(!actionsProbeSent){actionsProbeSent=true;send({kind:'probe-live-actions'});}return;}
      report.localWalkDistance=localWalkProof.nativeDistance;report.authoritativeDistance=localWalkProof.serverDistance;report.afterUiMovement={nativeDistance:message.controlledDistance,serverDistance:authoritativeDistance};localCycleEnding=true;report.localCycles??=[];report.localCycles.push({connection:lobby.connection,generation:session.areaGeneration,nativeProcessId:message.nativeProcessId,areaId:session.world.areaId,nativeDistance:localWalkProof.nativeDistance,serverDistance:localWalkProof.serverDistance,firstPlayable:report.firstPlayable,movementWhileStreaming:report.movementWhileStreaming,state:message.state});
      if(report.localCycles.length<localCycles){lastRetiredConnection=lobby.connection;send({kind:'probe-session-disconnect'});}else send({kind:'finish'});
     }
    }
   }
   return;
  }
  if(message.kind==='test-barter-peer-observed'){
   if(actionCheck&&actionBarterCheck&&ownsConnection(message)){report.peerStatusTrace??=[];if(report.peerStatusTrace.length>=128)report.peerStatusTrace.shift();report.peerStatusTrace.push({serial:message.serial,at:Date.now(),direction:'observed',invitation:Boolean(message.invitation)});}return;
  }
  if(!ownsConnection(message)){rejectRetired(message);return;}
  if(message.kind==='arelith-door-skill-observation'){
   const {enabled,generation,areaId,actorId}=message;
   if(!authenticated||ending||session!==lobby.session||typeof enabled!=='boolean')return;
   setArelithDoorSkillObserver(session,generation,areaId,actorId,enabled,send);
   return;
  }
  if (message.kind === 'native-dm-chooser-areas') {
   const {connection, generation, areaId, actorId, requestId} = message;
   if (!Number.isSafeInteger(requestId) || requestId <= 0) return;
   const owner = session;
   const world = owner.world;
   let actor;
   try { actor = owner.controlledActor(areaId, generation); }
   catch { return; }
   const permission = world.gameMasterPermission;
   const current = () => authenticated && !ending && owner === session && owner === lobby.session &&
    connection === lobby.connection && !owner.closed && owner.phase === 'playing' &&
    owner.areaReadySent && generation === owner.areaGeneration && owner.world === world &&
    areaId === world.areaId && actorId === world.localObjectId && actor.id === actorId &&
    actor === world.registry.get(actorId) && actor.areaId === areaId && !actor.replicationRemoved &&
    permission === world.gameMasterPermission && permission?.permission === 1 &&
    permission.source === 'received_game_master_permission_31_22';
   if (!current()) return;
   const {creatorTreeFrames} = await import('./native-dm-creator-tree.mjs');
   if (!current()) return;
   const reply = {
    kind: 'native-action-result', action: 'native-dm-chooser-areas', requestId, generation, areaId, actorId,
    accepted: true, result: {tree: owner.getDmChooserAreas() ?? []},
   };
   for (const frame of creatorTreeFrames(reply))
    sendForConnection(connection, {kind: 'ui-protocol', generation, message: frame});
   return;
  }
  if(message.kind==='native-dm-creator-tree'){
   const owner=session,world=owner.world,connection=message.connection,permission=world.gameMasterPermission,actor=world.registry.get(message.actorId);
   const current=()=>authenticated&&!ending&&owner===session&&owner===lobby.session&&connection===lobby.connection&&
    !owner.closed&&owner.phase==='playing'&&message.generation===owner.areaGeneration&&world===owner.world&&
    message.areaId===world.areaId&&message.actorId===world.localObjectId&&actor===world.registry.get(message.actorId)&&
    world.gameMasterPermission===permission&&!actor?.replicationRemoved;
   if(!current())return;
   creatorAdmissions.delete(owner);
   const {creatorTreeReply,creatorTreeFrames}=await import('./native-dm-creator-tree.mjs');
   const reply=await creatorTreeReply(owner,message,current);
   if(reply?.accepted&&current()){
    const {creatorPaletteAdmission}=await import('./native-dm-creator-placement.mjs');
    if(!current())return;
    const admission=creatorPaletteAdmission(owner,actor,message.requestId,reply.result.tree);
    if(admission)creatorAdmissions.set(owner,admission);
   }
   if(reply)for(const frame of creatorTreeFrames(reply)){
    if(!current())break;
    sendForConnection(connection,{kind:'ui-protocol',generation:message.generation,message:frame});
   }
   return;
  }
  if(['native-dm-creator-placement','native-dm-creator-retire'].includes(message.kind)){
   const owner=session,connection=message.connection,admission=creatorAdmissions.get(owner);
   if(!admission||message.requestId!==admission.requestId||message.generation!==admission.generation||message.areaId!==admission.areaId||message.actorId!==admission.actorId)return;
   if(message.kind==='native-dm-creator-retire'){creatorAdmissions.delete(owner);return;}
   const current=()=>authenticated&&!ending&&owner===session&&owner===lobby.session&&connection===lobby.connection;
   const {submitDmCreatorPlacement}=await import('./native-dm-creator-placement.mjs');
   try{await submitDmCreatorPlacement(owner,admission,message,current);}catch{/* This point is never retried or acknowledged as a creation. */}
   return;
  }
  if(message.generation!==session.areaGeneration||message.areaId!==session.world.areaId)throw Error('Native input belongs to a retired world');
   const barterTicket=barterFixture&&['native-barter','inventory-gold'].includes(message.kind)
    ?barterTrial.request(session.world,barterPeer,message):null;
  if(storeFixture&&['examine','native-store','chat','item-action','item-use','inventory-gold','native-chat-party','native-item-ability','native-barter'].includes(message.kind))
   merchant.request(report,session,lobby.connection,message);
  if(identifyFixture&&['examine','native-store','chat','item-action','item-use','inventory-gold','native-chat-party'].includes(message.kind))
   identify.request(report,session,lobby.connection,message);
  if(message.kind==='area-ready'){
   // The lobby can move to a different connection while this send is pending.
   // Keep the area receipt and crash context on the admitted session.
   const {connection,areaId,generation}=message;
   entryPlayerArrivalSessions.get(session)?.areaReadyReceived(session);
   if(!session.areaReadySent)await session.areaReady(generation);
   report.areas.push({connection,id:areaId,generation});
   crashContext.record('area-ready',{connection,areaId,generation});
   return;
  }
  if(playersFixture&&['native-players','native-party','native-player-attitude','native-chat-party'].includes(message.kind)){
    if(barterFixture)throw Error('Unexpected non-trade player command');
   const other=report.playersPartner;
   if(!playersPeer||!other){
    report.playersCommands.push({kind:message.kind,operation:message.operation});
    throw Error('Unexpected action in the solo Players visit');
   }
   const {kind,operation,playerId,targetId,actorId,areaId,generation,connection,likes}=message;
   const player=session.world.players.get(other.playerId);
   if(!barterPeer||other.removed||!ownsConnection(message)||actorId!==report.playersSolo.actorId||
      player?.name!=='NativeBarterPartner'||player.character?.id!==other.characterId)
    throw Error('Retired two-player trial owner or participant');
   if(invitationFixture){
    const flags=session.world.registry.get(actorId)?.replicated?.party,step=report.playersActions.length;
    const notice=report.playersInvites[step]?.serial;
    if(kind!=='native-party'||!operation||operation!==invitationPlans[invitationCase].answers[step]||!Number.isSafeInteger(message.requestId)||
       message.inviterPlayerId!==other.playerId||playerId!==undefined||targetId!==other.characterId||
       !flags?.field7DC||flags.field7D8!==targetId||!Number.isSafeInteger(notice)||message.noticeSerial!==notice||
       session.world.partyInviteNotice?.serial!==notice||report.playersInvites.length!==step+1)
     throw Error('Unexpected invitation reply or participant');
    report.playersActions.push({kind,operation,targetId,actorId,areaId,generation,connection,
     requestId:message.requestId,notice,sent:false});
   }else{
    report.playersActions.push({kind,operation,playerId,targetId,actorId,areaId,generation,connection,likes});
    if(playerId!==other.playerId||
       !(kind==='native-player-attitude'&&typeof likes==='boolean'||kind==='native-players'&&['select','tell'].includes(operation))||
       targetId!==(operation==='tell'?other.objectId:other.characterId))
     throw Error('Unexpected target or operation in the two-player trial');
   }
  }
  if(playersFixture&&message.kind==='test-players-solo'){
   const {world}=session,actorId=world.localObjectId,areaId=world.areaId;
   const self=[...world.players].find(([,player])=>player.objectId===actorId||player.character?.id===actorId);
   if(report.playersSolo||!ownsConnection(message)||session.phase!=='playing'||message.actorId!==actorId||
      !self||world.players.size!==1||report.endpoint!=='127.0.0.1:5135')throw Error('Missing isolated Players owner');
   report.playersSolo={connection:lobby.connection,generation:session.areaGeneration,areaId,actorId,playerId:self[0],
    size:world.players.size,pvp:world.registry.get(areaId)?.state?.pvp};
   return;
  }
  if(playersPeer&&message.kind==='test-players-peer'){
   const self=report.playersSolo,world=session.world,op=message.operation;
   if(!self||!ownsConnection(message)||self.connection!==lobby.connection||self.areaId!==world.areaId||
      self.actorId!==world.localObjectId||message.actorId!==self.actorId||self.generation!==session.areaGeneration||
      session.phase!=='playing'||report.endpoint!=='127.0.0.1:5135')throw Error('Retired Players trial');
   if(op==='start'){
    if(barterPeerWork||world.players.size!==1||!barterPeerKey||!report.playersIdentity?.distinct)throw Error('Players participant already used or unavailable');
    const key=barterPeerKey;barterPeerKey='';barterPeerAbort=new AbortController();
    const participant=await import('./native-barter-peer.mjs');
    barterPeerWork=participant.startPlayersParticipant({install,userDirectory,cdKey:key,
      mainSession:session,signal:barterPeerAbort.signal,publish:barterFixture?barterTrial.publish:()=>{}});
    try{barterPeer=await barterPeerWork;}
    catch(error){
     report.playersStartup={stage:error.stage??'startup',phase:error.phase??'uncreated',reason:error.reasonCode??null,
      connectionError:error.connectionError??null,codes:error.diagnosticCodes??[]};
     throw Error('Players participant did not enter at '+report.playersStartup.stage);
    }
    if(ending){await barterPeer.close();barterPeer=null;return;}
    const other=[...world.players].find(([,player])=>player.name==='NativeBarterPartner');
    if(!other||world.players.size!==2||self.playerId===other[0]||!barterPeer.snapshot().ready||
       ![other[1].objectId,other[1].character?.id].includes(barterPeer.snapshot().mainViewActorId))
     throw Error('Missing mutual player disclosure');
    report.playersPartner={playerId:other[0],objectId:other[1].objectId,characterId:other[1].character.id,
     operations:['start'],removed:false};
     if(barterFixture)barterTrial.start(world,barterPeer);
    return;
   }
   const other=report.playersPartner;
    if(barterFixture){
     if(message.value!=null)throw Error('Barter peer actions use only the two current offers');
     await barterTrial.perform(world,barterPeer,op,()=>!ending&&session.world===world&&ownsConnection(message));
     if(op==='close')barterPeer=null;
     other.operations.push(op);
     return;
    }
   const sequence=invitationFixture?invitationPlans[invitationCase].operations:['start','like','dislike','like','close'];
   if(!other||!barterPeer||other.removed||world.players.size!==2||world.players.get(other.playerId)?.name!=='NativeBarterPartner'||
      !op||op!==sequence[other.operations.length])throw Error('Stale Players trial participant');
   if(op==='close'){await barterPeer.close();barterPeer=null;}
   else if(invitationFixture){
    if(op==='leave'||other.operations.at(-1)==='leave'){
     // The two clients can receive party list updates at different times.
     const joined=op==='leave',deadline=Date.now()+10000;
     for(;;){
      if(ending||!barterPeer||other.removed||session.world!==world||!ownsConnection(message))
       throw Error('Invitation trial ended before party updates');
      const main=world.party.some(row=>row.id===other.characterId);
      const peer=barterPeer.snapshot().party.some(row=>row.id===self.actorId);
      if(main===joined&&peer===joined){
       report.playersMembership.push({operation:joined?'joined':'split',revision:world.partyListRevision,joined:main,peerJoined:peer});
       break;
      }
      if(Date.now()>=deadline)throw Error('Partner did not receive the party change');
      await new Promise(resolve=>setTimeout(resolve,25));
     }
    }
    await barterPeer.perform('party-'+op);
   }else await barterPeer.perform('attitude',op==='like');
   other.operations.push(op);
   return;
  }
  if(message.kind==='test-barter-peer'){
   if(!actionCheck||!actionBarterCheck||!ownsConnection(message))return;
   if(message.operation==='start-peer'){
    if(barterPeerWork)throw Error('Owned barter peer already started');
    const connection=lobby.connection;barterPeerAbort=new AbortController();
    let peerStatusSerial=0;
    const publish=value=>{if(!ending&&lobby.connection===connection){const serial=++peerStatusSerial;report.peerStatusTrace??=[];if(report.peerStatusTrace.length>=128)report.peerStatusTrace.shift();report.peerStatusTrace.push({serial,at:Date.now(),direction:'sent',ready:Boolean(value.ready),invitation:Boolean(value.partyState?.field7DC),queuedBytes:socket?.writableLength??0});send({kind:'test-barter-peer-status',serial,value});}};
    barterPeerWork=(async()=>{try{const key=barterPeerKey||await settings.cdKey();barterPeerKey='';const peer=await(await import('./native-barter-peer.mjs')).startNativeBarterPeer({install,userDirectory,cdKey:key,mainSession:session,signal:barterPeerAbort.signal,publish});if(ending){await peer.close();return;}barterPeer=peer;publish(peer.snapshot());}catch(error){publish({ready:false,error:'The second owned test peer could not enter the local server',stage:error.stage??'start',phase:error.phase??'uncreated',reasonCode:error.reasonCode??null,connectionError:error.connectionError??null,diagnosticCodes:error.diagnosticCodes??[]});}})();return;
   }
   if(!barterPeer)throw Error('Owned barter peer is not ready');await barterPeer.perform(message.operation,message.value);return;
  }
  const scope={areaId:message.areaId,areaGeneration:message.generation};if(session.phase!=='playing')throw Error('Native world is not playing');
  if(message.retainBackpackPage!==undefined)require('./local-protocol.cjs').validateCommand(message,{connection:lobby.connection,areaId:session.world.areaId,generation:session.areaGeneration});
  if((message.inventoryRole??'primary')==='primary'){
   if(message.kind==='inventory-close')clearInventoryReopen(true);
   else if(message.kind==='inventory-page')clearInventoryReopen();
  }
  if (message.kind === 'native-dm-jump-to-point') {
   await session.requestDmJumpToPoint({...message, ...scope});
   return;
  }
  if (message.kind === 'native-dm-instant-kill') {
   await session.requestDmInstantKill({...message, ...scope});
   return;
  }
  if (message.kind === 'native-dm-object-debug') {
   await session.requestDmObjectDebug({...message, ...scope});
   return;
  }
  if(message.kind==='native-dm-area-debug'){
   await session.areaDebugInfo({...scope,actorId:message.actorId});
   return;
  }
  if(message.kind.startsWith('native-')){
	if(actionQuickbarCheck&&['native-quickbar-assign','native-emote','native-quickchat','native-barter'].includes(message.kind)){report.quickbarRequests??=[];if(report.quickbarRequests.length<128)report.quickbarRequests.push(structuredClone(message));if(message.kind==='native-quickbar-assign'&&message.button?.type===1)for(const id of [message.button.itemId,message.button.secondaryItemId])if(Number.isInteger(id)&&id!==0x7f000000)quickbarTestItemIds.add(id);}
	if(actionSpecialAttackCheck&&['native-feat','native-cancel-action'].includes(message.kind)){report.specialAttackRequests??=[];report.specialAttackRequests.push({kind:message.kind,featId:message.featId,targetId:message.targetId,auxiliary:message.auxiliary,actionId:message.actionId,groupId:message.groupId});}
    if(actionFeatCheck&&['native-feat','native-quickbar-assign','native-mode','walk'].includes(message.kind)){report.featFamilyRequests??=[];if(report.featFamilyRequests.length<16)report.featFamilyRequests.push(structuredClone(message));}
   const input={...message,...scope,actorId:session.world.localObjectId};let result;
   if(['native-map','native-party','native-chat-party','native-players','native-player-attitude','native-disengage','native-cancel-polymorph','native-cancel-action','native-rest','native-pause-toggle','native-quick-save'].includes(message.kind))input.actorId=message.actorId;
   if(message.kind==='native-script-target'&&message.cancel===true)input.actorId=message.actorId;
   if(message.kind==='native-panel'&&['journal','quick-chat-menu','chat-focus','effect'].includes(message.panel))input.actorId=message.actorId;
   // Correlate transport receipts without substituting them for replicated action outcomes.
   const preparationReply=message.kind==='native-chat-party'?{generation:message.generation,areaId:message.areaId,actorId:input.actorId}:['native-prepare','native-cast','native-map','native-party','native-players','native-player-attitude','native-cancel-action'].includes(message.kind)&&Number.isSafeInteger(message.requestId)?{requestId:message.requestId,generation:message.generation,areaId:message.areaId,actorId:input.actorId}:{};
   const storeReply=alloyRenderer&&message.kind==='native-store'&&Number.isSafeInteger(message.requestId)?
    {requestId:message.requestId,itemId:message.itemId}:{};
   let partyTrace,levelSourceObservation,levelReply={};
   if(actionCheck&&message.kind==='native-party'){
    report.partyRequestTrace??=[];if(report.partyRequestTrace.length>=64)report.partyRequestTrace.shift();
    const flags=session.world.registry.get(session.world.localObjectId)?.replicated?.party??{};
    partyTrace={at:Date.now(),operation:input.operation,requestId:input.requestId,flags:{singleton:flags.singleton,leader:flags.leader,invitation:flags.field7DC}};report.partyRequestTrace.push(partyTrace);
   }
   try{
    if(alloyRenderer && message.kind==='native-nui-input')
     Object.assign(input,nuiInboundNumbers.alloyInput(message.nativeNuiJson));
    if(message.kind==='native-level-up')levelReply=require('./native-level-up-reply-scope.cjs').captureLevelUpReplyScope(message)??{};
    // Do not reassign an already-issued action to a different controlled creature.
    if(['native-cast','native-spell-like','native-prepare','native-quickbar-assign'].includes(message.kind)&&message.actorId!==input.actorId)
     throw Error('Spell or quickbar action belongs to an old controlled creature');
    if(message.kind==='native-panel'&&message.panel==='effect'&&alloyRenderer&&message.effectSerial===undefined)
     throw Error('Missing native effect icon serial');
    if(levelClassTrial&&message.kind==='native-level-up'){
     const e=report.levelClassTrial;
     if(session.world.players.size!==1||report.endpoint!=='127.0.0.1:5135')
      throw Error('Level Class requires the isolated solo server');
     if(input.operation==='submit'){
      const target=levelReply.levelRequest,begin=e.operations[2],draft=session.levelUpDraft;
      if(!levelSubmitTrial||!target||!reviewOwner?.request||reviewOwner.session!==session||session!==lobby.session||
         message.connection!==lobby.connection||message.connection!==e.uploads[1]||e.uploads.length!==2||
         e.uploads[0]===e.uploads[1]||e.begins!==2||e.submits||e.exports||e.operations.length!==3||
         e.operations[0].operation!=='begin'||e.operations[1].operation!=='cancel'||!e.operations[1].sent||
         begin.operation!=='begin'||begin.connection!==message.connection||begin.token!==input.token||
         !['owner','entry','generation','areaId','actorId','nativeLifetime','knownLifetime'].every(k=>target[k]===reviewOwner.request[k])||
         target.token!==input.token||target.actorId!==input.actorId||target.request<=reviewOwner.request.request||
         session.controlledActor(scope.areaId,scope.areaGeneration)!==reviewOwner.actor||
         draft?.snapshot?.classes?.length!==1||draft.snapshot.classes[0].id!==10||draft.snapshot.classes[0].level!==15||
         input.proposal?.classId!==10||input.proposal.ability!==3||e.fixture?.installedFile!=='wizard.bic'||
         !e.fixture.originalInputUnchanged||e.fixture.onlyFieldChanged!=='Experience'||e.fixture.originalSha256!==report.sourceSha256[levelClassFile])
       throw Error('Expected the current second Wizard review on the solo trial');
      reviewOwner=null;
     }else if(!['begin','cancel'].includes(input.operation))throw Error('Unexpected Level Up operation');
    }
    if(levelSourceCheck&&message.kind==='native-level-up')levelSourceObservation=levelSourceHarness.request(session,lobby.connection,input);
    const handlers={'native-barter':'barterInput','native-script-target':'selectScriptTarget','native-nui-input':'nuiInput','native-cancel-action':'cancelAction','native-rest':'rest','native-pause-toggle':'togglePause','native-quick-save':'quickSave','native-disengage':'disengage','native-cancel-polymorph':'cancelPolymorph','native-panel':'hudPanel','native-cast':'castSpell','native-spell-like':'castSpellLike','native-feat':'useFeat','native-mode':'changeMode','native-quickbar-assign':'assignQuickbar','native-quickbar-activate':'activateQuickbar','native-prepare':'prepareSpell','native-player-attitude':'playerAttitude','native-associate':'associateCommand','native-quickchat':'quickChat','native-level-up':'levelUp','native-store':'storeInput','native-item-ability':'useItem','native-possess':'possessFamiliar'};
    if(message.kind==='native-emote')result=await session.playEmote(input);
    else if(message.kind==='native-map')result=await session.mapInput(input);
    else if(message.kind==='native-party'){
     const action=invitationFixture?report.playersActions.at(-1):null;
     result=await session.partyInput(input);
     if(action&&action.requestId===message.requestId)action.sent=result?.sent===true;
    }
    else if(levelSubmitTrial&&message.kind==='native-level-up'&&input.operation==='submit'){
     reviewWire=session;
     try{result=await session.levelUp(input);}finally{reviewWire=null;}
    }
    else if(message.kind==='native-chat-party')result=await session.partyChatInput(input);
    else if(message.kind==='native-players')result=await session.playerListInput(input);
    else if(message.kind==='native-activity'){const actor=session.controlledActor(scope.areaId,scope.areaGeneration);result=await(await import('./activity-input.mjs')).submitNativeActivity(session,{...scope,actor,actorId:actor.id},input);if(actionRadialCheck){report.radialActivityRequests??=[];if(report.radialActivityRequests.length<32)report.radialActivityRequests.push({activityId:message.activityId,targetId:message.targetId,sent:result.sent});}}
    else if(message.kind==='native-skill'){const actor=session.controlledActor(scope.areaId,scope.areaGeneration);result=await(await import('./skill-input.mjs')).submitNativeSkill(session,{...scope,actor,actorId:actor.id},input);}else{const method=handlers[message.kind];if(!method)throw Error('That action is not connected yet');
    result=await session[method](input);}
     if(alloyLiveTrial&&message.kind==='native-barter'&&report.barterFixture)barterTicket.sent=result?.sent===true;
     if(alloyLiveTrial&&message.kind==='native-store'&&report.storeProof)merchant.storeSent(report,session,input.operation,result?.sent);
    if(alloyLiveTrial&&message.kind==='native-store'&&report.identifyProof)identify.storeSent(report,session,input.operation,result?.sent);
    if(message.kind==='native-cancel-action'){
     if(result?.stale&&(message.widgetSerial!==undefined||message.clientKnownLifetime!==undefined))throw Error('Queued action is no longer current');
     if(alloyLiveTrial&&process.env.NWNANALOG_ALLOY_ACTION_QUEUE_CHECK==='1'&&result?.sent===true)
      (report.alloyActionQueueSends??=[]).push({connection:message.connection,generation:message.generation,areaId:message.areaId,
       actorId:input.actorId,widgetSerial:input.widgetSerial,clientKnownLifetime:input.clientKnownLifetime,
       actionId:input.actionId,groupId:input.groupId,requestId:input.requestId,sent:true});
    }
    if(voiceMenuTrial&&message.kind==='native-panel'&&message.panel==='quick-chat-menu'&&result?.sent===true)
     (report.alloyVoiceSends??=[]).push({connection:message.connection,generation:message.generation,areaId:message.areaId,actorId:input.actorId,
      operation:input.operation,selection:input.selection,open:input.open,quickChat:input.quickChat});
    let journalSend;
    if(message.kind==='native-panel'&&message.panel==='journal'&&alloyLiveTrial&&process.env.NWNANALOG_ALLOY_JOURNAL_CHECK==='1'&&result?.sent===true){
     journalSend={connection:message.connection,generation:message.generation,areaId:message.areaId,
      actorId:input.actorId,open:input.open,lifetime:input.journalLifetime,sent:true};
     (report.alloyJournalSends??=[]).push(journalSend);
    }
    if(message.kind==='native-panel'&&message.panel==='effect'&&alloyLiveTrial&&process.env.NWNANALOG_ALLOY_EFFECT_CHECK==='1'&&result?.sent===true)
     (report.alloyEffectSends??=[]).push({connection:message.connection,generation:message.generation,areaId:message.areaId,
      actorId:input.actorId,effectId:input.effectId,effectSerial:input.effectSerial,clientKnownLifetime:input.clientKnownLifetime,sent:true});
    if(message.kind==='native-panel'&&message.panel==='character'&&alloyLiveTrial&&result?.sent===true&&
       (process.env.NWNANALOG_ALLOY_SHEET_CHECK==='1'||process.env.NWNANALOG_ALLOY_ASSOCIATE_CHECK==='1'))
     (report.alloySheetSends??=[]).push({connection:message.connection,generation:message.generation,areaId:message.areaId,
      actorId:message.actorId,owner:input.actorId,subject:input.targetId,actorLifetime:input.recordActorLifetime,
      subjectLifetime:input.recordTargetLifetime,open:input.open,page:input.open?input.page:-1,sent:true});
    if(macro&&message.kind==='native-quickbar-assign'&&result?.sent===true&&input.index===12)
     macro.assigned(session,message,lobby,result.button);
    if(sheetTrial&&message.kind==='native-quickbar-assign'&&result?.sent===true&&[1,2].includes(report.alloySheetSends?.at(-1)?.page))
     (report.alloySheetDrops??=[]).push({connection:message.connection,generation:message.generation,areaId:message.areaId,
      owner:input.actorId,page:report.alloySheetSends.at(-1).page,index:input.index,type:result.button.type,
      definition:result.button.intParam??null,sent:true});
    if(message.kind==='native-panel'&&['skill','feat'].includes(message.panel)&&alloyLiveTrial&&result?.sent===true&&
       (process.env.NWNANALOG_ALLOY_SHEET_CHECK==='1'||process.env.NWNANALOG_ALLOY_ASSOCIATE_CHECK==='1'))
     (report.alloySheetSelections??=[]).push({connection:message.connection,generation:message.generation,areaId:message.areaId,
      actorId:message.actorId,owner:input.actorId,subject:input.targetId,actorLifetime:input.recordActorLifetime,
      subjectLifetime:input.recordTargetLifetime,open:input.open,panel:input.panel,definition:input.panel==='skill'?input.skillId:input.featId,sent:true});
    if(levelClassTrial&&message.kind==='native-level-up'){
     const begin=input.operation==='begin';
     if(levelSubmitTrial&&begin&&message.connection===report.levelClassTrial.uploads[1])
      reviewOwner={session,actor:session.controlledActor(scope.areaId,scope.areaGeneration),request:levelReply.levelRequest};
     report.levelClassTrial.operations.push({operation:input.operation,connection:message.connection,generation:message.generation,
      token:begin?result.token:input.token,...(begin?{}:input.operation==='submit'?{accepted:result.accepted===true}:
       {sent:result.sent===true&&result.cancelled===true})});
    }
    if(levelSourceObservation)levelSourceHarness.result(levelSourceObservation,session,lobby.connection,result,levelReply);
    if(partyTrace){partyTrace.accepted=true;partyTrace.sent=result?.sent===true;}
    send({kind:'ui-protocol',generation:message.generation,message:{kind:'native-action-result',action:message.kind,operation:message.operation,...preparationReply,...levelReply,...storeReply,journalSend,...(message.kind==='native-item-ability'?{itemId:input.itemId}:{}),accepted:true,result}});
   }catch(error){if(levelSourceObservation)levelSourceHarness.refused(levelSourceObservation,error,levelReply);if(partyTrace){partyTrace.accepted=false;partyTrace.error=error.message;}send({kind:'ui-protocol',generation:message.generation,message:{kind:'native-action-result',action:message.kind,operation:message.operation,...preparationReply,...levelReply,...storeReply,accepted:false,text:error.message}});}
  }
  else if(message.kind==='walk'){
   await session.walkTo({...scope,position:message.position,run:message.run===true,
    sequence:message.sequence,sequenceOwner:message.sequenceOwner,clientPath:message.clientPath,fractional:message.fractional});
  }
  else if(message.kind==='walk-group'){
   await session.walkGroup({...scope,position:message.position,run:message.run===true,selectionIds:message.selectionIds,
    sequence:message.sequence,sequenceOwner:message.sequenceOwner,fractional:message.fractional,targetId:message.targetId});
  }
  else if(message.kind==='drive'){
   const result=await session.keyboardMove({...scope,actorId:message.actorId,operation:message.operation,position:message.position,heading:message.heading,flags:message.flags,transmit:message.transmit??true,
    sequence:message.sequence,sequenceOwner:message.sequenceOwner});
   // Only the isolated drive trial needs a receipt after sendGameMessage.
   // In particular, a 6/33 stop has no movement sequence to observe later.
   if(driveTrial&&result.sent===true){
    (report.driveSends??=[]).push({connection:message.connection,generation:message.generation,actorId:message.actorId,
     lifetime:message.lifetime,requestId:message.requestId,operation:message.operation,sequence:result.sequence,heading:message.heading});
   }
   send({kind:'drive-ack',connection:message.connection,generation:message.generation,areaId:message.areaId,actorId:message.actorId,lifetime:message.lifetime,requestId:message.requestId,...result});
  }
  else if(message.kind==='interact'||message.kind==='pickup'){
   if(message.nearbyRequestId!==undefined&&message.actorId!==session.world.localObjectId)
    throw Error('Nearby interaction belongs to a retired actor');
   if(message.kind==='interact'){
    const exit=alloyLiveTrial&&message.action==='trigger.transition'
     ?require('./alloy/session_link.cjs').beginExit(report,traceHudTravel?session.world:null,message):null;
    const reply=await session.interact({...scope,targetId:message.targetId,action:message.action,position:message.position??null,run:typeof message.run==='boolean'?message.run:true,
     sequence:message.sequence,sequenceOwner:message.sequenceOwner,clientPath:message.clientPath,fractional:message.fractional});
    if(exit)exit.sent=reply?.sent===true;
   }else await session.itemAction({...scope,itemId:message.targetId,operation:'pickup'});
   if(message.nearbyRequestId!==undefined)nearbyInteractionReceipt(message,true);
  }
  else if(message.kind==='examine'){
   const selected=alloyRenderer&&(message.sourceCell!==undefined||message.actorLifetime!==undefined);
   await session.examine({...scope,actorId:selected?message.actorId:session.world.localObjectId,targetId:message.targetId,
    merchantAdmission:alloyRenderer?message.merchantAdmission:undefined,
    sourceCell:selected?message.sourceCell:undefined,actorLifetime:selected?message.actorLifetime:undefined});
  }
  else if(message.kind==='chat'){
   if(interactTrial){
    const steps=flightTrial?['-limit53','-watch53','-self53','-fight53','-rest53']:['-lock46','-unlock46','-off46','-on46'];
    if(cameraAttachTrial)steps.push('-attach51','-self51');
    if(report.endpoint!=='127.0.0.1:5135'||session.world.players.size!==1||message.channel!==1||
       message.recipient!==undefined||message.craftingRequestId!==undefined||report.interactRequests>=steps.length||
       message.text!==steps[report.interactRequests]){
     void finish('Invalid isolated Interact fixture request');return;
    }
    report.interactRequests++;
   }
   if(hudFixture){
    if(playersFixture||conversationFixture)throw Error('This isolated HUD test does not send chat');
    const count=report.fixtureRequests??0;
    if(serverNuiFixture&&(message.playerId!==undefined||message.playerAccount!==undefined)){
     void finish('Unexpected server NUI fixture recipient');return;
    }
    const commands=serverNuiFixture?[serverNui.command]:storeFixture?merchant.commands:identifyFixture?identify.commands:journalFixture?[1,2,3,0].map(n=>'-native-journal-'+n):
     combatTextFixture?['-native-feedback']:effectFixture?['-native-buffs-start']:['-native-party-add','-native-party-remove'];
    if(report.endpoint!=='127.0.0.1:5135'||session.world.players.size!==1||message.channel!==1||
       message.recipient!==undefined||message.craftingRequestId!==undefined||count>=commands.length||
       message.text!==commands[count]){
     void finish('Invalid isolated HUD fixture request');return;
    }
    report.fixtureRequests=count+1;
   }
   if(chatTrial){
    const {playerId,playerAccount,actorId}=message,world=session.world;
    if(!selfTellCheck||report.selfTell||report.endpoint!=='127.0.0.1:5135'||message.channel!==4||message.text!=='cxcheck'||
       message.recipient!==undefined||message.craftingRequestId!==undefined||!Number.isInteger(playerId)||playerId<0||playerId>=0xfffffffe||
       !playerAccount||world.players.size!==1||world.players.get(playerId)?.name!==playerAccount||
       actorId!==world.localObjectId||world.controls.get(playerId)!==actorId||
       [...world.controls].some(([id,object])=>object===actorId&&id!==playerId)){
     void finish('Refused non-self or duplicate chat trial request');return;
    }
    report.selfTell={connection:lobby.connection,generation:message.generation,actorId,echoes:0};
   }
   if(scriptFloatingCheck&&message.text==='-native-script-floating'){try{scriptFloatingHarness.arm(session,lobby.connection);}catch{void finish('ScriptFloating admitted source retired before stimulus');return;}}
   if(ordinarySpeechCheck)scriptFloatingHarness.command(message,session,lobby.connection);
   if(actionNpcCombatCheck&&['-native-npc-start','-native-npc-stop'].includes(message.text)){report.npcCombatStimuli??=[];if(report.npcCombatStimuli.length<8)report.npcCombatStimuli.push({at:Date.now(),text:message.text});}
   const receipt=await(await import('./chat-input.mjs')).nativeChatReceipt(session,scope,message);
   if(storeFixture&&receipt?.accepted===false)throw Error('Store fixture command failed');
   if(identifyFixture&&receipt?.accepted===false)throw Error('Identify fixture command failed');
   if(serverNuiFixture&&receipt?.accepted===false)throw Error('Server NUI fixture command failed');
   if(receipt)send({kind:'ui-protocol',generation:message.generation,message:receipt});
  }
  else if(message.kind==='reply'){
   if(actionQuickbarCheck){report.quickbarDialogTimeline??=[];if(report.quickbarDialogTimeline.length<64)report.quickbarDialogTimeline.push({at:Date.now(),direction:'client',kind:'reply',entryId:message.entryId,replyId:message.replyId,abort:message.abort});}
   const result=await(await import('./native-dialog-input.mjs')).submitNativeDialogReply(session,
    {...scope,actorId:message.actorId,ownerId:message.ownerId,entryId:message.entryId,replyId:message.replyId,abort:message.abort},
    value=>send({kind:'ui-protocol',generation:message.generation,message:value,dialogResynchronization:true}),{alloyRenderer});
   if(actionQuickbarCheck&&report.quickbarDialogTimeline.length<64)report.quickbarDialogTimeline.push({at:Date.now(),direction:'result',kind:'reply',resynchronized:result.resynchronized??false});
   if(conversationFixture)(report.conversationSubmissions??=[]).push({entryId:message.entryId,replyId:message.replyId,
    abort:message.abort,sent:result.sent===true,resynchronized:result.resynchronized===true});
   if(result.resynchronized)report.dialogResynchronizations=(report.dialogResynchronizations??0)+1;
  }
  else if(message.kind==='inventory-open'){
   const view=Object.fromEntries(['ownerId','inventoryRole','windowSerial','inventoryReceipt'].filter(key=>message[key]!==undefined).map(key=>[key,message[key]]));
   const previous=inventoryReopen??interruptedInventoryReopen;
   if((message.inventoryRole??'primary')==='primary'&&message.windowOnly!==true)clearInventoryReopen();
   if(message.retainBackpackPage===true){
    const owner=session,connection=lobby.connection;
    const previousScope=previous?.owner===owner&&previous.connection===connection?previous.scope:null;
    const refresh={owner,connection,requestId:message.requestId,
     scope:owner.preparePrimaryInventoryReopen({...scope,ownerId:message.ownerId,panel:message.page},previousScope)};
    inventoryReopen=refresh;
    try{await owner.sendPrimaryInventoryReopen(refresh.scope);}
    catch(error){if(inventoryReopen===refresh)inventoryReopen=null;throw error;}
    // Release the read-only display only once the normal raw-world bridge
    // has committed fresh rows (or the bounded no-row fallback).
    return;
   }
   if(message.windowOnly)await session.inventoryWindow({...scope,...view,open:true});
   else await session.openInventoryView({...scope,...view,scanSignal,requestId:message.requestId,panel:message.page,allBackpackPages:message.allBackpackPages===true,combinedPageOnly:message.combinedPageOnly===true,retainBackpackRows:message.retainBackpackRows===true});
  }
  else if(message.kind==='inventory-close')await session.inventoryWindow({...scope,...Object.fromEntries(['ownerId','inventoryRole','windowSerial','inventoryReceipt'].filter(key=>message[key]!==undefined).map(key=>[key,message[key]])),open:false});
  else if(message.kind==='inventory-page'){
   const result=await session.inventoryPanel({...scope,scanSignal,...Object.fromEntries(['ownerId','inventoryRole','windowSerial','inventoryReceipt'].filter(key=>message[key]!==undefined).map(key=>[key,message[key]])),panel:message.page,allBackpackPages:message.allBackpackPages===true,combinedPageOnly:message.combinedPageOnly===true,retainBackpackRows:message.retainBackpackRows===true,backpackSearchRestorePage:message.backpackSearchRestorePage});
   send({kind:'ui-protocol',generation:message.generation,message:{kind:'inventory-command-result',requestId:message.requestId,
    inventoryRole:message.inventoryRole??'primary',ownerId:message.ownerId,windowSerial:message.windowSerial,
    accepted:true,...(typeof result?.backpackSearchObserved==='boolean'?{backpackSearchObserved:result.backpackSearchObserved}:{}),
    ...(result?.backpackSearchRestoreDeferred===true?{backpackSearchRestoreDeferred:true}:{})}});
   return;
  }
  else if(message.kind==='inventory-container')await session.containerInput({...scope,actorId:session.world.localObjectId,targetId:message.targetId,operation:message.operation,containerReceipt:message.containerReceipt});
  else if(message.kind==='inventory-gold'){
   const result=await session.transferGold({...scope,actorId:message.actorId,targetId:message.targetId,amount:message.amount,position:message.position,placement:message.placement??false,x:message.x??0,y:message.y??0,barterSerial:message.barterSerial});
   if(barterTicket)barterTicket.sent=result?.sent===true;
  }
  else if(message.kind==='item-use')await session.useInventoryItem({...scope,itemId:message.itemId,targetId:message.targetId,allBackpackPages:message.allBackpackPages===true,backpackCell:message.backpackCell,sourceCell:message.sourceCell});
  else if(message.kind==='item-action'){if(actionQuickbarCheck){report.quickbarItemTrace??=[];if(report.quickbarItemTrace.length<128)report.quickbarItemTrace.push({at:Date.now(),direction:'client-preflight',kind:message.kind,operation:message.operation,item:quickbarTestItemState(session.world,message.itemId)});}
   const result=await session.itemAction({...scope,itemId:message.itemId,operation:message.operation,allBackpackPages:message.allBackpackPages===true,...Object.fromEntries(['slot','x','y','destinationId','amount','containerReceipt','targetItemId','sourceCell','targetCell','destinationReceipt','destinationCell','position'].filter(key=>message[key]!==undefined).map(key=>[key,message[key]]))});
   if(storeFixture)merchant.storeSent(report,session,message.operation,result?.sent);
  }
  else throw Error('Unsupported native protocol command');
  if(['inventory-open','inventory-close','inventory-container','item-use','item-action'].includes(message.kind))send({kind:'ui-protocol',generation:message.generation,message:{kind:'inventory-command-result',requestId:message.requestId,inventoryRole:message.inventoryRole??'primary',ownerId:message.ownerId,windowSerial:message.windowSerial,accepted:true}});
 }
 const commandPump=new NativeCommandPump((message,scanSignal)=>command(message,session,send,scanSignal),(error,message)=>{
  if(isCxCommand(message.kind)){
   if(cxDevice?.owns(session,message)){
    cxDevice.retire(session,'failed');
    void finish('Native CX device delivery failed');
   }
   return;
  }
  if(directHandoffCheck)directHandoffHarness.fail(error.message);if(message.connection!==undefined&&message.connection!==lobby.connection)return;
  if(storeFixture){
   report.storeRejected={kind:message.kind,operation:message.operation};
   void finish('Rejected Store fixture command '+message.kind);
   return;
  }
  if(serverNuiFixture){
   void finish('Rejected isolated server NUI fixture command');
   return;
  }
  if(identifyFixture){
   report.identifyRejected={kind:message.kind,operation:message.operation};
   void finish('Rejected Identify fixture command '+message.kind);
   return;
  }
  if(barterFixture){
   report.barterRejected={kind:message.kind,operation:message.operation,reason:error.message?.startsWith('Isolated barter ')?error.message:'Command rejected'};
   void finish('Rejected barter trial command '+message.kind);
   return;
  }
  if(playersFixture&&['test-players-solo','test-players-peer','native-players','native-party','native-player-attitude','native-chat-party'].includes(message.kind)){
   report.playersRejected={kind:message.kind,operation:message.operation};
   void finish('Rejected Players fixture command '+message.kind);
   return;
  }
  if(associateTrial&&['inventory-open','inventory-close','inventory-page','inventory-container','inventory-gold','item-use','item-action'].includes(message.kind))
   report.associateCommandRejected={kind:message.kind,operation:message.operation,request:message.requestId};
  if(actionCheck){report.commandErrors??=[];if(report.commandErrors.length>=32)report.commandErrors.shift();report.commandErrors.push({at:Date.now(),kind:message.kind,operation:message.operation,error:error.message});}if(['inventory-open','inventory-close','inventory-page','inventory-container','inventory-gold','item-use','item-action'].includes(message.kind))send({kind:'ui-protocol',generation:message.generation,message:{kind:'inventory-command-result',requestId:message.requestId,inventoryRole:message.inventoryRole??'primary',ownerId:message.ownerId,windowSerial:message.windowSerial,accepted:false,reason:error.message}});if(message.nearbyRequestId!==undefined)nearbyInteractionReceipt(message,false,error.message);send({kind:'notice',generation:message.generation,text:error.message});lobby.error=error.message;lobby.emit();});
 const token=crypto.randomBytes(32).toString('hex');temporary=await fs.mkdtemp(path.join(os.tmpdir(),'nwn-native-session-'));
 server=net.createServer(client=>{
  if(socket){client.destroy();return;}
  socket=client;report.nativeSocketConnected=true;let buffered='';
  client.once('close',()=>{if(client===socket)cxDevice?.retire(session);});
  // A UTF-8 character can straddle two socket reads, even within one HUD command.
  client.setEncoding('utf8');
  client.on('data',text=>{
   buffered+=text;
   if(buffered.length>1024*1024){void finish('Native command exceeds bound');return;}
   let at;
   while((at=buffered.indexOf('\n'))>=0){
    const line=buffered.slice(0,at);buffered=buffered.slice(at+1);
    try{
     const message=JSON.parse(line);
     if(isCxCommand(message.kind)){
      if(!authenticated)throw Error('Native session handshake required');
      if(cxDevice?.admit(session,message))commandPump.push(message);
      continue;
     }
     creationBridge('received',message.kind,Buffer.byteLength(line)+1,{connection:message.connection??null});
     if(authenticated&&message.kind==='raw-world-motion-accepted'){
      // Receipts refer only to rows already applied by the local client.
      // A server command waiting for its reply must not delay this proof.
      if(client===socket)receiveRawWorldMotion(message);
     }else if(authenticated&&message.kind==='session-ping-sample'){
      if(client===socket)receiveSessionPingSample(message);
     }else if(authenticated&&message.kind==='general-work-started'){
      if(!ending&&client===socket)generalWork.started(message);
     }else if(authenticated&&directHandoffCheck&&message.kind==='direct-handoff-progress')directHandoffHarness.command(message,session,message.connection);
     else commandPump.push(message);
    }catch{void finish('Invalid native command');}
   }
  });
  const socketEvent=(kind,details={})=>{report.nativeSocketEvents??=[];if(report.nativeSocketEvents.length>=16)report.nativeSocketEvents.shift();report.nativeSocketEvents.push({kind,at:Date.now(),ending,read:client.bytesRead,written:client.bytesWritten,...details});if(creationApplyDiagnostic)creationApplyDiagnostic.boundary('socket',kind,{ending,read:client.bytesRead,written:client.bytesWritten,...details});};
  let socketErrorCode=null;
  client.on('end',()=>socketEvent('end'));client.on('close',hadError=>{socketEvent('close',{hadError,...(alloyLiveTrial?{incompleteCommand:buffered.length>0}:{})});if(client===socket)generalWork.close();if(actionWorldRadialCheck&&!ending)void finish('Owned WorldRadial native socket closed before completion');if(actionCombatPresentationCheck&&!combatCheckLifecycle.transportClosed(hadError,socketErrorCode)&&!ending)void finish('Owned CombatPresentation native socket closed before completion');if(actionAssociateRecordCheck&&!associateRecordLifecycle.transportClosed(hadError)&&!ending)void finish('Owned Associate Record native socket closed before completion');if(actionNpcCombatCheck&&!npcCombatLifecycle.transportClosed(hadError)&&!ending)void finish('Owned NPC combat native socket closed before completion');});client.on('error',error=>{socketErrorCode=error.code;socketEvent('error',{code:error.code});if(actionWorldRadialCheck&&!ending)void finish('Owned WorldRadial native socket failed before completion');if(actionCombatPresentationCheck&&!ending&&!combatCheckLifecycle.mayResetAfterAck(error.code))void finish('Owned CombatPresentation native socket failed before completion');if(actionAssociateRecordCheck&&!ending)void finish('Owned Associate Record native socket failed before completion');if(actionNpcCombatCheck&&!ending)void finish('Owned NPC combat native socket failed before completion');});
 });
 await new Promise((resolve,reject)=>{server.once('error',reject);server.listen(0,'127.0.0.1',resolve);});
 const movieExecutable = portableData ? path.join(root,'movie','electron.exe') : process.env.NWN_CLIENT_MOVIE_RUNTIME ?? path.join(root,'node_modules','electron','dist','electron.exe');
 const preworkSources={install,profileDirectory:userDirectory,modsDirectory:startup.settings.modsDirectory,disabledMods:startup.settings.disabledMods??[],cacheDirectory,nativeDirectory,helper:path.join(root,'tooling/native/content-reader/nwn-content-reader.exe'),movieExecutable,movieScript:path.join(project,'tools','native-movie-worker.cjs')};
 if(transferTrial)preworkSources.rawCacheDirectory='';
 if(!localCheck&&!menuCheck&&!startupFeatureCheck&&!levelStockTrial){
  const activePlan=await activeModPlan(startup.settings);
  if(activePlan)preworkSources.modProfilePlan=activePlan;
 }
 if(movieTrial)Object.assign(preworkSources,{movieCheck:true,movieRuntimeHome:path.join(temporary,'decoder')});
 const ticket=path.join(temporary,'ticket.json');await fs.writeFile(ticket,JSON.stringify({host:'127.0.0.1',port:server.address().port,token,preworkSources,featureSelection:performanceOptions.requested,localCharacterRoots:[path.join(install,'data/lcv'),path.join(vault.directory,'blobs')]}),{flag:'wx'});
 // Debug ordinary gameplay with the same engine selected for gameplay. Owned probes keep their existing engine selection.
 const useInstalledClient=Boolean(portableData)||!performanceOptions.nativeRuntime.explicit&&!nativeOverheadClocks&&(!performanceOptions.policy.isolated||(startupFeatureCheck&&!debuggerCheck));
 const ordinaryRuntime=(await require('./native-performance-runtime.cjs').selectPerformanceRuntime(project,performanceOptions.runtime,alloyRenderer))??await require('./native-engine-runtime.cjs').selectNativeRuntime(project,engineRuntime,enginePackage,useInstalledClient,Boolean(portableData));
 const stockTracy=require('./native-stock-tracy-runtime.cjs');
 const tracyLaunch=await stockTracy.selectForLaunch(project,ordinaryRuntime,
  useInstalledClient&&engineRuntime==='editor'&&ordinaryRuntime.kind==='client'&&!portableData,process.env.APPDATA);
 const {runtime:runtimeSelection,...tracyState}=tracyLaunch;
 report.stockTracy=tracyState;
 report.engineRuntime=runtimeSelection;
 const runtimeUsesProject=engineRuntime!=='release';
 const executable=runtimeSelection.executable,nativeArgs=[...(runtimeUsesProject?['--path',launchProject]:[]),'--rendering-method','forward_plus','--rendering-driver','vulkan',...(headless?['--headless','--max-fps','60']:scriptFloatingVisual?['--max-fps','60']:[]),'--log-file',path.join(reportsDirectory,run+'.engine.log'),...(runtimeUsesProject?['--script',directHandoffCheck?'res://tests/native_direct_handoff_world.gd':scriptFloatingVisual?'res://tests/native_ordinary_speech_visual_world.gd':scriptFloatingCheck?'res://tests/native_script_floating_world.gd':'res://native_session_world.gd']:[]),'--',...(engineRuntime==='release'?['--release-entry=res://native_session_world.gd']:[]),'--ticket='+ticket,'--report='+nativeReport,'--profile-control='+path.join(reportsDirectory,run+'.profile-control.json'),...(creationCheck?['--creation-class='+(arg('creation-class')??'fighter'),'--creation-package='+creationPackage]:[]),...(actionCheck?['--actions-check=true']:[]),...(actionNuiCheck?['--actions-nui-check=true']:[]),...(localCheck&&!directHandoffCheck&&!scriptFloatingOwned?['--settings-check=true']:[]),...((localCheck||actionCheck||menuCheck)?['--render-preferences='+path.join(project,'reports',run+'.settings.cfg'),'--menu-layout='+path.join(project,'reports',run+'.layout.cfg')]:[]),...(nativeProfile?['--profile=true']:[])];
 if(runtimeSelection===ordinaryRuntime&&runtimeSelection.stockSecondStoryAbi===2)nativeArgs.push('--stock-second-story-receiver=2');
 if(runtimeSelection===ordinaryRuntime&&runtimeSelection.stockAoRawViewAbi===2)nativeArgs.push('--stock-raw-ao-view-receiver=2');
 if(runtimeSelection.stockWaterMsaaAbi===1)nativeArgs.push('--stock-water-msaa-copy=1');
 if(runtimeSelection===ordinaryRuntime&&runtimeSelection.stockAoOpaqueActors===true)nativeArgs.push('--stock-raw-ao-opaque-actors=1');
 if(runtimeSelection===ordinaryRuntime&&runtimeSelection.stockAoCombinedDrawAbi===1)nativeArgs.push('--stock-ao-grass-depth=1','--stock-ao-water-tail=1','--stock-ao-keyhole-depth=1');
 if(steadyObservation)nativeArgs.push('--steady-observation-ms=2000');
 if(levelSourceCheck)nativeArgs.push('--level-source-check=true','--level-source-case='+levelSourceName);
 if(nativeOverheadClocks)nativeArgs.push('--native-overhead-clocks=true');
 if(scriptFloatingCheck)nativeArgs.push('--script-floating-check=true');
 if(ordinarySpeechCheck)nativeArgs.push('--ordinary-speech-check=true');
 if(scriptFloatingVisual)nativeArgs.push('--script-floating-visual=true','--visual-seconds='+visualMode.seconds);
 if(scriptFloatingOwned)nativeArgs.push('--prepared-cache='+path.join(scriptFloatingDirectory,'client/native-prepared'));
 report.headless=headless;if(creationApplyDiagnostic){nativeArgs.push('--creation-phase-trace=true');report.creationDiagnosticNativePhaseFile=nativeReport+'.phases.jsonl';report.creationDiagnosticNativeRuntimeFile=nativeReport+'.runtime.jsonl';}
 nativeArgs.push(...renderConfiguration.arguments);
 nativeArgs.unshift(...performanceOptions.engineArguments);
 nativeArgs.push(...performanceOptions.nativeArguments);
 // The engine latches the timing ring at launch. Only explicitly profiled
 // starts pay its cost. In-game toggles still record the wall interval.
 if(runtimeSelection.kind==='verified-native'&&nativeArgs.includes('--profile=true'))nativeArgs.push('--frame-pacing-metrics=on');
 if(lightFadeView!==undefined)nativeArgs.push('--light-fade-view='+lightFadeView);
 if(process.argv.includes('--gui-art-gpu-snapshot'))nativeArgs.push('--gui-art-gpu-snapshot');
 if(process.argv.includes('--custom-renderer'))nativeArgs.push('--custom-renderer');
 if(denseRendererTrial)nativeArgs.push('--dense-renderer-check');
 if(alloyRenderer)nativeArgs.push('--alloy-renderer');
 if(alloyLiveTrial)nativeArgs.push('--alloy-live-check');
 nativeArgs.push(...loadingPipeline.arguments);
 report.nativeLoadingArguments=[...loadingPipeline.arguments];
 report.nativeLighting=renderConfiguration.summary.lighting;
 report.nativeLightHistory=renderConfiguration.summary.light_history;
 if(renderConfiguration.summary.maximum_lights!==undefined)report.nativeMaximumLights=renderConfiguration.summary.maximum_lights;
 report.nativeSurfaceOutput=renderConfiguration.summary.surface_output;
 if(renderConfiguration.summary.gamma!==undefined)report.nativeGamma=renderConfiguration.summary.gamma;
 if(movieTrial){
  const prefs=path.join(project,'reports',run+'.settings.cfg');
  await fs.writeFile(prefs,'[graphics.intro.splash]\nenabled=true\n[graphics.movies]\nenabled=true\n[graphics.movies.intro]\nenabled=true\n',{flag:'wx'});
  nativeArgs.unshift('--audio-driver','Dummy');
 }
 if(menuExitCheck)nativeArgs.push('--menu-exit-check=true');
 if(!headless&&nativeScreen!==undefined)nativeArgs.unshift('--screen',nativeScreen);
 if(serverNuiModelFixture||(connectTrial&&process.env.NWNANALOG_ALLOY_INFORMATION_CHECK==='1'))nativeArgs.unshift('--audio-driver','Dummy');
 if(loginTrial){
  const prefs=path.join(startup.settingsDirectory,'profile-menu.cfg');
  await fs.writeFile(prefs,'[graphics.intro.splash]\nenabled=false\n[graphics.movies.intro]\nenabled=false\n',{flag:'wx'});
  for(const [name,file] of [['render-preferences',prefs],['menu-layout',path.join(startup.settingsDirectory,'layout.cfg')]]){
   const index=nativeArgs.findIndex(a=>a.startsWith('--'+name+'='));
   if(index<0)throw Error('Menu trial requires isolated layout and preferences');
   nativeArgs[index]='--'+name+'='+file;
  }
 }
 if(connectTrial){
  // Use a fresh preference file so the checkbox never changes a player profile.
  const prefs=path.join(project,'reports',run+'.chooser.cfg');
  const splash=['click','full'].includes(process.env.NWNANALOG_ALLOY_SPLASH_CHECK);
  await fs.writeFile(prefs,'[graphics.intro.splash]\nenabled='+splash+'\n[graphics.movies.intro]\nenabled=false\n[game.character-generation]\nshow-pregenerated=false\n',{flag:'wx'});
  nativeArgs.push('--render-preferences='+prefs);
 }
 if(hudHome){
  // Isolate chooser preferences and layout even with the active archives.
  const prefs=path.join(hudHome,'hud-options.cfg');
  await fs.writeFile(prefs,'[graphics.intro.splash]\nenabled=false\n[graphics.movies.intro]\nenabled=false\n',{flag:'wx'});
  nativeArgs.push('--render-preferences='+prefs,'--menu-layout='+path.join(hudHome,'hud-layout.cfg'));
 }
 if(journalModule||playersFixture||serverNuiFixture)nativeArgs.push('--menu-layout='+path.join(fixtureHome,'client','native-menu-layout.cfg'));
 if(invitationFixture||serverNuiFixture){
  const settingsPath=path.join(fixtureHome,'client','native-options.cfg');
  // This fresh fixture has no saved intro preference. Enter the same main menu as the Players visit.
  await fs.writeFile(settingsPath,'[graphics.movies.intro]\nenabled=false\n',{flag:'wx'});
  nativeArgs.push('--render-preferences='+settingsPath);
 }
 // The login trial supplies fresh render preferences and has no previous chooser file to import.
 if(!loginTrial&&(localCheck||menuCheck||denseRendererTrial||alloyLiveTrial))nativeArgs.push('--lobby-preferences='+path.join(project,'reports',run+'.lobby.cfg'));
 if(localCheck&&!directHandoffCheck)nativeArgs.push('--local-ui-check=true');
 if(directHandoffCheck)nativeArgs.push('--direct-handoff-check=true','--direct-handoff-progress=true');
 if(actionCheck)nativeArgs.push('--preview-check-key='+checkedCharacterKey);
 if(actionNuiObserverCheck)nativeArgs.push('--actions-nui-observer-version='+actionNuiObserverVersion);
 nativeArgs.push('--preview-directory='+characterPreviewStore.directory);
 if(creationReconnectFrom)nativeArgs.push('--creation-reconnect-report='+report.creationReconnectReference.file,'--creation-reconnect-sha='+report.creationReconnectReference.sha256);
 if(recordLoading)nativeArgs.push('--prepared-cache='+path.join(temporary,'prepared'),'--recording=true');
 report.startupScreen=nativeScreen===undefined?null:Number(nativeScreen);
 if(actionEffectsCheck)nativeArgs.push('--actions-effects-check=true');
 if(actionCheck&&report.actionFixture.module==='GodotJournal2'){if(report.actionFixture.journal?.tag!=='native_journal')throw Error('Journal check requires its owned JRL fixture');nativeArgs.push('--actions-journal-check=true');}
 if(actionCheck&&report.actionFixture.module==='GodotMap1'){if(report.actionFixture.map?.tag!=='native_map_note')throw Error('Map check requires its owned note/GUI fixture');nativeArgs.push('--actions-map-check=true');}
 if(actionCorrectionCheck){if(!actionCheck||report.actionFixture.module!=='GodotCorrection')throw Error('Correction check requires its owned local fixture');nativeArgs.push('--actions-correction-check=true');}
 if(actionRadialCheck){if(!actionCheck||report.actionFixture.module!=='GodotActions')throw Error('Radial check requires its owned local fixture');nativeArgs.push('--actions-radial-check=true','--actions-radial-caster='+radialCaster);}
 if(actionWorldRadialCheck){if(!actionCheck||report.actionFixture.module!=='GodotActions')throw Error('WorldRadial requires its owned durable Actions fixture');nativeArgs.push('--actions-world-radial-check=true');}
 if(actionCombatPresentationCheck){if(!actionCheck||report.actionFixture.module!=='GodotActions')throw Error('CombatPresentation requires its owned durable Actions fixture');nativeArgs.push('--actions-combat-presentation-check=true');}
 if(actionNpcCombatCheck){if(!actionCheck||report.actionFixture.module!=='GodotCombatNpc1'||!Number.isInteger(report.actionFixture.npcCombat?.actionConstants?.ACTION_INVALID))throw Error('NPC combat requires its owned script/placement fixture');nativeArgs.push('--actions-npc-combat-check=true','--npc-action-invalid='+report.actionFixture.npcCombat.actionConstants.ACTION_INVALID);}
 if(actionAssociateRecordCheck){if(!actionCheck||report.actionFixture.module!=='AssocRecordGui')throw Error('Associate Record requires its owned target GUI fixture');nativeArgs.push('--actions-associate-record-check=true');}
 if(actionPolymorphCheck){if(!actionCheck||report.actionFixture.module!=='GodotPoly1'||report.actionFixture.form!==44)throw Error('Polymorph check requires its owned local fixture');nativeArgs.push('--actions-polymorph-check=true','--polymorph-test-appearance='+report.actionFixture.appearance);}
 if(actionQuickbarCheck){if(!actionCheck||report.actionFixture.module!=='GodotQuick3'||report.actionFixture.associateProbe?.command!==-19||report.actionFixture.associateProbe?.items?.length!==3||!Number.isInteger(report.actionFixture.associateProbe?.proficiency?.id)||report.actionFixture.associateProbe.items.some(row=>row.position&&row.positionFieldType!==2))throw Error('Quickbar check requires its owned associate event and typed original-item fixture');nativeArgs.push('--actions-quickbar-check=true');}
 if(actionFeatCheck){if(!actionCheck||report.actionFixture.module!=='GodotActions')throw Error('Feat check requires its owned local fixture');nativeArgs.unshift('--max-fps','30');nativeArgs.push('--actions-feat-check=true');report.featFamilyFrameCap=30;}
 if(actionBarterCheck){if(!actionCheck||report.actionFixture.module!==(actionPlayersCheck?'GodotPlayers8':'GodotActions'))throw Error('Two-peer check requires its owned local fixture');nativeArgs.push('--actions-barter-check=true');}
 if(actionPlayersCheck)nativeArgs.push('--actions-players-check=true');
 if(actionLobbyPagesCheck)nativeArgs.push('--lobby-pages-check=true');
 if(actionLocalDeleteCheck)nativeArgs.push('--local-delete-check=true');
 if(actionParticleCrowd)nativeArgs.push('--actions-particle-crowd=true');
 if(actionRangedCheck)nativeArgs.push('--actions-ranged-check=true','--actions-ranged-weapon='+rangedWeapon);
 if(actionParryCheck)nativeArgs.push('--actions-parry-check=true');
 if(actionSpecialAttackCheck)nativeArgs.push('--actions-special-attack-check=true','--actions-special-attack-kind='+specialAttackKind);
 if(actionShieldCheck)nativeArgs.push('--actions-shield-check=true','--actions-shield-kind='+shieldKind);
 if(actionDeflectionCheck)nativeArgs.push('--actions-deflection-check=true');
 if(actionMissCheck)nativeArgs.push('--actions-miss-check=true');
 startupFeatureManifest=featureManifest.createStartupManifest({run,project,runtime:runtimeSelection,options:performanceOptions,renderConfiguration:renderConfiguration.summary,engineAndNativeArguments:nativeArgs});startupFeatureManifest.resolvedPerformancePolicy=performanceOptions.policy;startupFeatureManifest.declaredManagedOptions={...managedClientOptions,scope:'Conservative base declarations plus explicit inputs; resolvedPerformancePolicy/requested records the normal gameplay preset. Neither is proof of active native features. Actual render profile and native observations are recorded separately.'};report.startupFeatureManifest=output.replace(/\.json$/,'.startup.json');await fs.writeFile(report.startupFeatureManifest,JSON.stringify(startupFeatureManifest,null,2)+'\n');
 let launch=executable,launchArgs=nativeArgs;
 if(debuggerCheck){const commands=path.join(project,'reports',run+'.cdb.txt'),trap='.echo NATIVE_SESSION_EXCEPTION;.exr -1;.ecxr;kv;~* k;q';
  const boundedCreationTrace=creationApplyDiagnostic?require('./native-creation-socket-trace.cjs').creationSocketTrace(server.address().port):null;
  if(boundedCreationTrace)report.creationSocketDiagnostic={port:boundedCreationTrace.port,cap:boundedCreationTrace.cap,breakpointIds:boundedCreationTrace.breakpointIds,scope:boundedCreationTrace.scope};
  const socketTrace=boundedCreationTrace?boundedCreationTrace.commands:localCheck&&headless&&process.env.NWN_NATIVE_SOCKET_TRACE==='1'?['bu ws2_32!closesocket ".echo NATIVE_SOCKET_CLOSE;r rcx;k 10;gc"','bu ws2_32!shutdown ".echo NATIVE_SOCKET_SHUTDOWN;r rcx;k 10;gc"']:[];
  report.nativeSocketTrace=socketTrace.length>0;
  await fs.writeFile(commands,[...['av','bpe','0xc0000374','0xc0000409','0xc000001d'].map(value=>`sxe -c "${trap}" ${value}`),...socketTrace,'.echo NATIVE_SESSION_ARMED','g'].join('\n')+'\n',{flag:'wx'});launch='C:/Program Files (x86)/Windows Kits/10/Debuggers/x64/cdb.exe';launchArgs=['-hd','-G','-sins','-y',path.join(project,'.tools'),'-logo',path.join(project,'reports',run+'.cdb.log'),'-cf',commands,executable,...nativeArgs];}
 const noticeEnvironment={
  NWN_CLIENT_NOTICE_ROOT:root,
  NWN_CLIENT_NOTICE_NODE_VERSION:process.version,
  NWN_CLIENT_NOTICE_NODE_DIRECTORY:path.dirname(process.execPath),
  NWN_CLIENT_NOTICE_ELECTRON_DIRECTORY:portableData?'':process.env.NWN_CLIENT_NOTICE_ELECTRON_DIRECTORY??'',
 };
 const nativeEnvironment={...process.env,...renderConfiguration.environment,...noticeEnvironment};
 if(alloyRenderer){
  // CX owns both files. Each isolated trial gets a separate empty profile.
  nativeEnvironment.NWNANALOG_ALLOY_PROFILE=loginTrial?path.join(startup.settingsDirectory,'alloy'):alloyLiveTrial||preMainTrial||movieTrial
   ?trialProfile
   :path.join(startup.settingsDirectory,'alloy');
 }
 // Managed profiles never inherit the private rendering oracles from their parent shell.
 for(const key of Object.keys(nativeEnvironment))if(/^NWN_STOCK_VK_(?:MSAA_4X|SHADOW_PAIR)_ORACLE$/i.test(key))delete nativeEnvironment[key];
 stockTracy.configureEnvironment(nativeEnvironment,tracyLaunch);
 delete nativeEnvironment.ELECTRON_RUN_AS_NODE;
 delete nativeEnvironment.NWN_PRIVATE_NATIVE_NUI_LAYOUT_OWNER;
 require('./native-stock-log-runtime.cjs').configureStockEngineLogDirectory(nativeEnvironment,{
  runtimeKind:runtimeSelection.kind,isolatedDirectory:headless||performanceOptions.policy.isolated?temporary:null,
  settingsDirectory:startup.settingsDirectory,portableData
 });
 if(actionNuiObserverCheck)delete nativeEnvironment.NWN_PRIVATE_NATIVE_NUI_LAYOUT_OWNER;
 else if(privateNuiLayoutRecovery)nativeEnvironment.NWN_PRIVATE_NATIVE_NUI_LAYOUT_OWNER='1';
 await crashContext.open({project,runtime:runtimeSelection,renderConfiguration:renderConfiguration.summary,
  processReporting:!localCheck&&!headless&&!debuggerCheck,
  archive:path.join(portableData?path.join(portableData,'logs'):path.join(project,'.tools'),'crash-symbols')});
 // Let Windows capture the original exception instead of an engine crash handler.
 if(!debuggerCheck&&report.crashContext.processReporting?.enabled===true)nativeArgs.unshift('--disable-crash-handler');
 native=spawn(launch,launchArgs,{cwd:runtimeSelection.directory,windowsHide:true,env:nativeEnvironment,stdio:['ignore','pipe','pipe'],
  detached:report.crashContext.processReporting?.enabled===true});
 native.once('spawn',()=>crashContext.record('engine-start',{pid:native.pid}));
 native.once('error',error=>crashContext.record('engine-spawn-error',{code:error.code}));
 native.once('exit',(exitCode,signal)=>crashContext.record('engine-exit',{exitCode,signal}));
 native.stdout.on('data',bytes=>{report.nativeOutput=((report.nativeOutput??'')+bytes.toString()).slice(-5000);});native.stderr.on('data',bytes=>{report.engineErrors=((report.engineErrors??'')+bytes.toString()).slice(-12000);if(creationCheck&&/SCRIPT ERROR|Parse Error|^ERROR:/m.test(report.engineErrors))void finish('Owned creation check reported a native engine error');});native.once('error',error=>{report.nativeSpawnError=error.code;void finish('Native engine could not start');});native.once('exit',code=>{if(creationApplyDiagnostic)creationApplyDiagnostic.boundary('native','process:exit',{exitCode:code,ending});report.nativeExit=code;void finish(code===0?null:'Native engine exited with failure');});
 const runCreationOwnedHelper=observeOnly=>new Promise(resolve=>{
  const helperOutput=path.join(project,'reports',run+(observeOnly?'.owned-cpu-before.json':'.owned-stack-trigger.json'));
  const helper=spawn('pwsh.exe',['-NoProfile','-File',path.join(project,'tools/break-owned-creation-native.ps1'),'-DebuggerProcessId',String(native.pid),'-NativeExecutable',executable,'-ReportFile',nativeReport,'-Output',helperOutput,...(observeOnly?['-ObserveOnly']:[])],{cwd:root,windowsHide:true,stdio:['ignore','pipe','pipe']});
  let stdout='',stderr='';const limit=setTimeout(()=>helper.kill(),10000);limit.unref();
  helper.stdout.on('data',bytes=>{stdout=(stdout+bytes).slice(-4096);});helper.stderr.on('data',bytes=>{stderr=(stderr+bytes).slice(-2048);});
  helper.once('error',error=>{clearTimeout(limit);resolve({success:false,error:error.code??'helper-start'});});
  helper.once('exit',code=>{clearTimeout(limit);try{resolve(JSON.parse(stdout));}catch{resolve({success:false,exitCode:code,error:stderr.slice(-512)});}});
 });
 const observeCreationCpu=()=>{
  if(!creationApplyDiagnostic||creationCpuWork||!native||native.exitCode!==null)return;
  creationCpuWork=runCreationOwnedHelper(true).then(value=>{report.creationCpuBefore=value;});
 };
 const takeCreationStack=()=>{
  if(!creationApplyDiagnostic||creationStackWork||!native||native.exitCode!==null)return;
  creationApplyDiagnostic.armStack();
  creationStackWork=(async()=>{
   report.creationOwnedStack=await runCreationOwnedHelper(false);
   if(creationCpuWork)await creationCpuWork;
   report.creationCpuDelta=require('./native-creation-apply-diagnostic.cjs').cpuDelta(report.creationCpuBefore,report.creationOwnedStack);
  })();
 };
 function firstWorldSnapshotReady(owner,connection,generation){
  return !ending&&authenticated&&owner!=null&&owner===session&&!owner.closed&&lobby.connection===connection
   &&owner.phase==='area-loading'&&owner.areaGeneration===generation&&snapshotGeneration!==generation&&setupSession===owner
   &&catalogReady&&!rawPending&&socket?.writable&&!socket.destroyed
   &&Boolean(owner.world.registry.get(owner.world.areaId)?.state?.tiles);
 }
 function wakeFirstWorldSnapshot(owner,connection,generation){
  if(!firstWorldSnapshotReady(owner,connection,generation))return;
  const scope={owner,connection,generation};
  if(firstWorldSnapshotWake!==null){
   firstWorldSnapshotWake=scope;
   return;
  }
  // Let synchronous packet and ACK listeners finish before taking the world state.
  firstWorldSnapshotWake=scope;
  setImmediate(()=>{
   const next=firstWorldSnapshotWake;
   firstWorldSnapshotWake=null;
   if(!firstWorldSnapshotReady(next.owner,next.connection,next.generation))return;
   try{
    nativeClockBridge.flush(next.owner,next.connection);
    publishRawWorldSnapshot();
   }catch(error){send({kind:'failure',reason:error.message});void finish(error.message);}
  });
 }
 function controlledSnapshotCurrent(scope){
  const {owner,connection,generation,areaId,id}=scope;
  return !ending&&authenticated&&owner===session&&owner===lobby.session&&!owner.closed
   &&lobby.connection===connection&&owner.areaGeneration===generation
   &&owner.world.areaId===areaId&&owner.world.localObjectId===id;
 }
 function controlledSnapshotReady(scope){
  if(!scope||!controlledSnapshotCurrent(scope)||scope.owner.phase!=='playing'||setupSession!==scope.owner||!catalogReady
    ||rawPending||worldDeltas.pending||!socket?.writable||socket.destroyed||snapshotGeneration!==scope.generation
    ||worldDeltas.base?.connection!==scope.connection||worldDeltas.base.generation!==scope.generation)return false;
  if(!scope.owner.world.registry.get(scope.areaId)?.state?.tiles)return false;
  const actor=scope.owner.world.registry.get(scope.id);
  const position=actor?.replicated?.position;
  return actor?.id===scope.id&&actor.objectType===5&&actor.areaId===scope.areaId&&!actor.replicationRemoved
   &&Number.isInteger(actor.appearance?.appearance)&&Array.isArray(position)&&position.length>=3
   &&Number.isFinite(position[0])&&Number.isFinite(position[1])&&Number.isFinite(position[2]);
 }
 function observeControlledSnapshotAssignment(owner,connection,generation,id){
  if(!Number.isSafeInteger(id)||id<0||generation<1)return;
  const scope={owner,connection,generation,areaId:owner.world.areaId,id,usec:Number(process.hrtime.bigint()/1000n)};
  if(!controlledSnapshotCurrent(scope))return;
  controlledSnapshotWakeWork.requests++;
  const prior=controlledSnapshotRequest;
  if(prior&&prior.owner===owner&&prior.connection===connection&&prior.generation===generation&&prior.areaId===scope.areaId&&prior.id===id){
   controlledSnapshotWakeWork.coalesced++;
  }else controlledSnapshotRequest=scope;
  retryControlledSnapshotWake();
 }
 function retryControlledSnapshotWake(){
  const scope=controlledSnapshotRequest;
  if(!scope)return;
  if(!controlledSnapshotCurrent(scope)){
   controlledSnapshotRequest=null;controlledSnapshotWakeWork.stale++;return;
  }
  if(controlledSnapshotCallbackPending)return;
  if(!controlledSnapshotReady(scope)){
   controlledSnapshotWakeWork.blocked++;return;
  }
  controlledSnapshotCallbackPending=true;controlledSnapshotWakeWork.scheduled++;
  // All synchronous listeners for the authoritative packet publish first.
  setImmediate(()=>{
   controlledSnapshotCallbackPending=false;
   const next=controlledSnapshotRequest;
   if(!next)return;
   if(!controlledSnapshotCurrent(next)){
    controlledSnapshotRequest=null;controlledSnapshotWakeWork.stale++;return;
   }
   if(!controlledSnapshotReady(next)){
    controlledSnapshotWakeWork.blocked++;return;
   }
   try{
    nativeClockBridge.flush(next.owner,next.connection);
    publishRawWorldSnapshot(next);
   }catch(error){send({kind:'failure',reason:error.message});void finish(error.message);}
  });
 }
 function settleControlledSnapshotWake(scope,serial,bridgeMode,cause){
  if(!scope||controlledSnapshotRequest!==scope)return;
  controlledSnapshotRequest=null;
  if(serial===null){controlledSnapshotWakeWork.noChange++;return;}
  if(cause===scope)controlledSnapshotWakeWork.flushed++;
  else controlledSnapshotWakeWork.normalPump++;
  const rows=controlledSnapshotWakeWork.deliveries;
  if(rows.length===16)rows.shift();
  rows.push({connection:scope.connection,generation:scope.generation,areaId:scope.areaId,controlledId:scope.id,
   assignmentUsec:scope.usec,serial,bridgeMode,cause:cause===scope?'control-wake':'ordinary-pump'});
 }
 function publishRawWorldSnapshot(controlWake=null){
  if(!catalogReady)return;const area=session.world.registry.get(session.world.areaId)?.state;if(!area?.tiles)return;
  if(rawPending)return;
  const controlDelivery=controlledSnapshotReady(controlledSnapshotRequest)?controlledSnapshotRequest:null;
  if(inventoryReopen&&!currentInventoryReopen(inventoryReopen))clearInventoryReopen();
  if(interruptedInventoryReopen&&!currentInventoryReopen(interruptedInventoryReopen))interruptedInventoryReopen=null;
  const sampledReopen=inventoryReopen&&session.primaryInventoryReopenReady(inventoryReopen.scope)?inventoryReopen:null;
  const serial=++rawSerial,generation=session.areaGeneration,data={area,controlledId:session.world.localObjectId,actorNameHistory:session.world.nativeActorNameHistory(),entry:session.world.entry,time:session.world.time,module:session.world.module,inventory:{inventories:[...session.world.inventories],containers:[...session.world.containers],store:session.world.store,windows:session.world.inventoryWindows.snapshot()},ui:{...playerRosterHeader(session.world),guiPanelAccess:guiPanelHeaderForHost(session.world,generation),scriptTargeting:session.world.scriptTargeting,scriptTargetingData:session.world.scriptTargetingData,party:session.world.party,quickbar:session.world.quickbar,journal:{entries:[...session.world.journal.entries],worldEntries:[...session.world.journal.worldEntries],loaded:session.world.journal.loaded},barter:session.world.barter,mapPins:[...session.world.mapPins]}};
  // Publish the opening together with its actual repository rows. A command
  // acknowledgement can overtake a world snapshot or arrive after six pages.
  data.inventory.combinedInventoryRequest=session.combinedInventoryRequest??-1;
  data.ui.partyInviteNotice=alloyRenderer?session.world.activePartyInvitation:session.world.partyInviteNotice;
  data.ui.playerAttitudes=[...session.world.playerAttitudes];
  data.ui.partyListRevision=session.world.partyListRevision;
  data.ui.spellTargetingOverrides=Object.fromEntries(session.world.spellTargetingOverrides);
  const world=session.world;
  if(report.rawWorldMotionReceipts)rawWorldMotion.bind(lobby.connection,generation,world.areaId);
  const source={
   objects:world.registry.objects,
   changed:world.takeRawWorldObjectChanges(),
   project:object=>{
    const row=world.entityDisclosures.transportRow(object,{...rawCombat.object(object),nativeActorNameState:world.nativeActorNameTransport(object),nativeClockOwner:world.nativeClockOwnerTransport(object)});
    if(alloyRenderer&&row.replicated&&Object.hasOwn(row.replicated,'uniforms')){
     const {uniforms,...replicated}=row.replicated;
     replicated.materialShaderParams=materialShaderParamBytes(uniforms);
     row.replicated=replicated;
    }
    return row;
   },
   acceptedMotion:report.rawWorldMotionReceipts?(row,encoded,previous)=>rawWorldMotion.annotate(row,encoded,previous,lobby.connection,generation,world.areaId):null
  };
  const clock=hostDelayEnabled?rawBridgeClock:null;
  const changed=worldDeltas.plan({serial,generation,data,source,connection:lobby.connection,reuseArea:report.rawWorldAreaReuse,clock,reuseFullObjectJson:true});
  const work=worldDeltas.lastPlan;
  if(work.sparse)rawWorldBridgeWork.sparsePlans++;else rawWorldBridgeWork.censusPlans++;
  rawWorldBridgeWork.scannedRows+=work.scannedRows;
  rawWorldBridgeWork.reconciledRows+=work.reconciledRows;
  rawWorldBridgeWork.projectedRows+=work.projectedRows;
  rawWorldBridgeWork.encodedRows+=work.encodedRows;
  if(work.timing){
   rawWorldBridgeTiming.profiledPlans++;
   rawWorldBridgeTiming.projectMs+=work.timing.projectMs;
   rawWorldBridgeTiming.encodeRowsMs+=work.timing.encodeRowsMs;
   rawWorldBridgeTiming.motionCompareMs+=work.timing.motionCompareMs;
   rawWorldBridgeTiming.encodeHeaderMs+=work.timing.encodeHeaderMs;
  }
  rawWorldBridgeWork.upserts+=work.upserts;
  rawWorldBridgeWork.removed+=work.removed;
  if(!changed){settleControlledSnapshotWake(controlDelivery,null,null,controlWake);finishInventoryReopen(sampledReopen);return;}
  report.rawWorldUpdates??={full:0,delta:0,objects:0,removed:0};report.rawWorldUpdates[changed.bridgeMode]++;report.rawWorldUpdates.objects+=changed.objects.length;report.rawWorldUpdates.removed+=changed.removedObjectIds.length;
  if(changed.bridgeReuseArea)report.rawWorldUpdates.areasReused=(report.rawWorldUpdates.areasReused??0)+1;
  const arrival=entryPlayerArrivalSessions.get(session);
  const controlledBridge=arrival?.bridgeCandidate(session,changed.objects,serial);
  let frames=rawWorldFrames({serial,generation,data:changed,connection:lobby.connection});
  if(clock)frames=profileRawWorldFrames(frames);
  if(worldRadialCapture&&!worldRadialCapture.work){frames=[...frames];void worldRadialCapture.captureFrames(frames).catch(()=>finish('Owned first native snapshot capture failed'));}
  if(creationApplyDiagnostic&&!creationApplyDiagnostic.snapshot){frames=[...frames];creationApplyDiagnostic.rawFrames(frames,{connection:lobby.connection,generation,serial,areaId:session.world.areaId});observeCreationCpu();}
  if(directHandoffCheck)directRawWire={rawFrameConnection:lobby.connection,rawFrameGeneration:generation,rawFrameSerial:serial,rawFrameHeaderCount:0,rawFrameChunkCount:0,rawFrameEndCount:0,rawFrameTotalBytes:0,rawFrameNewlinePresent:true};
  for(const frame of frames){
   const writeStart=clock?clock():0;
   socket.write(frame);
   if(clock)rawWorldBridgeTiming.socketEnqueueMs+=clock()-writeStart;
   if(directHandoffCheck){const kind=/^\{"kind":"raw-world-(begin|chunk|end)"/.exec(frame.slice(0,48))?.[1];if(kind==='begin')directRawWire.rawFrameHeaderCount++;else if(kind==='chunk')directRawWire.rawFrameChunkCount++;else if(kind==='end')directRawWire.rawFrameEndCount++;directRawWire.rawFrameTotalBytes+=Buffer.byteLength(frame);directRawWire.rawFrameNewlinePresent=directRawWire.rawFrameNewlinePresent&&frame.endsWith('\n');}if(loadingRecording)loadingRecording.frame(JSON.parse(frame),frame);}
  arrival?.bridgeEnqueued(controlledBridge);
  rawPending={serial,generation,inventoryReopen:sampledReopen};snapshotGeneration=generation;
  settleControlledSnapshotWake(controlDelivery,serial,changed.bridgeMode,controlWake);
  if(actionQuickbarCheck&&quickbarInventoryRevision>0){rawPending.inventoryRevision=quickbarInventoryRevision;report.quickbarInventoryTimings??=[];if(report.quickbarInventoryTimings.length<128)report.quickbarInventoryTimings.push({phase:'raw-world-send',at:Date.now(),serial,revision:quickbarInventoryRevision,rows:[...session.world.inventories].filter(([channel])=>['r','i'].includes(channel)).map(([channel,view])=>({channel,ids:view.entries.map(row=>row.id)}))});}
 }
 timer=setInterval(()=>{
  try{if(ending||!authenticated)return;
   directHandoffHarness?.tick();
   if(creationApplyDiagnostic?.shouldStack()){takeCreationStack();return;}
   if(localCheck&&localCycleEnding&&!session&&!lobby.busy&&!lobby.joinWork&&!localJoinPending&&(report.localCycles?.length??0)<localCycles&&Date.now()-localDisconnectedAt>2000){
    localJoinPending=true;void lobby.join({connection:lobby.connection,details:{host:'127.0.0.1',port:localPort,name:'GodotNativeLocalTest',credentials:{password:''}}}).catch(error=>finish(error.message)).finally(()=>{localJoinPending=false;});return;
   }
   if(!session||session.closed)return;
   if(scriptFloatingOwned&&session.phase==='character-rejected'){void finish('Original local server rejected the unchanged installed Wizard');return;}
   if(actionCheck&&session.phase==='character-rejected'){void finish('Original local server rejected the owned test character');return;}
   if(creationCheck&&session.phase==='character-rejected'){void finish('Original local server rejected the native first-level character: '+String(lobby.snapshot().error??''));return;}
   if(localWalkOrigin&&localWalkGeneration===session.areaGeneration){const p=session.world.registry.get(session.world.localObjectId)?.replicated?.position;if(p)authoritativeDistance=Math.max(authoritativeDistance,Math.hypot(...p.map((value,index)=>value-localWalkOrigin[index])));}
   if(localCheck&&!directHandoffCheck&&!localPlaying&&!localWork&&lobby.snapshot().canSelect&&(!creationCheck||catalogReady)&&(headlessPlayersCheck||creationCheck||report.nativeChooserReady?.success&&report.nativeChooserReady.connection===lobby.connection)&&(!actionLobbyPagesCheck||report.lobbyPages?.success)&&(!actionLocalDeleteCheck||report.localDelete?.success)){
    localPlaying=true;
    if(creationCheck)send({kind:'probe-native-creation'});
    else localWork=(async()=>{
     const connection=lobby.connection,key=checkedCharacterKey;if(lobby.selected!==key||!lobby.preview?.sha256)await lobby.choose({connection,key});
     if(actionCheck&&!headlessPlayersCheck){
      const sha256=lobby.preview?.sha256,scope={connection,key,sha256},deadline=Date.now()+45000;
      const ready=()=>report.characterPreviewProof?.success&&lobby.connection===connection&&lobby.selected===key&&lobby.preview?.sha256===sha256&&previewProofMatches(report.characterPreviewProof,scope,report.characterPreviewExpected);
      while(!ending&&!ready()&&Date.now()<deadline)await new Promise(resolve=>setTimeout(resolve,25));
      if(ending)return;if(!ready())throw Error('Current native character preview did not become ready');
     }
     await lobby.play({connection,key});
    })().catch(error=>finish(error.message));
   }
   nativeClockBridge.flush(session,lobby.connection);
   if(session.resourceResult?.ready&&setupSession!==session){send({kind:'setup',interactive:directHandoffCheck||!localCheck||recordLoading||scriptFloatingVisual,install,moduleName:session.serverInfo?.moduleName??'Multiplayer',serverLabel:`${lobby.endpoint.host}:${lobby.endpoint.port}`,resourceSources:sourceDescriptor(session),nuiObserverVersion});setupSession=session;}
   publishRawWorldSnapshot();
  }catch(error){send({kind:'failure',reason:error.message});void finish(error.message);}
 },200);
 console.log('DIRECT NATIVE GODOT · protocol-only host · no automatic server connection');
 report.bootStage='native-launched';clearInterval(startupStatus);
 // The isolated profile trial also exercises the local settings editor,
 // two overlay lifetimes and browser-store rejection and recovery. Keep
 // each step's existing timeout and the ordinary menu watchdog intact.
 if(menuCheck){const deadline=setTimeout(()=>void finish('Native menu check timed out'),loginTrial||movieTrial?60000:20000);deadline.unref();}
 if(localCheck){const deadline=setTimeout(()=>void finish('Native localhost check timed out'),(directHandoffCheck||actionCheck||creationCheck||levelSourceCheck||scriptFloatingOwned?360000:120000)*localCycles);deadline.unref();}
})().catch(error=>void finish(error.message));
