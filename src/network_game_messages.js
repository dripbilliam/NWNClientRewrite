import {isNetworkBytes} from './network_bytes.js';
import {NativeMessageReader} from './native_message.js';
import {readGameMasterPermission} from './network_dm_permission.js';
import {readDungeonMasterCreatorLists} from './network_dm_creator.js';
import {readNetworkDmChooserAreas} from './network_dm_chooser.js';
import {isNetworkObjectDebugMinor,readNetworkAreaDebugInfo,readNetworkObjectDebugInfo} from './network_dm_debug_info.js';
import {readInventoryWindowStatus} from './network_inventory_window_status.js';
import {readGuiPanelDisabled,readGuiPanelPopup} from './network_gui_panel_access.js';
import {readNetworkBarter} from './network_barter.js';
import {readItemTextBubbleOverride} from './network_item_text_bubble.js';
import {readItemPropertyUseUpdate} from './network_item_uses.js';
import {readScriptTargeting,readScriptTargetingData,readSpellTargetingData} from './network_script_targeting.js';
import {readServerResourceRequirements} from './network_resources.js';
import {decodeGffText} from './gff_text.js';
import {satisfiesNativeBuild} from './network_build.js';
import {readClientArea} from './network_area.js';
import {readAreaWeather} from './network_area_weather.js';
import {readAreaStaticLighting} from './network_area_static_lighting.js';
import {readAreaWind} from './network_area_wind.js';
import {readPlayerList} from './network_players.js';
import {readObjectUpdates} from './network_object_updates.js';
import {readNetworkDialog} from './network_dialog.js';
import {readInventoryResponse} from './network_inventory_response.js';
import {readSafeProjectileHeader} from './client_projectile_message.js';
import {readNetworkQuickbar} from './network_quickbar.js';
import {readNetworkParty} from './network_party.js';
import {readNetworkCamera} from './network_camera_message.js';
import {readNetworkObjectVisual,readNetworkAreaVisual} from './network_object_visual.js';
import {readNetworkJournal,readNetworkTiming,readNetworkAttitude,readNetworkMapPin} from './network_hud_messages.js';
import {readNetworkSpeech,NETWORK_SPEECH_CHANNELS} from './network_speech.js';
import {readNetworkTlkOverrides,readDeviceEchoRequest} from './network_runtime_messages.js';
import {readNetworkFeedback,readNetworkSkillFeedback,readNetworkWhirlwindAttack} from './network_feedback_message.js';
import {readNetworkCounterspellFeedback,readNetworkSpellFeedback} from './network_spell_feedback.js';
import {readNetworkDamageFeedback} from './network_damage_feedback.js';
import {readNetworkAttackFeedback} from './network_attack_feedback.js';
import {readContainerStatus} from './network_container.js';
import {readNetworkStore} from './network_store.js';
import {readNetworkExamine} from './network_examine.js';
import {readCharacterExport} from './network_character.js';
import {readServerCharacterList,readServerCharacterPreview,readLobbyPlayer} from './network_character_selection.js';
import {readNetworkAmbient} from './network_ambient.js';
import {readNetworkAudioStream} from './network_audio_stream.js';
import {readNetworkSoundObject} from './network_sound_objects.js';
import {readNetworkInitiativeFeedback} from './network_initiative_feedback.js';
import {readNetworkLevelUp} from './network_level_up.js';
import {readNetworkNui} from './network_nui.js';
import {readPortalActivate,readPortalCharacter} from './network_portal.js';
import {readNetworkClientPause} from './network_client_pause.js';

// HandlePlayerToServerMessage458b90 requires lowercase p (server replies use
// uppercase P); status45d140 accepts subtype0 with no body.
export const serverStatusRequest=()=>Uint8Array.from([112,1,0]);
// HandlePlayerToServerModuleMessage459760, subtype2, after character loading.
export const moduleReadyRequest=()=>Uint8Array.from([112,3,2]);
// Area handler4435a0 accepts empty subtype3, changes player load state1->2,
// then calls MovePlayerToArea. Module-ready alone does not enter the world.
export const clientAreaReadyRequest=()=>Uint8Array.from([112,4,3]);
const text=reader=>{const value=reader.readCExoString();return value.bytes?decodeGffText(value.bytes):'';};
const ref=reader=>{const bytes=reader.readCResRef(),end=bytes.indexOf(0);return decodeGffText(end<0?bytes:bytes.subarray(0,end));};
function moduleInfo(reader,build){
 if(!build||![build.number,build.revision,build.postfix].every(Number.isInteger))throw new Error('Native client build for module information is unavailable');
 const atLeast=(number,revision,postfix)=>satisfiesNativeBuild(build,{number,revision,postfix});
 const resourceName=text(reader),name=reader.readBool()?{gender:reader.readByte(1),strRef:reader.readDword()}:{text:text(reader)};
 const minutesPerHour=reader.readByte(),entryArea=ref(reader),count=reader.readDword(),areas=[];
 // Every area record requires at least OBJECTID + string length. Bound the loop
 // to the actual byte stream instead of allocating from an untrusted count.
 if(count>Math.floor((reader.byteSize40-reader.byteCursor44)/8))throw new Error('Invalid native module area count');
 for(let i=0;i<count;i++)areas.push({id:reader.readObjectIdClient(),name:text(reader)});
 const officialCampaign=reader.readByte(),serverFlags={field158:reader.readBool(),field164:reader.readBool()};
 if(atLeast(8193,34,0))serverFlags.field168=reader.readBool();if(atLeast(8193,35,0))serverFlags.field16c=reader.readBool();
 return{resourceName,name,minutesPerHour,entryArea,areas,officialCampaign,serverFlags};
}

const invalidGameEnvelope = 'Invalid native game-message envelope';
export class ShortGameMessageHeaderAssertion extends Error {}

export function readGameEnvelope(bytes){
 if(!isNetworkBytes(bytes))throw new Error(invalidGameEnvelope);
 if(bytes.length<3)throw new ShortGameMessageHeaderAssertion(invalidGameEnvelope);
 if(bytes[0]!==80)throw new Error(invalidGameEnvelope);
 const owned=Uint8Array.from(bytes);return{major:owned[1],minor:owned[2],body:owned.subarray(3)};
}
// Server sender4dcb50 defines mask-dependent fields. The independently verified
// CNWMessage scalar reader owns byte/bit stream boundaries. This decodes server
// clock changes only; local calendar/AI simulation must not run for this state.
function serverMessageReader(errors,onDebugAssert){
 const collect=error=>errors.push(error);
 if(!onDebugAssert)return new NativeMessageReader(1,{diagnose:collect});
 let reported=false;
 return new NativeMessageReader(1,{diagnose:error=>{
  collect(error);
  if(reported||(error.kind!=='overflow'&&error.kind!=='underflow'))return;
  reported=true;
  // These exact reader outcomes already reject the enclosing decode.
  const site=error.kind==='overflow'?'server-message-reader-overflow':'server-message-reader-underflow';
  try{onDebugAssert(site);}catch{/* Diagnostics cannot change decode rejection. */}
 }});
}

// An accepted 5/1 decoder invocation defines one ordered native record loop.
// A direct DTO, copy or replay cannot establish that packet-local boundary.
const orderedObjectUpdateMessages=new WeakMap();
export function consumeOrderedObjectUpdateMessage(message){
 const records=orderedObjectUpdateMessages.get(message);
 if(records===undefined)return false;
 orderedObjectUpdateMessages.delete(message);
 return message.complete===true&&message.records===records;
}

export function decodeServerGameMessage(bytes,{clientBuild=null,serverBuild=null,objectRules={},preserveNuiInboundNumbers=false,onDebugAssert=null}={}){
 // Native receiver helper7c4ab0 calls CNetLayer::ServerSatisfiesBuild.
 // A newer installed client does not make an older server emit newer fields.
 // clientBuild remains the explicit format supplied by offline writer fixtures.
 const incomingBuild=serverBuild??clientBuild;
 const envelope=readGameEnvelope(bytes),{major,minor,body}=envelope;
 if(major===52&&minor===1){
  // Stock 7ac0a4 reads signed CHAR and SHORT, then one fixed CResRef.
  // The S arm reads a second CResRef. Both arms reject overflow before lookup.
  const errors=[],reader=serverMessageReader(errors,onDebugAssert);
  if(!reader.setReadMessage(body,body.length,0xffffffff,1))throw Error('Invalid native resource override streams');
  const action=reader.readChar(),resourceType=reader.readShort()&0xffff,source=ref(reader).toLowerCase();
  const replacement=action===83?ref(reader).toLowerCase():null;
  if(reader.messageReadOverflow()||errors.length)throw Error('Invalid native resource override fields');
  if(action!==83&&action!==67)return{kind:'unsupported',major,minor,length:bytes.length};
  const validResRef=name=>name.length>0&&!/[\u0000-\u001f\u007f\\/:]/.test(name);
  if(!validResRef(source)||replacement!==null&&!validResRef(replacement))throw Error('Invalid native resource override reference');
  return{kind:'resource-override',major,minor,operation:action===83?'set':'clear',resourceType,source,replacement};
 }
 if(major===51&&minor===1){
  // Stock 0x140786450 accepts two BOOLs before updating the client cutscene owner.
  const errors=[],reader=serverMessageReader(errors,onDebugAssert);
  if(!reader.setReadMessage(body,body.length,0xffffffff,1))throw Error('Invalid native cutscene-mode streams');
  const enabled=Boolean(reader.readBool()),allowLeftClicks=Boolean(reader.readBool());
  if(reader.messageReadOverflow()||reader.messageReadUnderflow()||errors.length)throw Error('Invalid native cutscene-mode fields');
  return {kind:'cutscene-mode',major,minor,enabled,allowLeftClicks};
 }
 if(major===3&&minor===9){
  const errors=[],reader=serverMessageReader(errors,onDebugAssert);
  if(!reader.setReadMessage(body,body.length,0xffffffff,1))throw Error('Invalid native module-pause streams');
  const value=readNetworkClientPause(reader);
  if(reader.messageReadOverflow()||reader.messageReadUnderflow()||errors.length)throw Error('Invalid native module-pause fields');
  return{...value,major,minor};
 }
 if(major===53&&minor===2||major===36&&minor===4){const errors=[],r=serverMessageReader(errors,onDebugAssert);if(!r.setReadMessage(body,body.length,0xffffffff,1))throw Error('Invalid native GUI access streams');const value=major===53?readGuiPanelDisabled(r,incomingBuild):readGuiPanelPopup(r);if(r.messageReadOverflow()||r.messageReadUnderflow()||errors.length)throw Error('Invalid native GUI access fields');return{...value,major,minor};}
 if(major===24&&minor===1){
  const errors=[],reader=serverMessageReader(errors,onDebugAssert);
  if(!reader.setReadMessage(body,body.length,0xffffffff,1))throw Error('Invalid native item-property use streams');
  const value=readItemPropertyUseUpdate(reader);
  // 76c875/76c8ac check overflow before the first item write.
  if(reader.messageReadOverflow()||errors.length)throw Error('Invalid native item-property use fields');
  return {...value,major,minor};
 }
 if(major===24&&minor===5){const errors=[],reader=serverMessageReader(errors,onDebugAssert);if(!reader.setReadMessage(body,body.length,0xffffffff,1))throw Error('Invalid native item-caption streams');const value=readItemTextBubbleOverride(reader);if(reader.messageReadOverflow()||reader.messageReadUnderflow()||errors.length)throw Error('Invalid native item-caption fields');return{...value,major,minor};}
 if(major===42&&minor===1||major===43&&[2,3].includes(minor)){const errors=[],r=serverMessageReader(errors,onDebugAssert);if(!r.setReadMessage(body,body.length,0xffffffff,1))throw Error('Invalid native portal streams');const value=major===42?readPortalActivate(r):readPortalCharacter(r,minor);if(r.messageReadOverflow()||r.messageReadUnderflow()||errors.length){value.data?.fill(0);throw Error('Invalid native portal fields');}return{...value,major,minor};}
 if(major===18&&minor===23||major===57&&[1,2].includes(minor)){const errors=[],r=serverMessageReader(errors,onDebugAssert);if(!r.setReadMessage(body,body.length,0xffffffff,1))throw Error('Invalid native script targeting streams');const value=major===18?readScriptTargeting(r):minor===1?readSpellTargetingData(r):readScriptTargetingData(r);if(r.messageReadOverflow()||r.messageReadUnderflow()||errors.length)throw Error('Invalid native script targeting fields');return{...value,major,minor};}
 // Stock 770c80/77a3d6 updates the module's raw selection before its next
 // group input. Object availability and commandability are send-side filters.
 if(major===18&&minor===24){
  const errors=[],reader=serverMessageReader(errors,onDebugAssert);
  if(!reader.setReadMessage(body,body.length,0xffffffff,1))throw Error('Invalid native group selection streams');
  const operation={65:'add',82:'remove',84:'toggle',67:'clear'}[reader.readByte()],count=reader.readDword();
  if(!operation)return{kind:'unsupported',major,minor,length:bytes.length};
  const objectIds=[], reads=operation==='clear'?0:count;
  if(reads>Math.floor((reader.byteSize40-reader.byteCursor44)/4))throw Error('Invalid native group selection size');
  for(let i=0;i<reads;i++)objectIds.push(reader.readObjectIdClient());
  if(reader.messageReadOverflow()||reader.messageReadUnderflow()||errors.length)throw Error('Invalid native group selection fields');
  return{kind:'stock-group-selection',major,minor,operation,objectIds};
 }
 if(major===55&&[1,2,4,5].includes(minor)){const errors=[],r=serverMessageReader(errors,onDebugAssert);if(!r.setReadMessage(body,body.length,0xffffffff,1))throw Error('Invalid native NUI streams');const value=readNetworkNui(r,minor,preserveNuiInboundNumbers);if(r.messageReadOverflow()||r.messageReadUnderflow()||errors.length)throw Error('Invalid native NUI fields');return{...value,major,minor};}
 if(major===29&&[1,2,3,4].includes(minor)){if(minor!==4){if(body.length)throw Error('Invalid native level-up acknowledgement');return{...readNetworkLevelUp(null,minor),major,minor};}const errors=[],r=serverMessageReader(errors,onDebugAssert);if(!r.setReadMessage(body,body.length,0xffffffff,1))throw Error('Invalid native level-up streams');const value=readNetworkLevelUp(r,minor);if(r.messageReadOverflow()||r.messageReadUnderflow()||errors.length)throw Error('Invalid native level-up classes');return{...value,major,minor};}
 if((major===17&&[2,4].includes(minor))||(major===49&&minor===3)){const errors=[],r=serverMessageReader(errors,onDebugAssert);if(!r.setReadMessage(body,body.length,0xffffffff,1))throw new Error('Invalid native character-selection streams');const value=major===49?readLobbyPlayer(r):minor===2?readServerCharacterList(r):readServerCharacterPreview(r);if(r.messageReadOverflow()||r.messageReadUnderflow()||errors.length)throw new Error('Invalid native character-selection fields');return{...value,major,minor};}
 if(major===7&&[3,4,6].includes(minor)){if(minor===6){if(body.length)throw new Error('Invalid native store close');return{kind:'store-close',major,minor};}const errors=[],r=serverMessageReader(errors,onDebugAssert);if(!r.setReadMessage(body,body.length,0xffffffff,1))throw new Error('Invalid native store streams');const v=readNetworkStore(r,minor);if(r.messageReadOverflow()||r.messageReadUnderflow()||errors.length)throw new Error('Invalid native store fields');return{...v,major,minor};}
 if(major===18&&(minor===9||minor===12)){
  const errors=[], reader=serverMessageReader(errors,onDebugAssert);
  if(!reader.setReadMessage(body,body.length,0xffffffff,1))throw new Error('Invalid native skill or counterspell streams');
  const value=minor===9?readNetworkSkillFeedback(reader):readNetworkCounterspellFeedback(reader);
  if(reader.messageReadOverflow()||reader.messageReadUnderflow()||errors.length)throw new Error('Invalid native skill or counterspell fields');
  return {...value,major,minor};
 }
 if(major===18&&minor===14){const errors=[],r=serverMessageReader(errors,onDebugAssert);if(!r.setReadMessage(body,body.length,0xffffffff,1))throw new Error('Invalid native initiative streams');const value=readNetworkInitiativeFeedback(r);if(r.messageReadOverflow()||r.messageReadUnderflow()||errors.length)throw new Error('Invalid native initiative fields');return{...value,major,minor};}
 if(major===34&&minor===2){
  const errors=[], reader=serverMessageReader(errors,onDebugAssert);
  if(!reader.setReadMessage(body,body.length,0xffffffff,1))throw new Error('Invalid native Whirlwind streams');
  const value=readNetworkWhirlwindAttack(reader);
  if(reader.messageReadOverflow()||reader.messageReadUnderflow()||errors.length)throw new Error('Invalid native Whirlwind fields');
  return {...value,major,minor};
 }
 if(major===23&&minor>=2&&minor<=7){const errors=[],r=serverMessageReader(errors,onDebugAssert);if(!r.setReadMessage(body,body.length,0xffffffff,1))throw new Error('Invalid native sound-object streams');const value=readNetworkSoundObject(r,minor);if(r.messageReadOverflow()||r.messageReadUnderflow()||errors.length)throw new Error('Invalid native sound-object fields');return{...value,major,minor};}
 if(major===40&&minor>=1&&minor<=8){const errors=[],r=serverMessageReader(errors,onDebugAssert);if(!r.setReadMessage(body,body.length,0xffffffff,1))throw new Error('Invalid native ambient streams');const value=readNetworkAmbient(r,minor);if(r.messageReadOverflow()||r.messageReadUnderflow()||errors.length)throw new Error('Invalid native ambient fields');return{...value,major,minor};}
 if(major===64&&minor>=2&&minor<=6){const errors=[],r=serverMessageReader(errors,onDebugAssert);if(!r.setReadMessage(body,body.length,0xffffffff,1))throw new Error('Invalid native audio-stream message');const value=readNetworkAudioStream(r,minor);if(r.messageReadOverflow()||r.messageReadUnderflow()||errors.length)throw new Error('Invalid native audio-stream fields');return{...value,major,minor};}
 if(major===3&&minor===10){const errors=[],r=serverMessageReader(errors,onDebugAssert);if(!r.setReadMessage(body,body.length,0xffffffff,1))throw new Error('Invalid native character export streams');const value=readCharacterExport(r);if(r.messageReadOverflow()||r.messageReadUnderflow()||errors.length)throw new Error('Invalid native character export fields');return{...value,major,minor};}
 if(major===1&&(minor===1||minor===2)){
  if(body.length)throw new Error('Invalid native server availability message');return{kind:minor===1?'server-loading':'server-unavailable',major,minor};
 }
 if(major===2&&(minor===5||minor===16)){
  if(body.length)throw new Error('Invalid native character admission response');return{kind:minor===5?'character-confirmed':'character-needed',major,minor};
 }
 if(major===2&&minor===12){if(body.length)throw new Error('Invalid native login waypoint request');return{kind:'login-waypoint-request',major,minor};}
 const runtime=major===52&&[2,3].includes(minor)||major===54&&minor===2;
 const feedback=major===18&&minor===11,spellFeedback=major===18&&minor===8,damageFeedback=major===18&&minor===3,attackFeedback=major===18&&(minor===5||minor===6),customToken=major===50&&minor===1;
 const characterFailure=major===2&&minor===18;
 const moduleMessage=major===3&&minor===1;
 const resourceMessage=major===1&&minor===3;
 const areaMessage=major===4&&minor===1;
 if(major===4&&minor===5){
  const errors=[],r=serverMessageReader(errors,onDebugAssert);
  if(!r.setReadMessage(body,body.length,0xffffffff,1))throw Error('Invalid native static lighting streams');
  const value=readAreaStaticLighting(r);
  if(r.messageReadOverflow()||r.messageReadUnderflow()||errors.length)throw Error('Invalid native static lighting fields');
  return {...value,major,minor};
 }
 if(major===4&&minor===4){const errors=[],r=serverMessageReader(errors,onDebugAssert);if(!r.setReadMessage(body,body.length,0xffffffff,1))throw Error('Invalid native weather streams');const value=readAreaWeather(r);if(r.messageReadOverflow()||r.messageReadUnderflow()||errors.length)throw Error('Invalid native weather fields');return{...value,major,minor};}
 if(major===4&&minor===13){const errors=[],r=serverMessageReader(errors,onDebugAssert);if(!r.setReadMessage(body,body.length,0xffffffff,1))throw Error('Invalid native wind streams');const value=readAreaWind(r);if(r.messageReadOverflow()||r.messageReadUnderflow()||errors.length)throw Error('Invalid native wind fields');return{...value,major,minor};}
 if(major===4&&(minor===16||minor===19)){
  // Stock 0x14076ec49 reads the original XYZ, area object ID and seconds.
  const errors=[],reader=serverMessageReader(errors,onDebugAssert);
  if(!reader.setReadMessage(body,body.length,0xffffffff,1))throw Error('Invalid native area light direction streams');
  const direction=[reader.readFloat(1,32),reader.readFloat(1,32),reader.readFloat(1,32)];
  const areaId=reader.readObjectIdClient(),durationSeconds=reader.readFloat(1,32);
  if(reader.messageReadOverflow()||reader.messageReadUnderflow()||errors.length||!direction.every(Number.isFinite)||!Number.isFinite(durationSeconds))throw Error('Invalid native area light direction fields');
  return {kind:'area-shadow-direction',major,minor,areaId,role:minor===16?0:1,direction,durationSeconds};
 }
 const objectControl=major===5&&minor===2||major===14&&minor===14;
 if(major===31&&minor===22){const errors=[],r=serverMessageReader(errors,onDebugAssert);if(!r.setReadMessage(body,body.length,0xffffffff,1))throw Error('Invalid native DM-permission streams');const value=readGameMasterPermission(r);if(r.messageReadOverflow()||r.messageReadUnderflow()||errors.length)throw Error('Invalid native DM-permission fields');return{...value,major,minor};}
 if(major===31&&minor===6){
  const errors=[],reader=serverMessageReader(errors,onDebugAssert);
  if(!reader.setReadMessage(body,body.length,0xffffffff,1))throw Error('Invalid native DM Creator streams');
  const value=readDungeonMasterCreatorLists(reader);
  if(reader.messageReadOverflow()||reader.messageReadUnderflow()||errors.length)throw Error('Invalid native DM Creator fields');
  return {...value,major,minor};
 }
 if(major===31&&minor===7){
  const errors=[],reader=serverMessageReader(errors,onDebugAssert);
  if(!reader.setReadMessage(body,body.length,0xffffffff,1))throw Error('Invalid native DM Chooser area streams');
  const value=readNetworkDmChooserAreas(reader);
  if(errors.length)throw Error('Invalid native DM Chooser area fields');
  return {...value,major,minor};
 }
 if(major===33&&(minor===4||isNetworkObjectDebugMinor(minor))){
  const errors=[],reader=serverMessageReader(errors,onDebugAssert),area=minor===4;
  if(!reader.setReadMessage(body,body.length,0xffffffff,1))throw Error(area?'Invalid native area debug streams':'Invalid native object debug streams');
  const value=area?readNetworkAreaDebugInfo(reader):readNetworkObjectDebugInfo(reader,minor);
  if(reader.messageReadOverflow()||reader.messageReadUnderflow()||errors.length)throw Error(area?'Invalid native area debug fields':'Invalid native object debug fields');
  return {...value,major,minor};
 }
 const playerList=major===10&&[1,2,3].includes(minor);
 const objectUpdates=major===5&&minor===1;
 if(major===5&&minor===8){
  // Original 7a70c0 reads a client object ID and one BOOL. It accepts
  // unread trailing data but rejects an overflow before reaching the setter.
  const errors=[],reader=serverMessageReader(errors,onDebugAssert);
  if(!reader.setReadMessage(body,body.length,0xffffffff,1))throw new Error('Invalid native placeable highlight streams');
  const objectId=reader.readObjectIdClient(),admitted=reader.readBool()!==0;
  if(reader.messageReadOverflow()||errors.length)throw new Error('Invalid native placeable highlight fields');
  return{kind:'placeable-highlight-admission',major,minor,objectId,admitted};
 }
 const dialog=major===20&&[1,2,4,5].includes(minor);
 const inventoryResult=major===12&&(minor>=1&&minor<=10||minor===14);
 if(major===27&&minor>=2&&minor<=6){const errors=[],r=serverMessageReader(errors,onDebugAssert);if(!r.setReadMessage(body,body.length,0xffffffff,1))throw new Error('Invalid native examination streams');const value=readNetworkExamine(r,minor,incomingBuild);if(r.messageReadOverflow()||r.messageReadUnderflow()||errors.length)throw new Error('Invalid native examination fields');return{...value,major,minor};}
 const projectile=major===34&&minor===1;
 const quickbar=major===30&&[1,2].includes(minor);
 const quickChat=major===22&&minor===0;
 const voicePlay=major===26&&minor===1;
 const journal=major===28&&[1,2,3,4,5,6,7,8,9,12].includes(minor),timing=major===48&&minor===1,attitude=major===41&&minor===3,mapPin=major===32&&[1,4,6].includes(minor);
 const speech=major===9&&NETWORK_SPEECH_CHANNELS.includes(minor);
 const containerStatus=major===25&&minor===1;
 if(major===13&&minor===1){const errors=[],r=serverMessageReader(errors,onDebugAssert);if(!r.setReadMessage(body,body.length,0xffffffff,1))throw Error('Invalid native inventory-window streams');const value=readInventoryWindowStatus(r);if(r.messageReadOverflow()||r.messageReadUnderflow()||errors.length)throw Error('Invalid native inventory-window fields');return {...value,major,minor};}
 const partyList=major===14&&[1,3,4].includes(minor);
 // Original4dee90 popup type1 uses36/3 and only a CExoString. Its
 // pending inviter is separately replicated in the controlled creature.
 if(major===36&&minor===3){const errors=[],r=serverMessageReader(errors,onDebugAssert);if(!r.setReadMessage(body,body.length,0xffffffff,1))throw Error('Invalid native party invitation streams');const name=text(r);if(r.messageReadOverflow()||r.messageReadUnderflow()||errors.length)throw Error('Invalid native party invitation fields');return{kind:'party-invite-notice',major,minor,name};}
 const cameraCommand=major===16&&(minor>=1&&minor<=10||minor===12),objectVisual=major===5&&minor===3,areaVisual=major===4&&minor===2;
 if(dialog&&minor===5){if(body.length)throw new Error('Invalid native dialog-close message');return{kind:'dialog-close',major,minor};}
 if(major===35&&[2,4,8,10,11].includes(minor)){const errors=[],r=serverMessageReader(errors,onDebugAssert);if(!r.setReadMessage(body,body.length,0xffffffff,1))throw Error('Invalid native barter streams');const value=readNetworkBarter(r,minor);if(r.messageReadOverflow()||r.messageReadUnderflow()||errors.length)throw Error('Invalid native barter fields');return{...value,major,minor};}
 if(objectUpdates&&body.length===0)throw new Error('Invalid empty native object-update message');
 if(!attackFeedback&&!damageFeedback&&!spellFeedback&&!feedback&&!customToken&&!runtime&&!speech&&!voicePlay&&!containerStatus&&!journal&&!timing&&!attitude&&!mapPin&&!areaVisual&&!objectVisual&&!cameraCommand&&!partyList&&!quickChat&&!quickbar&&!projectile&&!inventoryResult&&!dialog&&!objectUpdates&&!playerList&&!areaMessage&&!objectControl&&!resourceMessage&&!characterFailure&&!moduleMessage&&(major!==3||minor!==3))return{kind:'unsupported',major,minor,length:bytes.length};
 const errors=[],reader=serverMessageReader(errors,onDebugAssert);
 if(!reader.setReadMessage(body,body.length,0xffffffff,1))throw new Error('Invalid native module-time bit streams');
 if(attackFeedback||damageFeedback||spellFeedback||feedback||customToken){const value=attackFeedback?readNetworkAttackFeedback(reader,minor):damageFeedback?readNetworkDamageFeedback(reader,serverBuild):spellFeedback?readNetworkSpellFeedback(reader):feedback?readNetworkFeedback(reader,serverBuild):{kind:'custom-token',id:reader.readInt(),text:text(reader)};if(reader.messageReadOverflow()||reader.messageReadUnderflow()||errors.length)throw new Error('Invalid native feedback or token fields');return{...value,major,minor};}
 if(runtime){const value=major===52?readNetworkTlkOverrides(reader,minor):readDeviceEchoRequest(reader);if(reader.messageReadOverflow()||reader.messageReadUnderflow()||errors.length)throw new Error('Invalid native runtime message fields');return{...value,major,minor};}
 if(speech){const value=readNetworkSpeech(reader,minor);if(reader.messageReadOverflow()||reader.messageReadUnderflow()||errors.length)throw new Error('Invalid native server speech');return{...value,major,minor};}
 if(containerStatus){const value=readContainerStatus(reader);if(reader.messageReadOverflow()||reader.messageReadUnderflow()||errors.length)throw new Error('Invalid native container status');return{...value,major,minor};}
 if(journal||timing||attitude||mapPin){const value=journal?readNetworkJournal(reader,minor):timing?readNetworkTiming(reader):attitude?readNetworkAttitude(reader):readNetworkMapPin(reader,minor);if(reader.messageReadOverflow()||reader.messageReadUnderflow()||errors.length)throw new Error('Invalid native HUD message fields');return{...value,major,minor};}
 if(cameraCommand){const value=readNetworkCamera(reader,minor);if(reader.messageReadOverflow()||reader.messageReadUnderflow()||errors.length)throw new Error('Invalid native camera fields');return{...value,major,minor};}
 if(areaVisual){const value=readNetworkAreaVisual(reader,incomingBuild);if(reader.messageReadOverflow()||reader.messageReadUnderflow()||errors.length)throw new Error('Invalid native area visual fields');return{...value,major,minor};}
 if(objectVisual){const value=readNetworkObjectVisual(reader,incomingBuild,objectRules);if(reader.messageReadOverflow()||reader.messageReadUnderflow()||errors.length)throw new Error('Invalid native object visual fields');return{...value,major,minor};}
 if(partyList){const value=readNetworkParty(reader,minor);if(reader.messageReadOverflow()||reader.messageReadUnderflow()||errors.length)throw new Error('Invalid native party-list fields');return{...value,major,minor};}
 if(quickChat){const objectId=reader.readObjectIdClient(),quickChat=reader.readWord();if(reader.messageReadOverflow()||reader.messageReadUnderflow()||errors.length)throw new Error('Invalid native quick-chat fields');return{kind:'quick-chat',major,minor,objectId,quickChat};}
 if(voicePlay){const objectId=reader.readObjectIdClient(),voiceCode=reader.readByte();if(reader.messageReadOverflow()||reader.messageReadUnderflow()||errors.length)throw new Error('Invalid native creature voice fields');return{kind:'voice-play',major,minor,objectId,voiceCode};}
 if(quickbar){const value=readNetworkQuickbar(reader,minor,incomingBuild,objectRules);if(reader.messageReadOverflow()||reader.messageReadUnderflow()||errors.length)throw new Error('Invalid native quickbar fields');return{...value,major,minor};}
 if(projectile){const header=readSafeProjectileHeader({overflow:()=>reader.messageReadOverflow(),objectId:()=>reader.readObjectIdClient(),float:(scale,bits)=>reader.readFloat(scale,bits),dword:bits=>reader.readDword(bits),byte:(bits,tag)=>reader.readByte(bits,tag)});if(!header||reader.messageReadOverflow()||reader.messageReadUnderflow()||errors.length)throw new Error('Invalid native projectile fields');return{kind:'safe-projectile',major,minor,header};}
 if(inventoryResult){const value=readInventoryResponse(reader,minor);if(reader.messageReadOverflow()||reader.messageReadUnderflow()||errors.length)throw new Error('Invalid native inventory result');return{...value,major,minor};}
 if(dialog){const value=readNetworkDialog(reader,minor);if(reader.messageReadOverflow()||reader.messageReadUnderflow()||errors.length)throw new Error('Invalid native dialog fields');return{...value,major,minor};}
 if(objectUpdates){
  const updates=readObjectUpdates(reader,{...objectRules,clientBuild:incomingBuild});
  if(reader.messageReadOverflow()||updates.complete&&reader.messageReadUnderflow()||errors.length)throw new Error('Invalid native object-update fields');
  const result={kind:'object-updates',major,minor,...updates};
  if(updates.complete)orderedObjectUpdateMessages.set(result,updates.records);
  return result;
 }
 if(playerList){const list=readPlayerList(reader,minor);if(reader.messageReadOverflow()||reader.messageReadUnderflow()||errors.length)throw new Error('Invalid native player-list fields');return{...list,major,minor};}
 if(areaMessage){const entry=readClientArea(reader,incomingBuild);if(reader.messageReadOverflow()||reader.messageReadUnderflow()||errors.length)throw new Error('Invalid native area-information fields');return{kind:'client-area',major,minor,...entry};}
 if(objectControl){const playerId=reader.readDword(),objectId=reader.readObjectIdClient();if(reader.messageReadOverflow()||reader.messageReadUnderflow()||errors.length)throw new Error('Invalid native object-control fields');return{kind:'object-control',major,minor,playerId,objectId};}
 if(moduleMessage){const module=moduleInfo(reader,incomingBuild);if(reader.messageReadOverflow()||reader.messageReadUnderflow()||errors.length)throw new Error('Invalid native module-information fields');return{kind:'module-info',major,minor,module};}
 if(characterFailure){const reason=reader.readDword();if(reader.messageReadOverflow()||reader.messageReadUnderflow()||errors.length)throw new Error('Invalid native character rejection fields');return{kind:'character-rejected',major,minor,reason};}
 if(resourceMessage){const requirements=readServerResourceRequirements(reader);if(reader.messageReadOverflow()||reader.messageReadUnderflow()||errors.length)throw new Error('Invalid native server-resource message fields');return{kind:'server-resources',major,minor,requirements};}
 const mask=reader.readByte(),changes={};
 if(mask&1){changes.timeOfDay=reader.readByte();if(changes.timeOfDay===3||changes.timeOfDay===4)changes.transition=reader.readDword();}
 if(mask&2)changes.hour=reader.readByte();if(mask&4)changes.day=reader.readByte();if(mask&8)changes.month=reader.readByte();if(mask&16)changes.year=reader.readDword();
 if(reader.messageReadOverflow()||reader.messageReadUnderflow()||errors.length)throw new Error('Invalid native module-time message fields');
 return{kind:'module-time',major,minor,mask,changes};
}
