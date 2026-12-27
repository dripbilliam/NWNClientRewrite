import {GameObjectArray,GAME_OBJECT_TYPE,OBJECT_INVALID,EXTERNAL_OBJECT} from './game_object_array.js';
import {runtimeDiagnostics} from './runtime_diagnostics.js';
import {applyPlayerState} from './network_player_state_store.js';
import {applyNetworkDoorOpenState} from './network_door.js';
import {nextNetworkTrapPresentation} from './network_trap_presentation.js';
import {nativeCosf,nativeSinf} from './native_math.js';
import {networkAttackAnimationRecords} from './network_attack_animation.js';
import {applyClientItemUses,applyItemPropertyUseUpdate,mergeNetworkItem} from './network_item_uses.js';
import {emptyQuickbarButton} from './quickbar.js';
import {networkCastReleaseBase,networkCastAnimationRecord} from './network_cast_animation.js';
import {mergeNetworkAbilityCache} from './network_spell_gain.js';
import {applyNetworkAssociateState} from './network_associates.js';
import {applyNetworkParty} from './network_party.js';
import {setCustomToken} from './custom_tokens.js';
import {scriptStringBytes} from './script_string.js';
import {applyNetworkAutomap} from './network_automap.js';
import {NuiState} from './nui_state.js';
import {applyAreaWeather} from './network_area_weather.js';
import {applyAreaStaticLighting} from './network_area_static_lighting.js';
import {applyAreaWind} from './network_area_wind.js';
import {applyNetworkBarter,retireNetworkBarter} from './network_barter.js';
import {applyInventoryEquipmentResult,setClientEquipmentSlot} from './network_equipment_cache.js';
import {GuiPanelAccess} from './network_gui_panel_access.js';
import {EntityDisclosureLifetimes} from './network_entity_lifetimes.js';
import {mergeNativeSkillAdmission} from './network_skill_admission.js';
import {NetworkInventoryWindows} from './network_inventory_window_status.js';
import {validGameMasterPermission,DM_PERMISSION_SOURCE,normalConnectionPermission} from './network_dm_permission.js';
import {stagePlayerRoster} from './network_player_roster.js';
import {stageNativeActorName} from './network_actor_name_state.js';
import {NativeClientClockLifecycle} from './network_client_clock_lifecycle.js';
import {consumeOrderedObjectUpdateMessage} from './network_game_messages.js';

const orderedObjectUpdateArea=Symbol();
function revokeInventoryLocation(item){
 item.inventoryLocation=null;
 if(item.inventoryAdmission!=null)item.inventoryAdmission=null;
}
// Without animation/orientation/effect handlers ahead of 783196 this
// known-CNWCCreature U necessarily reaches the stock +b4 clear. The
// admitted nonposition bits read fields after that point (783a7a onward).
const retainedPositionSafeMask=0x3ff41;
const exactRetainedPositionUpdate=record=>Number.isInteger(record.mask)&&
  (record.mask&retainedPositionSafeMask)===record.mask&&
  (!(record.mask&1)||Array.isArray(record.state?.position)&&record.state.position.length===3&&record.state.position.every(Number.isFinite));
const immutableActorName=value=>{
 if(value&&typeof value==='object'&&!Object.isFrozen(value)){for(const child of Object.values(value))immutableActorName(child);Object.freeze(value);}
 return value;
};

// A connection owns its client proxies. No ModuleSession, script VM, AI,
// combat resolver or ID allocator runs when importing server state.
export class NetworkWorld {
 #gameObjectCacheBits;
 #inviteTarget;
 #boundInviteSerial;
 #inviteDepartures;
 #actorNameStates;
 #actorNameHistoryComplete;
 #actorNameSequence;
 #clockLifecycle;
 #clockLifecycleRecords;
 #creatureReentries;
 #creatureAdmissionAppearance;
 #animationDepartures;
 #animationReturnRows;
 #retainedPositionArms;
 #retainedPositionMarks;
 #clockLifecycleFailures;
 #primaryContainerReceipt;
 #inventorySerial=0;
 #pickupRequests=new Map();
 #debugAssertObserver;
 #areaLightTiles;
 #rawObjectChanges=null;
 #rawObjectsNeedScan=true;
 #rawMovementSources=new WeakMap();
 constructor({onDiagnostic=d=>runtimeDiagnostics.record(d.code,d.reason,d),onDebugAssert=null,gameObjectCacheBits=16}={}){
  if(!Number.isInteger(gameObjectCacheBits)||gameObjectCacheBits<12||gameObjectCacheBits>20)throw new RangeError('Invalid game object cache size');
  this.#gameObjectCacheBits=gameObjectCacheBits;
  this.#debugAssertObserver=onDebugAssert;
  this.onDiagnostic=onDiagnostic;
  this.reset();
 }
 reset(){
  this.clearPickupRequests();
  this.#areaLightTiles=new WeakMap();this.#creatureAdmissionAppearance=new WeakMap();this.#animationDepartures=new WeakMap();this.#animationReturnRows=new Map();this.#retainedPositionArms=new Map();this.#retainedPositionMarks=new WeakMap();this.#creatureReentries=new WeakMap();this.#rawObjectChanges=null;this.#rawObjectsNeedScan=true;this.#rawMovementSources=new WeakMap();this.#primaryContainerReceipt=null;this.#clockLifecycle=new NativeClientClockLifecycle({owner:this,recordHistoryComplete:true,externalRegistryHistoryComplete:true});this.#clockLifecycleRecords=new WeakMap();this.#clockLifecycleFailures=0;this.#actorNameStates=new WeakMap();this.#actorNameHistoryComplete=true;this.#actorNameSequence=0;this.playerRosterKnown=false;this.gameMasterPermission=null;this.inventoryWindows=new NetworkInventoryWindows();this.entityDisclosures??=new EntityDisclosureLifetimes();this.entityDisclosures.reset();this.guiPanelAccess=new GuiPanelAccess();this.partyListRevision=0;this.partyInviteNotice=null;this.#retireInvitation();this.spellTargetingOverrides=new Map();this.scriptTargeting=null;this.scriptTargetingData=null;this.scriptTargetVersion=0;this.nui=new NuiState();this.store=null;this.registry=new GameObjectArray({clientMode:true,cacheBits:this.#gameObjectCacheBits});this.module=null;this.areaId=OBJECT_INVALID;this.entry=null;this.time={};this.controls=new Map();this.players=new Map();this.party=[];this.inventories=new Map();this.containers=new Map();this.quickbar=Array.from({length:36},emptyQuickbarButton);this.presentationChanges=[];this.localObjectId=OBJECT_INVALID;this.journal={entries:new Map(),worldEntries:new Map(),loaded:false};this.customTokens={records:[]};this.tlkOverrides=new Map();this.tlkOverrideVersion=0;this.playerAttitudes=new Map();this.mapPins=new Map();this.timing=null;this.barter={open:false,serial:0};}
 // The renderer bridge takes this accumulator when it plans a snapshot.
 // Later mutations stay in a fresh set while that snapshot awaits its ACK.
 takeRawWorldObjectChanges(){
  const changed=this.#rawObjectsNeedScan?null:this.#rawObjectChanges;
  this.#rawObjectChanges=new Set();
  this.#rawObjectsNeedScan=false;
  return changed;
 }
 rawMovementSource(event){return this.#rawMovementSources.get(event);}
 acceptedAreaLightTiles(message){return this.#areaLightTiles.get(message)??null;}
 retainedPositionMark(event){return this.#retainedPositionMarks.get(event)??null;}
 #trackRawObject(id){this.#rawObjectChanges?.add(id);}
 #scanRawObjects(){this.#rawObjectsNeedScan=true;}
 // A 12/5 or 12/6 reply names only the item and GUI. Reserve its place
 // before sending, so a reply racing send completion cannot re-arm a ghost.
 // Retired requests keep their wire order without retaining object references.
 beginPickup(actor,item){
  const request={id:item.id,actor:actor.id,area:this.areaId,sent:false,
   actorLifetime:this.entityDisclosures.token(actor),itemLifetime:this.entityDisclosures.token(item),
   retired:item.inventoryLocation!=null||item.areaId!==this.areaId};
  const requests=this.#pickupRequests.get(item.id)??[];
  requests.push(request);this.#pickupRequests.set(item.id,requests);
  return request;
 }
 finishPickup(request,sent){
  const requests=this.#pickupRequests.get(request.id),index=requests?.indexOf(request)??-1;
  if(index<0)return;
  if(sent)request.sent=true;else requests.splice(index,1);
  this.#refreshPickup(request.id);
 }
 #refreshPickup(id,withdraw=false){
  const requests=this.#pickupRequests.get(id);
  if(!requests)return;
  const actor=this.registry.get(this.localObjectId),item=this.registry.get(id);
  const ground=!withdraw&&actor?.areaId===this.areaId&&item?.areaId===this.areaId&&
   item.objectType===GAME_OBJECT_TYPE.item&&item.inventoryLocation==null&&item.equipmentOwnerId==null;
  let pending=false;
  for(const request of requests){
   if(!ground||request.actor!==this.localObjectId||request.area!==this.areaId||
      request.actorLifetime===null||request.actorLifetime!==this.entityDisclosures.existingToken(actor)||
      request.itemLifetime===null||request.itemLifetime!==this.entityDisclosures.existingToken(item))request.retired=true;
   if(request.sent&&!request.retired)pending=true;
  }
  if(!requests.length)this.#pickupRequests.delete(id);
  if(!item?.item||pending===Boolean(item.item.ghost))return;
  if(pending)item.item.ghost=true;else delete item.item.ghost;
  this.#trackRawObject(id);
 }
 #withdrawPickups(){
  for(const id of this.#pickupRequests.keys())this.#refreshPickup(id,true);
 }
 clearPickupRequests(){
  this.#withdrawPickups();
  this.#pickupRequests.clear();
 }
 beginClientConnection(connectionType){
  const value=normalConnectionPermission(connectionType);if(!value)return false;
  // Native254ed0 resets normal16 permission on both connection-start paths.
  // This is client initialization, not received stats or an actor override.
  this.gameMasterPermission=value;return true;
 }
 // 36/3 carries text only. The controlled creature's party update supplies
 // the target, in either order. Keep this association across hidden HUDs.
 #retireInvitation(){
  this.#inviteTarget=null;
  this.#boundInviteSerial=this.partyInviteNotice?.serial??0;
  this.#inviteDepartures=null;
 }
 #observeInvitation(){
  const actor=this.registry.get(this.localObjectId),party=actor?.replicated?.party;
  const inviter=party?.field7D8;
  if(actor?.replicationRemoved||!party?.field7DC||!Number.isInteger(inviter)||inviter===OBJECT_INVALID){
   this.#inviteTarget=null;
   return;
  }
  if(this.#inviteTarget?.inviter===inviter)return;
  this.#inviteTarget={inviter,actorId:actor.id};
  this.#bindInvitation();
 }
 // Preserve explicit departures while 36/3 is still waiting for a target.
 // The next notice starts a new lifetime, including for a reused actor ID.
 #noteInvitationDeparture(player){
  if(!player||!this.partyInviteNotice||this.partyInviteNotice.serial<=this.#boundInviteSerial)return;
  const id=player.character?.id??player.objectId;
  if(Number.isInteger(id)&&id!==OBJECT_INVALID)(this.#inviteDepartures??=new Set()).add(id);
 }
 #bindInvitation(){
  const target=this.#inviteTarget;
  if(!target)return;
  // Flags can arrive first and their sender can leave before 36/3.
  // Consume that notice on its original target even when replies are barred.
  const serial=this.partyInviteNotice?.serial;
  if(!target.serial&&serial>this.#boundInviteSerial){
   target.serial=this.#boundInviteSerial=serial;
   if(this.#inviteDepartures?.has(target.inviter))target.withdrawn=true;
   this.#inviteDepartures=null;
  }
  if(target.withdrawn)return;
  if(target.inviterPlayerId===undefined){
   for(const [id,player] of this.players){
    if((player.character?.id??player.objectId)===target.inviter){target.inviterPlayerId=id;break;}
   }
  }else{
   const player=this.players.get(target.inviterPlayerId);
   if((player?.character?.id??player?.objectId)!==target.inviter){
    // The server can retain the pending flag after deleting the sender.
    target.withdrawn=true;
    return;
   }
  }
 }
 get activePartyInvitation(){
  const target=this.#inviteTarget,notice=this.partyInviteNotice;
  if(!notice||!target||target.withdrawn||target.serial!==notice.serial||target.actorId!==this.localObjectId)return null;
  return {...notice,inviter:target.inviter,inviterPlayerId:target.inviterPlayerId};
 }
 apply(message){
  if(message.kind==='game-master-permission'){
   if(!validGameMasterPermission(message))throw Error('Invalid received native game-master permission');
   const actor=this.registry.get(this.localObjectId),target=actor?.objectType===GAME_OBJECT_TYPE.creature&&!actor.replicationRemoved?actor:null;
   const cleared=target&&message.permission===0?mergeNativeSkillAdmission(target.clientSkillAdmission,message,'permission'):null;
   // Connection permission is current even without a creature; the original
   // does not replay its stats110 clear onto a later controlled actor.
   this.gameMasterPermission={permission:message.permission,field114:message.field114,parameter:message.parameter,source:DM_PERMISSION_SOURCE};
   if(cleared){target.clientSkillAdmission=cleared;this.#trackRawObject(target.id);}
   return true;
  }
  if(message.kind==='placeable-highlight-admission'){
   // Original 7a70c0 resolves only a typed, existing placeable receiver.
   const object=this.registry.get(message.objectId);
   if(object?.objectType!==GAME_OBJECT_TYPE.placeable||typeof message.admitted!=='boolean')return false;
   object.replicated??={};
   // Placeable Useable is the same live BOOL as +11c. Keep its wire bit shape.
   object.replicated.field264=Number(message.admitted);
   object.replicated.nativeHighlightAdmission=message.admitted;this.#trackRawObject(object.id);
   return true;
  }
  if(message.kind==='inventory-window-status'){this.#scanRawObjects();return this.inventoryWindows.observe(this,message);}
  if(message.kind==='gui-panel-disabled'||message.kind==='gui-panel-popup')return this.guiPanelAccess.observe(message);
  if(message.kind==='inventory-result'){
   this.#scanRawObjects();
   if(message.operation==='pickup'&&!message.alternate&&typeof message.success==='boolean'&&this.#pickupRequests.has(message.itemId)){
    this.#pickupRequests.get(message.itemId).shift();
    this.#refreshPickup(message.itemId);
    return true;
   }
   return applyInventoryEquipmentResult(this,message);
  }
  if(message.kind==='item-property-update-uses'){
   const object=this.registry.get(message.itemId);
   if(object?.objectType!==GAME_OBJECT_TYPE.item||!object.item||object.replicationRemoved)return false;
   if(!applyItemPropertyUseUpdate(object.item,message))return false;
   this.#trackRawObject(object.id);
   return true;
  }
  if(message.kind==='item-text-bubble-override'){
   const object=this.registry.get(message.itemId);
   if(object?.objectType!==GAME_OBJECT_TYPE.item||!object.item)return false;
   object.item.field2b8=message.mode;object.item.field2c0=message.text;this.#trackRawObject(object.id);return true;
  }
  if(message.kind==='party-invite-notice'){
   this.partyInviteNotice={name:message.name,serial:(this.partyInviteNotice?.serial??0)+1};
   this.#inviteDepartures=null;
   this.#bindInvitation();
   return true;
  }
  if(message.kind.startsWith('barter-')&&message.kind!=='barter-reject'){
   if(message.kind==='barter-start'||message.kind==='barter-close')this.#scanRawObjects();
   return applyNetworkBarter(this,message);
  }
  if(message.kind==='script-targeting'){this.scriptTargetVersion=(this.scriptTargetVersion??0)+1;this.scriptTargeting=message.objectMask?{...message,version:this.scriptTargetVersion,areaId:this.areaId,actorId:this.localObjectId}:null;return true;}
  if(message.kind==='script-targeting-data'){this.scriptTargetingData={...message};return true;}
  if(message.kind==='spell-targeting-data'){this.spellTargetingOverrides.set(message.spellId,{...message});return true;}
  if(message.kind.startsWith('nui-')){this.nui??=new NuiState();return this.nui.apply(message);}
  if(message.kind==='store-open'){if(!this.store?.open){this.store={...structuredClone(message),open:true,generation:(this.store?.generation??0)+1,page:0};this.inventories.set('M',{entries:[],panel:message.panel,pageCount:1});}return true;}
  if(message.kind==='store-close'){
   if(this.cxInventory)this.clearStoreView();
   if(this.store)this.store.open=false;
   this.inventories.delete('M');return true;
  }
  if(message.kind==='store-transaction'){if(this.store){this.store.gold=message.gold;this.store.lastTransaction={itemId:message.itemId};}return true;}
  if(message.kind==='sound-object')return this.applySoundObject(message);
  if(message.kind==='custom-token'){setCustomToken(this.customTokens,message.id,scriptStringBytes(message.text));return true;}
  if(message.kind==='tlk-overrides'){for(const {strRef,text}of message.entries){if(text.length)this.tlkOverrides.set(strRef,text);else this.tlkOverrides.delete(strRef);}if(message.entries.length)this.tlkOverrideVersion++;return true;}
  if(message.kind==='container-status'){
   const channel=message.primary?'C':'c';
   const view={entries:[],pageCount:1,ownerId:message.targetId};
   if(message.primary){
    if(this.cxInventory){
     this.#releaseContainerItems();
     // Bind this opening to one uninterrupted disclosure of the owning bag.
     // A placeable has no backpack membership.
     const owner=this.registry.get(message.targetId);
     if(owner?.inventoryAdmission!=null)view.ownerAdmission=owner.inventoryAdmission;
     view.panel=0;
    }
    this.#primaryContainerReceipt=message.targetId===OBJECT_INVALID?null:Symbol();
    view.receipt=(this.inventories.get(channel)?.receipt??0)+1;
   }
   this.containers.set(channel,message.targetId);
   this.inventories.set(channel,view);
   return true;
  }
  if(message.kind==='examine'){
   if(message.type==='item'&&!message.close){
    const item=this.registry.get(message.targetId)?.item;
    if(item){item.identified=message.identified;if(message.canUse!==undefined)item.canUse=message.canUse;this.#trackRawObject(message.targetId);}
   }
   return true;
  }
  if(message.kind==='gui-timing'){this.timing={...message,version:(this.timing?.version??0)+1};return true;}
  if(message.kind==='player-attitude'){const old=this.playerAttitudes.get(message.playerId)??{ownLikes:1,incomingLikes:1};this.playerAttitudes.set(message.playerId,{...old,...message,[(message.own??message.clear)?'ownLikes':'incomingLikes']:message.likes});return true;}
  if(message.kind==='map-pin-created'){this.mapPins.set(message.id,{...message});return true;}
  if(message.kind==='map-pin-enabled'){const pin=this.mapPins.get(message.id);if(pin)pin.enabled=message.enabled;return true;}
  if(message.kind==='map-pin-added'){
   const area=this.registry.get(this.areaId)?.state;if(!area)return false;
   area.playerMapPins=[...(area.playerMapPins??[]).filter(pin=>(pin.index>>>0)!==message.index),{index:message.index,text:message.text,position:[...message.position]}];this.#trackRawObject(this.areaId);return true;
  }
  if(message.kind==='journal'){
   const j=this.journal,m=message;if(m.operation===6)j.entries.set(m.entry.tag,{...m.entry});
   else if(m.operation===7)j.entries.delete(m.tag);
   else if(m.operation===8){const entry=j.entries.get(m.tag);if(entry)entry.picture=m.picture;}
   else if(m.operation===9){if(m.present){if(m.full)j.entries.clear();for(const e of m.entries){if(e.mask&0x4000)j.entries.delete(e.tag);else j.entries.set(e.tag,{...j.entries.get(e.tag),...e});}}j.loaded=true;}
   else if(m.operation===12)j.notification={title:m.title,quest:m.quest,changed:m.changed};
   else if(m.worldEntry)j.worldEntries.set(m.worldEntry.id,{...m.worldEntry});
   else if(m.operation===3)j.worldEntries.delete(m.worldId);
   else if(m.operation===4)for(const [id,e]of j.worldEntries)if(e.strRef===m.worldStrRef)j.worldEntries.delete(id);
   else if(m.operation===5)j.worldEntries.clear();return true;
  }
  if(message.kind==='party-list'){this.party=applyNetworkParty(this.party,message);this.partyListRevision++;return true;}
  if(message.kind==='quickbar')return this.applyQuickbar(message);
  if(message.kind==='module-info'){this.#retainedPositionArms.clear();this.#clearAnimationReturns();this.module=structuredClone(message.module);return true;}
  if(message.kind==='module-time'){Object.assign(this.time,message.changes);return true;}
  if(message.kind==='area-static-lighting'){
   this.#areaLightTiles.delete(message);
   const accepted=applyAreaStaticLighting(this,message,id=>this.#trackRawObject(id));
   if(accepted===null)return false;
   this.#areaLightTiles.set(message,accepted);
   return true;
  }
  if(message.kind==='area-weather'||message.kind==='area-wind'){
   const applied=message.kind==='area-weather'?applyAreaWeather(this,message):applyAreaWind(this,message);
   if(applied)this.#trackRawObject(this.areaId);
   return applied;
  }
  if(message.kind==='object-control'){
   this.controls.set(message.playerId,message.objectId);
   // Original GameObjectUpdate/2 ->781380 sets the controlled ID through
   // 6acc50 before looking up the creature. Party/14 only updates a roster
   // entry: it must never steal local control or fabricate a creature proxy.
   if(message.major===5&&message.minor===2){
    if(this.localObjectId!==message.objectId){
     this.#withdrawPickups();
     this.#retireInvitation();
     this.scriptTargeting=null;
     this.inventories.delete('R');
     if(this.cxInventory){this.inventoryWindows.retireAlternate(this);this.#scanRawObjects();}
     if(this.inventories.has('A')||this.inventories.has('B'))this.#scanRawObjects();
     retireNetworkBarter(this);
     this.apply({kind:'store-close'});
    }
    this.localObjectId=message.objectId;
   }
   return true;
  }
  if(message.kind==='player-list-all'||message.kind==='player-list-add'){
   const staged=stagePlayerRoster(message);
   if(this.partyInviteNotice?.serial>this.#boundInviteSerial){
    for(const [id,old] of this.players){
     const next=staged.rows.find(row=>row.playerId===id);
     if(!next&&message.kind!=='player-list-all')continue;
     if((next?.character?.id??next?.objectId)!==(old.character?.id??old.objectId))this.#noteInvitationDeparture(old);
    }
   }
   if(message.kind==='player-list-all'){this.players.clear();this.controls.clear();this.playerRosterKnown=staged.complete;}
   for(const p of staged.rows){this.players.set(p.playerId,p);this.controls.set(p.playerId,p.objectId);}
   this.#bindInvitation();
   return true;
  }
  if(message.kind==='player-list-delete'){
   this.#noteInvitationDeparture(this.players.get(message.playerId));
   this.players.delete(message.playerId);
   this.controls.delete(message.playerId);
   this.playerAttitudes.delete(message.playerId);
   this.#bindInvitation();
   return true;
  }
  if(message.kind==='client-area'){this.#retainedPositionArms.clear();this.#clearAnimationReturns();}
  if(message.kind==='object-updates'){
   const samePacketArea=consumeOrderedObjectUpdateMessage(message)&&this.areaId!==OBJECT_INVALID?this.areaId:null;
   return this.applyObjectUpdates(message.records,{complete:message.complete,[orderedObjectUpdateArea]:samePacketArea});
  }
  if(message.kind!=='client-area')return false;
  this.#scanRawObjects();
  try{
   const entry=structuredClone(message),area=entry.area,records=new Map();
   const stage=(id,type,data)=>{
    if(!Number.isInteger(id)||id<EXTERNAL_OBJECT||id>0xffffffff)throw new Error('Invalid server object ID in area information');
    const old=records.get(id)??this.registry.get(id);
    if(old&&old.objectType!==type)throw new Error('Conflicting server object types in area information');
    records.set(id,{...records.get(id),id,objectType:type,...data});
   };
   stage(area.id,GAME_OBJECT_TYPE.area,{state:area});
   for(const pin of area.mapPins)stage(pin.id,GAME_OBJECT_TYPE.waypoint,{areaId:area.id,mapPin:pin});
   for(const sound of area.sounds)stage(sound.id,GAME_OBJECT_TYPE.sound,{areaId:area.id,state:sound,nativeSoundHeight:sound.position[2]});
   for(const light of area.placeableLights)stage(light.id,GAME_OBJECT_TYPE.placeable,{areaId:area.id,lightState:light});
   for(const placeable of area.staticPlaceables)stage(placeable.id,GAME_OBJECT_TYPE.placeable,{areaId:area.id,staticState:placeable});
   // HandleServerToPlayerArea76d910 explicitly reattaches the existing
   // controlled creature and sets the transmitted entry pose. Subsequent
   // updates can omit an area bit and an A record for that same object.
   const controlled=this.registry.get(this.localObjectId);
   if(controlled?.objectType===GAME_OBJECT_TYPE.creature)stage(controlled.id,GAME_OBJECT_TYPE.creature,{areaId:area.id,replicationRemoved:false,replicated:{...controlled.replicated,position:[...entry.position],orientation:[nativeCosf(entry.facing),nativeSinf(entry.facing),0]}});
   // Validate all explicit IDs through the existing native-compatible table
   // before committing; a rejected record must not leave half an area loaded.
   const staged=new GameObjectArray({clientMode:true});
   for(const record of records.values())if(staged.addObjectAtPos(record.id,{...record}).status!==0)throw new Error('Server area object ID cannot be registered');
   // Native area teardown7e7770 stops/deletes its type16 objects before
   // loading the new area. Preserve unrelated creature/item/party proxies.
   const previousArea=this.registry.get(this.areaId)?.state;
   for(const old of [...this.registry.objects.values()])if(old.objectType===GAME_OBJECT_TYPE.sound&&old.areaId===this.areaId)this.registry.delete(old.id);
   if(previousArea?.sounds)previousArea.sounds=[];
   this.#areaLightTiles=new WeakMap();
   for(const record of records.values()){
    const old=this.registry.get(record.id);
    // A fresh 4/1 lamp list establishes this area's initial lit set. Do
    // not carry a previous visit's 4/5 or 5/1 switch over that baseline.
    if(record.objectType===GAME_OBJECT_TYPE.placeable&&old?.replicated)delete old.replicated.lightOn;
    if(old)Object.assign(old,record);else this.registry.addObjectAtPos(record.id,record);
   }
   if(this.cxInventory){this.#releaseContainerItems();this.clearStoreView();this.inventoryWindows.retireAlternate(this);}
   this.#withdrawPickups();
   this.#retireInvitation();
   this.#primaryContainerReceipt=null;
   retireNetworkBarter(this);this.scriptTargeting=null;this.containers.clear();this.inventories.delete('C');this.inventories.delete('c');this.store=null;this.inventories.delete('M');this.mapPins=new Map(area.mapPins.map(pin=>[pin.id,{...pin}]));this.areaId=area.id;this.entry={loadingScreen:entry.loadingScreen,position:entry.position,facing:entry.facing,flag:entry.flag};this.time={...area.time};return true;
  }catch(error){this.onDiagnostic({code:'network.area-import-failed',reason:error.message});throw error;}
 }
 #soundCreateAssertion(site){
  try{this.#debugAssertObserver?.(site);}catch{/* A diagnostic cannot change sound admission. */}
 }
 applySoundObject(message){
  const {operation,objectId}=message,old=this.registry.get(objectId),isSound=old?.objectType===GAME_OBJECT_TYPE.sound;
  // Placed sound and area sound definitions can share their nested state.
  this.#trackRawObject(objectId);
  this.#trackRawObject(old?.areaId??this.areaId);
  if(operation===6){
   if(old){
    this.#soundCreateAssertion('server-sound-create-duplicate-object');
    this.onDiagnostic({code:'network.sound-create-duplicate',reason:'Native sound create references an existing object',objectId});return false;
   }
   const areaRecord=this.registry.get(this.areaId),hasArea=areaRecord?.objectType===GAME_OBJECT_TYPE.area;
   if(!hasArea||message.areaId!==this.areaId){
    this.#soundCreateAssertion(hasArea?'server-sound-create-area-mismatch':'server-sound-create-no-active-area');
    if(message.areaId!==this.areaId)this.onDiagnostic({code:'network.sound-create-wrong-area',reason:'Native sound create references another area',objectId,areaId:message.areaId});
    else this.onDiagnostic({code:'network.sound-create-no-area',reason:'Native sound create has no active area',objectId});
    return false;
   }
   const sound=message.sound;if(sound.id!==objectId||!Number.isInteger(sound.id)||sound.id<EXTERNAL_OBJECT||sound.id>0xffffffff){this.onDiagnostic({code:'network.sound-create-invalid-id',reason:'Native sound create has inconsistent canonical IDs',objectId,packedId:sound.id});return false;}
   const record={id:sound.id,objectType:GAME_OBJECT_TYPE.sound,areaId:message.areaId,state:structuredClone(sound),nativeSoundHeight:sound.position[2]};
   if(this.registry.addExternalObject(sound.id,record).status!==0)throw new Error('Native sound object ID cannot be registered');if(areaRecord.state?.sounds)areaRecord.state.sounds.push(record.state);return true;
  }
  if(!isSound){if(operation===7)this.onDiagnostic({code:'network.sound-destroy-missing',reason:'Native sound destroy has no matching sound object',objectId});return false;}
  if(operation===2||operation===3)old.state.fields['308']=operation===2?1:0;
  else if(operation===4)old.state.fields['314']=message.volume;
  else if(operation===5){const position=message.position.map(Math.fround);position[2]=Math.fround(position[2]+Math.fround(old.nativeSoundHeight??old.state.position[2]));old.state.position=position;}
  else if(operation===7){this.registry.delete(objectId);const area=this.registry.get(old.areaId)?.state;if(area?.sounds)area.sounds=area.sounds.filter(s=>s.id!==objectId);}
  return true;
 }
 // Native inventory panel8562e0 clears its repository grid882700 before
 // requesting the new panel. This is GUI membership, not item destruction:
 // canonical objects and their last replicated metadata remain cached.
 clearRepositoryView(self=true){const view=this.inventories.get(self?'R':'r');if(view)view.entries=[];}
 // The page request retires the disclosed stock. Preserve the cached item
 // and any new owner if a purchase has already moved it into a backpack.
 clearStoreView(){
  const view=this.inventories.get('M');
  if(!view)return;
  if(this.cxInventory)for(const {id} of view.entries){
   const item=this.registry.get(id);
   if(item?.inventoryLocation?.channel!=='M')continue;
   revokeInventoryLocation(item);
   this.#trackRawObject(id);
  }
  view.entries=[];
 }
 merchantAdmission(id){
  const item=this.registry.get(id),where=item?.inventoryLocation;
  if(!this.store?.open||where?.channel!=='M'||item.replicationRemoved||item.inventoryLocationStatus!=='current'||
     !Number.isSafeInteger(item.inventoryAdmission)||item.inventoryAdmission<=0||
     !this.inventories.get('M')?.entries.some(row=>row.id===id&&row.x===where.x&&row.y===where.y))return null;
  return item.inventoryAdmission;
 }
 // A primary opening survives inventory row refreshes and is replaced by status.
 primaryContainerReceipt(){return this.#primaryContainerReceipt;}
 #releaseContainerItems(){
  const view=this.inventories.get('C');
  for(const {id} of view?.entries??[]){
   const item=this.registry.get(id),where=item?.inventoryLocation;
   if(where?.channel!=='C'||where.ownerId!==view.ownerId)continue;
   revokeInventoryLocation(item);
   this.#trackRawObject(id);
  }
 }
 // Native855d00/855be0 clear GUI membership before sending a page command.
 // Cached canonical items and their last metadata/locations survive this clear.
 clearContainerView(primary=true){const view=this.inventories.get(primary?'C':'c');if(view)view.entries=[];}
 applyQuickbar(message){
  const buttons=structuredClone(this.quickbar),items=new Map();
  for(const entry of message.entries){
   if(!Number.isInteger(entry.index)||entry.index<0||entry.index>=36)throw new Error('Invalid replicated quickbar index');
   Object.assign(buttons[entry.index],structuredClone(entry.button));if(entry.button.type===0)buttons[entry.index].intParam=0;
   for(const value of entry.items){
    if(!Number.isInteger(value.id)||value.id<EXTERNAL_OBJECT||value.id>0xffffffff)throw new Error('Invalid quickbar item identity');
    const old=items.get(value.id)??this.registry.get(value.id);if(old&&old.objectType!==GAME_OBJECT_TYPE.item)throw new Error('Conflicting quickbar item type');
    const o=old?structuredClone(old):{id:value.id,objectType:GAME_OBJECT_TYPE.item,areaId:OBJECT_INVALID,replicated:{}};
    o.item=mergeNetworkItem(o.item,value.item);o.replicationRemoved=false;items.set(o.id,o);
   }
  }
  const validation=new GameObjectArray({clientMode:true});for(const o of items.values())if(validation.addObjectAtPos(o.id,{...o}).status!==0)throw new Error('Quickbar item ID cannot be registered');
  for(const o of items.values()){
   const old=this.registry.get(o.id);if(old)Object.assign(old,o);else this.registry.addObjectAtPos(o.id,o);
   this.#trackRawObject(o.id);
  }
  this.quickbar=buttons;return true;
 }
 bindNativeClockConnection(connection){this.#scanRawObjects();return this.#clockLifecycle.bindConnection(this,connection);}
 nativeClockLifecycleHistory(){return {...this.#clockLifecycle.history(this),observerFailures:this.#clockLifecycleFailures};}
 nativeClockLifecycleState(object){
  if(!object||this.registry.get(object.id)!==object)return null;
  return this.#clockLifecycle.stateFor(this,object);
 }
 nativeClockOwnerTransport(object){
  const value=this.nativeClockLifecycleState(object);if(!value)return null;
  // Client presentation provenance, not received server fields. Historical
  // physical tokens after D are deliberately not current lookup handles.
  return {version:1,source:'native-client-clock-owner-v1',epoch:value.epoch,connection:value.connection,physicalCurrent:value.physicalCurrent,physicalToken:value.physicalCurrent?value.physicalToken:null};
 }
 nativeClockLifecycleBoundaries(records){return this.#clockLifecycleRecords.get(records)??null;}
 nativeClockLifecycleBoundary(boundary){return this.#clockLifecycle.acceptedBoundary(this,boundary);}
 takeCreatureReentries(records){
  const receipts=this.#creatureReentries.get(records)??null;
  if(receipts!==null)this.#creatureReentries.delete(records);
  return receipts;
 }
 #publishCreatureAdmissions(records,boundaries){
  if(records===null)return;
  const ownership=new Map();
  for(const boundary of boundaries??[]){
   const accepted=this.#clockLifecycle.acceptedBoundary(this,boundary);
   if(accepted?.fact.operation==='create')ownership.set(accepted.fact.recordIndex,accepted.fact);
  }
  for(const [index,record] of records){
   const actor=this.registry.get(record.id);
   if(!actor)continue;
   if(record.action==='delete'){
    delete actor.nativeAddAnimation;
    continue;
   }
   if(record.action==='create'){
    const word=record.state?.animation;
    if(!Number.isInteger(word)||word<0||word>0xffff){
     delete actor.nativeAddAnimation;
     this.#creatureAdmissionAppearance.delete(actor);
     continue;
    }
    const fact=ownership.get(index), physicalToken=fact?.physicalToken??null;
    const previous=this.#creatureAdmissionAppearance.get(actor);
    // Only the witnessed native constructor supplies defaults. A retained
    // creature may carry prior values only under the same physical token.
    if(fact?.constructionCertified){
     this.#creatureAdmissionAppearance.set(actor,{physicalToken,values:{appearance:0xffff,phenotype:0,gender:0xff}});
    }else if(physicalToken===null||fact.ownership!=='retained'||previous?.physicalToken!==physicalToken){
     this.#creatureAdmissionAppearance.set(actor,{physicalToken,values:{}});
    }
    actor.nativeAddAnimation={word,sequence:(actor.nativeAddAnimation?.sequence??0)+1};
    continue;
   }
   const admission=actor.nativeAddAnimation, prior=this.#creatureAdmissionAppearance.get(actor);
   if(!admission||!prior)continue;
   const state=record.state;
   if(!state)continue;
   // P sets the early SetAppearance(0x40) bit for nonempty body-part data
   // or a changed known appearance/phenotype/gender, before equipment D/As.
   let full=(record.mask&0x100)!==0&&Array.isArray(state.bodyParts)&&state.bodyParts.length>0;
   for(const [bit,key] of [[1,'appearance'],[2,'phenotype'],[4,'gender']]){
    if(!(record.mask&bit)||!Number.isInteger(state[key]))continue;
    if(Object.hasOwn(prior.values,key)&&prior.values[key]!==state[key])full=true;
    prior.values[key]=state[key];
   }
   if(full)admission.fullBodyAppearance={sequence:(admission.fullBodyAppearance?.sequence??0)+1};
  }
 }
 #eraseAnimationReturn(actor){
  if(this.#animationReturnRows.delete(actor)){
   delete actor.nativeAnimationReturn;
   if(this.registry.get(actor.id)===actor)this.#trackRawObject(actor.id);
  }
 }
 #clearAnimationReturns(){
  this.#animationDepartures=new WeakMap();
  for(const actor of this.#animationReturnRows.keys())this.#eraseAnimationReturn(actor);
 }
 #animationAppearanceChanged(record,actor){
  // An authored full-body P retires the old playback binding even if the
  // creature's network lifetime is retained. Unknown old identity is unsafe.
  const state=record.state;
  if(!state)return false;
  if((record.mask&0x100)!==0&&Array.isArray(state.bodyParts)&&state.bodyParts.length>0)return true;
  for(const [bit,key] of [[1,'appearance'],[2,'phenotype'],[4,'gender']])
   if((record.mask&bit)!==0&&Number.isInteger(state[key])&&actor?.appearance?.[key]!==state[key])return true;
  return false;
 }
 #publishAnimationReturns(steps,boundaries,transaction,areaId){
  const serial=this.#clockLifecycle.acceptedOrderedSerial(this,transaction);
  if(serial===null||areaId!==this.areaId){this.#clearAnimationReturns();return;}
  if(steps===null)return;
  const facts=new Map(),returns=new Map();
  for(const boundary of boundaries){
   const accepted=this.#clockLifecycle.acceptedBoundary(this,boundary);
   if(accepted?.recordHistoryComplete)facts.set(accepted.fact.recordIndex,accepted);
  }
  for(const step of steps){
   const {actor,record,index,wasRemoved,previousKnownLifetime,beforeArea}=step;
   if(!actor||this.registry.get(record.id)!==actor)continue;
   const departure=this.#animationDepartures.get(actor);
   const historical=this.#animationReturnRows.get(actor);
   returns.delete(actor);
   this.#eraseAnimationReturn(actor);
   this.#animationDepartures.delete(actor);
   const accepted=facts.get(index),fact=accepted?.fact;
   if(!fact||accepted.transaction!==serial||accepted.connection===null||fact.objectId!==actor.id||
      fact.areaId!==areaId||beforeArea!==areaId||actor.areaId!==areaId)continue;
   const sameDeparture=departure?.areaId===areaId&&departure.connection===accepted.connection&&departure.lifecycleEpoch===accepted.epoch;
   if(fact.operation==='remove'){
    if(wasRemoved){
     // The first D supplies the delay. Repeated D is consumed by stock
     // without restarting it and may have no current physical proof.
     if(sameDeparture&&!fact.ownerAbsentCertified&&(fact.physicalToken===null||fact.physicalToken===departure.physicalToken))
      this.#animationDepartures.set(actor,departure);
    }else if(previousKnownLifetime!==null){
     const certified=fact.ownership==='retained'&&accepted.constructionHistoryComplete&&fact.physicalToken!==null;
     const chained=!fact.ownerAbsentCertified&&fact.ownership==='unknown'&&fact.physicalToken===null&&
      historical?.knownLifetime===previousKnownLifetime&&historical.areaId===areaId&&
      historical.connection===accepted.connection&&historical.lifecycleEpoch===accepted.epoch&&historical.createTransaction<serial;
     // An ambiguous follow-up D may cite the last historical return only.
     // The receiver must have actually reattached that rig on the cited A.
     if(certified||chained)this.#animationDepartures.set(actor,{
      version:1,source:'native-animation-return-v1',objectId:actor.id,areaId,connection:accepted.connection,
      lifecycleEpoch:accepted.epoch,physicalToken:certified?fact.physicalToken:historical.physicalToken,previousKnownLifetime,
      deletionFlag:fact.deletionFlag,removalTransaction:serial,removalRecordIndex:index,
      previousReturnTransaction:certified?null:historical.createTransaction,
      previousReturnRecordIndex:certified?null:historical.createRecordIndex
     });
    }
    continue;
   }
   if(wasRemoved&&sameDeparture&&departure.removalTransaction<serial&&
      (fact.ownership==='unknown'&&fact.physicalToken===null||
       fact.ownership==='retained'&&fact.physicalToken===departure.physicalToken))
    returns.set(actor,{...departure,createTransaction:serial,createRecordIndex:index});
  }
  for(const [actor,proof] of returns){
   if(actor.replicationRemoved)continue;
   const knownLifetime=this.entityDisclosures.token(actor);
   if(knownLifetime===null||knownLifetime<=proof.previousKnownLifetime)continue;
   // The token belongs to the historical D. The client still decides if
   // that physical body survived, and nativeClockOwner remains unchanged.
   actor.nativeAnimationReturn=Object.freeze({...proof,knownLifetime});
   this.#animationReturnRows.set(actor,actor.nativeAnimationReturn);
  }
 }
 #publishObjectDisclosures(records,transaction){
  const rescues=this.#clockLifecycle.acceptedRescues(this,transaction);
  if(!rescues?.length){
   this.entityDisclosures.observeAccepted(records,this.registry);
   return;
  }
  const previous=[];
  for(const proof of rescues){
   const canonical=this.registry.get(proof.objectId);
   if(canonical?.objectType!==GAME_OBJECT_TYPE.creature||canonical.areaId!==proof.areaId||canonical.replicationRemoved)continue;
   const previousKnownLifetime=this.entityDisclosures.existingToken(canonical);
   if(previousKnownLifetime!==null)previous.push({proof,canonical,previousKnownLifetime});
  }
  this.entityDisclosures.observeAccepted(records,this.registry);
  if(!previous.length)return;
  const receipts=[];
  for(const {proof,canonical,previousKnownLifetime} of previous){
   const knownLifetime=this.entityDisclosures.token(canonical);
   if(knownLifetime!==null&&knownLifetime>previousKnownLifetime)receipts.push(Object.freeze({...proof,previousKnownLifetime,knownLifetime}));
  }
  if(receipts.length)this.#creatureReentries.set(records,Object.freeze(receipts));
 }
 #publishRetainedPositionMarks(records,transaction,areaId,history,events){
  if(!history&&!this.#retainedPositionArms.size)return;
  const serial=this.#clockLifecycle.acceptedOrderedSerial(this,transaction);
  if(serial===null||areaId!==this.areaId){this.#retainedPositionArms.clear();return;}
  if(!history)return;
  const rescues=this.#creatureReentries.get(records);
  const byId=rescues?new Map(rescues.map(proof=>[proof.objectId,proof])):null;
  const insertions=[];
  for(const [id,steps] of history){
   const canonical=this.registry.get(id);
   const owner=canonical?this.nativeClockOwnerTransport(canonical):null;
   const currentKnown=this.entityDisclosures.existingToken(canonical);
   const matches=proof=>proof&&canonical?.areaId===areaId&&proof.areaId===areaId&&proof.knownLifetime===currentKnown&&
    owner?.physicalCurrent===true&&owner.physicalToken===proof.physicalToken&&owner.epoch===proof.lifecycleEpoch;
   let pending=this.#retainedPositionArms.get(id);
   if(!matches(pending))pending=null;
   const rescue=byId?.get(id);
   for(const step of steps){
    const record=records[step.recordIndex];
    if(record.action==='create'){
     if(step.recordIndex===rescue?.createRecordIndex&&matches(rescue))pending=rescue;
     else if(pending?.transaction!==serial)pending=null;
    }else if(record.action==='delete'){
     pending=null;
    }else if(pending){
     // One ambiguous earlier U can have consumed +b4 or taken a path
     // shortcut. Never advance a certificate past that uncertain U.
     if(exactRetainedPositionUpdate(record)){
      const mark=Object.freeze({receiptSerial:pending.transaction,transaction:serial,recordIndex:step.recordIndex,
       knownLifetime:pending.knownLifetime,physicalToken:pending.physicalToken,lifecycleEpoch:pending.lifecycleEpoch});
      const event=step.movement??{action:'movement',id,created:false,changes:{},retainedPositionOnly:true};
      this.#retainedPositionMarks.set(event,mark);
      if(!step.movement)insertions.push({index:step.eventPosition,recordIndex:step.recordIndex,event});
     }
     pending=null;
    }
   }
   if(pending)this.#retainedPositionArms.set(id,pending);
   else this.#retainedPositionArms.delete(id);
  }
  // Insert only positionless markers and leave the existing movement array
  // entries untouched. An equal insertion point still follows wire order.
  insertions.sort((a,b)=>b.index-a.index||b.recordIndex-a.recordIndex);
  for(const {index,event} of insertions)events.splice(index,0,event);
 }
 nativeActorNameFor(object){
  if(!object||object.objectType!==GAME_OBJECT_TYPE.creature||this.registry.get(object.id)!==object)return null;
  const value=this.#actorNameStates.get(object);return value?structuredClone(value):null;
 }
 nativeActorNameTransport(object){
  // Internal raw transport can borrow immutable metadata. Public reads above
  // remain detached; unchanged names need no deep copy on every world frame.
  if(!object||object.objectType!==GAME_OBJECT_TYPE.creature||this.registry.get(object.id)!==object)return null;
  return this.#actorNameStates.get(object)??null;
 }
 nativeActorNameHistory(){return {version:1,complete:this.#actorNameHistoryComplete};}
 nativeActorNameSequence(){return this.#actorNameSequence;}
 applyObjectUpdates(records,protocol={}){
  this.#creatureReentries.delete(records);
  const orderedArea=protocol[orderedObjectUpdateArea]??null;
  let retainedPositionHistory=null;
  const hasRetainedPositionArms=this.#retainedPositionArms.size>0;
  const staged=new Map(),actorNames=new Map(),events=[],inventories=structuredClone(this.inventories);let localObjectId=this.localObjectId;
  let pickupReceipts=null;
  const alternate=this.cxInventory?this.inventoryWindows.alternate:null;
  let alternateWithdrawn=false;
  let inventorySerial=this.#inventorySerial;
  let creatureLoopEvents;
  let creatureAdmissionRecords=null;
  let animationLifecycle=null;
  let clockTracked=false,clockPrepared=false;
  const rejectClock=()=>{
   this.#scanRawObjects();
   this.#clockLifecycleFailures=Math.min(Number.MAX_SAFE_INTEGER,this.#clockLifecycleFailures+1);
   this.#clockLifecycle.abort(staged,'world-clock-observer-rejected');clockTracked=false;clockPrepared=false;
  };
  const historyComplete=this.#actorNameHistoryComplete&&protocol.complete===true;
  let actorNameSequence=this.#actorNameSequence;
  const stageActorName=(record,hadProxy)=>{
   if(typeof protocol.complete!=='boolean')return; // Untracked callers cannot certify native history.
   if(record.objectType!==GAME_OBJECT_TYPE.creature||!['create','delete','appearance'].includes(record.action))return;
   if(record.action==='appearance'&&!Object.hasOwn(record.state??{},'name'))return;
   const old=this.registry.get(record.id),current=actorNames.has(record.id)?actorNames.get(record.id):this.#actorNameStates.get(old)??null;
   const typedOwner=current?.presence==='present'?'present':!hadProxy&&historyComplete?'absent':'unknown';
   if(actorNameSequence>=Number.MAX_SAFE_INTEGER)throw Error('Native actor-name sequence exhausted');
   const next=stageNativeActorName(current,record,{sequence:++actorNameSequence,typedOwner,historyComplete},{overrides:this.tlkOverrides,customTokens:this.customTokens});
   actorNames.set(record.id,next);
  };
  const object=(id,type)=>{
   if(!Number.isInteger(id)||id<EXTERNAL_OBJECT||id>0xffffffff||!Object.values(GAME_OBJECT_TYPE).includes(type))throw new Error('Invalid replicated object identity');
   let o=staged.get(id);if(o){if(o.objectType!==type)throw new Error('Conflicting replicated object type');return o;}
   const old=this.registry.get(id);if(old&&old.objectType!==type)throw new Error('Conflicting replicated object type');
   o=old?structuredClone(old):{id,objectType:type,areaId:this.areaId,replicated:{}};o.replicated??={};staged.set(id,o);return o;
  };
  const observeClock=(record,index,proxy=null,alreadyStaged=false)=>{
   if(!clockTracked)return;
   try{
    let boundary={};
    if(record.objectType===GAME_OBJECT_TYPE.creature){
     const canonical=this.registry.get(record.id)??null;
     const privateOwner=canonical?this.#clockLifecycle.stateFor(this,canonical):null;
     // Only the known registry epoch plus an absent typed admission permits a
     // fresh proof. A generic proxy or retained D never supplies one.
     const externalOwner=privateOwner?.physicalCurrent&&privateOwner.presence==='live'?'live':canonical===null&&!alreadyStaged?'absent':'unknown';
     boundary={canonicalBefore:canonical,stagedProxy:proxy,externalOwner,areaId:record.state?.areaId??proxy?.areaId??this.areaId};
    }
    const lifecycle=this.#clockLifecycle.observe(staged,record,index,boundary);
    if(boundary.canonicalBefore&&(lifecycle.lifecycle||boundary.areaId!==proxy?.areaId||
       record.action==='appearance'&&(animationLifecycle!==null||this.#animationDepartures.has(boundary.canonicalBefore)||
        this.#animationReturnRows.has(boundary.canonicalBefore))&&this.#animationAppearanceChanged(record,proxy))){
     const wasRemoved=proxy?.replicationRemoved===true;
     (animationLifecycle??=[]).push({actor:boundary.canonicalBefore,record,index,wasRemoved,beforeArea:proxy?.areaId,
      previousKnownLifetime:record.action==='delete'&&!wasRemoved?this.entityDisclosures.existingToken(boundary.canonicalBefore):null});
    }
    return lifecycle.packetRescue===true;
   }catch{rejectClock();}
  };
  try{
   try{
    this.#clockLifecycle.begin(staged,{complete:protocol.complete===true,recordCount:records.length,orderedAreaId:orderedArea});
    clockTracked=true;
   }catch{rejectClock();}
   let clockRecordIndex=0;
   for(const record of records){
    const clockIndex=clockRecordIndex++,clockDeferred=record.objectType===GAME_OBJECT_TYPE.creature&&!['work-remaining','item-use-counts','inventory'].includes(record.action);
    if(!clockDeferred)observeClock(record,clockIndex);
    if(record.action==='work-remaining'){events.push(structuredClone(record));continue;}
    if(record.action==='item-use-counts'){
     for(const entry of record.entries){const old=staged.get(entry.id)??this.registry.get(entry.id);if(!old||old.objectType!==GAME_OBJECT_TYPE.item||old.replicationRemoved)continue;const o=object(entry.id,GAME_OBJECT_TYPE.item);if(o.item){const kind=applyClientItemUses(o.item,entry);events.push({action:'item-use-count',...entry,kind});}}
     continue;
    }
    if(record.action==='inventory'){
     const {channel,operation}=record,existing=inventories.has(channel),view=inventories.get(channel)??{entries:[]};
     const cxLoot=this.cxInventory&&channel==='C';
     if(cxLoot&&(!this.#primaryContainerReceipt||view.ownerId!==this.containers.get('C')))continue;
     inventories.set(channel,view);
     // Uppercase R/I/C belong to the primary GUI; lowercase variants are
     // a separate associate GUI. Do not infer an associate owner from names.
     const ownerId=['C','c'].includes(channel)?this.containers.get(channel)??null:['R','I'].includes(channel)?localObjectId:['r','i'].includes(channel)?this.inventoryWindows.alternateOwner(this):this.barter?.open&&channel==='B'?localObjectId:this.barter?.open&&channel==='A'?this.barter.partnerId:null;
     if(!existing&&ownerId===null&&channel!=='M')events.push({action:'inventory-owner-unavailable',channel});
     if(record.pageCount!==undefined){
      if(cxLoot){
       // C/P leads the resend and carries only a count. The stock 7x5
       // repository uses absolute Y. Even a P without adds replaces its
       // page, but does not revoke the other pages of this opening.
       view.pageSerial=(view.pageSerial??0)+1;
       if(view.panel>=record.pageCount)view.panel=0;
       // P identifies the panel at receipt. A later request can advance
       // the selected panel before the next inventory publication.
       view.arrivalPanel=view.panel;
       view.entries=view.entries.filter(({id,y})=>{
        const page=Math.floor(y/5);
        if(page!==view.panel&&page<record.pageCount)return true;
        const item=object(id,GAME_OBJECT_TYPE.item),where=item.inventoryLocation;
        if(where?.channel===channel&&where.ownerId===ownerId)revokeInventoryLocation(item);
        return false;
       });
      }
      view.pageCount=record.pageCount;if(record.panel!==undefined)view.panel=record.panel;continue;
     }
     if(record.state){view.stats={...view.stats,...structuredClone(record.state)};if(ownerId!==null)Object.assign(object(ownerId,GAME_OBJECT_TYPE.creature).inventoryStats??={},structuredClone(record.state));continue;}
     const key=channel.toUpperCase()==='I'?'slot':'id',index=view.entries.findIndex(e=>e[key]===record[key]);
     if(operation==='D'){
      const old=index>=0?view.entries.splice(index,1)[0]:null;
      if(old){const item=object(old.id,GAME_OBJECT_TYPE.item);if(item.inventoryLocation?.channel===channel)revokeInventoryLocation(item);}
      else if(channel==='R'){
       // A page switch clears the GUI rows, but an explicit removal can
       // still revoke a previously disclosed backpack item.
       const cached=staged.get(record.id)??this.registry.get(record.id);
       if(cached?.objectType===GAME_OBJECT_TYPE.item&&cached.inventoryLocation?.channel===channel&&cached.inventoryLocation.ownerId===ownerId)
        revokeInventoryLocation(object(record.id,GAME_OBJECT_TYPE.item));
      }
     }else if(operation==='A'){
      const item=object(record.id,GAME_OBJECT_TYPE.item);
      if(this.#pickupRequests.has(item.id))(pickupReceipts??=new Set()).add(item.id);
      if(this.cxInventory){
       // addSerial counts every receipt. An admission instead follows one
       // uninterrupted membership, even if the server refreshes the row.
       const where=item.inventoryLocation;
       if(!['R','I','C','M','A','B','i','r'].includes(channel)){
        if(item.inventoryAdmission!=null)item.inventoryAdmission=null;
       }else if(item.inventoryAdmission==null||item.replicationRemoved||item.inventoryLocationStatus!=='current'||
                where?.channel!==channel||where.ownerId!==ownerId||view.entries[index]?.id!==record.id){
        if(inventorySerial>=Number.MAX_SAFE_INTEGER)throw Error('Inventory admission serial exhausted');
        item.inventoryAdmission=++inventorySerial;
       }
      }
      item.item=mergeNetworkItem(item.item,record.item);item.replicationRemoved=false;item.areaId=OBJECT_INVALID;if(!['I','i'].includes(channel))item.equipmentOwnerId=null;
      item.inventoryLocationStatus='current';
      if(channel==='I'){item.inventoryEquipmentSlot=record.slot;const actor=staged.get(ownerId)??this.registry.get(ownerId);if(actor?.objectType===GAME_OBJECT_TYPE.creature)setClientEquipmentSlot(object(ownerId,GAME_OBJECT_TYPE.creature),record.slot,item,id=>{const old=staged.get(id)??this.registry.get(id);return old?.objectType===GAME_OBJECT_TYPE.item?object(id,GAME_OBJECT_TYPE.item):null;});}
      const displaced=index>=0?view.entries[index]:null;
      if(displaced&&displaced.id!==record.id){const previous=object(displaced.id,GAME_OBJECT_TYPE.item);if(previous.inventoryLocation?.channel===channel)revokeInventoryLocation(previous);}
      // Page refreshes can redisclose the same backpack item. Keep the row
      // in place so an unchanged reply does not invalidate the UI snapshot.
      const backpackRow=channel==='R'?displaced:null;
      const group=channel===channel.toUpperCase()?['R','I','C','M','A','B']:['r','i','c'];
      if(group.includes(channel)){
       for(const c of group){
        const inventory=inventories.get(c);
        if(inventory&&!(c===channel&&backpackRow))inventory.entries=inventory.entries.filter(e=>e.id!==record.id&&(c!==channel||e[key]!==record[key]));
       }
      }else view.entries=view.entries.filter(e=>e.id!==record.id&&e[key]!==record[key]);
      const position=record.slot!==undefined?{slot:record.slot}:{x:record.x,y:record.y};
      item.inventoryLocation={channel,ownerId,...position};
      // CX observes the actual AddItem receipt, even for a refresh that
      // repeats the same cell. Stage the counter with the packet's view.
      if(this.cxInventory&&['R','I','C','M','A','B','r','i'].includes(channel)){
       view.addSerial=(view.addSerial??0)+1;
       item.inventoryLocation.addSerial=view.addSerial;
      }
      // The bag can first be disclosed after its opening message. Never
      // transfer an existing opening to a replacement with the same ID.
      if(this.cxInventory&&(channel==='R'||channel==='I')){
       const open=inventories.get('C');
       if(open?.ownerId===record.id&&this.#primaryContainerReceipt)open.ownerAdmission??=item.inventoryAdmission;
      }
      if(backpackRow)Object.assign(backpackRow,position);
      else view.entries.push({id:record.id,...position});
     }else if(operation==='U'||operation==='M'){
      const item=object(record.id,GAME_OBJECT_TYPE.item);
      if(record.stackSize!==undefined){item.item??={};item.item.stackSize=record.stackSize;item.item.field280=record.field280;item.item.cost=record.field280;}
      if(record.x!==undefined&&(index>=0||channel==='R'&&item.inventoryLocation?.channel===channel&&item.inventoryLocation.ownerId===ownerId)){
       if(index>=0)Object.assign(view.entries[index],{x:record.x,y:record.y});
       const where=item.inventoryLocation;
       item.inventoryLocation={channel,ownerId,x:record.x,y:record.y};
       if(this.cxInventory&&where?.channel===channel&&where.ownerId===ownerId&&where.addSerial!==undefined)
        item.inventoryLocation.addSerial=where.addSerial;
       item.inventoryLocationStatus='current';
      }
     }else throw new Error('Unsupported replicated inventory operation');
     continue;
    }
    if(record.action==='delete'&&!staged.has(record.id)&&!this.registry.get(record.id)){if(clockDeferred)observeClock(record,clockIndex);events.push(structuredClone(record));continue;}
    const hadProxy=staged.has(record.id)||Boolean(this.registry.get(record.id));
    const o=object(record.id,record.objectType);
    const packetRescue=clockDeferred&&observeClock(record,clockIndex,o,hadProxy);
    if(o.objectType===GAME_OBJECT_TYPE.creature&&(
     record.action==='create'||record.action==='delete'||record.action==='appearance'&&!o.replicationRemoved&&(record.mask&0x107)!==0
    )){
     (creatureAdmissionRecords??=[]).push([clockIndex,record]);
    }
    let retainedPositionStep=null;
    if(orderedArea!==null&&o.objectType===GAME_OBJECT_TYPE.creature&&
       (packetRescue||retainedPositionHistory?.has(o.id)||hasRetainedPositionArms&&this.#retainedPositionArms.has(o.id))&&
       ['create','delete','update'].includes(record.action)){
     retainedPositionHistory??=new Map();
     let history=retainedPositionHistory.get(o.id);
     if(!history){history=[];retainedPositionHistory.set(o.id,history);}
     retainedPositionStep={recordIndex:clockIndex,eventPosition:events.length,movement:null};
     history.push(retainedPositionStep);
    }
    stageActorName(record,hadProxy);
    if(record.action==='delete'){
     // A delete followed by a create can leave the same numeric ID live
     // at commit. Retire the old window only once the packet is accepted.
     if(alternate&&(o.id===alternate.ownerId||o.id===alternate.actorId))alternateWithdrawn=true;
     // Preserve native deletion flag verbatim pending client-side cleanup
     // ownership. Renderers can remove the visual on this explicit event.
     // Explicit null survives Object.assign into the retained proxy at commit;
     // deleting a staged property would leave its old live value behind.
     if(o.objectType===GAME_OBJECT_TYPE.creature){
      if(Object.hasOwn(o,'nativeBodyPartsRevision'))o.nativeBodyPartsRevision=0;
      for(const event of creatureLoopEvents?.get(o.id)??[])event.nativeBodyPartsRevision=null;
      creatureLoopEvents?.delete(o.id);
     }
     // Doors and hard-deleted items get a fresh +11c=1 constructor if they
     // recur. Keep the latch on objects whose native receiver may survive D.
     if(o.objectType===GAME_OBJECT_TYPE.door||o.objectType===GAME_OBJECT_TYPE.item&&record.remove===1)o.replicated.nativeHighlightAdmission=true;
     if(this.cxInventory&&o.objectType===GAME_OBJECT_TYPE.item&&record.remove===1){
      // A hard object deletion ends this ID's ownership, including a private slot
      // left after a GI row was removed. A GUI removal or an unequip ACK alone
      // does not retire the object. Stage everything with the same transaction.
      const owners=new Set([o.equipmentOwnerId,localObjectId,this.inventoryWindows.alternateOwner(this)]);
      for(const id of owners){
       if(id==null||id===OBJECT_INVALID)continue;
       const actor=staged.get(id)??this.registry.get(id);
       if(actor?.objectType!==GAME_OBJECT_TYPE.creature)continue;
       for(const [slot,held] of Object.entries(actor.clientEquipmentSlots??{})){
        if(held===o.id)setClientEquipmentSlot(object(id,GAME_OBJECT_TYPE.creature),Number(slot),null,()=>o);
       }
      }
      o.equipmentOwnerId=null;
      o.inventoryEquipmentSlot=undefined;
      // A partial first record of the replacement cannot borrow active
      // properties or base-item fields from the destroyed object.
      o.item=undefined;
      revokeInventoryLocation(o);
      for(const view of inventories.values())view.entries=view.entries.filter(entry=>entry.id!==o.id);
     }
     o.clientSkillAdmission=null;o.replicationRemoved=true;o.deletionFlag=record.remove;delete o.replicated.trapPresentation;events.push(structuredClone(record));continue;
    }
    if(record.action==='create'){
     if(o.replicationRemoved)o.clientSkillAdmission=null;
     o.replicationRemoved=false;
     // Original A/type6 dispatch7b23e0 ->79fe30(param2=0) attaches an
     // existing inventory item to the current client area. The server can
     // reuse that ID and omit a separate area field in the following U.
     if(o.objectType===GAME_OBJECT_TYPE.item){o.areaId=this.areaId;revokeInventoryLocation(o);o.inventoryLocationStatus='current';o.equipmentOwnerId=null;if(record.state?.item)o.item=mergeNetworkItem(o.item,record.state.item);for(const view of inventories.values())view.entries=view.entries.filter(e=>e.id!==o.id);}
    }
    const state=structuredClone(record.state);
    if(record.action==='player-state'){if(Object.hasOwn(state,'skillFlags'))o.clientSkillAdmission=mergeNativeSkillAdmission(o.clientSkillAdmission,state,'player');o.playerState=applyPlayerState(o.playerState,state);if(state.automap){const area=this.registry.get(this.areaId)?.state;if(!area)throw new Error('Native automap area is unavailable');o.playerState.mapExploration??={};o.playerState.mapExploration[this.areaId]=applyNetworkAutomap(o.playerState.mapExploration[this.areaId],state.automap,area.width,area.height);}if(state.abilities)o.clientAbilityCache=mergeNetworkAbilityCache(o.clientAbilityCache,state,'player');if(localObjectId!==record.id)inventories.delete('R');localObjectId=record.id;}
    else if(record.action==='inventory-stats'){
     o.inventoryStats??={};
     // Use the incoming ordered flags, before raw inventory's sticky merge.
     if(Object.hasOwn(state,'skills'))o.clientSkillAdmission=mergeNativeSkillAdmission(o.clientSkillAdmission,state,'inventory');
     if(state.fields70||state.fields76||state.fields7d)o.clientAbilityCache=mergeNetworkAbilityCache(o.clientAbilityCache,state,'stats');
     if(state.skills){const skills=new Map(o.inventoryStats.skills?.map(v=>[v.index,v]));for(const v of state.skills)skills.set(v.index,{...v,flag:v.flag||skills.get(v.index)?.flag||0});state.skills=[...skills.values()];}
     if(state.featsRemoved||state.featsAdded){const feats=new Map(o.inventoryStats.feats?.map(v=>[v.id,v]));for(const id of state.featsRemoved??[])feats.delete(id);for(const v of state.featsAdded??[])feats.set(v.id,v);state.feats=[...feats.values()];delete state.featsRemoved;delete state.featsAdded;}
     Object.assign(o.inventoryStats,state);
    }
    else if(record.action==='appearance'){
     o.appearance??={};
     // Stock 780a34 requests a base model rebuild on a nonempty P/0x100
     // receipt even when the previous appearance values match.
     if(hadProxy&&!o.replicationRemoved&&o.areaId===this.areaId&&(record.mask&0x100)&&state.bodyParts?.length){
      o.nativeBodyPartsRevision=Math.min(Number.MAX_SAFE_INTEGER,(o.nativeBodyPartsRevision??0)+1);
     }
     for(const e of state.equipment??[])if(e.action==='A')e.item=mergeNetworkItem((staged.get(e.id)??this.registry.get(e.id))?.item,e.item);
     if(state.bodyParts){const parts=new Map(o.appearance.bodyParts?.map(p=>[p.index,p.value]));for(const p of state.bodyParts)parts.set(p.index,p.value);state.bodyParts=[...parts].sort((a,b)=>a[0]-b[0]).map(([index,value])=>({index,value}));}
     if(state.equipment){
      const equipment=new Map(o.appearance.equipment?.map(e=>[e.slot,e]));
      for(const e of state.equipment){
       if(e.action==='D'){equipment.delete(e.slot);setClientEquipmentSlot(o,e.slot,null,id=>{const old=staged.get(id)??this.registry.get(id);return old?.objectType===GAME_OBJECT_TYPE.item?object(id,GAME_OBJECT_TYPE.item):null;});}
       else if(e.action==='A'){equipment.set(e.slot,e);const item=object(e.id,GAME_OBJECT_TYPE.item);item.item=e.item;item.areaId=OBJECT_INVALID;setClientEquipmentSlot(o,e.slot,item,id=>{const old=staged.get(id)??this.registry.get(id);return old?.objectType===GAME_OBJECT_TYPE.item?object(id,GAME_OBJECT_TYPE.item):null;});}
       else if(e.action==='U'){
        // Native77fe10 looks up the existing item. It never creates an item,
        // equips a different ID, or changes ownership for this visual delta.
        const old=staged.get(e.id)??this.registry.get(e.id);
        if(old?.objectType!==GAME_OBJECT_TYPE.item)continue;
        const item=object(e.id,GAME_OBJECT_TYPE.item);item.item=mergeNetworkItem(item.item,e.item);
        for(const [slot,entry]of equipment)if(entry.id===e.id)equipment.set(slot,{...entry,item:item.item});
       }else throw new Error('Unsupported replicated equipment change');
      }
      state.equipment=[...equipment.values()];
     }
     Object.assign(o.appearance,state);
    }else{
     // Looping effects are change records, not a replacement effect list.
     if(state.visualEffects){
      const event={action:'visual-effects',id:o.id,changes:state.visualEffects};
      if(o.objectType===GAME_OBJECT_TYPE.creature){
       // Take the revision at this record, before a later P or D in the same
       // packet. The bridge's final registry lookup cannot recover that order.
       event.nativeBodyPartsRevision=o.replicationRemoved?null:o.nativeBodyPartsRevision??0;
       if(!o.replicationRemoved){
        creatureLoopEvents??=new Map();
        const previous=creatureLoopEvents.get(o.id);
        if(previous)previous.push(event);else creatureLoopEvents.set(o.id,[event]);
       }
      }
      events.push(event);delete state.visualEffects;
     }
     // The generic SetPosition call at 14079cbb4 depends on mask bit 0,
     // even when the transmitted coordinates equal the previous ones.
     // A merged snapshot alone cannot distinguish that call from a repaint.
     // A world item enters the area on A. Its position can arrive in the
     // very next U, before this staged packet is committed to the registry.
     // Require A's explicit null owners. An unmatched U can create a bare
     // proxy in this area without admitting the item to the world.
     if(record.action==='update'&&hadProxy&&!o.replicationRemoved&&!o.staticState&&
        (o.objectType===GAME_OBJECT_TYPE.placeable||o.objectType===GAME_OBJECT_TYPE.door||
         (o.objectType===GAME_OBJECT_TYPE.item&&this.areaId!==OBJECT_INVALID&&o.areaId===this.areaId&&
          o.inventoryLocation===null&&o.equipmentOwnerId===null))&&
        Number.isInteger(record.mask)&&(record.mask&1)&&Array.isArray(state.position)&&
        state.position.length===3&&state.position.every(Number.isFinite)){
      o.nativeRevealPositionRevision=Math.min(Number.MAX_SAFE_INTEGER,(o.nativeRevealPositionRevision??0)+1);
     }
     // Attack groups are delivered on every update, even when the base WORD
     // and speed FLOAT match the preceding round. Presentation consumes these
     // events; retaining a group as ordinary state would replay stale attacks.
     const creature=o.objectType===GAME_OBJECT_TYPE.creature;
     const replacements=creature?(state.animationReplacements??o.replicated.animationReplacements):undefined;
     if(creature&&state.animation!==undefined){
      if(state.animationTime!==undefined)state.animationSpeed=state.animationTime;
      // Native A only discloses the initial animation WORD. Timed attack
      // groups belong to U/mask4; a newly visible attacking actor has none.
      // Cues can arrive before the snapshot, which can also contain a later
      // record's aliases. Include the exact table even before its first disclosure.
      if(state.animation===9&&record.action!=='create'){events.push({action:'attack-animation',id:o.id,animation:9,speed:state.animationTime,records:networkAttackAnimationRecords(o.id,state.attacks),animationReplacements:structuredClone(replacements??[])});delete state.attacks;}
      else if(networkCastReleaseBase(state.animation)!==null&&state.cast)events.push({action:'cast-animation',id:o.id,animation:state.animation,record:networkCastAnimationRecord(state.cast),animationReplacements:structuredClone(replacements??[])});
     }
     if(creature&&['animationReplacements','position','orientation','facingTarget','animation','path','walkRate','runRate'].some(key=>state[key]!==undefined)){
      const changes=Object.fromEntries(['animationReplacements','position','orientation','facingTarget','animation','path','walkRate','runRate','field8F4','field8EC','actionFlag'].filter(key=>state[key]!==undefined).map(key=>[key,structuredClone(state[key])]));
      const event={action:'movement',id:o.id,created:record.action==='create',changes};
      events.push(event);
      if(retainedPositionStep)retainedPositionStep.movement=event;
      if(this.#rawObjectChanges!==null&&record.action==='update')this.#rawMovementSources.set(event,state);
     }
     if(o.objectType===7||o.objectType===9||o.objectType===10){
      delete state.trapPresentation;
      const trapPresentation=nextNetworkTrapPresentation(o,record.action,state,this.areaId);
      if(trapPresentation!==undefined)state.trapPresentation=trapPresentation;
     }
     // The separate A/placeable, U/common, and 5/8 writers share +11c.
     // Keep the last supplied BOOL even if a later packet omits the field.
     const highlightAdmission=state.light?.field264??(record.action==='create'&&o.objectType===GAME_OBJECT_TYPE.placeable?state.field264:undefined);
     if(highlightAdmission!==undefined)o.replicated.nativeHighlightAdmission=Boolean(highlightAdmission);
     // Only a placeable exposes this bit to gameplay as Useable. Leave the
     // original A record and the U/common light fields intact.
     if(o.objectType===GAME_OBJECT_TYPE.placeable&&state.light?.field264!==undefined)o.replicated.field264=state.light.field264;
     // U/32 replaces the whole portrait. A numeric WORD carries no CResRef.
     // Keep the explicit empty name so roster data cannot revive an old one.
     if(state.portrait!==undefined&&state.portrait<=0xfffd)state.portraitRef='';
     Object.assign(o.replicated,state);
     // Original item primary+16c/+170 and object subobject+124/+128 are the
     // same storage. Retain the latest received value across G/A/U and24/5.
     if(o.objectType===GAME_OBJECT_TYPE.item&&state.light?.field270!==undefined){o.item??={};o.item.field2b8=state.light.field270;o.item.field2c0=state.light.field278;}
     if(o.objectType===GAME_OBJECT_TYPE.creature)applyNetworkAssociateState(o,state,id=>{const owner=staged.get(id)??this.registry.get(id);return owner?.objectType===GAME_OBJECT_TYPE.creature&&!owner.replicationRemoved?object(id,GAME_OBJECT_TYPE.creature):null;});
     if(o.objectType===10&&state.animation!==undefined){const open=applyNetworkDoorOpenState(o.replicated.doorOpenState,state.animation,record.action==='create');if(open!==undefined&&open!==null)o.replicated.doorOpenState=open;}
     if(state.areaId!==undefined)o.areaId=state.areaId;
    }
   }
   const validation=new GameObjectArray({clientMode:true});for(const o of staged.values())if(validation.addObjectAtPos(o.id,{...o}).status!==0)throw new Error('Replicated object ID cannot be registered');
   // All observer validation and canonical identity resolution precede the
   // existing canonical assignments. Observer failure cannot reject gameplay.
   if(clockTracked){try{this.#clockLifecycle.commit(staged,id=>this.registry.get(id)??staged.get(id)??null);clockPrepared=true;}catch{rejectClock();}}
   for(const o of staged.values()){
    const old=this.registry.get(o.id);if(old)Object.assign(old,o);else this.registry.addObjectAtPos(o.id,o);
    this.#trackRawObject(o.id);
    if(actorNames.has(o.id)){
     const canonical=old??o,value=actorNames.get(o.id);
     if(value)this.#actorNameStates.set(canonical,immutableActorName(structuredClone(value)));else this.#actorNameStates.delete(canonical);
    }
   }
   const boundaries=clockPrepared?this.#clockLifecycle.publish(staged):null;
   if(clockPrepared){
    if(boundaries!==null)this.#clockLifecycleRecords.set(records,boundaries);
    else rejectClock();
   }
   this.#publishCreatureAdmissions(creatureAdmissionRecords,boundaries);
   this.#actorNameSequence=actorNameSequence;this.#actorNameHistoryComplete=historyComplete;
   this.#inventorySerial=inventorySerial;
   this.inventories=inventories;this.presentationChanges=events;
   if(this.localObjectId!==localObjectId){
    if(this.inventories.has('A')||this.inventories.has('B'))this.#scanRawObjects();
    this.scriptTargeting=null;retireNetworkBarter(this);this.apply({kind:'store-close'});
   }
   if(this.localObjectId!==localObjectId)this.#retireInvitation();
   if(alternate&&(alternateWithdrawn||this.localObjectId!==localObjectId)){
    this.inventoryWindows.retireAlternate(this);
    this.#scanRawObjects();
   }
   this.localObjectId=localObjectId;
   if(staged.has(localObjectId))this.#observeInvitation();
   for(const event of events)if(event.action==='inventory-owner-unavailable')this.onDiagnostic({code:'network.inventory-owner-unavailable',reason:'Native inventory GUI owner binding is unavailable',channel:event.channel});this.#publishObjectDisclosures(records,staged);
   // Check only committed disclosures, including D/A and repository
   // admission followed by a new ground appearance in the same packet.
   for(const id of this.#pickupRequests.keys()){
    if(staged.has(id)||staged.has(localObjectId))this.#refreshPickup(id,pickupReceipts?.has(id));
   }
   this.#publishAnimationReturns(animationLifecycle,boundaries,staged,orderedArea);
   this.#publishRetainedPositionMarks(records,staged,orderedArea,retainedPositionHistory,events);
   return true;
  }catch(error){this.#retainedPositionArms.clear();this.#clearAnimationReturns();if(clockTracked||clockPrepared)rejectClock();this.#actorNameHistoryComplete=false;this.onDiagnostic({code:'network.object-import-failed',reason:error.message});throw error;}
 }
 snapshot(){return{areaId:this.areaId,localObjectId:this.localObjectId,entry:structuredClone(this.entry),time:{...this.time},objects:this.registry.objects.size,controls:[...this.controls].map(([playerId,objectId])=>({playerId,objectId}))};}
}
