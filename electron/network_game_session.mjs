import {nativeLevelUpDraftContext} from '../src/network_level_up_context.js';
import {networkConnectionFailure,networkConnectionFailureText} from '../src/network_connection_failure.js';
import {EventEmitter} from 'node:events';
import {NetworkPortalTransfer} from './network_portal_transfer.mjs';
import {decodeServerGameMessage,serverStatusRequest,moduleReadyRequest,clientAreaReadyRequest,ShortGameMessageHeaderAssertion} from '../src/network_game_messages.js';
import {resolveServerResources} from '../src/network_resources.js';
import {characterBlobRequest,characterExportRequest} from '../src/network_character.js';
import {serverCharacterListRequest,serverCharacterPreviewRequest,serverCharacterPlayRequest,lobbyPlayerListRequest,ServerCharacterListClassCountAssertion} from '../src/network_character_selection.js';
import {serverCharacterPreviewSummary} from '../src/network_character_preview.js';
import {loadNetworkObjectRules} from '../src/network_object_rules.js';
import {CreatureBodyPartCountAssertion} from '../src/network_object_updates.js';
import {NetworkWorld} from '../src/network_world.js';
import {currentPlayerObject} from '../src/network_player_roster.js';
import {barterRequest} from '../src/network_barter.js';
import {parseGff} from '../src/gff.js';
import {isNetworkBytes} from '../src/network_bytes.js';
import {RESOURCE_TYPE} from '../src/resource_archive.js';
import {availableCreationPortraits} from '../src/creation_portraits.js';
import {isNativeAudioResourceRef} from '../src/native_audio.js';
import {networkDoorClickState} from '../src/network_door.js';
import {chatSwearFilterDeviceProperty,deviceEchoResponse,loginWaypointResponse,uiScaleDeviceProperty} from '../src/network_runtime_messages.js';
import {chatRequest} from '../src/network_chat_input.js';
import {quickbarAssignmentRequest} from '../src/network_quickbar.js';
import {bindNetworkItem} from '../src/network_item_binding.js';
import {isDeepStrictEqual} from 'node:util';
import {emptyQuickbarButton} from '../src/quickbar.js';
import {OBJECT_INVALID} from '../src/game_object_array.js';
import {CLIENT_PERMISSION_SOURCE,DM_PERMISSION_SOURCE} from '../src/network_dm_permission.js';
import {dmInstantKillRequest, dmJumpToPointRequest} from '../src/network_dm_command.js';
import {isNetworkObjectDebugMinor, NetworkDmObjectDebug} from '../src/network_dm_debug_info.js';
import {dmChooserAreaIdsRequest,projectDmChooserAreas} from '../src/network_dm_chooser.js';
import {playerDmLoginRequest,playerDmLogoutRequest} from '../src/network_player_dm.js';
import {spellCastRequest,spellLikeCastRequest,spellPreparationRequest,spellPreparationClearRequest} from '../src/network_spell_input.js';
import {itemUseRequest} from '../src/network_item_input.js';
import {containerRequest,selectContainerPage} from '../src/network_container.js';
import {storeRequest} from '../src/network_store.js';
import {restRequest,pauseToggleRequest,quickSaveRequest,debugInfoRequest,characterSheetRequest,journalWindowRequest,playerAttitudeRequest,effectIconGuiRequest,chatFocusGuiRequest,chatReplyGuiRequest,quickChatMenuGuiRequest,skillDescriptionGuiRequest,featDescriptionGuiRequest} from '../src/network_hud_input.js';
import {NativeJournalEvents} from '../src/network_journal_events.js';
import {nativeRecordTarget,nativeRecordFeatPresent} from '../src/network_record_target.js';
import {guiPanelAttemptRequest} from '../src/network_gui_panel_access.js';
import {guiContextSource,guiContextPosition,guiContextOpenRequest} from '../src/network_gui_context_input.js';
import {featUseRequest,modeChangeRequest,possessFamiliarRequest} from '../src/network_feat_input.js';
import {associateCommandRequest,quickChatRequest,networkAssociateShortcut} from '../src/network_associate_input.js';
import {emoteAnimationRequest} from '../src/network_emote_input.js';
import {cancelPolymorphRequest} from '../src/network_polymorph_input.js';
import {levelUpBeginRequest,levelUpRequest,networkLevelUpSnapshot} from '../src/network_level_up.js';
import {levelUpCancelGuiRequest} from '../src/network_level_up_gui.js';
import {nuiInputRequest} from '../src/network_nui.js';
import {mapPinClickRequest,mapNoteRequest} from '../src/network_map_input.js';
import {partyRequest,playerListGuiRequest} from '../src/network_party_input.js';
import {scriptTargetSelectionRequest,scriptTargetAllowed} from '../src/network_script_targeting.js';
import {satisfiesNativeBuild} from '../src/network_build.js';
import {driveControlRequest,validateDriveControlRequest,abortDriveRequest,driveOrientationRequest} from '../src/network_player_requests.js';
import {examineRequest,cancelActionRequest} from '../src/network_player_requests.js';
import {walkToWaypointRequest,groupWaypointRequest,doorActionRequest,talkToRequest,useObjectRequest,attackRequest,dialogReplyRequest,inventoryWindowRequest,inventoryPanelRequest,goldTransferRequest,equipItemRequest,unequipItemRequest,pickupItemRequest,dropItemRequest,moveItemRequest,toggleItemEquipmentRequest,splitItemRequest,mergeItemRequest,learnScrollRequest} from '../src/network_player_requests.js';

// Application admission/presentation owner, distinct from the reliable peer.
// Area-ready is acknowledged by the renderer after loading, never by a timer.
// This owner does not instantiate ModuleSession, scripts, AI or local rules.
const clientFailureText=value=>typeof value==='string'?value.replace(/\b[A-Z0-9]{5}(?:-[A-Z0-9]{5}){6}\b/gi,'[protected key]').replace(/[\x00-\x1f\x7f]/g,' ').slice(0,384):'';
// Stock client 0x1407b6481 and 0x1406f3942: the replicated walk-only flag takes precedence over click gait.
const waypointRuns=(actor,run)=>(run===true||run===1)&&(actor.playerState?.playerFlags&0x80)?false:run;
const BACKPACK_PAGE_DISCLOSURE_MS=750;
export class NetworkGameSession extends EventEmitter {
 #debugAssertObserver = null;
 #peerAdmitted = false;
 #dmCreatorPalettes = null;
 #dmChooserAreas = null;
 #dmObjectDebug = null;
 #ordinaryConnection = false;
 #itemExamines = new Map();

 constructor({peer,identity,build,resources,language,openModule,onDiagnostic=()=>{},decodeMessage=decodeServerGameMessage,loadRules=loadNetworkObjectRules,loginWaypoint='',persistCharacter=null,characterExportTimeoutMs=15000,serverInfo=null,localVaultAllowed=true,preparePortal=null,portalTimeoutMs=15000,gameObjectCacheBits,stockMovementSequence=false}){
  super();loginWaypointResponse(loginWaypoint);this.loginWaypoint=loginWaypoint;this.deviceEchoReplies=0;this.loginWaypointRequests=0;this.tlkOverrideMessages=0;Object.assign(this,{peer,identity,build,resources,language,openModule,onDiagnostic,decodeMessage,loadRules});
  this.devicePropertyDelivery=Promise.resolve();
  this.uiScaleDevice={encode:uiScaleDeviceProperty};
  this.chatSwearFilterDevice={encode:chatSwearFilterDeviceProperty};
  this.world=new NetworkWorld({onDiagnostic:d=>this.diagnose(d),onDebugAssert:site=>this.#publishDebugAssert(site),gameObjectCacheBits});this.delivery=Promise.resolve();this.phase='new';this.closed=false;this.areaGeneration=0;this.objectRules={};this.movementSequences=new Map();this.stockMovementSequence=stockMovementSequence===true;this.persistCharacter=persistCharacter;this.characterExportTimeoutMs=characterExportTimeoutMs;
  resources.setProgress?.(progress=>{if(!this.closed){this.resourceProgress=progress;this.publish();}});
  this.serverInfo=serverInfo;this.localVaultAllowed=localVaultAllowed;this.serverCharacters=[];this.characterListGeneration=0;
  this.portalTransfer=new NetworkPortalTransfer(this,{prepare:preparePortal,timeout:portalTimeoutMs});
  peer.on('message',bytes=>{
   const receivedAt=Date.now(),entryIngress=this.nativeEntryArrivalIngress?.(bytes)??null;
   this.delivery=this.delivery.then(()=>this.receive(bytes,receivedAt,entryIngress)).catch(error=>{
    if(!this.closed){
     const reason=clientFailureText(error?.message)||'Native game-message processing failed';
     this.clientFailure??={code:'network.game-session-failed',reason:'The client could not process a server update.',cause:{code:this.lastImportFailure?.reason===reason?this.lastImportFailure.code:'network.message-processing-failed',reason},phase:this.phase,areaGeneration:this.areaGeneration};
     this.diagnose({code:'network.game-session-failed',reason:'Native game-message delivery failed',clientFailure:structuredClone(this.clientFailure)});void this.disconnect();
    }
   });
  });
  peer.on('closed',event=>{if(event?.reason)this.disconnectReason={...event.reason};if(event?.failed&&this.portalTransfer.pending){this.portalTransfer.fail('The old connection failed during its portal handoff');return;}if(event?.failed&&!this.closed&&!this.disconnectReason)this.clientFailure??={code:'network.peer-failed',reason:'The game connection was lost.',cause:{code:'network.peer-failed',reason:'Native network peer failed'},phase:this.phase,areaGeneration:this.areaGeneration};if(!this.portalTransfer.peerClosed())this.finish();});
 }
 diagnose(d){if(d.code==='network.object-import-failed')this.lastImportFailure={code:d.code,reason:clientFailureText(d.reason)};this.onDiagnostic(d);this.emit('diagnostic',d);}
 setDebugAssertObserver(observer){
  if(observer!==null&&typeof observer!=='function')throw new TypeError('Invalid Debug Assert observer');
  this.#debugAssertObserver=this.closed?null:observer;
  this.peer.setDebugAssertObserver?.(this.#debugAssertObserver?site=>this.#publishDebugAssert(site):null);
 }
 #publishDebugAssert(site){
  try{this.#debugAssertObserver?.(site);}catch{/* Logging cannot affect message rejection. */}
 }
 state(){return{phase:this.phase,closed:this.closed,...(this.disconnectReason?{disconnectReason:{...this.disconnectReason}}:{}),...(this.clientFailure?{clientFailure:structuredClone(this.clientFailure)}:{}),resourceProgress:this.resourceProgress??null,resourcesReady:Boolean(this.resourceResult?.ready&&this.resolver),characterUploaded:Boolean(this.characterUploaded),characterSubmitted:Boolean(this.characterSubmitted||this.characterUploaded),characterConfirmed:Boolean(this.characterConfirmed),localVaultAllowed:this.localVaultAllowed,serverInfo:this.serverInfo,areaGeneration:this.areaGeneration,areaReady:Boolean(this.areaReadySent),deviceEchoReplies:this.deviceEchoReplies,loginWaypointRequests:this.loginWaypointRequests,tlkOverrideMessages:this.tlkOverrideMessages,world:this.world.snapshot()};}
 publish(){if(!this.closed)this.emit('state',this.state());}
 async connect(options){
  if(this.phase!=='new'||this.closed)throw new Error('Native game session has already started');
  // NetworkPeer.connect forwards metadata to NetworkLogin. A top-level
  // connectionType is not an effective handshake input and must not set role.
  this.#ordinaryConnection=options?.metadata?.connectionType===16;
  if(this.#ordinaryConnection)this.world.beginClientConnection(16);
  this.phase='connecting';this.publish();
  try{const remote=await this.peer.connect(this.identity,options);if(this.closed)throw new Error('Native game session is closed');this.serverBuild=remote.build;this.#peerAdmitted=true;this.phase='resources';this.publish();await this.peer.sendGameMessage(serverStatusRequest());await this.#flushDeviceProperty(this.uiScaleDevice);await this.#flushDeviceProperty(this.chatSwearFilterDevice);return remote;}
  catch(error){const failure=this.peer.connectionFailure??networkConnectionFailure(error,'session-connect');if(!this.peer.disconnecting)this.diagnose({code:'network.session-connect-failed',reason:'Native session connection failed',failure});await this.disconnect();throw new Error(networkConnectionFailureText(failure),{cause:error});}
 }
 async selectCharacter(bytes,{createOnServer=false}={}){
  if(this.closed||this.characterUploaded||this.characterSubmitted)throw new Error('Native character selection is unavailable');
  if(typeof createOnServer!=='boolean'||(!createOnServer&&this.localVaultAllowed!==true))throw new Error('This server requires server-vault character selection');
  if(!isNetworkBytes(bytes)||bytes.length===0||bytes.length>948*65535-16)throw new Error('Invalid native character selection');
  parseGff(bytes,'BIC ');const owned=Uint8Array.from(bytes);this.character?.fill(0);this.character=owned;this.characterUploadSubtype=createOnServer?19:1;
  if(this.lobbyPlayersOpen)await this.lobbyPlayers(false);
  await this.uploadCharacter();
 }
 setUiScalePercent(value){
  if(!Number.isInteger(value)||value<0||value>1600)return Promise.resolve(false);
  return this.#queueDeviceProperty(this.uiScaleDevice,value);
 }
 setChatSwearFilterDeviceProperty(enabled){
  if(typeof enabled!=='boolean')return Promise.resolve(false);
  return this.#queueDeviceProperty(this.chatSwearFilterDevice,enabled);
 }
 #queueDeviceProperty(property,value){
  if(this.closed)return Promise.resolve(false);
  property.value=value;
  if(this.phase==='new'||this.phase==='connecting')return Promise.resolve(true);
  return this.#flushDeviceProperty(property);
 }
 #flushDeviceProperty(property){
  // As in the original connected-frame update, only dirty values go to the
  // current peer. Snapshot the value actually sent before recording success.
  if(property.value===undefined)return Promise.resolve(false);
  const delivery=this.devicePropertyDelivery.catch(()=>{}).then(async()=>{
   const value=property.value;
   if(this.closed||value===property.sent)return false;
   await this.peer.sendGameMessage(property.encode(value));
   if(this.closed)return false;
   property.sent=value;
   return true;
  });
  this.devicePropertyDelivery=delivery;
  return delivery;
 }
 acceptPortalCharacter(character){
  if(this.closed||this.phase!=='new')throw Error('Portal destination session is stale');
  if(character.data){parseGff(character.data,'BIC ');this.character=Uint8Array.from(character.data);this.characterUploadSubtype=1;}
  else{serverCharacterPlayRequest(character);this.portalCharacter={source:character.source,resref:character.resref};}
 }
 async uploadCharacter(){
  if(this.closed||!this.resourceResult?.ready||!this.resolver||!this.character||this.characterUploaded)return;
  // Set before awaiting: duplicate native requests must not upload twice.
  const bytes=this.character;this.character=null;this.characterUploaded=this.characterSubmitted=true;
  try{await this.peer.sendGameMessage(characterBlobRequest(bytes,{subtype:this.characterUploadSubtype??1}));if(!this.closed){this.phase='character';this.publish();}}finally{bytes.fill(0);}
 }
 async requestServerCharacters(){
  if(this.closed||!this.resolver||this.characterSubmitted||this.characterUploaded)throw new Error('Server character selection is unavailable');
  if(this.serverCharacterListPending)return{pending:true};this.serverCharacterListPending=true;this.selectedServerCharacter=null;
  this.emit('message',{message:{kind:'server-character-loading'},areaGeneration:this.areaGeneration});await this.peer.sendGameMessage(serverCharacterListRequest());return{requested:true};
 }
 async lobbyPlayers(open){
  if(this.closed||!this.resolver||typeof open!=='boolean'||this.characterSubmitted)throw new Error('Character lobby is unavailable');if(Boolean(this.lobbyPlayersOpen)===open)return;
  const previous=Boolean(this.lobbyPlayersOpen),serial=(this.lobbyPlayersSerial??0)+1;this.lobbyPlayersSerial=serial;this.lobbyPlayersOpen=open;
  try{await this.peer.sendGameMessage(lobbyPlayerListRequest(open));return{requested:open};}
  catch(error){if(this.lobbyPlayersSerial===serial)this.lobbyPlayersOpen=previous;throw error;}
 }
 async previewLocalCharacter(bytes){
  if(this.localVaultAllowed!==true||this.closed||!this.resolver||this.characterSubmitted)throw new Error('Local character selection is unavailable');if(!isNetworkBytes(bytes)||!bytes.length||bytes.length>948*65535-16)throw new Error('Invalid native character preview');const resolver=this.resolver;
  if(this.characterPreviewEncoder){const value=await this.characterPreviewEncoder(bytes);if(this.closed||this.resolver!==resolver)throw new Error('Local character preview is stale');return value;}
  this.previewRules??=import('../src/character.js').then(m=>m.loadCharacterRules(resolver));const rules=await this.previewRules;if(this.closed||this.resolver!==resolver)throw new Error('Local character preview is stale');return serverCharacterPreviewSummary(bytes,rules);
 }
 serverCharacter(request){
  if(this.closed||!['character-selection','character-rejected'].includes(this.phase)||this.serverCharacterListPending||this.characterSubmitted||this.characterUploaded||request.generation!==this.characterListGeneration)throw new Error('Server character selection is stale');
  const entry=this.serverCharacters.find(row=>row.source===request.source&&row.resref===request.resref);if(!entry)throw new Error('Server character is not in the current server list');return entry;
 }
 async previewServerCharacter(request){
  const entry=this.serverCharacter(request);this.selectedServerCharacter=entry;await this.peer.sendGameMessage(serverCharacterPreviewRequest(entry));return{selected:true};
 }
 async playServerCharacter(request){
  const entry=this.serverCharacter(request);if(this.lobbyPlayersOpen)await this.lobbyPlayers(false);this.serverCharacter(request);this.characterSubmitted=true;this.selectedServerCharacter=entry;this.phase='character';this.publish();await this.peer.sendGameMessage(serverCharacterPlayRequest(entry));return{submitted:true};
 }
 async receive(bytes,receivedAt=Date.now(),entryIngress=null){
  if(this.closed)return;
  // Keep the CX consent token, armed keys and policy on the ordered native
  // path. Only a synchronous claim consumes the original server frame.
  if(this.characterConfirmed&&this.phase!=='transferring'&&bytes?.[0]===80&&bytes[1]===54&&
     (bytes[2]===66||bytes[2]===68||bytes[2]===71)&&isNetworkBytes(bytes)){
   try{if(this.nativeCxDevice?.(bytes)===true)return;}
   catch{throw new Error('Native CX device delivery failed');}
  }
  if(bytes?.[0]===80&&bytes[1]===31&&[6,7].includes(bytes[2])&&!this.#hasAdmittedDmRole())return;
  if (bytes?.[0] === 80 && bytes[1] === 33 && isNetworkObjectDebugMinor(bytes[2]) && !this.#dmObjectDebug) return;
  let message;
  try{message=this.decodeMessage(bytes,{clientBuild:this.build.build,serverBuild:this.serverBuild,objectRules:{...this.objectRules,objectState:id=>this.world.registry.get(id)?.replicated},...(this.preserveNuiInboundNumbers?.()===true?{preserveNuiInboundNumbers:true}:{}),...(this.#debugAssertObserver?{onDebugAssert:site=>this.#publishDebugAssert(site)}:{})});}
  catch(error){
   if(this.#debugAssertObserver){
    let site=null;
    if(error instanceof ShortGameMessageHeaderAssertion)site='server-application-header-too-short';
    else if(error instanceof CreatureBodyPartCountAssertion)site='creature-appearance-body-part-count';
    else if(error instanceof ServerCharacterListClassCountAssertion)site='server-character-list-class-count';
    if(site)this.#publishDebugAssert(site);
   }
   this.diagnose({code:'network.game-message-invalid',reason:error.message,length:bytes.length,major:bytes[1],minor:bytes[2],...(error.objectUpdate?{objectUpdate:error.objectUpdate}:{})});
   return;
  }
  if(message.kind==='dm-creator-lists'){
   if(this.#hasAdmittedDmRole())this.#dmCreatorPalettes=new Map(message.palettes.map(({name,bytes})=>[name,bytes]));
   return;
  }
  if(message.kind==='dm-chooser-areas'){
   const module=this.world.module,role=this.world.gameMasterPermission;
   if(!module||!this.#hasAdmittedDmRole())return;
   const areas=await projectDmChooserAreas(message.areas,async (ref,gender)=>{
    try{return await this.talkString(ref,gender);}catch{return null;}
   });
   const current=()=>this.world.module===module&&this.world.gameMasterPermission===role&&this.#hasAdmittedDmRole();
   if(!current())return;
   await this.peer.sendGameMessage(dmChooserAreaIdsRequest(areas));
   if(current())this.#dmChooserAreas={module,areas};
   return;
  }
  if (await this.portalTransfer.receive(message)) {
   this.#dmObjectDebug?.observe(this);
   return;
  }
  if (message.major === 33 && isNetworkObjectDebugMinor(message.minor)) {
   const admitted = this.#dmObjectDebug?.receive(this, message);
   if (admitted && this.#hasAdmittedDmRole()) this.emit('message', {message: admitted, areaGeneration: this.areaGeneration});
   return;
  }
  if(message.kind==='dm-area-debug-info'&&!this.admitsAreaDebug(message.areaId))return;
  // Direct native clients load JUI resources on their native asset workers.
  if(message.kind==='nui-create'&&message.format===0&&this.deferNuiResources)message={...message,layout:{}};
  if(message.kind==='nui-create'&&message.format===0&&!this.deferNuiResources){const resolver=this.resolver;if(!resolver)return;try{const data=await resolver.getResource(message.resref,2083);if(this.closed||this.resolver!==resolver)return;message={...message,layout:JSON.parse(new TextDecoder('utf-8',{fatal:true}).decode(data))};}catch(error){this.diagnose({code:'network.nui-resource-unavailable',reason:error.message,resref:message.resref});return;}}
  if(message.kind==='level-up-classes'||message.kind==='level-up-result'){
   const pending=this.pendingLevelUp;
   this.levelUpUncertain=false;
   if(!pending)return;
   if(pending.operation==='begin'&&message.kind==='level-up-classes'){
    pending.available=message.available;this.completeLevelUpBegin();return;
   }
   if(message.kind==='level-up-result'){clearTimeout(pending.timer);this.pendingLevelUp=null;this.levelUpDraft=null;if(pending.operation==='begin')pending.reject(Error('The server did not allow leveling up'));else pending.resolve({accepted:message.accepted});return;}
  }
  if(message.kind==='server-character-player'){if(this.lobbyPlayersOpen&&!this.characterSubmitted)this.emit('message',{message,areaGeneration:this.areaGeneration});return;}
  if(message.kind==='server-character-list'){
   if(!this.resolver||this.characterSubmitted||this.characterUploaded||!this.serverCharacterListPending){this.diagnose({code:'network.character-list-stale',reason:'Unrequested or stale server character list was ignored'});return;}
   this.serverCharacterListPending=false;this.serverCharacters=message.characters;this.characterListGeneration++;this.selectedServerCharacter=null;
   this.emit('message',{message:{...message,generation:this.characterListGeneration},areaGeneration:this.areaGeneration});this.publish();return;
  }
  if(message.kind==='server-character-preview'){
   try{const selected=this.selectedServerCharacter,type=selected?.source===17?5:selected?.source===14?4:1;if(!selected||this.closed||this.characterSubmitted||message.resref!==selected.resref||message.previewType!==type)return;
    if(this.characterPreviewEncoder){const preview=message.data.length?await this.characterPreviewEncoder(message.data):null;if(this.closed||this.characterSubmitted||this.selectedServerCharacter!==selected)return;this.emit('message',{message:{kind:'server-character-preview',resref:message.resref,source:selected.source,generation:this.characterListGeneration,preview},areaGeneration:this.areaGeneration});return;}
    let rules=null;if(message.data.length&&typeof this.resolver?.getResource==='function'){try{this.previewRules??=import('../src/character.js').then(({loadCharacterRules})=>loadCharacterRules(this.resolver));rules=await this.previewRules;}catch{if(!this.closed)this.diagnose({code:'network.character-preview-rules-unavailable',reason:'Derived character-record rules could not be loaded'});}}
    if(this.closed||this.characterSubmitted||this.selectedServerCharacter!==selected)return;const preview=message.data.length?serverCharacterPreviewSummary(message.data,rules):null;this.emit('message',{message:{kind:'server-character-preview',resref:message.resref,source:selected.source,generation:this.characterListGeneration,preview},areaGeneration:this.areaGeneration});
   }catch{this.diagnose({code:'network.character-preview-invalid',reason:'The server character preview could not be read'});}finally{message.data.fill(0);}return;
  }
  if(message.kind==='character-export'){
   try{
    if(!this.characterConfirmed||!this.persistCharacter)throw new Error('Native character vault is unavailable');
    const entry=await this.persistCharacter(message);this.savedCharacter=entry;this.exportUncertain=false;
    const pending=this.pendingCharacterExport;this.pendingCharacterExport=null;if(pending){clearTimeout(pending.timer);pending.resolve(entry);}
    if(!this.closed){this.emit('message',{message:{kind:'character-saved',entry},areaGeneration:this.areaGeneration});this.publish();}
   }catch(error){this.exportUncertain=false;const pending=this.pendingCharacterExport;this.pendingCharacterExport=null;if(pending){clearTimeout(pending.timer);pending.reject(error);}this.diagnose({code:'network.character-save-failed',reason:'The server character export could not be saved',detail:error.message});}
   finally{message.data.fill(0);}return;
  }
  if(message.kind==='device-echo-request'){await this.peer.sendGameMessage(deviceEchoResponse(message.data));if(!this.closed){this.deviceEchoReplies++;this.publish();}return;}
  if(message.kind==='login-waypoint-request'){this.loginWaypointRequests++;const response=loginWaypointResponse(this.loginWaypoint);if(response)this.loginWaypoint='';if(response)await this.peer.sendGameMessage(response);if(!this.closed)this.publish();return;}
  if(message.kind==='tlk-overrides')this.tlkOverrideMessages++;
  if(message.kind==='client-area')this.#itemExamines.clear();
  if(this.world.cxInventory&&message.kind==='examine'&&message.type==='item'&&!message.close){
   // Item replies (27/2) carry no inventory serial. Match each actor's
   // requests in wire order even if ownership changed during a sale.
   const pending=this.#itemExamines.get(message.targetId);
   if(pending){
    const index=pending.findIndex(request=>request.actorId===message.actorId);
    if(index<0)return;
    const [request]=pending.splice(index,1);
    if(!pending.length)this.#itemExamines.delete(message.targetId);
    if(this.world.localObjectId!==request.actorId)return;
    if(request.stock){
     if(this.world.merchantAdmission(message.targetId)!==request.admission)return;
     message={...message,merchantAdmission:request.admission};
    }else if((this.world.registry.get(message.targetId)?.inventoryAdmission??null)!==request.admission)return;
    if(request.actorLifetime!==undefined){
     const actor=this.world.registry.get(request.actorId);
     if(this.world.entityDisclosures.existingToken(actor)!==request.actorLifetime)return;
     message={...message,inventoryAdmission:request.admission,actorLifetime:request.actorLifetime};
    }
   }
  }
  const nativeNuiLayout=message.major===55&&(message.minor===1&&message.kind==='nui-create'&&message.format===1||
   message.minor===5&&message.kind==='nui-layout')&&this.nativeNuiLayoutRecovery?.()===true;
  // A destroy retracts its token before the synchronous message delivery.
  if(this.captureNuiDestroySerial&&message.kind==='nui-destroy')
   message={...message,nativeSerial:this.world.nui.windows.get(message.token)?.serial};
  if(nativeNuiLayout&&message.kind==='nui-create')this.world.nui.admitNativeInlineCreate(message);
  else this.world.apply(message);
  if(message.kind==='object-control'&&this.primaryInventoryPageScope?.actorId!==this.world.localObjectId)this.primaryInventoryPageScope=null;
  if(message.kind==='module-info'||message.kind==='game-master-permission'&&message.permission===0)this.#dmChooserAreas=null;
  const nuiLayoutSerial=nativeNuiLayout?this.world.nui.windows.get(message.token)?.serial??null:undefined;
  if(message.kind==='object-updates')this.completeLevelUpBegin();
  if(message.kind==='dialog-entry')this.dialog={...message,replies:null};
  if(message.kind==='dialog-replies'&&this.dialog)this.dialog.replies=message;
  if(message.kind==='dialog-close')this.dialog=null;
  if(message.kind==='server-resources'){
   // Native LoadModuleResources7cdd20 refuses to initialize the same module
   // owner twice. A new connection owns a new resource context.
   if(this.resolver){this.diagnose({code:'network.resource-repeat-ignored',reason:'Repeated module resource initialization was ignored'});return;}
   const result=await resolveServerResources(message.requirements,{...this.resources,language:this.language,onDiagnostic:d=>this.diagnose(d)});
   if(this.closed)return;
   this.resourceResult=result;
   if(result.ready){
    const module=result.resolved.find(r=>r.kind==='nwm');
    try{
     // Custom servers need not advertise a local campaign NWM. Their area
     // data arrives on the wire; client assets come from the resource stack.
     const resolver=await this.openModule(module?.resource??null,result.resolved,message.requirements);if(this.closed)return;
     const rules=await this.loadRules(resolver);if(this.closed)return;
     this.resolver=resolver;this.objectRules=rules;this.phase='character-selection';
     this.recordNWSyncStorage(false);
     if(this.portalCharacter){const selected=this.portalCharacter;this.portalCharacter=null;this.selectedServerCharacter=selected;this.characterSubmitted=true;this.phase='character';await this.peer.sendGameMessage(serverCharacterPlayRequest(selected));}
     else await this.uploadCharacter();
     if(!this.characterSubmitted&&!this.characterUploaded)await this.requestServerCharacters();
    }catch{if(!this.closed){this.resolver=null;this.objectRules={};this.phase='resources-unavailable';this.diagnose({code:'network.resource-context-failed',reason:'Server resource archives or rule tables could not be loaded'});}}
   }else this.phase='resources-unavailable';
  }
  if(this.closed)return;
  if(message.kind==='character-confirmed'&&(this.characterSubmitted||this.characterUploaded))this.characterConfirmed=true;
  if(message.kind==='character-rejected'){this.characterSubmitted=this.characterUploaded=this.characterConfirmed=false;this.phase='character-rejected';this.diagnose({code:'network.character-rejected',reason:'The server rejected the selected character',strRef:message.reason});}
  if(message.kind==='module-info'&&this.characterConfirmed&&!this.moduleReadySent){this.moduleReadySent=true;await this.peer.sendGameMessage(moduleReadyRequest());}
  if(this.closed)return;
  if(message.kind==='client-area'){this.areaGeneration++;this.areaReadySent=false;this.phase='area-loading';this.dialog=null;}
  if (this.#dmObjectDebug && ['client-area','object-control','object-updates','module-info','game-master-permission'].includes(message.kind)) {
   this.#dmObjectDebug.observe(this);
  }
  if(message.kind==='unsupported')this.diagnose({code:'network.game-message-unhandled',reason:'Native game-message handler is unavailable',major:message.major,minor:message.minor,length:message.length});
  if(message.kind==='object-updates'&&!message.complete)this.diagnose({code:'network.object-record-unhandled',...message.unhandled});
  // Parsed wire values only: no filesystem paths, authentication material or
  // original peer packets cross into a renderer through this event.
  if(message.kind.startsWith('nui-')){message.nuiTiming={receivedAt,emittedAt:Date.now()};if(message.kind==='nui-create')this.diagnose({code:'network.nui-window-received',reason:'Native NUI create decoded and published',token:message.token,format:message.format,queueAndDecodeMs:Date.now()-receivedAt});}
  const delivery={message,areaGeneration:this.areaGeneration};
  if(entryIngress||message.kind==='client-area')this.nativeEntryArrivalDelivery?.(this,message,entryIngress);
  if(nativeNuiLayout)delivery.nuiLayoutSerial=nuiLayoutSerial;
  this.emit('message',delivery);this.publish();
  // A locally attached CX host starts its announcement on the admission
  // event above. Hold ordered delivery (including module-ready) until sent.
  if(message.kind==='character-confirmed'&&this.characterConfirmed&&this.nativeCxDevice&&this.nativeCxLogin){
   const status=await this.nativeCxLogin;
   if(this.closed)return;
   if(status==='retired'){await this.disconnect();return;}
   if(status!=='sent')throw Error('Native CX login announcement failed');
  }
 }
 completeLevelUpBegin(){const pending=this.pendingLevelUp;if(pending?.operation!=='begin'||!pending.available)return;let actor,snapshot,protocolFeatures;try{actor=this.controlledActor(pending.areaId,pending.areaGeneration);if(actor.id!==pending.actorId)throw Error('Level-up creature changed');snapshot=networkLevelUpSnapshot(actor);protocolFeatures={multiclassRuleset:satisfiesNativeBuild(this.serverBuild??this.build.build,{number:8193,revision:35,postfix:0})};}catch{return;}const token=this.levelUpToken=(this.levelUpToken??0)+1;this.levelUpDraft={actorId:pending.actorId,areaId:pending.areaId,areaGeneration:pending.areaGeneration,snapshot,available:pending.available,token};clearTimeout(pending.timer);this.pendingLevelUp=null;pending.resolve({token,snapshot,available:pending.available,protocolFeatures,draftContext:nativeLevelUpDraftContext(actor)});}
 #hasAdmittedDmRole(){
  const permission=this.world.gameMasterPermission;
  // The supported connection is ordinary client mode. Stock's separate
  // authenticated DM-mode path has no supported login producer here.
  return !this.closed&&this.#peerAdmitted&&this.phase!=='transferring'&&
   permission?.source===DM_PERMISSION_SOURCE&&permission.permission===1;
 }
 getDmCreatorPalette(name){
  if(typeof name!=='string'||!this.#hasAdmittedDmRole())return null;
  return this.#dmCreatorPalettes?.get(name.toLowerCase())?.slice()??null;
 }
 getDmChooserAreas(){
  if(!this.#hasAdmittedDmRole()||!this.#dmChooserAreas||this.#dmChooserAreas.module!==this.world.module)return null;
  return structuredClone(this.#dmChooserAreas.areas);
 }
 async areaReady(generation){
  if(this.closed||this.phase!=='area-loading'||generation!==this.areaGeneration||this.areaReadySent)throw new Error('Native area presentation acknowledgement is stale');
  this.areaReadySent=true;
  const arrival=this.nativeEntryArrivalAreaReady?.(this);
  try{
   const request=clientAreaReadyRequest();
   arrival?.('submit',Number(process.hrtime.bigint()/1000n));
   await this.peer.sendGameMessage(request);
   arrival?.('accepted',Number(process.hrtime.bigint()/1000n));
   if(!this.closed&&generation===this.areaGeneration){this.phase='playing';this.publish();if(this.characterConfirmed&&!this.nwsyncPlayRecorded){this.nwsyncPlayRecorded=true;this.recordNWSyncStorage(true);}}}
  catch(error){if(!this.closed&&generation===this.areaGeneration)this.areaReadySent=false;throw error;}
 }
 recordNWSyncStorage(played){
  if(!this.resources.recordNWSyncStorage||!this.resourceResult?.resolved.some(entry=>entry.kind==='nwsync'))return;
  void this.resources.recordNWSyncStorage(this.resourceResult.resolved,this.serverInfo?.moduleName||this.serverInfo?.serverName,played);
 }
 async getResource(resref,type){
  if(this.closed||!this.resolver)throw new Error('Native session resources are unavailable');
  // Resource references are archive keys. They are never filesystem paths.
  // CResRef::InitFromCharArray190d30 copies without trimming. Live catalogs
  // contain space-padded names; archive lookup must preserve those keys too.
  if(typeof resref!=='string'||!/^[^\x00-\x1f/\\:]{1,32}$/.test(resref)||!Object.values(RESOURCE_TYPE).includes(type))throw new Error('Invalid native resource request');
  const resolver=this.resolver,result=type===RESOURCE_TYPE.WAV&&this.resources.waveResource?await this.resources.waveResource(resolver,resref):await resolver.getResource(resref,type);if(this.closed||resolver!==this.resolver)throw new Error('Native resource request is stale');return result;
 }
 async getTextureResource(resref){
  if(this.closed||!this.resolver)throw new Error('Native session resources are unavailable');
  if(typeof resref!=='string'||!/^[^\x00-\x1f/\\:]{1,32}$/.test(resref))throw new Error('Invalid native texture request');
  const resolver=this.resolver,result=await resolver.getTextureResource(resref);
  if(this.closed||resolver!==this.resolver)throw new Error('Native texture request is stale');return result;
 }
 async getAudioResource(resref,type){
  if(this.closed||!this.resolver)throw new Error('Native session resources are unavailable');
  if(!isNativeAudioResourceRef(resref)||![4,8].includes(type))throw new Error('Invalid native audio resource request');
  const resolver=this.resolver,result=await this.resources.audioResource(resolver,resref,type);
  if(this.closed||resolver!==this.resolver)throw new Error('Native audio resource request is stale');return result;
 }
 async talkString(ref,gender=0){
  if(this.closed||!this.resourceResult?.ready||!Number.isInteger(ref)||ref<0||ref>0xffffffff||![0,1].includes(gender))throw new Error('Native talk-table request is unavailable');
  if(ref!==0xffffffff&&this.world.tlkOverrides.has(ref))return{status:1,text:this.world.tlkOverrides.get(ref),sound:'',durationBits:0,gender};
  const value=await this.resources.talkString(ref,gender,this.resourceResult.resolved,d=>this.diagnose(d));if(this.closed)throw new Error('Native game session is closed');return value;
 }
 async getTalkTable(custom){
  if(this.closed||!this.resolver||typeof custom!=='boolean'||!this.resources.talkTableData)throw new Error('Native talk table is unavailable');const resolver=this.resolver,data=await this.resources.talkTableData(custom,this.resourceResult.resolved);if(this.closed||resolver!==this.resolver)throw new Error('Native talk table is stale');return data;
 }
 async creationModels(){if(this.closed||!this.resolver?.resourceNames||!this.resourceResult?.ready)throw new Error('Character creation models are unavailable');return this.resolver.resourceNames(RESOURCE_TYPE.MDL);}
  async creationPortraits(){if(this.closed||!this.resolver||!this.resourceResult?.ready)throw new Error('Character creation portraits are unavailable');return this.resolver.portraitNames?.()??[];}
 async creationPortraitAvailability(refs){
  if(this.closed||!this.resolver||!this.resourceResult?.ready)throw new Error('Character creation portrait catalog is unavailable');
  const resolver=this.resolver,result=await availableCreationPortraits(resolver,refs);
  if(this.closed||resolver!==this.resolver)throw new Error('Character creation portrait catalog is stale');return result;
 }
 async chat({areaId,areaGeneration,actorId,playerAccount,...request}){
  const actor=this.controlledActor(areaId,areaGeneration);if(actor.id!==actorId)throw new Error('Chat belongs to an old controlled creature');
  if(playerAccount!==undefined&&(request.channel!==4||typeof playerAccount!=='string'||this.world.players.get(request.playerId)?.name!==playerAccount))throw Error('That native Tell player has changed');
  await this.peer.sendGameMessage(chatRequest(request));return{sent:true};
 }
 async replyDialog({areaId,areaGeneration,actorId,ownerId,entryId,replyId,abort},{alloyRenderer=false}={}){
  const actor=this.controlledActor(areaId,areaGeneration),dialog=this.dialog,choices=dialog?.replies;
  if(!choices||choices.entryId!==entryId)throw Error('Native dialog reply is stale or unavailable');
  if(alloyRenderer){
   // CX already chose the wire operation. Only the first server list contains
   // available replies. The second is history, and an empty page closes locally.
   // The server can offer 0xffffffff itself on an End Dialog row. CX's
   // explicit abort byte distinguishes selecting it from cancellation.
   if(actorId!==actor.id||ownerId!==dialog.ownerId||ownerId===OBJECT_INVALID||
      typeof abort!=='boolean'||!choices.replies.length||
      (abort?replyId!==0xffffffff:
       !choices.replies.some((row,i)=>i<choices.firstCount&&row.id===replyId)))
    throw Error('Native dialog reply is stale or unavailable');
  }else{
   ownerId=dialog.ownerId;
   if(abort===undefined)abort=false;
   if(typeof abort!=='boolean'||(!abort&&!choices.replies.some(r=>r.id===replyId)&&!(choices.replies.length===0&&replyId===0xffffffff)))
    throw Error('Native dialog reply is stale or unavailable');
   // The original Godot route handles Escape with one secondary reply
   // by choosing the first reply (6f81e0 / panel fieldbc0).
   if(abort&&choices.secondCount===1){replyId=choices.replies[0]?.id??0xffffffff;abort=false;}
   else if(abort)replyId=0xffffffff;
  }
  await this.peer.sendGameMessage(dialogReplyRequest({ownerId,entryId,replyId,abort}));return{sent:true};
 }
 controlledActor(areaId,areaGeneration){
  const id=this.world.localObjectId,actor=this.world.registry.get(id);
  if(this.closed||this.phase!=='playing'||!this.areaReadySent||areaGeneration!==this.areaGeneration||areaId!==this.world.areaId||actor?.objectType!==5||actor.areaId!==areaId||actor.replicationRemoved)throw new Error('Native controlled creature is not ready for input');
  return actor;
 }
 async requestPlayerDmLogin({areaId,areaGeneration,actorId,password}){
  const actor=this.controlledActor(areaId,areaGeneration),permission=this.world.gameMasterPermission;
  if(!this.#peerAdmitted||!this.#ordinaryConnection||actor.id!==actorId||permission?.permission!==0||
   (permission.source!==CLIENT_PERMISSION_SOURCE&&permission.source!==DM_PERMISSION_SOURCE))throw new Error('Native DM login requires the current admitted player');
  const packet=playerDmLoginRequest(password);
  let send;
  try {
   send=this.peer.sendGameMessage(packet);
  } finally {
   // NetworkPeer takes its own packetization copy synchronously.
   packet.fill(0);
  }
  await send;
  return {sent:true};
 }
 async requestPlayerDmLogout({areaId,areaGeneration,actorId}){
  const actor=this.controlledActor(areaId,areaGeneration),permission=this.world.gameMasterPermission;
  if(!this.#peerAdmitted||actor.id!==actorId||permission?.source!==DM_PERMISSION_SOURCE||permission.permission!==1)
   throw new Error('Native DM logout requires the current admitted DM');
  await this.peer.sendGameMessage(playerDmLogoutRequest());
  return {sent:true};
 }
 async requestDmInstantKill({areaId, areaGeneration, actorId, actorLifetime, targetId, targetLifetime}) {
  const actor = this.controlledActor(areaId, areaGeneration);
  const target = this.world.registry.get(targetId);
  const disclosed = (object, lifetime) => object && Number.isSafeInteger(lifetime) && lifetime > 0 &&
   this.world.entityDisclosures.token(object) === lifetime;
  if (!this.#hasAdmittedDmRole() || actor.id !== actorId || !disclosed(actor, actorLifetime) ||
      !target || target.id !== targetId || target.areaId !== areaId ||
      !Number.isInteger(target.objectType) || target.objectType <= 4 ||
      target.destroyed || target.replicationRemoved || !disclosed(target, targetLifetime)) {
   throw new Error('Native DM action requires a current admitted DM and scene target');
  }
  await this.peer.sendGameMessage(dmInstantKillRequest({actorId, targetId}));
  return {sent:true, serverAcknowledged:false};
 }
 async requestDmJumpToPoint({areaId,areaGeneration,actorId,x,y}){
  const actor=this.controlledActor(areaId,areaGeneration);
  if(actor.id!==actorId||!this.#hasAdmittedDmRole())throw new Error('Native jump requires the current admitted DM');
  await this.peer.sendGameMessage(dmJumpToPointRequest({x,y}));
  return {sent:true,serverAcknowledged:false};
 }
 async cancelAction({areaId,areaGeneration,actorId,actionId,groupId,widgetSerial,clientKnownLifetime}){
  const actor=this.controlledActor(areaId,areaGeneration),packet=cancelActionRequest({actionId,groupId});
  if(actorId!==actor.id)throw new Error('Action cancellation belongs to an old controlled creature');
  // A queued button can outlive both its action and the actor's disclosure.
  // Commands such as Counterspell cancel a received group without a button.
  const widget=widgetSerial!==undefined||clientKnownLifetime!==undefined;
  if(widget&&(!Number.isSafeInteger(widgetSerial)||widgetSerial<0||!Number.isSafeInteger(clientKnownLifetime)||
   clientKnownLifetime<1||this.world.entityDisclosures.existingToken(actor)!==clientKnownLifetime))return{sent:false,stale:true};
  if(!actor.playerState?.actionQueue?.some(e=>e.type===actionId&&e.group===groupId&&
   (!widget||e.widgetSerial===widgetSerial)))return{sent:false,stale:true};
  await this.peer.sendGameMessage(packet);return{sent:true};
 }
 async inventoryWindow({areaId,areaGeneration,open,ownerId=this.world.localObjectId,inventoryRole='primary',windowSerial,inventoryReceipt,actorLifetime}){
  const actor=this.controlledActor(areaId,areaGeneration);
  if(typeof open!=='boolean')throw new Error('Native inventory owner is unavailable');
  if(actorLifetime!==undefined&&(!Number.isSafeInteger(actorLifetime)||actorLifetime<=0||
     this.world.entityDisclosures.existingToken(actor)!==actorLifetime))
   throw Error('Inventory window belongs to a retired controlled creature');
  let token=null,rejected=null;
  if(inventoryRole==='alternate')token=this.world.inventoryWindows.requireAlternate(this.world,actor,ownerId,windowSerial,inventoryReceipt);
  else if(inventoryRole==='rejected'){
   rejected=this.world.inventoryWindows.rejected;
   if(open||!rejected||rejected.ownerId!==ownerId||rejected.receiptSerial!==inventoryReceipt||rejected.actorId!==actor.id||rejected.areaId!==this.world.areaId)throw Error('Native inventory rejection reply is retired');
  }else if(inventoryRole!=='primary'||ownerId!==actor.id)throw new Error('Native inventory owner is unavailable');
  await this.peer.sendGameMessage(inventoryWindowRequest({ownerId,open}));
  const current=this.controlledActor(areaId,areaGeneration);
  if(current.id!==actor.id||(actorLifetime!==undefined&&this.world.entityDisclosures.existingToken(current)!==actorLifetime))
   throw Error('Native inventory controlled actor changed');
  if(token){this.world.inventoryWindows.requireAlternate(this.world,current,ownerId,token.serial,token.receiptSerial);if(!open)this.world.inventoryWindows.closeAlternate(this.world,current,token);}
  if(rejected){if(this.world.inventoryWindows.rejected!==rejected)throw Error('Native inventory rejection reply changed');this.world.inventoryWindows.rejected=null;}
  if(inventoryRole==='primary')this.primaryInventoryOpen=open;
  return{sent:true};
 }
 async openInventoryView(options){
  const {inventoryRole='primary',allBackpackPages=false}=options;
  // Search can keep rows between tab selections, never between openings.
  if(inventoryRole==='primary'&&!allBackpackPages){
   // Opening loot can disclose R rows before the window send resolves. Use
   // the same clear-before-open ordering as a retained backpack, even when
   // the GUI has no previous page to retain. Keep C and equipment intact.
   const refresh=this.preparePrimaryInventoryReopen(options);
   await this.sendPrimaryInventoryReopen(refresh);
   return {sent:true};
  }
  let openingBackpack=false;
  if(inventoryRole==='primary'&&allBackpackPages){
   // Only a new opening resets membership. While scanning six pages the
   // player can still see and act on rows received earlier in this opening.
   const {areaId,areaGeneration,actorId}=this.preparePrimaryInventoryReopen(options);
   const last=this.primaryInventoryPageScope;
   openingBackpack=!this.primaryInventoryOpen||last?.actorId!==actorId||last.areaId!==areaId||last.areaGeneration!==areaGeneration;
   if(openingBackpack)this.world.clearRepositoryView();
   this.combinedInventoryRequest=options.requestId;
  }
  await this.inventoryWindow({...options,open:true});
  return this.inventoryPanel({...options,openingBackpack});
 }
 async inventoryPanel({areaId,areaGeneration,panel,ownerId=this.world.localObjectId,inventoryRole='primary',windowSerial,inventoryReceipt,allBackpackPages=false,combinedPageOnly=false,openingBackpack=false,repositoryReopen=null,retainBackpackRows=false,backpackSearchRestorePage,scanSignal}){
  if(combinedPageOnly){
   if(!allBackpackPages||inventoryRole!=='primary'||repositoryReopen||backpackSearchRestorePage!==undefined||
      !Number.isInteger(panel)||panel<0||panel>=6)throw Error('Invalid combined backpack page');
   return this.refreshRetainedPage({areaId,areaGeneration,ownerId,panel,scanSignal,openingBackpack});
  }
  const actor=this.controlledActor(areaId,areaGeneration),alternate=inventoryRole==='alternate';
  const token=alternate?this.world.inventoryWindows.requireAlternate(this.world,actor,ownerId,windowSerial,inventoryReceipt):null;
  if(!alternate&&(inventoryRole!=='primary'||ownerId!==actor.id))throw Error('Native inventory panel owner is unavailable');
  if(allBackpackPages&&alternate)throw new Error('Combined backpack requires the primary inventory');
  // InventoryService.AskBag owns resends and the away/back sequence.
  // Forward each selection once, even if the next selection is queued.
  const cxSelect=this.world.cxInventory&&retainBackpackRows&&!allBackpackPages&&!repositoryReopen&&backpackSearchRestorePage===undefined;
  if(retainBackpackRows&&alternate&&!cxSelect)throw new Error('Retained backpack pages require the primary inventory');
  // The search feature keeps off-screen rows in the same repository.
  // A returning tab must renew its own rows without discarding its peers.
  if(!cxSelect&&retainBackpackRows&&scanSignal?.aborted)return {sent:false,superseded:true};
  const renewTab=!cxSelect&&retainBackpackRows&&!allBackpackPages&&!repositoryReopen&&this.primaryInventoryOpen&&
   (this.world.inventories.get('R')?.entries??[]).some(row=>Number.isInteger(row.y)&&Math.floor(row.y/6)===panel);
  if(backpackSearchRestorePage!==undefined){
   if(!retainBackpackRows||allBackpackPages||repositoryReopen||
    !Number.isInteger(panel)||panel<0||panel>5||
    !Number.isInteger(backpackSearchRestorePage)||backpackSearchRestorePage<0||backpackSearchRestorePage>5){
    throw new Error('Backpack search page is unavailable');
   }
   if(!this.ordinaryPrimaryInventoryContext())return{sent:false};
   const observed=renewTab?
    (await this.refreshRetainedPage({areaId,areaGeneration,ownerId,panel,scanSignal,ordinary:true})).backpackPageObserved===true:
    await this.requestBackpackPage(inventoryPanelRequest({panel}),panel,areaGeneration,scanSignal);
   // A newer selection owns restoration. Never issue the old return
   // after cancellation, including cancellation during the detour.
   if(scanSignal?.aborted){
    this.primaryInventoryPageScope=null;
    if(!renewTab)this.primaryInventoryPanel=panel;
    return {sent:true,superseded:true};
   }
   if(this.controlledActor(areaId,areaGeneration).id!==actor.id)throw new Error('Native inventory controlled actor changed');
   this.primaryInventoryPanel=panel;
   if(backpackSearchRestorePage!==panel){
    // A server-opened interaction can supersede a probe while it awaits
    // disclosure. Let the client restore its visible page after it closes.
    if(!this.ordinaryPrimaryInventoryContext()){
     this.primaryInventoryPageScope=null;
     return{sent:true,backpackSearchObserved:observed,backpackSearchRestoreDeferred:true};
    }
    await this.peer.sendGameMessage(inventoryPanelRequest({panel:backpackSearchRestorePage}));
    if(this.controlledActor(areaId,areaGeneration).id!==actor.id)throw new Error('Native inventory controlled actor changed');
    this.primaryInventoryPanel=backpackSearchRestorePage;
   }
   this.primaryInventoryPageScope={areaId,areaGeneration,actorId:actor.id,ordinary:true};
   return{sent:true,backpackSearchObserved:observed};
  }
  const panels=allBackpackPages?[0,1,2,3,4,5]:[panel];
  const packets=panels.map(page=>inventoryPanelRequest({panel:page,self:!alternate}));
  if(renewTab){
   const result=await this.refreshRetainedPage({areaId,areaGeneration,ownerId,panel,scanSignal,ordinary:true});
   return result.superseded?result:{sent:true};
  }
  // Combined views retain known absolute positions and apply each server
  // disclosure as it arrives. Ordinary page views still start fresh.
  if(repositoryReopen){
   if(alternate||allBackpackPages||repositoryReopen.panel!==panel||!this.primaryInventoryReopenCurrent(repositoryReopen)){
    throw Error('Native inventory reopen scope retired');
   }
   const view=this.world.inventories.get('R');
   if(view)view.entries=view.entries.filter(row=>Math.floor(row.y/6)===panel);
  }else if(!allBackpackPages&&!retainBackpackRows)this.world.clearRepositoryView(!alternate);
  // Stock SetPanel ignores a select for the live panel. When an open
  // repeats (including loot), an already cleared view needs a real resend.
  // A closed inventory has its own fresh disclosure on Status(true).
  if(!cxSelect&&!alternate&&!allBackpackPages&&this.primaryInventoryOpen&&this.primaryInventoryPanel===panel&&
     (!repositoryReopen||repositoryReopen.alreadyOpen)){
   const away=panel===0?1:0;
   await this.peer.sendGameMessage(inventoryPanelRequest({panel:away}));
   if(this.controlledActor(areaId,areaGeneration).id!==actor.id)throw Error('Native inventory controlled actor changed');
   this.primaryInventoryPanel=away;
  }
  for(const [index,packet] of packets.entries()){
   if(this.controlledActor(areaId,areaGeneration).id!==actor.id)throw new Error('Native inventory controlled actor changed');
   if(allBackpackPages){
    if(!scanSignal?.aborted)await this.requestBackpackPage(packet,panels[index],areaGeneration,scanSignal);
    if(scanSignal?.aborted){
     this.primaryInventoryPageScope=null;
     this.primaryInventoryPanel=undefined;
     return {sent:true,superseded:true};
    }
   }else await this.peer.sendGameMessage(packet);
  }
  const current=this.controlledActor(areaId,areaGeneration);if(current.id!==actor.id)throw Error('Native inventory controlled actor changed');
  if(token)this.world.inventoryWindows.requireAlternate(this.world,current,ownerId,token.serial,token.receiptSerial);
  else{
   this.primaryInventoryPanel=panels.at(-1);
   this.primaryInventoryPageScope={areaId,areaGeneration,actorId:actor.id,ordinary:!allBackpackPages};
  }
  return{sent:true};
 }
 primaryInventoryReopenCurrent({areaId,areaGeneration,actorId,panel,deadline}){
  const actor=this.world.registry.get(actorId);
  return !this.closed&&this.phase==='playing'&&this.areaReadySent&&this.world.areaId===areaId&&
   this.areaGeneration===areaGeneration&&this.world.localObjectId===actorId&&actor?.areaId===areaId&&
   !actor.replicationRemoved&&(!Number.isFinite(deadline)||this.primaryInventoryPanel===panel);
 }
 ordinaryPrimaryInventoryContext(){
  const container=this.world.containers.get('C');
  return (container===undefined||container===OBJECT_INVALID)&&!this.world.store?.open&&!this.world.barter?.open;
 }
 preparePrimaryInventoryReopen({areaId,areaGeneration,panel,ownerId=this.world.localObjectId},previous=null){
  const actor=this.controlledActor(areaId,areaGeneration),scope={areaId,areaGeneration,actorId:actor.id,panel};
  if(ownerId!==actor.id||!Number.isInteger(panel)||panel<0||panel>5)throw Error('Native inventory reopen owner or page is unavailable');
  const last=this.primaryInventoryPageScope,ordinary=this.ordinaryPrimaryInventoryContext();
  const samePage=ordinary&&this.primaryInventoryOpen===false&&this.primaryInventoryPanel===panel&&
   last?.ordinary===true&&last.areaId===areaId&&last.areaGeneration===areaGeneration&&last.actorId===actor.id;
  const rows=this.world.inventories.get('R')?.entries??[];
  const sameRetainedPage=previous?.areaId===areaId&&previous.areaGeneration===areaGeneration&&
   previous.actorId===actor.id&&previous.panel===panel;
  const visualIds=sameRetainedPage?previous.expected:rows.filter(row=>Number.isInteger(row.y)&&Math.floor(row.y/6)===panel).map(row=>row.id);
  const expected=new Set(visualIds);
  return {...scope,alreadyOpen:this.primaryInventoryOpen===true,samePage,ordinary,expected,remaining:new Set(expected),observed:false,deadline:Infinity};
 }
 async sendPrimaryInventoryReopen(refresh){
  if(!this.primaryInventoryReopenCurrent(refresh)||Number.isFinite(refresh.deadline))throw Error('Native inventory reopen scope retired');
  // Stock close clears the server's last-update list without changing its
  // selected page. Clear before sending so a fast disclosure survives.
  this.world.clearRepositoryView();
  await this.inventoryWindow({...refresh,open:true,ownerId:refresh.actorId});
  if(!refresh.samePage)await this.inventoryPanel({...refresh,ownerId:refresh.actorId,repositoryReopen:refresh});
  if(!this.primaryInventoryReopenCurrent(refresh))throw Error('Native inventory reopen scope retired');
  refresh.deadline=performance.now()+BACKPACK_PAGE_DISCLOSURE_MS;
 }
 primaryInventoryReopenReady(refresh,now=performance.now()){
  if(!Number.isFinite(refresh.deadline))return false;
  // A newly opened transaction replaces the ordinary backpack presentation.
  // Its committed raw state can supersede the cached display immediately.
  if(refresh.ordinary&&!this.ordinaryPrimaryInventoryContext())return true;
  return refresh.observed&&refresh.remaining.size===0||now>=refresh.deadline;
 }
 observePrimaryInventoryReopen(refresh,message,areaGeneration){
  if(message.kind!=='object-updates'||message.complete!==true||refresh.areaGeneration!==areaGeneration||!this.primaryInventoryReopenCurrent(refresh))return;
  for(const record of message.records){
   if(record.action!=='inventory'||record.channel!=='R')continue;
   const placed=(record.operation==='A'||record.operation==='M')&&Number.isInteger(record.y);
   const onPage=placed&&Math.floor(record.y/6)===refresh.panel;
   // A same-page move cannot add a row to a newly cleared repository.
   const accounted=record.operation==='D'||placed&&(!onPage||record.operation==='A');
   if(accounted&&refresh.remaining.delete(record.id)||onPage&&record.operation==='A')refresh.observed=true;
  }
 }
 // CX's BagStream requests one page at a time. Keep the old view while
 // receiving the replacement. An R add is evidence for one item. If old
 // IDs are missing, allow the rest of the update to arrive before pruning.
 async refreshRetainedPage({areaId,areaGeneration,ownerId,panel,scanSignal,openingBackpack=false,ordinary=false}){
  const actor=this.controlledActor(areaId,areaGeneration);
  if(ownerId!==actor.id||!this.primaryInventoryOpen)throw Error('Retained inventory is unavailable');
  const current=()=>!scanSignal?.aborted&&this.primaryInventoryOpen&&
   this.primaryInventoryReopenCurrent({areaId,areaGeneration,actorId:actor.id});
  const retired=()=>({sent:false,superseded:true});
  if(!current())return retired();
  // SetPanel ignores reselecting the same panel. A close would also
  // dismiss a live loot window. Switch away and back without closing it.
  if(this.primaryInventoryPanel==null||this.primaryInventoryPanel===panel){
   const other=panel===0?1:0;
   await this.peer.sendGameMessage(inventoryPanelRequest({panel:other}));
   this.primaryInventoryPanel=other;
   if(!current())return retired();
  }
  const onPage=row=>Number.isInteger(row.y)&&Math.floor(row.y/6)===panel;
  const entries=()=>this.world.inventories.get('R')?.entries??[];
  // Fast opening disclosures may precede the panel request. They already
  // belong to this opening, so never treat those as a previous display.
  const old=new Map(openingBackpack?[]:entries().filter(onPage).map(row=>[row.id,{x:row.x,y:row.y}]));
  let finish,timer,added=false,partial=false;
  const done=new Promise(resolve=>{finish=resolve;});
  const cancel=()=>finish(false);
  const observe=({areaGeneration:g,message})=>{
   if(g!==areaGeneration||message.kind!=='object-updates'||!current())return;
   if(message.complete!==true){partial=true;return;}
   for(const row of message.records){
    if(row.action!=='inventory'||row.channel!=='R')continue;
    if(row.operation==='A'&&onPage(row))added=true;
    // Keep any row with positive evidence since the request, including
    // quantity updates and moves. They do not signal a full page resend.
    if(['A','M','D','U'].includes(row.operation))old.delete(row.id);
   }
   if(added&&!old.size)finish(true);
  };
  this.on('message',observe);
  scanSignal?.addEventListener('abort',cancel,{once:true});
  try{
   await this.peer.sendGameMessage(inventoryPanelRequest({panel}));
   this.primaryInventoryPanel=panel;
   if(!current())return retired();
   this.primaryInventoryPageScope={areaId,areaGeneration,actorId:actor.id,ordinary};
   timer=setTimeout(()=>finish(true),1000);
   if(!await done||!current())return retired();
   let pruned=0;
   // An entirely silent reply or an undecoded update is ambiguous. Only
   // reconcile a positively redisclosed page. Never destroy game objects.
   const view=this.world.inventories.get('R');
   if(added&&!partial&&old.size&&view){
    view.entries=view.entries.filter(row=>{
     const before=old.get(row.id);
     if(!before||row.x!==before.x||row.y!==before.y)return true;
     pruned++;
     return false;
    });
   }
   return {sent:true,backpackPageObserved:added,backpackPagePruned:pruned};
  }finally{
   clearTimeout(timer);
   scanSignal?.removeEventListener('abort',cancel);
   this.off('message',observe);
  }
 }
 async requestBackpackPage(packet,panel,areaGeneration,scanSignal){
  // Sending a packet only queues it on the reliable transport. The server
  // writes inventory updates for its one selected panel on a later pass.
  // Empty panels have no R rows or end-of-page marker, so bound the wait.
  let disclosed,timer;
  const response=new Promise(resolve=>{disclosed=resolve;});
  const onMessage=event=>{
   if(event.areaGeneration!==areaGeneration||event.message.kind!=='object-updates'||event.message.complete===false)return;
   if(event.message.records.some(row=>row.action==='inventory'&&row.channel==='R'&&
    Number.isInteger(row.y)&&Math.floor(row.y/6)===panel))disclosed(true);
  };
  const cancel=()=>disclosed(false);
  scanSignal?.addEventListener('abort',cancel,{once:true});
  this.on('message',onMessage);
  try{
   await this.peer.sendGameMessage(packet);
   return await Promise.race([response,new Promise(resolve=>{timer=setTimeout(()=>resolve(false),BACKPACK_PAGE_DISCLOSURE_MS);})]);
  }finally{
   scanSignal?.removeEventListener('abort',cancel);
   clearTimeout(timer);
   this.off('message',onMessage);
  }
 }
 async assignQuickbar({areaId,areaGeneration,index,button,sourceCell,displayed,displayedAdmission}){
  const actor=this.controlledActor(areaId,areaGeneration),b=button??{type:0},normalized=Object.fromEntries(Object.keys(emptyQuickbarButton()).filter(k=>Object.hasOwn(b,k)).map(k=>[k,structuredClone(b[k])]));
  // The wire's omitted secondary-item field means OBJECT_INVALID. Reflect
  // that same value in the client-owned layout rather than retaining a zero
  // constructor field or a previous pair through Object.assign.
  if(b.type===1)normalized.secondaryItemId=b.secondaryItemId??OBJECT_INVALID;
  // A CX inventory release names one disclosed source. Existing bar buttons
  // are independent of that view and may be rearranged after it closes.
  const fromInventory=this.world.cxInventory&&sourceCell!==undefined;
  const receipt={sent:true,button:normalized};
  const previous=fromInventory?structuredClone(displayed):null;
  // The existing hand can be replaced without changing a single button field.
  // A restored shortcut may have its own disclosure before the first inventory.
  const other=previous?.type===1?this.world.registry.get(previous.itemId):null;
  const lifetime=other?this.world.entityDisclosures.token(other):null,admission=other?.inventoryAdmission;
  const requireShortcutSource=(sent=false)=>{
   const current=this.world.quickbar[index];
   const echoed=sent&&current?.type===1&&current.itemId===normalized.itemId&&
    current.secondaryItemId===normalized.secondaryItemId&&current.intParam===normalized.intParam;
   if(!previous||!Number.isInteger(index)||!echoed&&!isDeepStrictEqual(current,previous))
    throw Error('Inventory shortcut slot changed');
   if(normalized.secondaryItemId!==OBJECT_INVALID&&(!other||other.replicationRemoved||
      this.world.registry.get(previous.itemId)!==other||this.world.entityDisclosures.existingToken(other)!==lifetime||
      other.inventoryAdmission!==admission))
    throw Error('Inventory shortcut equipment changed');
   const item=this.world.registry.get(b.itemId);
   if(b.type!==1||(b.secondaryItemId??OBJECT_INVALID)!==OBJECT_INVALID||item?.inventoryLocationStatus!=='current'||
      !Number.isSafeInteger(sourceCell?.inventoryAdmission)||!Number.isSafeInteger(sourceCell.stack)||sourceCell.stack<=0)
    throw Error('Inventory shortcut source changed');
   this.requireInventoryCell(b.itemId,sourceCell,actor.id);
   if(sourceCell.channel==='C'&&!this.ownsInventoryBag(sourceCell.ownerId,actor.id))
    throw Error('Inventory shortcut bag is unavailable');
   return echoed;
  };
  if(fromInventory){
   requireShortcutSource();
   if((displayedAdmission??null)!==(admission??null))throw Error('Inventory shortcut hand changed');
   const tables=await this.objectRules.itemShortcutTables();
   if(this.controlledActor(areaId,areaGeneration)!==actor)throw Error('Native quickbar assignment retired');
   requireShortcutSource();
   const {button:binding,itemDrop}=bindNetworkItem(this.world,tables,previous,b);
   if(itemDrop)receipt.itemDrop=itemDrop;
   Object.assign(normalized,binding);
   if(binding.secondaryItemId!==OBJECT_INVALID)requireShortcutSource();
  }else if(b.type===1)for(const id of [b.itemId,normalized.secondaryItemId]){
   if(id===OBJECT_INVALID)continue;
   const item=this.world.registry.get(id),location=item?.inventoryLocation,
    existing=this.world.quickbar.some(q=>q.type===1&&(q.itemId===id||q.secondaryItemId===id));
   if(item?.objectType!==6||item.replicationRemoved||!(existing||location?.ownerId===actor.id&&['R','I'].includes(location.channel)))
    throw Error('Native quickbar item is unavailable');
  }
  const packet=quickbarAssignmentRequest({index,button:normalized});
  await this.peer.sendGameMessage(packet);
  if(this.controlledActor(areaId,areaGeneration)!==actor)throw Error('Native quickbar assignment retired');
  if(fromInventory&&requireShortcutSource(true))return receipt;
  // Native8602a0 sends after the local widget changes and suppresses sends
  // during server refresh. This is a client-owned shortcut layout, not a
  // fabricated server packet or a local gameplay action/result.
  this.world.applyQuickbar({entries:[{index,button:normalized,items:[]}]});return receipt;
 }
 async prepareSpell({areaId,areaGeneration,actorId,clear=false,...request}){
  const actor=this.controlledActor(areaId,areaGeneration);if(actorId!==actor.id||typeof clear!=='boolean')throw new Error('Native preparation belongs to an old controlled creature');
  await this.peer.sendGameMessage(clear?spellPreparationClearRequest(request):spellPreparationRequest(request));return{sent:true};
 }
 async rest({areaId,areaGeneration,actorId}){
  const actor=this.controlledActor(areaId,areaGeneration);if(actorId!==actor.id)throw new Error('Rest belongs to an old controlled creature');
  await this.peer.sendGameMessage(restRequest());return{sent:true};
 }
 async togglePause({areaId,areaGeneration,actorId}){
  const actor = this.controlledActor(areaId,areaGeneration);
  if (actorId !== actor.id) throw Error('Pause belongs to an old controlled creature');
  await this.peer.sendGameMessage(pauseToggleRequest());
  return {sent:true,serverAcknowledged:false};
 }
 async quickSave({areaId,areaGeneration,actorId}){
  const actor=this.controlledActor(areaId,areaGeneration);
  if(actorId!==actor.id)throw Error('Quick Save belongs to an old controlled creature');
  await this.peer.sendGameMessage(quickSaveRequest());
  return {sent:true,serverAcknowledged:false};
 }
 admitsAreaDebug(areaId){
  const permission=this.world.gameMasterPermission;
  return !this.closed&&this.phase==='playing'&&this.areaReadySent&&permission?.source===DM_PERMISSION_SOURCE&&
   permission.permission===1&&this.world.areaId===areaId&&this.world.registry.get(areaId)?.objectType===4;
 }
 async areaDebugInfo({areaId,areaGeneration,actorId}){
  const actor=this.controlledActor(areaId,areaGeneration);
  if(actor.id!==actorId||!this.admitsAreaDebug(areaId))throw Error('Native area debug requires a current authorized DM');
  await this.peer.sendGameMessage(debugInfoRequest(areaId));
  return {sent:true};
 }
 async requestDmObjectDebug(request) {
  const actor = this.controlledActor(request.areaId, request.areaGeneration);
  if (actor.id !== request.actorId || !this.#hasAdmittedDmRole())
   throw new Error('Native object debug requires the current admitted DM');
  this.#dmObjectDebug ??= new NetworkDmObjectDebug();
  return this.#dmObjectDebug.send(this, request);
 }
 async disengage({areaId,areaGeneration,actorId}){
  const actor=this.controlledActor(areaId,areaGeneration);if(actorId!==actor.id)throw Error('Disengage belongs to an old controlled creature');
  // Original world callback996250 calls attack writer7bf180 with INVALID.
  // Server6/2 owns action removal; sending is not an acknowledged combat result.
  await this.peer.sendGameMessage(attackRequest({targetId:OBJECT_INVALID}));return{sent:true,serverAcknowledged:false};
 }
 async cancelPolymorph({areaId,areaGeneration,actorId}){
  const actor=this.controlledActor(areaId,areaGeneration);if(actorId!==actor.id)throw Error('Cancel shape belongs to an old controlled creature');
  // Direct world9960c0→804cc0→7bf460. No quickbar index, local effect
  // removal or appearance prediction; the native server decides the result.
  await this.peer.sendGameMessage(cancelPolymorphRequest({actorId:actor.id}));return{sent:true,serverAcknowledged:false};
 }
 async selectScriptTarget({areaId,areaGeneration,actorId,version,targetId=OBJECT_INVALID,position,cancel=false}){
  const actor=this.controlledActor(areaId,areaGeneration),mode=this.world.scriptTargeting;
  if(actor.id!==actorId||!mode||mode.version!==version||mode.areaId!==areaId||mode.actorId!==actor.id)throw Error('Server target selection is stale');
  if(typeof cancel!=='boolean')throw Error('Invalid script target cancellation');
  if(cancel){
   // The shipped loss callback sends its initialized invalid target and zero
   // point. Cancellation consumes the disclosure independently of its mask.
   if(targetId!==OBJECT_INVALID||!Array.isArray(position)||position.length!==3||!position.every(value=>Object.is(value,0)))throw Error('Invalid script target cancellation');
  }else{
   const target=targetId===OBJECT_INVALID?null:this.world.registry.get(targetId);
   const ownedItem=target?.objectType===6&&(target.equipmentOwnerId===actor.id||target.inventoryLocation?.ownerId===actor.id);
   if(targetId!==OBJECT_INVALID&&(!target||target.replicationRemoved||target.areaId!==areaId&&!ownedItem))throw Error('Server target is unavailable');
   if(!scriptTargetAllowed(mode,target))throw Error('Server target type is not allowed');
  }
  const packet=scriptTargetSelectionRequest({targetId,position});
  this.world.scriptTargeting=null;
  if(cancel&&!this.peer)return{sent:false};
  await this.peer.sendGameMessage(packet);
  return{sent:true};
 }
 async nuiInput({token,serial,events=[],binds=[]}){
  const window=this.world.nui?.windows.get(token);if(this.closed||!this.resolver||!window||window.serial!==serial)throw Error('NUI input belongs to a closed or replaced window');
  if(!Array.isArray(events)||!Array.isArray(binds))throw Error('Invalid NUI input');
  const packet=nuiInputRequest({events:events.map(e=>({...e,token})),binds:binds.map(b=>({...b,token}))},{indexedBinds:satisfiesNativeBuild(this.serverBuild??this.build.build,{number:8193,revision:35,postfix:0}),typedUnknownBindEcho:this.preserveNuiInboundNumbers?.()===true});
  // Apply before yielding: a server reply received during send may supersede
  // this input and must never be overwritten by a late local completion.
  // Native list edits carry the complete binding value plus a changed-row
  // index for the server watch callback. The native presentation opts into
  // wholeValue so optimistic state does not nest that array inside one row.
  for(const b of binds)this.world.nui.localBind(token,b.bind,b.value,b.wholeValue?-1:b.index??-1);
  await this.peer.sendGameMessage(packet);if(this.closed||this.world.nui.windows.get(token)?.serial!==serial)return{sent:true};if(events.some(e=>e.type==='close'))this.world.nui.apply({kind:'nui-destroy',token});return{sent:true};
 }
 levelUp({areaId,areaGeneration,actorId,operation,token,proposal}){
  const actor=this.controlledActor(areaId,areaGeneration);if(actor.id!==actorId)throw Error('Level-up belongs to an old controlled creature');
  if(operation==='cancel'){
   const world=this.world,peer=this.peer,draft=this.levelUpDraft;
   const includePosition=satisfiesNativeBuild(this.serverBuild??this.build.build,{number:8193,revision:35,postfix:0});
   return peer.sendGameMessage(levelUpCancelGuiRequest({includePosition})).then(()=>{
    if(this.world!==world||this.peer!==peer||this.controlledActor(areaId,areaGeneration)!==actor)throw Error('Level-up cancellation scope retired');
    // Closing the original summary does not revoke an already sent proposal.
    // Only its genuine result may resolve/retire that pending transaction.
    if(!this.pendingLevelUp&&this.levelUpDraft===draft)this.levelUpDraft=null;
    return{cancelled:true,sent:true,serverAcknowledged:false};
   });
  }
  if(this.pendingLevelUp||this.levelUpUncertain)throw Error('Waiting for the previous server level-up reply');
  let packet;
  if(operation==='begin'){if(!actor.playerState?.combat?.canLevelUp)throw Error('The server has not made level-up available');this.levelUpDraft=null;packet=levelUpBeginRequest();}
  else if(operation==='submit'){
   const draft=this.levelUpDraft,snapshot=networkLevelUpSnapshot(actor);
   if(!draft||token!==draft.token||draft.actorId!==actorId||draft.areaGeneration!==areaGeneration||JSON.stringify(snapshot)!==JSON.stringify(draft.snapshot))throw Error('Character changed; reopen Level Up');
   if(!draft.available[proposal?.classId])throw Error('The server has not made this class available');
   const schema=this.objectRules.classInfo?.(proposal.classId);if(!schema)throw Error('Level-up class rules are unavailable');
   packet=levelUpRequest(proposal,{level:snapshot.classes.reduce((n,c)=>n+c.level,0),skillCount:this.objectRules.skillCount,...schema});
  }else throw Error('Invalid level-up operation');
  return new Promise((resolve,reject)=>{const pending={operation,actorId,areaId,areaGeneration,resolve,reject};this.pendingLevelUp=pending;pending.timer=setTimeout(()=>{if(this.pendingLevelUp!==pending)return;this.levelUpUncertain=true;reject(Error('The server has not confirmed level-up; waiting for its reply'));},15000);Promise.resolve().then(async()=>{if(operation==='begin')await this.peer.sendGameMessage(characterSheetRequest({targetId:actor.id,page:0}));await this.peer.sendGameMessage(packet);}).catch(error=>{if(this.pendingLevelUp!==pending)return;clearTimeout(pending.timer);this.pendingLevelUp=null;reject(error);});});
 }
 async examine({areaId,areaGeneration,actorId,targetId,merchantAdmission,sourceCell,actorLifetime,targetLifetime}){
  const actor=this.controlledActor(areaId,areaGeneration),target=this.world.registry.get(targetId);if(actor.id!==actorId||!target||target.replicationRemoved||![5,6,7,9,10].includes(target.objectType)||!(target.areaId===areaId||target.objectType===6&&(target.inventoryLocation?.ownerId===actor.id||target.equipmentOwnerId===actor.id||target.inventoryLocation?.channel==='C'&&target.inventoryLocation.ownerId===this.world.containers.get('C')||target.inventoryLocation?.channel==='M'&&this.world.store?.open&&this.world.inventories.get('M')?.entries.some(v=>v.id===targetId)||this.world.barter?.open&&['A','B'].includes(target.inventoryLocation?.channel)&&this.world.inventories.get(target.inventoryLocation.channel)?.entries.some(v=>v.id===targetId))))throw new Error('Native examination target is stale or unavailable');
  // The wire request carries only a numeric ID. Check both disclosures before
  // sending so a queued click cannot examine a different creature or placeable with that ID.
  if(targetLifetime!==undefined){
   if(![5,9].includes(target.objectType)||actor.destroyed||target.destroyed||sourceCell!==undefined||merchantAdmission!==undefined||
      !Number.isSafeInteger(actorLifetime)||actorLifetime<=0||this.world.entityDisclosures.existingToken(actor)!==actorLifetime||
      !Number.isSafeInteger(targetLifetime)||targetLifetime<=0||this.world.entityDisclosures.existingToken(target)!==targetLifetime)
    throw Error(target.objectType===9?'Placeable examination selection changed':'Creature examination selection changed');
  }
  // A menu click may wait behind another command. Validate its original
  // cell before queuing a reply for the object now carrying this ID.
  const fromInventory=this.world.cxInventory&&targetLifetime===undefined&&(sourceCell!==undefined||actorLifetime!==undefined);
  if(fromInventory){
   if(merchantAdmission!==undefined||!Number.isSafeInteger(actorLifetime)||actorLifetime<=0||
      this.world.entityDisclosures.existingToken(actor)!==actorLifetime||
      sourceCell?.inventoryAdmission===undefined||sourceCell.stack===undefined||
      target.inventoryLocationStatus!=='current')throw Error('Inventory selection changed');
   this.requireInventoryCell(targetId,sourceCell,actorId);
  }
  if(!this.world.cxInventory||target.objectType!==6){
   if(this.world.cxInventory&&merchantAdmission!==undefined)throw Error('Merchant examination selection changed');
   await this.peer.sendGameMessage(examineRequest({targetId}));return{sent:true};
  }
  const stock=target.inventoryLocation?.channel==='M';
  const admission=stock?this.world.merchantAdmission(targetId):target.inventoryAdmission??null;
  if((stock&&admission===null)||(merchantAdmission!==undefined&&(!stock||merchantAdmission!==admission)))
   throw Error('Merchant examination selection changed');
  const pending=this.#itemExamines.get(targetId)??[],request={admission,actorId,stock};
  if(fromInventory)request.actorLifetime=actorLifetime;
  pending.push(request);
  this.#itemExamines.set(targetId,pending);
  try{await this.peer.sendGameMessage(examineRequest({targetId}));return{sent:true};}
  catch(error){
   const at=pending.indexOf(request);
   if(at>=0)pending.splice(at,1);
   if(!pending.length&&this.#itemExamines.get(targetId)===pending)this.#itemExamines.delete(targetId);
   throw error;
  }
 }
 async mapInput({areaId,areaGeneration,actorId,operation,reference,position,text}){
  const actor=this.controlledActor(areaId,areaGeneration),area=this.world.registry.get(areaId)?.state;
  if(actor.id!==actorId||!area)throw Error('Native map owner is stale');
  const states=actor.playerState?.mapExploration?.[areaId]??[],visible=point=>{
   if(!Array.isArray(point)||point.length!==3||!point.every(Number.isFinite))return false;
   const x=Math.floor(point[0]/10),y=Math.floor(point[1]/10);return x>=0&&x<area.width&&y>=0&&y<area.height&&states[y*area.width+x]===1;
  };
  let packet;
  if(operation==='click'){
   const pin=this.world.mapPins.get(reference);if(!pin||!pin.enabled||!visible(pin.position))throw Error('Native server map pin is unavailable');
   packet=mapPinClickRequest({reference,includePosition:satisfiesNativeBuild(this.serverBuild??this.build.build,{number:8193,revision:35,postfix:0})});
  }else{
   if(operation==='add'){if(!visible(position))throw Error('Map notes require an explored map position');}
   else {const pin=area.playerMapPins?.find(pin=>(pin.index>>>0)===reference);if(!pin||!visible(pin.position))throw Error('Native personal map note is stale');if(operation==='change'&&(!Array.isArray(position)||position.some((n,i)=>Math.fround(n)!==Math.fround(pin.position[i]))))throw Error('Native map-note editor cannot move this note');}
   packet=mapNoteRequest({operation,reference,position,text});
  }
  await this.peer.sendGameMessage(packet);return{sent:true,serverAcknowledged:false};
 }
 async hudPanel({areaId,areaGeneration,actorId,panel,open,page=0,effectId,effectSerial,clientKnownLifetime,mode,playerId,playerAccount,targetId,skillId,featId,journalLifetime,guiPanelId,accessRevision,attemptSerial,sourceKind,position,recordActorLifetime,recordTargetLifetime,operation,selection,quickChat}){
  const actor=this.controlledActor(areaId,areaGeneration);if(actorId!==actor.id||typeof open!=='boolean')throw new Error('Native panel request is stale');
  if(panel==='quick-chat-menu'){
   if(open!==(operation!=='dismiss')||(quickChat!==undefined&&(operation!=='select'||!Number.isInteger(quickChat)||quickChat<0||quickChat>65535)))throw Error('Invalid native Quick Chat menu request');
   const world=this.world,peer=this.peer;
   const includePosition=satisfiesNativeBuild(this.serverBuild??this.build.build,{number:8193,revision:35,postfix:0});
   await peer.sendGameMessage(quickChatMenuGuiRequest({operation,selection,includePosition}));
   if(quickChat!==undefined){
    if(this.world!==world||this.peer!==peer||this.controlledActor(areaId,areaGeneration)!==actor)throw Error('Native Quick Chat owner has retired');
    await this.quickChat({areaId,areaGeneration,actorId,quickChat});
   }
   return{sent:true};
  }
  const recordWorld=this.world,recordPeer=this.peer,recordRequest={targetId,recordActorLifetime,recordTargetLifetime};let recordScope=null,recordRow=()=>true;
  const recordTarget=()=>{const next=nativeRecordTarget(recordWorld,actor,recordRequest);if(recordScope&&next.target!==recordScope.target)throw Error('Native character-record target has retired');recordScope=next;return next.target;};
  const assertRecordCurrent=()=>{if(!recordScope?.scoped)return;if(this.world!==recordWorld||this.peer!==recordPeer||this.controlledActor(areaId,areaGeneration)!==actor)throw Error('Native character-record session has retired');recordTarget();if(!recordRow())throw Error('Native character-record row has retired');};
  let packet;
  if(panel==='context-attempt'){
   const source=guiContextSource(sourceKind),world=this.world,peer=this.peer;
   if(!open||!source||guiPanelId!==source.panelId||!guiContextPosition(position)||sourceKind==='ground'&&targetId!==OBJECT_INVALID||sourceKind!=='ground'&&position.some(n=>n!==0)||!Number.isSafeInteger(accessRevision)||accessRevision!==world.guiPanelAccess.sequence||!Number.isSafeInteger(attemptSerial)||attemptSerial<=0)throw Error('Native world-context attempt is stale or unavailable');
   const target=sourceKind==='ground'?null:world.registry.get(targetId);
   if(sourceKind!=='ground'&&(!target||target.id!==targetId||target.objectType!==source.objectType||target.areaId!==areaId||target.replicationRemoved||target.destroyed))throw Error('Native world-context target is unavailable');
   if(!this.guiPanelAttempt||this.guiPanelAttempt.world!==world||this.guiPanelAttempt.peer!==peer||this.guiPanelAttempt.actor!==actor||this.guiPanelAttempt.areaGeneration!==areaGeneration)this.guiPanelAttempt={world,peer,actor,areaGeneration,last:0};
   if(attemptSerial<=this.guiPanelAttempt.last)throw Error('Native world-context attempt has retired');
   this.guiPanelAttempt.last=attemptSerial;
   const blocked=world.guiPanelAccess.matches(guiPanelId,targetId),includePosition=satisfiesNativeBuild(this.serverBuild??this.build.build,{number:8193,revision:35,postfix:0});
   await peer.sendGameMessage(blocked?guiPanelAttemptRequest({panelId:guiPanelId,targetId,includePosition}):guiContextOpenRequest({sourceKind,targetId,position,includePosition}));
   if(this.peer!==peer||this.world!==world||this.controlledActor(areaId,areaGeneration)!==actor||target&&(world.registry.get(targetId)!==target||target.objectType!==source.objectType||target.areaId!==areaId||target.replicationRemoved||target.destroyed))throw Error('Native world-context owner has retired');
   return{sent:true,blocked,serverAcknowledged:false};
  }else if(panel==='blocked-attempt'){
   const displayed=guiPanelId===8?recordTarget():null;
   if(!open||![4,5,6,7,8].includes(guiPanelId)||targetId!==(guiPanelId===8?displayed.id:OBJECT_INVALID)||!Number.isSafeInteger(accessRevision)||accessRevision!==this.world.guiPanelAccess.sequence||!this.world.guiPanelAccess.matches(guiPanelId,targetId)||!Number.isSafeInteger(attemptSerial)||attemptSerial<=0)throw Error('Native blocked-panel attempt is stale or unavailable');
   const world=this.world,peer=this.peer;
   if(!this.guiPanelAttempt||this.guiPanelAttempt.world!==world||this.guiPanelAttempt.peer!==peer||this.guiPanelAttempt.actor!==actor||this.guiPanelAttempt.areaGeneration!==areaGeneration)this.guiPanelAttempt={world,peer,actor,areaGeneration,last:0};
   if(attemptSerial<=this.guiPanelAttempt.last)throw Error('Native blocked-panel attempt has retired');
   this.guiPanelAttempt.last=attemptSerial;
   await peer.sendGameMessage(guiPanelAttemptRequest({panelId:guiPanelId,targetId,includePosition:satisfiesNativeBuild(this.serverBuild??this.build.build,{number:8193,revision:35,postfix:0})}));
   if(this.peer!==peer||this.world!==world||this.controlledActor(areaId,areaGeneration)!==actor)throw Error('Native blocked-panel owner has retired');
   assertRecordCurrent();
   return{sent:true};
  }else if(panel==='journal'&&journalLifetime!==undefined){
   const peer=this.peer,world=this.world,policy=this.nativeJournalEvents??=new NativeJournalEvents();
   return policy.transition({open,journalLifetime,includePosition:satisfiesNativeBuild(this.serverBuild??this.build.build,{number:8193,revision:35,postfix:0}),scope:{world,peer,actor,areaId,areaGeneration}},{
    assertCurrent:()=>{if(this.peer!==peer||this.world!==world||actor.id!==actorId||this.controlledActor(areaId,areaGeneration)!==actor)throw Error('Native journal owner or scope has retired');},
    send:packet=>peer.sendGameMessage(packet)
   });
  }else if(panel==='skill'){
   const displayed=recordTarget();recordRow=()=>displayed.inventoryStats?.skills?.some(row=>row.index===skillId&&row.flag);
   if(!open||targetId!==displayed.id||!Number.isInteger(skillId)||skillId<0||skillId>65535||!recordRow())throw Error('That native skill row is no longer present');
   packet=skillDescriptionGuiRequest({skillId,targetId,includePosition:satisfiesNativeBuild(this.serverBuild??this.build.build,{number:8193,revision:35,postfix:0})});
  }else if(panel==='feat'){
   const displayed=recordTarget();recordRow=()=>nativeRecordFeatPresent(displayed,featId);
   if(!open||targetId!==displayed.id||!Number.isInteger(featId)||featId<0||featId>65535)throw Error('That native feat row is no longer present');
   // Match native record_entries' raw primary/secondary precedence exactly.
   // Empty authoritative lists suppress fallbacks. Successor/table admission
   // stays in native GameUiRules; transport only checks disclosed membership.
   if(!recordRow())throw Error('That native feat row is no longer present');
   packet=featDescriptionGuiRequest({featId,targetId,includePosition:satisfiesNativeBuild(this.serverBuild??this.build.build,{number:8193,revision:35,postfix:0})});
  }else if(panel==='effect'){
   if(!open||!Number.isInteger(effectId)||effectId<0||effectId>65535||!Object.hasOwn(actor.playerState?.effectIcons??{},effectId))throw Error('That native effect icon is no longer present');
   if(effectSerial!==undefined||clientKnownLifetime!==undefined){
    if(!Number.isSafeInteger(effectSerial)||effectSerial<0||actor.playerState.effectIconSerials?.[effectId]!==effectSerial||
       !Number.isSafeInteger(clientKnownLifetime)||clientKnownLifetime<1||this.world.entityDisclosures.existingToken(actor)!==clientKnownLifetime)
     throw Error('That native effect icon is no longer current');
   }
   packet=effectIconGuiRequest({effectId,includePosition:satisfiesNativeBuild(this.serverBuild??this.build.build,{number:8193,revision:35,postfix:0})});
  }else if(panel==='chat-reply'){
   const player=this.world.players.get(playerId);
   if(!open||!Number.isInteger(playerId)||!player||targetId!==(currentPlayerObject(this.world,playerId)??OBJECT_INVALID)||
      (playerAccount!==undefined&&(!playerAccount||playerAccount!==player.name)))
    throw Error('That native chat reply player is no longer available');
   packet=chatReplyGuiRequest({targetId,includePosition:satisfiesNativeBuild(this.serverBuild??this.build.build,{number:8193,revision:35,postfix:0})});
  }else if(panel==='chat-focus')packet=chatFocusGuiRequest({mode,focused:open,includePosition:satisfiesNativeBuild(this.serverBuild??this.build.build,{number:8193,revision:35,postfix:0})});
  else if(panel==='character'){const displayed=recordTarget();if(recordScope.foreign&&open&&(!Number.isInteger(page)||page<0||page>2))throw Error('Native character-record page is unavailable');packet=characterSheetRequest({targetId:displayed.id,page:open?page:-1});}
  else packet=panel==='journal'?journalWindowRequest(open):null;if(!packet)throw new Error('Unsupported native panel request');
  await (recordScope?.scoped?recordPeer:this.peer).sendGameMessage(packet);assertRecordCurrent();return{sent:true};
 }
 async playerAttitude({areaId,areaGeneration,actorId,playerId,targetId:acceptedTarget,likes}){
  const actor=this.controlledActor(areaId,areaGeneration),player=this.world.players.get(playerId);if(actorId!==actor.id||!player||player.isDM||player.objectId===actor.id||player.character?.id===actor.id)throw new Error('Native player attitude target is stale');
  const targetId=player.character?.id;if(!Number.isInteger(targetId)||targetId===OBJECT_INVALID)throw Error('That player character is not yet available');
  if(acceptedTarget!==undefined&&(acceptedTarget!==targetId||this.world.party.some(row=>row.id===targetId)))
   throw Error('Native player attitude target changed');
  await this.peer.sendGameMessage(playerAttitudeRequest({targetId,likes}));return{sent:true,serverAcknowledged:false};
 }
 async playerListInput({areaId,areaGeneration,actorId,operation,playerId,targetId}){
  const actor=this.controlledActor(areaId,areaGeneration),player=this.world.players.get(playerId);
  if(actorId!==actor.id||!player||player.isDM||player.objectId===actor.id||player.character?.id===actor.id||!['select','tell'].includes(operation))throw Error('Native player-list selection is stale');
  const expected=operation==='tell'?player.objectId:player.character?.id;
  if(!Number.isInteger(expected)||expected===OBJECT_INVALID||targetId!==expected)throw Error('Native player-list target changed');
  const includePosition=satisfiesNativeBuild(this.serverBuild??this.build.build,{number:8193,revision:35,postfix:0});
  await this.peer.sendGameMessage(playerListGuiRequest({operation,targetId,includePosition}));return{sent:true,serverAcknowledged:false};
 }
 async partyChatInput({areaId,areaGeneration,actorId,operation,playerId,playerAccount,targetId}){
  const actor=this.controlledActor(areaId,areaGeneration);if(actorId!==actor.id)throw Error('Native chat party owner is stale');
  if(operation==='accept'){if(targetId!==OBJECT_INVALID||playerId!==undefined||playerAccount!==undefined)throw Error('Invalid native chat acceptance');}
  else if(operation==='invite'){
   const player=this.world.players.get(playerId);
   if(!Number.isInteger(playerId)||playerId<0||playerId>=0xfffffffe||!player?.character||
      typeof playerAccount!=='string'||!playerAccount||player.name!==playerAccount||
      targetId===OBJECT_INVALID||targetId!==player.character.id)throw Error('Native chat invitation target changed');
  }else throw Error('Unsupported native chat party operation');
  await this.peer.sendGameMessage(partyRequest({operation,targetId}));return{sent:true,serverAcknowledged:false};
 }
 async partyInput({areaId,areaGeneration,actorId,operation,playerId,targetId,noticeSerial,inviterPlayerId}){
  const actor=this.controlledActor(areaId,areaGeneration);if(actorId!==actor.id)throw Error('Native party owner is stale');
  const flags=actor.replicated?.party??{};let target;
  if(operation==='list'){if(playerId!==undefined||targetId!==undefined)throw Error('Party-list refresh has no target');}
  else if(['accept','reject','ignore'].includes(operation)){
   target=flags.field7D8;if(![true,1].includes(flags.field7DC)||!Number.isInteger(target)||target===OBJECT_INVALID||targetId!==target)throw Error('That party invitation is no longer current');
   // Popup clicks may cross another invitation from the same actor on the way to the session.
   if(noticeSerial!==undefined){
    const active=this.world.activePartyInvitation;
    if(!active||active.inviter!==target||active.serial!==noticeSerial||active.inviterPlayerId!==inviterPlayerId)
     throw Error('The party invitation has been replaced');
   }
   if(inviterPlayerId!==undefined){
    const player=this.world.players.get(inviterPlayerId);
    if(!player||(player.character?.id??player.objectId)!==target)throw Error('The inviting player is no longer present');
   }
  }else if(operation==='leave'){
   // Original888c30 sends the selected player's +38 identity without consulting
   // the separately replicated singleton flag. Server45b4a0 acts on the sender.
   // A party-list update can precede the creature flags; do not reject a visible
   // Leave action merely because that second packet has not arrived yet.
   if(playerId===undefined&&targetId===undefined)target=actor.id;
   else{
    const player=this.world.players.get(playerId);target=player?.character?.id;
    if(!player||player.isDM||!Number.isInteger(target)||target===OBJECT_INVALID||targetId!==target)throw Error('Native party target is stale');
   }
  }else if(['invite','kick','transfer'].includes(operation)){
   const player=this.world.players.get(playerId);target=player?.character?.id;
   if(!player||player.isDM||target===actor.id||targetId!==target||!Number.isInteger(target)||target===OBJECT_INVALID)throw Error('Native party target is stale');
   const member=this.world.party.some(row=>row.id===target);
   if(operation==='invite'&&member)throw Error('That player is already in your group');
   if(operation!=='invite'&&(!member||![true,1].includes(flags.leader)))throw Error('Only the current group leader can perform that action');
  }else throw Error('Unsupported native party operation');
  await this.peer.sendGameMessage(partyRequest({operation,...(target!==undefined?{targetId:target}:{})}));return{sent:true,serverAcknowledged:false};
 }
 async castSpell({areaId,areaGeneration,spellId,classIndex=0,domainLevel=0,metamagic=0,spontaneous=false,targetId=OBJECT_INVALID,position=[0,0,0]}){
  const actor=this.controlledActor(areaId,areaGeneration),spell=this.objectRules.spellInputInfo?.(spellId);if(!spell)throw new Error('Native spell input metadata is unavailable');
  this.validateCastTarget(areaId,actor,targetId);
  await this.peer.sendGameMessage(spellCastRequest({spellId,classIndex,domainLevel,metamagic,spontaneous,targetId,position,targetType:spell.targetType}));return{sent:true};
 }
 validateCastTarget(areaId,actor,targetId){if(targetId!==OBJECT_INVALID){const target=this.world.registry.get(targetId),ownedItem=target?.objectType===6&&(target.inventoryLocation?.ownerId===actor.id||this.world.quickbar.some(b=>b.type===1&&(b.itemId===targetId||b.secondaryItemId===targetId)));if(!target||target.replicationRemoved||!(target.areaId===areaId||ownedItem))throw new Error('Native spell target is unavailable');}}
 async useItem({areaId,areaGeneration,itemId,propertyIndex,variant=255,targetId=OBJECT_INVALID,position=[0,0,0]}){
  const actor=this.controlledActor(areaId,areaGeneration),item=this.world.registry.get(itemId),location=item?.inventoryLocation,shortcut=this.world.quickbar.some(b=>b.type===1&&b.itemId===itemId);
  const grounded=item?.inventoryLocationStatus==='current'&&item.areaId===areaId&&location===null&&item.equipmentOwnerId===null;
  if(item?.objectType!==6||item.replicationRemoved||grounded||!(shortcut||location?.ownerId===actor.id&&['R','I'].includes(location.channel)))throw new Error('Native item-use source is unavailable');
  this.validateCastTarget(areaId,actor,targetId);
  await this.peer.sendGameMessage(itemUseRequest({itemId,propertyIndex,variant,targetId,position}));return{sent:true};
 }
 async castSpellLike({areaId,areaGeneration,spellId,casterLevel,targetId=OBJECT_INVALID,position=[0,0,0]}){
  const actor=this.controlledActor(areaId,areaGeneration);if(!this.objectRules.spellInputInfo?.(spellId))throw new Error('Native innate spell metadata is unavailable');this.validateCastTarget(areaId,actor,targetId);await this.peer.sendGameMessage(spellLikeCastRequest({spellId,casterLevel,targetId,position}));return{sent:true};
 }
 async useFeat({areaId,areaGeneration,featId,auxiliary=0,targetId=OBJECT_INVALID,position=null}){
  const actor=this.controlledActor(areaId,areaGeneration);if(!this.objectRules.featInputInfo?.(featId))throw new Error('Native feat input metadata is unavailable');this.validateCastTarget(areaId,actor,targetId);await this.peer.sendGameMessage(featUseRequest({featId,auxiliary,targetId,position}));return{sent:true};
 }
 async changeMode({areaId,areaGeneration,modeId,targetId=OBJECT_INVALID}){
  const actor=this.controlledActor(areaId,areaGeneration);if(modeId===5)this.validateCastTarget(areaId,actor,targetId);await this.peer.sendGameMessage(modeChangeRequest({modeId,targetId}));return{sent:true};
 }
 async possessFamiliar({areaId,areaGeneration,actorId,actorLifetime}){
  const actor=this.controlledActor(areaId,areaGeneration);
  if(this.world.cxInventory&&(actorId!==actor.id||!Number.isSafeInteger(actorLifetime)||actorLifetime<=0||
     this.world.entityDisclosures.existingToken(actor)!==actorLifetime))
   throw Error('Possession belongs to a retired controlled creature');
  await this.peer.sendGameMessage(possessFamiliarRequest());return{sent:true};
 }
 async associateCommand({areaId,areaGeneration,actorId,targetId,command}){
  const actor=this.controlledActor(areaId,areaGeneration),target=this.world.registry.get(targetId);
  if(actorId!==actor.id)throw new Error('Associate command belongs to an old controlled creature');
  if(target?.objectType!==5||target.replicationRemoved)throw new Error('Native associate command target is unavailable');
  await this.peer.sendGameMessage(associateCommandRequest({targetId,command}));return{sent:true};
 }
 async quickChat({areaId,areaGeneration,actorId,quickChat}){
  const actor=this.controlledActor(areaId,areaGeneration);if(actorId!==actor.id)throw new Error('Quick chat belongs to an old controlled creature');
  await this.peer.sendGameMessage(quickChatRequest({quickChat}));return{sent:true};
 }
 async activateQuickbar({areaId,areaGeneration,index}){
  const actor=this.controlledActor(areaId,areaGeneration);if(!Number.isInteger(index)||index<0||index>=36)throw new Error('Invalid native quickbar index');const b=this.world.quickbar[index];
  if(b.type===43){await this.peer.sendGameMessage(cancelPolymorphRequest({actorId:actor.id}));return{sent:true};}
  if(b.type===38){
   // A live CX type 38 already went through the possession command. A
   // generic activation reaching this binding has changed under the click.
   if(this.world.cxInventory)throw Error('Quickbar changed to possession');
   return this.possessFamiliar({areaId,areaGeneration});
  }
  if(b.type===42){await this.peer.sendGameMessage(quickChatRequest({quickChat:b.intParam&65535}));return{sent:true};}
  if(b.type===39){const request=networkAssociateShortcut(b,actor);if(request)await this.peer.sendGameMessage(associateCommandRequest(request));return{sent:Boolean(request)};}
  // Original item widget85bec0 opens containers first; only equipable items
  // with property WORD255 route through805500 -> native12/11. A default
  // packed value alone does not make a potion/container an equipment action.
  const info=b.type===1?this.objectRules.quickbarItemInfo?.(this.world.registry.get(b.itemId)?.item?.baseItem):null;
  if(b.type===1&&info?.container===0&&info.equipableSlots!==0&&(b.intParam&65535)===255){for(const id of [b.itemId,b.secondaryItemId??OBJECT_INVALID]){if(id===OBJECT_INVALID)continue;const item=this.world.registry.get(id);if(item?.objectType!==6||item.replicationRemoved)throw new Error('Native shortcut item is unavailable');}await this.peer.sendGameMessage(toggleItemEquipmentRequest({itemId:b.itemId,secondId:b.secondaryItemId??OBJECT_INVALID}));return{sent:true};}
  if(b.type===1&&info?.container!==0&&info?.container!==undefined){const item=this.world.registry.get(b.itemId);if(item?.inventoryLocation?.ownerId!==actor.id)throw new Error('Native shortcut container is unavailable');await this.peer.sendGameMessage(useObjectRequest({targetId:b.itemId,flag0:false,flag1:false}));return{sent:true};}
  this.diagnose({code:'network.quickbar-action-unhandled',reason:'Native quickbar activation request is not connected',index,type:b.type,parameter:b.intParam});throw new Error('This shortcut action is not connected yet');
 }
 async playEmote({areaId,areaGeneration,actorId,animation,position,duration,voice=65535}){
  const actor=this.controlledActor(areaId,areaGeneration);if(actor.id!==actorId||!Number.isInteger(voice)||voice<0||voice>65535)throw Error('Native emote belongs to an old controlled creature');
  await this.peer.sendGameMessage(emoteAnimationRequest({actorId,animation,position,duration}));
  if(voice!==65535)await this.peer.sendGameMessage(quickChatRequest({quickChat:voice}));return{sent:true};
 }
 async storeInput({areaId,areaGeneration,actorId,storeGeneration,operation,itemId,panel,page,x,y,sourceCell,identifyPrice}){
  const world=this.world,actor=this.controlledActor(areaId,areaGeneration),store=world.store,item=world.registry.get(itemId),location=item?.inventoryLocation;
  if(actor.id!==actorId||!store?.open||store.generation!==storeGeneration)throw new Error('Native store request is stale');
  if(world.cxInventory&&operation==='buy'){
   // Stock has no disclosed merchant owner ID. Match the uninterrupted
   // membership and terms the player saw, even if the item ID was reused.
   if(sourceCell?.channel!=='M'||location?.channel!=='M'||item.inventoryLocationStatus!=='current'||
      !Number.isSafeInteger(sourceCell.inventoryAdmission)||sourceCell.inventoryAdmission<=0||
      sourceCell.inventoryAdmission!==item.inventoryAdmission||sourceCell.x!==location.x||sourceCell.y!==location.y||
      sourceCell.stack!==(item.item?.stackSize??item.item?.field454??1)||
      !Number.isSafeInteger(sourceCell.cost)||sourceCell.cost!==item.item?.cost||
      !world.inventories.get('M')?.entries.some(row=>row.id===itemId&&row.x===location.x&&row.y===location.y))
    throw Error('Merchant stock selection changed');
  }
  let bagSale=false;
  if(world.cxInventory&&operation==='sell'){
   if(!['R','I','C'].includes(sourceCell?.channel)||sourceCell.inventoryAdmission===undefined||
      sourceCell.stack===undefined||item?.inventoryLocationStatus!=='current')throw Error('Inventory selection changed');
   this.requireInventoryCell(itemId,sourceCell,actor.id);
   if(sourceCell.channel==='C')bagSale=this.ownsInventoryBag(sourceCell.ownerId,actor.id);
  }
  if(world.cxInventory&&operation==='identify'){
   if(sourceCell?.inventoryAdmission===undefined)throw Error('Inventory selection changed');
   this.requireInventoryCell(itemId,sourceCell,actor.id);
   if(!Number.isSafeInteger(identifyPrice)||identifyPrice<0||identifyPrice!==store.identifyPrice)throw Error('Identify quote changed');
  }
  if(['buy','sell','identify'].includes(operation)){
   const owned=location?.ownerId===actor.id&&['R','I'].includes(location.channel),stock=location?.channel==='M'&&this.world.inventories.get('M')?.entries.some(v=>v.id===itemId);
   if(item?.objectType!==6||item.replicationRemoved||!(operation==='buy'?stock:owned||bagSale))throw new Error('Native store item is unavailable');
  }else if(operation==='panel'){if(!Number.isInteger(panel)||panel<0||panel>=5)throw new Error('Invalid native store panel');}
  else if(operation==='page'){const count=this.world.inventories.get('M')?.pageCount??1;if(!Number.isInteger(page)||page<0||page>=count)throw new Error('Invalid native store page');}
  else if(operation!=='close')throw new Error('Invalid native store operation');
  await this.peer.sendGameMessage(storeRequest({operation,itemId,panel,page,x,y}));
  // Original Identify callback140898d30 sends7/7 followed by a fresh6/5
  // examination. No local identification/property/gold prediction is made.
  if(operation==='identify')await this.examine({areaId,areaGeneration,actorId,targetId:itemId});
  if(operation!=='close'&&operation!=='panel'&&operation!=='page')return{sent:true};
  // The send can complete after the received world has opened another store.
  if(this.closed||this.world!==world||this.phase!=='playing'||!this.areaReadySent||
     this.areaGeneration!==areaGeneration||world.areaId!==areaId||world.localObjectId!==actorId||
     world.store!==store||!store.open)return{sent:true};
  if(operation==='close')world.apply({kind:'store-close'});
  else{
   world.clearStoreView();
   if(operation==='panel'){store.panel=panel;store.page=0;}
   else store.page=page;
  }
  return{sent:true};
 }
 async containerInput({areaId,areaGeneration,actorId,targetId,operation,containerReceipt}){
  const actor=this.controlledActor(areaId,areaGeneration),world=this.world,peer=this.peer;
  if(actor.id!==actorId||!Number.isInteger(targetId)||targetId!==world.containers.get('C')||targetId===OBJECT_INVALID)throw new Error('Native container request is stale');
  if(containerReceipt!==undefined&&((!world.cxInventory&&operation!=='next')||!this.currentContainerReceipt(containerReceipt)))throw new Error('Loot container changed');
  if(operation==='use'){
   await peer.sendGameMessage(useObjectRequest({targetId,flag0:false,flag1:false}));
   return{sent:true};
  }
  const packet=containerRequest({operation}),receipt=world.primaryContainerReceipt();
  // The server replies with a page count, not an index. Advance the real
  // panel before sending, so even a synchronous reply sees the right page.
  const view=world.cxInventory&&operation!=='close'?world.inventories.get('C'):null;
  const previous=view?.panel,serial=view?.pageSerial;
  if(view)view.panel=selectContainerPage(previous,view.pageCount,operation==='next'?1:-1);
  else if(operation!=='close')world.clearContainerView();
  try{await peer.sendGameMessage(packet);}
  catch(error){
   const current=world.inventories.get('C');
   if(view&&world.primaryContainerReceipt()===receipt&&current?.pageSerial===serial)current.panel=previous;
   throw error;
  }
  if(operation==='close'&&!this.closed&&this.world===world&&this.peer===peer&&this.phase==='playing'&&this.areaReadySent&&
     this.areaGeneration===areaGeneration&&world.areaId===areaId&&world.localObjectId===actorId&&
     world.registry.get(actorId)===actor&&actor.areaId===areaId&&!actor.replicationRemoved&&
     world.containers.get('C')===targetId&&world.primaryContainerReceipt()===receipt){
   world.apply({kind:'container-status',targetId:OBJECT_INVALID,primary:1});
  }
  return{sent:true};
 }
 // A numeric object ID can be reused between the CX hit and dispatch.
 requireInventoryWorldDrop(pick,actor,targetId=OBJECT_INVALID){
  const current=(obj,token)=>obj&&!obj.destroyed&&!obj.replicationRemoved&&Number.isSafeInteger(token)&&token>0&&
    this.world.entityDisclosures.existingToken(obj)===token;
  if(!this.world.cxInventory||pick?.actorId!==actor.id||!current(actor,pick.actorLifetime)||
     (targetId===OBJECT_INVALID?pick.targetLifetime!==undefined:!current(this.world.registry.get(targetId),pick.targetLifetime)))
   throw Error('Inventory world target changed');
 }
 async barterInput({areaId,areaGeneration,actorId,serial,operation,targetId=OBJECT_INVALID,itemId=OBJECT_INVALID,value=false,x=255,y=255,offerLockRevision,sourceCell,worldDrop}){
  const actor=this.controlledActor(areaId,areaGeneration),state=this.world.barter;
  if(worldDrop!==undefined)this.requireInventoryWorldDrop(worldDrop,actor,targetId);
  if(actor.id!==actorId)throw Error('Native barter belongs to an old controlled creature');
  if(this.world.cxInventory&&operation==='add'){
   if(sourceCell?.channel!=='R'||!Number.isSafeInteger(sourceCell.inventoryAdmission)||
      !Number.isSafeInteger(sourceCell.stack)||sourceCell.stack<=0||
      this.world.registry.get(itemId)?.inventoryLocationStatus!=='current')throw Error('Inventory selection changed');
   this.requireInventoryCell(itemId,sourceCell,actor.id);
  }
  if(this.world.cxInventory&&operation==='start'&&sourceCell!==undefined)
   this.requireInventoryCell(itemId,sourceCell,actor.id);
  if(operation==='start'){
   const target=this.world.registry.get(targetId),item=this.world.registry.get(itemId);
   if(target?.objectType!==5||target.areaId!==areaId||target.replicationRemoved)throw Error('Native barter target is unavailable');
   if(itemId!==OBJECT_INVALID&&(item?.inventoryLocation?.ownerId!==actor.id||item.inventoryLocation.channel!=='R'||item.replicationRemoved))throw Error('Native barter item is unavailable');
  }else{
   if(!state||state.serial!==serial||state.actorId!==actorId||state.areaId!==areaId||!state.open&&!(operation==='window'&&!value)||targetId!==OBJECT_INVALID&&targetId!==state.partnerId)throw Error('Native barter view is stale');
   if(['add','remove','move'].includes(operation)){
    const item=this.world.registry.get(itemId),channel=operation==='add'?'R':'B';
    if(state.ownLocked||item?.inventoryLocation?.ownerId!==actor.id||item.inventoryLocation.channel!==channel||item.replicationRemoved||!this.world.inventories.get(channel)?.entries.some(e=>e.id===itemId))throw Error('Native barter item selection is stale or locked');
    if(this.world.cxInventory&&channel==='B'){
     const where=item.inventoryLocation;
     if(sourceCell?.channel!=='B'||sourceCell.ownerId!==actor.id||item.inventoryLocationStatus!=='current'||
        !Number.isSafeInteger(sourceCell.inventoryAdmission)||sourceCell.inventoryAdmission<=0||sourceCell.inventoryAdmission!==item.inventoryAdmission||
        !Number.isSafeInteger(sourceCell.addSerial)||sourceCell.addSerial!==where.addSerial||
        sourceCell.x!==where.x||sourceCell.y!==where.y||sourceCell.stack!==(item.item?.stackSize??item.item?.field454??1))
      throw Error('Native barter offer changed');
    }
   }else if(operation==='accept'){
    if(!state.ownLocked||!state.otherLocked)throw Error('Both native barter offers must be locked');
    if(value&&offerLockRevision!==undefined&&offerLockRevision!==state.offerLockRevision)throw Error('The locked barter offer changed before acceptance');
   }
  }
  await this.peer.sendGameMessage(barterRequest({operation,targetId,itemId,value,x,y}));return{sent:true};
 }
 async transferGold({areaId,areaGeneration,actorId,targetId=OBJECT_INVALID,amount,position,placement=false,x=0,y=0,barterSerial,worldDrop}){
  const actor=this.controlledActor(areaId,areaGeneration),balance=actor.playerState?.combat?.field898;
  if(worldDrop!==undefined)this.requireInventoryWorldDrop(worldDrop,actor,targetId);
  if(actorId!==actor.id||!Number.isInteger(balance)||!Number.isInteger(amount)||amount<=0||amount>balance)throw Error('Native gold selection is stale');
  if(targetId!==OBJECT_INVALID){
   const target=this.world.registry.get(targetId),container=this.world.containers.get('C'),location=target?.inventoryLocation,ownedContainer=target?.objectType===6&&(container!==undefined&&container!==OBJECT_INVALID&&targetId===container||location?.ownerId===actor.id&&['R','I'].includes(location.channel)||container!==undefined&&container!==OBJECT_INVALID&&location?.channel==='C'&&location.ownerId===container);
   if(!target||target.replicationRemoved||!ownedContainer&&target.areaId!==areaId||![5,6,9].includes(target.objectType)||target.objectType===6&&!this.objectRules.quickbarItemInfo?.(target.item?.baseItem)?.container)throw Error('Native gold destination is unavailable');
   if(placement&&(!this.world.barter?.open||this.world.barter.serial!==barterSerial||this.world.barter.partnerId!==targetId||this.world.barter.ownLocked))throw Error('Native gold barter placement is stale or locked');
  }else if(placement)throw Error('Native gold ground placement is unavailable');
  await this.peer.sendGameMessage(goldTransferRequest({targetId,amount,position,placement,x,y}));return{sent:true};
 }
 currentContainerReceipt(receipt){
  return Number.isSafeInteger(receipt)&&receipt>0&&this.world.inventories.get('C')?.receipt===receipt;
 }
 async useInventoryItem({areaId,areaGeneration,itemId,allBackpackPages=false,backpackCell,sourceCell,targetId,worldDrop}){
  if(worldDrop!==undefined)this.requireInventoryWorldDrop(worldDrop,this.controlledActor(areaId,areaGeneration),targetId);
  if(sourceCell!==undefined)this.requireInventoryCell(itemId,sourceCell,this.controlledActor(areaId,areaGeneration).id);
  if(targetId!==undefined){
   if(!this.world.cxInventory||!sourceCell||allBackpackPages||backpackCell!==undefined||
      !Number.isInteger(targetId)||targetId<0||targetId>=0x100000000||targetId===OBJECT_INVALID)
    throw Error('Invalid inventory item target');
   return this.useItem({areaId,areaGeneration,itemId,propertyIndex:0,variant:255,targetId});
  }
  const use=()=>this.interact({areaId,areaGeneration,targetId:itemId,action:'object.use'});
  if(!allBackpackPages&&backpackCell===undefined)return use();
  // A combined-grid open may have waited behind a page scan. Revalidate
  // the original absolute cell in the serial command lane. The object.use
  // branch below sends synchronously up to the transport await, without
  // changing the selected inventory panel.
  const {ownerId,x,y}=backpackCell??{};
  if(!allBackpackPages||!Number.isInteger(x)||x<0||x>=10||!Number.isInteger(y)||y<0||y>=36)
   throw Error('Invalid backpack selection');
  const actor=this.controlledActor(areaId,areaGeneration);
  const item=this.world.registry.get(itemId),where=item?.inventoryLocation;
  const rows=this.world.inventories.get('R')?.entries??[];
  if(this.primaryInventoryOpen===false||actor.id!==ownerId||item?.objectType!==6||item.replicationRemoved||
     item.equipmentOwnerId!=null||where?.channel!=='R'||where.ownerId!==ownerId||where.x!==x||where.y!==y||
     !rows.some(row=>row.id===itemId&&row.x===x&&row.y===y)||
     rows.some(row=>row.id!==itemId&&row.x===x&&row.y===y))throw Error('Backpack selection changed');
  return use();
 }
 // After requireInventoryCell has matched the child and the current opening,
 // the parent must still be the same disclosed bag in the actor's inventory.
 ownsInventoryBag(ownerId,actorId){
  const bag=this.world.registry.get(ownerId),location=bag?.inventoryLocation;
  return bag?.objectType===6&&!bag.replicationRemoved&&bag.inventoryLocationStatus==='current'&&
   location?.ownerId===actorId&&['R','I'].includes(location.channel)&&
   Number.isSafeInteger(bag.inventoryAdmission)&&bag.inventoryAdmission===this.world.inventories.get('C')?.ownerAdmission&&
   !!this.objectRules?.quickbarItemInfo?.(bag.item?.baseItem)?.container;
 }
 // Selection checks run in the serialized command lane. The click can
 // predate a sort, stack update or a new opening of the same chest.
 requireInventoryCell(id,expected,actorId,allowCarriedDrag=false){
  const item=this.world.registry.get(id),where=item?.inventoryLocation;
  const {channel,ownerId,x,y,slot,stack,receipt,inventoryAdmission}=expected??{};
  const container=channel==='C',equipment=channel==='I';
  const checkAdmission=this.world.cxInventory&&inventoryAdmission!==undefined;
  const rows=this.world.inventories.get(channel)?.entries??[];
  const sameCell=row=>equipment?row.slot===slot:row.x===x&&row.y===y;
  if(this.primaryInventoryOpen===false||!['R','C','I'].includes(channel)||
     item?.objectType!==6||item.replicationRemoved||item.inventoryLocationStatus==='last-disclosed'||
     checkAdmission&&(!Number.isSafeInteger(inventoryAdmission)||inventoryAdmission<=0||inventoryAdmission!==item.inventoryAdmission)||
     channel==='R'&&item.equipmentOwnerId!=null||
     where?.channel!==channel||where.ownerId!==ownerId||!sameCell(where)||
     (container?this.world.containers.get('C')!==ownerId||!this.currentContainerReceipt(receipt):ownerId!==actorId)||
     (equipment?!Number.isInteger(slot):!Number.isInteger(x)||!Number.isInteger(y))||
     (stack!==undefined&&stack!==(item.item?.stackSize??item.item?.field454??1))||
     rows.some(row=>row.id!==id&&sameCell(row)))throw Error('Inventory selection changed');
  if(rows.some(row=>row.id===id&&sameCell(row)))return;
  // An ordinary drag may outlive the original single-page GUI grid.
  if(!checkAdmission&&allowCarriedDrag&&channel==='R'&&Number.isInteger(this.primaryInventoryPanel)&&
     Math.floor(y/6)!==this.primaryInventoryPanel&&!rows.some(row=>row.id===id))return;
  throw Error('Inventory selection changed');
 }
 async itemAction({areaId,areaGeneration,itemId,operation,slot,x=255,y=255,position,destinationId,amount,allBackpackPages=false,containerReceipt,targetItemId,sourceCell,targetCell,destinationReceipt,destinationCell,worldDrop}){
  const actor=this.controlledActor(areaId,areaGeneration),item=this.world.registry.get(itemId),location=item?.inventoryLocation;
  if(worldDrop!==undefined)this.requireInventoryWorldDrop(worldDrop,actor);
  if(item?.objectType!==6||item.replicationRemoved)throw new Error('Native item is unavailable');
  const cx=this.world.cxInventory===true&&!allBackpackPages;
  const checkSelection=()=>{
   if(this.world.cxInventory&&operation==='split'&&
      (sourceCell?.inventoryAdmission===undefined||!Number.isSafeInteger(sourceCell.stack)||sourceCell.stack<2))
    throw Error('Inventory selection changed');
   if(destinationCell!==undefined){
    if(!cx||!sourceCell||!['move','unequip'].includes(operation)||destinationCell?.channel!=='R'||
       destinationId===itemId||!this.objectRules.quickbarItemInfo?.(this.world.registry.get(destinationId)?.item?.baseItem)?.container)
     throw Error('Inventory bag destination is unavailable');
    this.requireInventoryCell(destinationId,destinationCell,actor.id);
   }
   if(sourceCell!==undefined)this.requireInventoryCell(itemId,sourceCell,actor.id,!allBackpackPages&&operation==='move'&&destinationId===actor.id);
   if(targetCell!==undefined)this.requireInventoryCell(targetItemId,targetCell,actor.id);
   if(destinationReceipt!==undefined&&(this.world.containers.get('C')!==destinationId||!this.currentContainerReceipt(destinationReceipt)))
    throw Error('Loot container changed');
  };
  checkSelection();
  // Canonical objects outlive grid membership. A cached object alone cannot
  // authorize a combined-grid action after closing and reopening the window.
  const requireBackpackRow=(id,expected)=>{
   const current=this.world.registry.get(id),where=current?.inventoryLocation;
   const rows=this.world.inventories.get('R')?.entries??[];
   if(!current||current.replicationRemoved||current.equipmentOwnerId!=null||where?.channel!=='R'||where.ownerId!==actor.id||
      where.x!==expected.x||where.y!==expected.y||
      !rows.some(row=>row.id===id&&row.x===where.x&&row.y===where.y)||
      rows.some(row=>row.id!==id&&row.x===where.x&&row.y===where.y))
    throw Error('Backpack selection changed');
  };
  let mergeLocation;
  if(allBackpackPages&&location?.channel==='R')requireBackpackRow(itemId,location);
  const equipped=item.equipmentOwnerId===actor.id,owned=equipped||location?.ownerId===actor.id&&['R','I'].includes(location.channel),container=this.world.containers.get('C'),fromContainer=container!==undefined&&container!==OBJECT_INVALID&&location?.channel==='C'&&location.ownerId===container;destinationId??=actor.id;
  const automaticTake=cx&&fromContainer&&operation==='move'&&sourceCell?.channel==='C'&&containerReceipt!==undefined&&
   destinationId===OBJECT_INVALID&&x===255&&y===255;
  if(destinationId!==actor.id&&!automaticTake&&destinationCell===undefined&&
     (destinationId!==container||container===OBJECT_INVALID||container===undefined))throw new Error('Native destination container is not open');
  let packet;
  if(containerReceipt!==undefined&&(operation!=='move'||destinationId!==actor.id&&!automaticTake||!fromContainer||
     !this.currentContainerReceipt(containerReceipt)||!this.world.inventories.get('C').entries.some(row=>row.id===itemId)))throw new Error('Loot container changed');
  if(operation==='pickup'){
   if(owned||item.equipmentOwnerId!=null||!fromContainer&&item.areaId!==areaId)throw new Error('Native pickup item is unavailable');
   packet=pickupItemRequest({itemId,destinationId:actor.id,x,y});
  }else{
   const ownedContainer=fromContainer&&this.world.registry.get(container)?.inventoryLocation?.ownerId===actor.id;
   const cxMerge=cx&&operation==='merge'&&itemId!==targetItemId&&sourceCell&&targetCell;
   if(!owned&&!(fromContainer&&(operation==='move'||cxMerge))&&!(ownedContainer&&operation==='split'))throw new Error('Native inventory item is unavailable');
   if(operation==='learn')packet=learnScrollRequest({itemId});
   else if(operation==='merge'){
    const target=this.world.registry.get(targetItemId),targetLocation=target?.inventoryLocation;
    const backpack=location?.channel==='R'&&location.ownerId===actor.id&&targetLocation?.channel==='R'&&targetLocation.ownerId===actor.id;
    if((!backpack&&!cxMerge)||target?.objectType!==6||target.replicationRemoved||
       !Number.isInteger(item.item?.baseItem)||item.item.baseItem!==target.item?.baseItem)
     throw Error('Native merge requires two matching backpack items');
    if(allBackpackPages){
     mergeLocation=targetLocation;
     requireBackpackRow(targetItemId,mergeLocation);
    }
    packet=mergeItemRequest({targetItemId,itemId});
   }else if(operation==='split'){
    if(!Number.isInteger(amount)||amount<1||amount>Math.min(65535,item.item.stackSize??item.item.field454??0))throw Error('Native item split amount is unavailable');
    packet=splitItemRequest({itemId,amount});
   }else if(operation==='toggle')packet=toggleItemEquipmentRequest({itemId});
   else if(operation==='equip'){
    if(!Number.isInteger(slot)||slot<=0||slot>0x20000||(slot&(slot-1))!==0)throw new Error('Native equipment slot is unavailable');
    packet=equipItemRequest({itemId,slot,destinationId:actor.id});
   }else if(operation==='unequip'){
    if(!equipped)throw new Error('Native equipped item is unavailable');
    packet=unequipItemRequest({itemId,destinationId,x,y});
   }else if(operation==='move'){
    if(location.channel!=='R'&&!fromContainer)throw new Error('Native repository item is unavailable');
    packet=moveItemRequest({itemId,destinationId,x,y});
   }else if(operation==='drop')packet=dropItemRequest({itemId,position:position??actor.replicated.position});
   else throw new Error('Native item action is unavailable');
  }
  const backpackMove=allBackpackPages&&operation==='move'&&location?.channel==='R'&&destinationId===actor.id;
  if(operation==='move')this.primaryInventoryPageScope=null;
  if(backpackMove){
   // The server selects the moved item's page and publishes its new
   // coordinates. Its next selection is unknown until the move runs.
   this.primaryInventoryPanel=undefined;
  }else if(allBackpackPages){
   // Select the affected repository page on the server while retaining
   // every page already displayed by the client.
   const placed=destinationId===actor.id&&['move','unequip'].includes(operation)&&y>=0&&y<36;
   const page=placed?Math.floor(y/6):location?.channel==='R'?Math.floor(location.y/6):-1;
   if(page>=0&&page<6&&page!==this.primaryInventoryPanel){
    await this.peer.sendGameMessage(inventoryPanelRequest({panel:page}));
    if(this.controlledActor(areaId,areaGeneration).id!==actor.id)throw new Error('Native inventory controlled actor changed');
     this.primaryInventoryPanel=page;
     checkSelection();
     if(location?.channel==='R')requireBackpackRow(itemId,location);
    if(mergeLocation)requireBackpackRow(targetItemId,mergeLocation);
    if(containerReceipt!==undefined&&(!this.currentContainerReceipt(containerReceipt)||
       !this.world.inventories.get('C')?.entries.some(row=>row.id===itemId)))throw Error('Loot container changed');
   }
  }
  // Native server455f50 queues the action. No local CanUseItem, cursed-item,
  // slot fit, ownership transfer, stack split, equip or drop is performed.
  if(operation==='pickup'&&this.world.cxInventory){
   const request=this.world.beginPickup(actor,item);
   try{await this.peer.sendGameMessage(packet);}
   catch(error){this.world.finishPickup(request,false);throw error;}
   this.world.finishPickup(request,true);
  }else await this.peer.sendGameMessage(packet);
  return{sent:true};
 }
 movementSequenceFor(actor,provided,owner){
  if(!this.stockMovementSequence)return ((this.movementSequences.get(actor.id)??0)+1)&255;
  const current=this.world.nativeClockOwnerTransport(actor);
  if(!Number.isInteger(provided)||provided<0||provided>255||!owner||current?.physicalCurrent!==true||
   owner.connection!==current.connection||owner.epoch!==current.epoch||owner.physicalToken!==current.physicalToken)
   throw new Error('Movement sequence belongs to an old controlled creature');
  return provided;
 }
 rememberMovementSequence(actor,sequence){
  if(!this.stockMovementSequence)this.movementSequences.set(actor.id,sequence);
 }
 async interact({areaId,areaGeneration,targetId,action,run=true,position=null,sequence:providedSequence,sequenceOwner,clientPath=false,fractional=0}){
  const actor=this.controlledActor(areaId,areaGeneration);
  const target=this.world.registry.get(targetId),ownedItem=action==='object.use'&&target?.objectType===6&&target.inventoryLocation?.ownerId===actor.id;
  if(!target||!ownedItem&&target.areaId!==areaId||target.replicationRemoved)throw new Error('Native interaction target is unavailable');
  let packet;
  if(action==='door.transition'){
   const state=networkDoorClickState(target);
   if(target.objectType!==10||state===null||state===0||!target.replicated?.hasTransition)throw new Error('Native door transition is unavailable');
  }
  if(action==='trigger.transition'||action==='door.transition'&&position!==null){
   // The Interact service supplies the actual targeted walk point for both.
   // Legacy frontend approach geometry is optional, not a protocol startup
   // dependency. Native frontends will supply their native-selected approach
   // through the separate input adapter; this fallback preserves old behavior.
   if(action==='trigger.transition'&&(target.objectType!==7||!target.replicated?.hasTransition||target.replicated?.isTrap))throw Error('Native transition trigger is unavailable');
   let destination=position;
   if(destination===null){const {networkTriggerSurface}=await import('../src/network_trigger.js');destination=networkTriggerSurface(target)?.destination;}
   if(!Array.isArray(destination)||destination.length!==3||!destination.every(Number.isFinite))throw Error('Native transition trigger approach is unavailable');
   // Client click1406f02c0 copies the non-trap trigger ID at1406f0660,
   // passes it at1406f0cf3 to ground input1406f3650, and its waypoint sender
   //1407c0970 retains that target. Walking into the polygon without this ID
   // does not request the server's transition action.
   const sequence=this.movementSequenceFor(actor,providedSequence,sequenceOwner);
   if(this.stockMovementSequence&&typeof clientPath!=='boolean')throw new Error('Invalid native waypoint request');
   this.rememberMovementSequence(actor,sequence);
   packet=walkToWaypointRequest({areaId,position:destination,targetId:target.id,sequence,run:waypointRuns(actor,run),clientPath:this.stockMovementSequence&&clientPath,fractional:this.stockMovementSequence?fractional:0});
  }else if(action==='door.open'||action==='door.close'){
   if(target.objectType!==10)throw new Error('Native door target is unavailable');
   packet=doorActionRequest({targetId,action:action==='door.open'?21:22});
  }else if(action==='door.transition'){
   // Original click wrappers6efca0/6efec0 send the door position/ID with
   // sequence0 and no client path. Native server action processing owns
   // approach, transition scripts and any resulting area change.
   packet=walkToWaypointRequest({areaId,position:target.replicated.position,targetId,sequence:0,run,clientPath:false,fractional:0});
  }else if(action==='conversation.start')packet=talkToRequest({targetId});
  else if(action==='object.use')packet=useObjectRequest({targetId,flag0:false,flag1:target.objectType===9});
  else if(action==='combat.attack')packet=attackRequest({targetId});
  else throw new Error('Native interaction request is not implemented');
  await this.peer.sendGameMessage(packet);return{sent:true};
 }
 async walkTo({areaId,areaGeneration,position,run=true,sequence:providedSequence,sequenceOwner,clientPath=false,fractional=0}){
  const actor=this.controlledActor(areaId,areaGeneration);
  const sequence=this.movementSequenceFor(actor,providedSequence,sequenceOwner);
  if(this.stockMovementSequence&&typeof clientPath!=='boolean')throw new Error('Invalid native waypoint request');
  const packet=walkToWaypointRequest({areaId,position,sequence,run:waypointRuns(actor,run),clientPath:this.stockMovementSequence&&clientPath,fractional:this.stockMovementSequence?fractional:0});
  this.rememberMovementSequence(actor,sequence);
  await this.peer.sendGameMessage(packet);return{sequence};
 }
 async walkGroup({areaId,areaGeneration,position,run=false,selectionIds,sequence:providedSequence,sequenceOwner,fractional=0,targetId=OBJECT_INVALID}){
  const actor=this.controlledActor(areaId,areaGeneration);
  if(!this.stockMovementSequence||!Array.isArray(selectionIds)||!selectionIds.length||
   !selectionIds.every(id=>Number.isInteger(id)&&id>=0&&id<=0xffffffff))
   throw new Error('Native group movement requires current selected objects');
  const sequence=this.movementSequenceFor(actor,providedSequence,sequenceOwner);
  const dm=this.world.gameMasterPermission?.permission===1&&this.#hasAdmittedDmRole();
  const recipients=selectionIds.filter(id=>{
   const target=this.world.registry.get(id);
   if(target?.objectType!==5||target.areaId!==areaId||target.replicationRemoved||target.destroyed)return false;
   const takesCommands=target.replicated?.takesCommands;
   return takesCommands===true||takesCommands===undefined&&dm;
  });
  const packet=groupWaypointRequest({areaId,position,run,sequence,fractional,targetId,recipients});
  await this.peer.sendGameMessage(packet);return{sent:true,sequence};
 }
 async keyboardMove({areaId,areaGeneration,actorId,operation,position,heading,flags,transmit=true,sequence:providedSequence,sequenceOwner}){
  const actor=this.controlledActor(areaId,areaGeneration);
  if(actor.id!==actorId)throw new Error('Keyboard input belongs to an old controlled creature');
  let packet,sequence;
  if(operation==='drive'){
   if(typeof transmit!=='boolean')throw new Error('Invalid native drive transmission flag');
   if(this.stockMovementSequence&&!transmit)throw new Error('Native local drive previews reserve movement without transport');
   sequence=this.movementSequenceFor(actor,providedSequence,sequenceOwner);
   const request={areaId,position,heading,flags,sequence};
   if(!transmit){
    validateDriveControlRequest(request);
    this.rememberMovementSequence(actor,sequence);
    return{sent:false,sequence};
   }
   packet=driveControlRequest(request);
   this.rememberMovementSequence(actor,sequence);
  }else if(operation==='ready-waypoint'&&this.stockMovementSequence){
   sequence=this.movementSequenceFor(actor,providedSequence,sequenceOwner);
   packet=walkToWaypointRequest({areaId,position,sequence,run:false});
  }else if(operation==='stop')packet=abortDriveRequest();
  else if(operation==='turn')packet=driveOrientationRequest({orientation:position});
  else throw new Error('Invalid native keyboard operation');
  await this.peer.sendGameMessage(packet);return{sent:true,...(sequence===undefined?{}:{sequence})};
 }
 exportCharacter(){
  if(this.closed||!['playing','area-loading'].includes(this.phase)||!this.characterConfirmed||!this.persistCharacter)throw new Error('Native character export is unavailable');
  if(this.characterExportPromise)return this.characterExportPromise;
  if(this.exportUncertain)throw new Error('The previous character export is still awaiting its server reply');
  let pending;const reply=new Promise((resolve,reject)=>{pending={resolve,reject};});this.pendingCharacterExport=pending;
  pending.timer=setTimeout(()=>{if(this.pendingCharacterExport!==pending)return;this.pendingCharacterExport=null;this.exportUncertain=true;this.diagnose({code:'network.character-export-timeout',reason:'The server character export did not arrive before the save deadline'});pending.reject(new Error('Timed out waiting for the server character export; the connection remains open'));},this.characterExportTimeoutMs);
  Promise.resolve().then(()=>this.peer.sendGameMessage(characterExportRequest())).catch(error=>{if(this.pendingCharacterExport!==pending)return;clearTimeout(pending.timer);this.pendingCharacterExport=null;pending.reject(error);});
  this.characterExportPromise=reply.finally(()=>{this.characterExportPromise=null;});return this.characterExportPromise;
 }
 disconnect(){
  if(this.disconnectPromise)return this.disconnectPromise;
  // Mark closed immediately, so outstanding resource I/O cannot upload or
  // publish state after cancellation. Peer cleanup has its own serial queue.
  this.finish();this.disconnectPromise=Promise.resolve().then(()=>this.peer.disconnect());return this.disconnectPromise;
 }
 finish(){
  if(this.closed)return;
  this.nativeCxDevice=null;
  this.#peerAdmitted=false;
  this.#ordinaryConnection=false;
  this.#dmCreatorPalettes=null;
  this.#dmChooserAreas=null;
  this.#dmObjectDebug?.clear();
  this.#dmObjectDebug = null;
  this.setDebugAssertObserver(null);
  this.#itemExamines.clear();
  this.world.clearPickupRequests();
  this.portalTransfer.dispose();if(this.pendingLevelUp){clearTimeout(this.pendingLevelUp.timer);this.pendingLevelUp.reject(Error('Connection closed before level-up completed'));this.pendingLevelUp=null;}this.levelUpDraft=null;this.closed=true;this.phase='closed';
  // Connection-owned documents survive area changes, never a closed Alloy
  // connection. Drop them before publishing the terminal state to listeners.
  if(this.captureNuiDestroySerial||this.nativeNuiLayoutRecovery)this.world.nui.clear();
  this.resources.close?.();if(this.pendingCharacterExport){clearTimeout(this.pendingCharacterExport.timer);this.pendingCharacterExport.reject(new Error('Connection closed before the character export completed'));this.pendingCharacterExport=null;}this.character?.fill(0);this.character=null;this.resolver=null;this.objectRules={};this.identity.dispose();this.build.dispose();this.emit('state',this.state());this.emit('closed');
 }
}
