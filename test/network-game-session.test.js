import test from 'node:test';
import assert from 'node:assert/strict';
import fs from 'node:fs';
import {EventEmitter} from 'node:events';
import {NetworkGameSession} from '../electron/network_game_session.mjs';
import {cancelActionRequest,groupWaypointRequest,useObjectRequest} from '../src/network_player_requests.js';
import {writeGff,gffRecord} from '../src/gff_writer.js';
import {RESOURCE_TYPE} from '../src/resource_archive.js';
import {spellCastRequest,spellLikeCastRequest,spellPreparationRequest,spellPreparationClearRequest} from '../src/network_spell_input.js';
import {featUseRequest,modeChangeRequest} from '../src/network_feat_input.js';
import {associateCommandRequest,quickChatRequest} from '../src/network_associate_input.js';
import {itemUseRequest} from '../src/network_item_input.js';
import {restRequest,characterSheetRequest,journalWindowRequest,playerAttitudeRequest,effectIconGuiRequest,chatFocusGuiRequest,chatReplyGuiRequest,skillDescriptionGuiRequest} from '../src/network_hud_input.js';
import {chatRequest} from '../src/network_chat_input.js';
import {NativeMessageReader,NativeMessageWriter} from '../src/native_message.js';
import {readObjectUpdates} from '../src/network_object_updates.js';

const capture=JSON.parse(fs.readFileSync(new URL('../backups/animations/local-network-peer-v2.json',import.meta.url)));
const wireMessage=kind=>structuredClone(capture.transport.messages.find(m=>m.kind===kind));
const bic=()=>writeGff('BIC ',gffRecord({}));
const deferred=()=>{let resolve;const promise=new Promise(r=>resolve=r);return{promise,resolve};};
test('stock group waypoints admit a commandable creature from real object-update bytes',async()=>{
 const {session, sent}=harness({stockMovementSequence:true});
 const actorId=0x80000011,associateId=0x80000012,otherId=0x80000013,areaId=0x80000010,areaGeneration=2;
 const scope={areaId,areaGeneration};
 session.phase='playing';session.areaReadySent=true;session.areaGeneration=areaGeneration;
 session.world.areaId=areaId;session.world.localObjectId=actorId;session.world.bindNativeClockConnection(3);
 session.world.apply({kind:'object-updates',complete:true,records:[actorId,associateId,otherId].map(id=>({action:'create',objectType:5,id,state:{areaId}}))});
 const update=(id,commandable)=>{
  const writer=new NativeMessageWriter(1);writer.create(64,0xffffffff,1);
  writer.writeType(4);writer.raw(85,1);writer.writeByte(5);writer.writeObjectIdClient(id);writer.writeDword(0x2000);
  writer.writeObjectIdClient(actorId);writer.writeWord(1);writer.writeBool(false);writer.writeBool(false);writer.writeBool(commandable);
  const bytes=writer.getWriteMessage().data.subarray(3),reader=new NativeMessageReader(1);
  assert.equal(reader.setReadMessage(bytes,bytes.length,0xffffffff,1),1);
  return readObjectUpdates(reader,{clientBuild:{number:8193,revision:37,postfix:17}});
 };
 const yes=update(associateId,true),no=update(otherId,false);
 assert.equal(yes.complete,true);assert.equal(no.complete,true);
 assert.equal(yes.records[0].state.takesCommands,true);assert.equal(no.records[0].state.takesCommands,false);
 session.world.apply({kind:'object-updates',complete:true,records:[...yes.records,...no.records]});
 const actor=session.world.registry.get(actorId),sequenceOwner=session.world.nativeClockOwnerTransport(actor),position=[7,8,0],sequence=5;
 assert.equal(sequenceOwner.physicalCurrent,true);
 assert.deepEqual(await session.walkGroup({...scope,position,sequence,sequenceOwner,selectionIds:[associateId,otherId]}),{sent:true,sequence});
 assert.deepEqual(sent,[Array.from(groupWaypointRequest({areaId,position,sequence,run:false,recipients:[associateId]}))]);
 await session.disconnect();
});
test('direct native NUI defers JUI reads while retaining wire serials and arriving bindings',async()=>{
 const h=harness(),s=h.session;let reads=0;s.resolver={getResource:async()=>{reads++;throw Error('JS must not prepare native JUI');}};s.deferNuiResources=true;
 await s.receive({kind:'nui-create',token:73,id:'native-jui',format:0,resref:'authored_jui'});
 assert.equal(reads,0);assert.deepEqual(s.world.nui.windows.get(73).layout,{});assert.equal(h.events.at(-1).message.resref,'authored_jui');
 const serial=s.world.nui.windows.get(73).serial;await s.receive({kind:'nui-binds',updates:[{token:73,bind:'caption',value:'arrived while native worker loads'}]});
 assert.equal(s.world.nui.windows.get(73).serial,serial);assert.equal(s.world.nui.windows.get(73).bindings.get('caption'),'arrived while native worker loads');
 await s.receive({kind:'nui-destroy',token:73});assert.equal(s.world.nui.windows.has(73),false);
});
test('legacy JUI callers retain their existing resource read unless native loading is selected',async()=>{
 const h=harness(),s=h.session;let reads=0;const layout={title:'authored',root:{type:'label',value:'legacy'}};s.resolver={getResource:async()=>{reads++;return new TextEncoder().encode(JSON.stringify(layout));}};
 await s.receive({kind:'nui-create',token:74,id:'legacy-jui',format:0,resref:'authored_jui'});assert.equal(reads,1);assert.deepEqual(s.world.nui.windows.get(74).layout,layout);
});
test('store requests reject stale sessions/stock and leave authoritative gold/items untouched',async()=>{
 const h=harness(),s=h.session,actor={id:0xffffffff,areaId:0x80000001,objectType:5};s.phase='playing';s.areaReadySent=true;s.areaGeneration=2;s.world.areaId=actor.areaId;s.world.localObjectId=actor.id;s.world.registry.addObjectAtPos(actor.id,actor);s.world.apply({kind:'store-open',panel:0,gold:100});
 s.world.applyObjectUpdates([{action:'inventory',channel:'M',operation:'A',id:0x80000002,x:0,y:0,item:{cost:7}},{action:'inventory',channel:'R',operation:'A',id:0x80000003,x:0,y:0,item:{cost:8}}]);const base={actorId:actor.id,areaId:actor.areaId,areaGeneration:2,storeGeneration:s.world.store.generation},before=structuredClone([...s.world.registry.objects]);
 await s.storeInput({...base,operation:'buy',itemId:0x80000002});await s.storeInput({...base,operation:'sell',itemId:0x80000003});await s.examine({...base,targetId:0x80000002});assert.equal(s.world.store.gold,100);assert.deepEqual([...s.world.registry.objects],before);assert.equal(h.sent.length,3);
 for(const change of [{actorId:1},{areaGeneration:1},{storeGeneration:0},{itemId:0x80000003}])await assert.rejects(s.storeInput({...base,operation:'buy',itemId:0x80000002,...change}));await assert.rejects(s.storeInput({...base,operation:'sell',itemId:0x80000002}));await assert.rejects(s.storeInput({...base,operation:'panel',panel:5}));await assert.rejects(s.storeInput({...base,operation:'page',page:1}));assert.equal(h.sent.length,3);
 await s.storeInput({...base,operation:'close'});assert.equal(s.world.store.open,false);await assert.rejects(s.storeInput({...base,operation:'buy',itemId:0x80000002}));await assert.rejects(s.examine({...base,targetId:0x80000002}));assert.equal(h.sent.length,4);
});
test('deferred store controls do not change a replacement merchant',async t=>{
 for(const [operation,parameters] of [['close',{}],['panel',{panel:1}],['page',{page:1}]]){
  await t.test(operation,async()=>{
   const h=harness(),s=h.session,actor={id:0x80000100,areaId:0x80000200,objectType:5};
   s.phase='playing';s.areaReadySent=true;s.areaGeneration=2;
   s.world.areaId=actor.areaId;s.world.localObjectId=actor.id;s.world.registry.addObjectAtPos(actor.id,actor);
   await h.deliver({kind:'store-open',panel:0,gold:100});
   const older=s.world.store;
   s.world.inventories.get('M').pageCount=2;
   const pending=deferred();
   h.peer.sendGameMessage=()=>pending.promise;
   const request={actorId:actor.id,areaId:actor.areaId,areaGeneration:2,operation,...parameters};
   const completion=s.storeInput({...request,storeGeneration:older.generation});

   await h.deliver({kind:'store-close'});
   await h.deliver({kind:'store-open',panel:3,gold:95});
   const replacement=s.world.store;
   s.world.applyObjectUpdates([{action:'inventory',channel:'M',operation:'A',id:0x80000101,x:0,y:0,item:{cost:7}}]);
   const stock=s.world.inventories.get('M');
   stock.pageCount=2;
   assert.equal(replacement.generation,older.generation+1);
   assert.equal(stock.entries.length,1);
   const replacementBefore=structuredClone(replacement),stockBefore=structuredClone(stock);
   pending.resolve();
   assert.deepEqual(await completion,{sent:true});
   assert.equal(s.world.store,replacement);
   assert.equal(s.world.inventories.get('M'),stock);
   assert.deepEqual(replacement,replacementBefore);
   assert.deepEqual(stock,stockBefore);

   assert.deepEqual(await s.storeInput({...request,storeGeneration:replacement.generation}),{sent:true});
   if(operation==='close'){
    assert.equal(replacement.open,false);
    assert.equal(s.world.inventories.has('M'),false);
   }else{
    assert.equal(replacement.open,true);
    assert.deepEqual(stock.entries,[]);
    assert.equal(replacement.panel,operation==='panel'?1:3);
    assert.equal(replacement.page,operation==='page'?1:0);
   }
  });
 }
});
test('stream resource reads reject paths/types and never complete after their session closes',async()=>{
 const h=harness(),s=h.session,pending=deferred(),calls=[];s.resolver={};s.resources.audioResource=async(resolver,ref,type)=>{calls.push({resolver,ref,type});return pending.promise;};
 for(const [ref,type]of [['../track',8],['C:\\track',4],['track',2002],['x'.repeat(17),4]])await assert.rejects(s.getAudioResource(ref,type));
 const read=s.getAudioResource('track',8);s.closed=true;pending.resolve({type:8,bytes:Uint8Array.of(8)});await assert.rejects(read,/stale/);assert.equal(calls.length,1);await assert.rejects(s.getAudioResource('track',8),/unavailable/);
});

test('queue cancellation sends native IDs only and waits for replicated removal',async()=>{
 const h=harness(),s=h.session,actor={id:0xffffffff,objectType:5,areaId:0x80000001,playerState:{actionQueue:[{type:4,group:321,widgetSerial:0}]}};s.phase='playing';s.areaReadySent=true;s.areaGeneration=3;s.world.areaId=actor.areaId;s.world.localObjectId=actor.id;s.world.registry.addObjectAtPos(actor.id,actor);
 const request={areaId:actor.areaId,areaGeneration:3,actorId:actor.id,actionId:4,groupId:321},before=structuredClone([...s.world.registry.objects]);assert.deepEqual(await s.cancelAction(request),{sent:true});assert.deepEqual(h.sent[0],[...cancelActionRequest(request)]);assert.deepEqual([...s.world.registry.objects],before);
 assert.deepEqual(await s.cancelAction({...request,groupId:322}),{sent:false,stale:true});for(const change of [{areaId:0},{areaGeneration:2},{actorId:0xfffffffe},{actionId:-1},{groupId:65536}])await assert.rejects(s.cancelAction({...request,...change}));assert.equal(h.sent.length,1);
 actor.playerState.actionQueue=[];assert.deepEqual(await s.cancelAction(request),{sent:false,stale:true});assert.equal(h.sent.length,1);
});

test('chat sends native requests in current control scope without local echo or speaker objects',async()=>{
 const h=harness(),s=h.session,actor={id:0xffffffff,objectType:5,areaId:0x80000001};s.phase='playing';s.areaReadySent=true;s.areaGeneration=3;s.world.areaId=actor.areaId;s.world.localObjectId=actor.id;s.world.registry.addObjectAtPos(actor.id,actor);const scope={areaId:actor.areaId,areaGeneration:3,actorId:actor.id},before=structuredClone([...s.world.registry.objects]);
 for(const request of [{channel:1,text:'Hello'},{channel:6,text:'Party'},{channel:4,text:'Tell by player ID',playerId:7},{channel:4,text:'Tell by first name',recipient:'Remote Hero'}]){await s.chat({...scope,...request});assert.deepEqual(h.sent.at(-1),[...chatRequest(request)]);}
 for(const change of [{areaId:0},{areaGeneration:2},{actorId:0x80000013}])await assert.rejects(s.chat({...scope,...change,channel:1,text:'stale'}));s.phase='area-loading';await assert.rejects(s.chat({...scope,channel:1,text:'loading'}));assert.equal(h.sent.length,4);assert.deepEqual([...s.world.registry.objects],before);
});

test('HUD requests use controlled session and live player lookup, leaving all canonical resources untouched',async()=>{
 const h=harness(),s=h.session,actor={id:0xffffffff,areaId:0x80000001,objectType:5,playerState:{spellbooks:{0:{memorized:{0:[{spell:1,ready:0}]}}}}};s.phase='playing';s.areaReadySent=true;s.areaGeneration=2;s.world.areaId=actor.areaId;s.world.localObjectId=actor.id;s.world.registry.addObjectAtPos(actor.id,actor);s.world.players.set(7,{playerId:7,objectId:0x80000002,character:{id:0x80000002}});const base={areaId:actor.areaId,areaGeneration:2,actorId:actor.id},before=structuredClone(actor);
 await s.rest(base);assert.deepEqual(h.sent.at(-1),[...restRequest()]);await s.hudPanel({...base,panel:'character',open:true,page:0});assert.deepEqual(h.sent.at(-1),[...characterSheetRequest({targetId:actor.id,page:0})]);await s.hudPanel({...base,panel:'character',open:false});assert.deepEqual(h.sent.at(-1),[...characterSheetRequest({targetId:actor.id,page:-1})]);await s.hudPanel({...base,panel:'journal',open:true});assert.deepEqual(h.sent.at(-1),[...journalWindowRequest(true)]);await s.playerAttitude({...base,playerId:7,likes:false});assert.deepEqual(h.sent.at(-1),[...playerAttitudeRequest({targetId:0x80000002,likes:false})]);assert.deepEqual(actor,before);
 for(const change of [{areaGeneration:1},{actorId:1},{areaId:0}])await assert.rejects(s.rest({...base,...change}));await assert.rejects(s.hudPanel({...base,panel:'map',open:true}));await assert.rejects(s.playerAttitude({...base,playerId:8,likes:false}));assert.equal(h.sent.length,5);
});

test('Pause sends only the stock toggle under the current controlled scope', async () => {
 const h = harness();
 const s = h.session;
 const actor = {id:0x80000005,areaId:0x80000001,objectType:5};
 s.phase = 'playing';
 s.areaReadySent = true;
 s.areaGeneration = 2;
 s.world.areaId = actor.areaId;
 s.world.localObjectId = actor.id;
 s.world.registry.addObjectAtPos(actor.id,actor);
 const scope = {actorId:actor.id,areaId:actor.areaId,areaGeneration:2};
 assert.deepEqual(await s.togglePause(scope), {sent:true,serverAcknowledged:false});
 assert.deepEqual(h.sent, [[112,6,24]]);
 for (const stale of [{actorId:5},{areaId:1},{areaGeneration:1}]) await assert.rejects(s.togglePause({...scope,...stale}));
 assert.deepEqual(h.sent, [[112,6,24]]);
 assert.deepEqual(s.world.registry.get(actor.id), actor);
});

test('examination uses current canonical targets including owned inventory, rejecting stale scope and foreign items',async()=>{
 const h=harness(),s=h.session,actor={id:0xffffffff,areaId:0x80000001,objectType:5};s.phase='playing';s.areaReadySent=true;s.areaGeneration=2;s.world.areaId=actor.areaId;s.world.localObjectId=actor.id;s.world.registry.addObjectAtPos(actor.id,actor);const target={id:0x80000002,areaId:actor.areaId,objectType:10},item={id:0x80000003,objectType:6,inventoryLocation:{ownerId:actor.id},item:{identified:0}};s.world.registry.addObjectAtPos(target.id,target);s.world.registry.addObjectAtPos(item.id,item);const base={actorId:actor.id,areaId:actor.areaId,areaGeneration:2},before=structuredClone(item);await s.examine({...base,targetId:target.id});await s.examine({...base,targetId:item.id});assert.equal(h.sent.length,2);assert.deepEqual(item,before);for(const change of [{actorId:1},{areaId:0},{areaGeneration:1},{targetId:123}])await assert.rejects(s.examine({...base,targetId:target.id,...change}));item.inventoryLocation.ownerId=123;await assert.rejects(s.examine({...base,targetId:item.id}));item.equipmentOwnerId=actor.id;await s.examine({...base,targetId:item.id});assert.equal(h.sent.length,3);
});
test('chat-focus GUI events retain original mode IDs and controlled-scope admission',async()=>{
 const h=harness(),s=h.session,actor={id:0xffffffff,areaId:0x80000001,objectType:5};s.phase='playing';s.areaReadySent=true;s.areaGeneration=2;s.world.areaId=actor.areaId;s.world.localObjectId=actor.id;s.world.registry.addObjectAtPos(actor.id,actor);const base={areaId:actor.areaId,areaGeneration:2,actorId:actor.id,panel:'chat-focus',mode:2},before=structuredClone(actor);
 for(const revision of [34,35])for(const open of [false,true]){s.serverBuild={number:8193,revision,postfix:0};await s.hudPanel({...base,open});assert.deepEqual(h.sent.at(-1),[...chatFocusGuiRequest({mode:2,focused:open,includePosition:revision>=35})]);}
 for(const change of [{actorId:1},{areaId:0},{areaGeneration:1},{mode:5},{mode:-1},{open:1}])await assert.rejects(s.hudPanel({...base,open:true,...change}));assert.deepEqual(actor,before);assert.equal(h.sent.length,4);
});
test('Quick Chat menu emits stock GUI events before any voice, scoped to the current actor',async()=>{
 const h=harness(),s=h.session,actor={id:42,areaId:77,objectType:5};s.phase='playing';s.areaReadySent=true;s.areaGeneration=2;s.world.areaId=actor.areaId;s.world.localObjectId=actor.id;s.world.registry.addObjectAtPos(actor.id,actor);
 const base={areaId:77,areaGeneration:2,actorId:42,panel:'quick-chat-menu',open:true};
 for(const revision of [34,35]){
  s.serverBuild={number:8193,revision,postfix:0};const start=h.sent.length;
  await s.hudPanel({...base,operation:'open',selection:0});
  await s.hudPanel({...base,operation:'select',selection:87});
  await s.hudPanel({...base,operation:'select',selection:69,quickChat:0});
  await s.hudPanel({...base,open:false,operation:'dismiss',selection:0});
  const [open,category,phrase,voice,dismiss]=h.sent.slice(start);
  assert.deepEqual(voice,[...quickChatRequest({quickChat:0})]);assert.equal(h.sent.length-start,5);
  for(const [packet,event,selection] of [[open,18,0],[category,19,87],[phrase,19,69],[dismiss,20,0]]){
   assert.deepEqual(packet.slice(0,3),[112,53,1]);const bytes=Uint8Array.from(packet.slice(3)),r=new NativeMessageReader(1);assert.equal(r.setReadMessage(bytes,bytes.length,0xffffffff,1),1);
   assert.deepEqual([r.readWord(),r.readWord(),r.readObjectIdClient()],[event,selection,0x7f000000]);
   if(revision===35)assert.deepEqual([r.readFloat(),r.readFloat(),r.readFloat()],[0,0,0]);
   assert.equal(r.messageReadOverflow(),0);assert.equal(r.messageReadUnderflow(),0);
  }
 }
 for(const change of [{actorId:1},{areaGeneration:1},{open:false},{selection:0},{selection:256},{quickChat:-1},{operation:'open',selection:0},{operation:'invalid'}])await assert.rejects(s.hudPanel({...base,operation:'select',selection:69,quickChat:0,...change}));
 assert.equal(h.sent.length,10);
 const send=h.peer.sendGameMessage;h.peer.sendGameMessage=async packet=>{await send(packet);s.areaGeneration++;};
 await assert.rejects(s.hudPanel({...base,operation:'select',selection:69,quickChat:0}));assert.equal(h.sent.length,11);
});
test('chat replies resolve current controlled player targets and account Tells retain current identity',async()=>{
 const h=harness(),s=h.session,actor={id:0xffffffff,areaId:0x80000001,objectType:5};s.phase='playing';s.areaReadySent=true;s.areaGeneration=2;s.world.areaId=actor.areaId;s.world.localObjectId=actor.id;s.world.registry.addObjectAtPos(actor.id,actor);
 const player={name:'Other Account',isDM:true,objectId:0x80000020,character:{id:0x80000010}},scope={areaId:actor.areaId,areaGeneration:2,actorId:actor.id},base={...scope,panel:'chat-reply',open:true,playerId:7,targetId:player.objectId};s.world.players.set(7,player);const before=structuredClone(player);
 for(const revision of [34,35]){s.serverBuild={number:8193,revision,postfix:0};await s.hudPanel(base);assert.deepEqual(h.sent.at(-1),[...chatReplyGuiRequest({targetId:player.objectId,includePosition:revision>=35})]);}
 for(const change of [{playerId:8},{playerId:'7'},{targetId:player.character.id},{open:false},{actorId:1},{areaId:1},{areaGeneration:1}])await assert.rejects(s.hudPanel({...base,...change}));
 const tell={...scope,channel:4,playerId:7,playerAccount:'Other Account',text:'hello'};await s.chat(tell);assert.deepEqual(h.sent.at(-1),[...chatRequest({channel:4,playerId:7,text:'hello'})]);assert.deepEqual(player,before);
 for(const change of [{playerAccount:'other account'},{playerId:8},{channel:1}])await assert.rejects(s.chat({...tell,...change}));
 player.objectId=actor.id;await s.hudPanel({...base,targetId:actor.id});assert.deepEqual(h.sent.at(-1),[...chatReplyGuiRequest({targetId:actor.id,includePosition:true})]);
 s.world.players.delete(7);await assert.rejects(s.hudPanel(base));await assert.rejects(s.chat(tell));s.world.players.set(7,{...player,name:'Reused player ID'});await assert.rejects(s.chat(tell));assert.deepEqual(actor,{id:0xffffffff,areaId:0x80000001,objectType:5});
});
test('repeated skill inspections send current controlled-row GUI3 without changing received skills or inventing a result',async()=>{
 const h=harness(),s=h.session,actor={id:0xffffffce,areaId:0x80000001,objectType:5,inventoryStats:{skills:[{index:11,flag:true,value:-1},{index:26,flag:true,value:0},{index:1,flag:false,value:5}]}};
 s.phase='playing';s.areaReadySent=true;s.areaGeneration=2;s.world.areaId=actor.areaId;s.world.localObjectId=actor.id;s.world.registry.addObjectAtPos(actor.id,actor);
 const base={areaId:actor.areaId,areaGeneration:2,actorId:actor.id,targetId:actor.id,panel:'skill',open:true,skillId:11},before=structuredClone(actor);
 for(const revision of [34,35])for(let click=0;click<2;click++){
  s.serverBuild={number:8193,revision,postfix:0};assert.deepEqual(await s.hudPanel(base),{sent:true});
  assert.deepEqual(h.sent.at(-1),[...skillDescriptionGuiRequest({skillId:11,targetId:actor.id,includePosition:revision>=35})]);
 }
 await s.hudPanel({...base,skillId:26});assert.deepEqual(actor,before);
 for(const change of [{actorId:1},{areaId:0},{areaGeneration:1},{targetId:0xffffffff},{skillId:1},{skillId:99},{skillId:'11'},{skillId:65536},{skillId:11.5},{open:false}])await assert.rejects(s.hudPanel({...base,...change}));
 actor.inventoryStats.skills=[];await assert.rejects(s.hudPanel(base));s.phase='area-loading';await assert.rejects(s.hudPanel(base));assert.equal(h.sent.length,5);
});

test('effect-icon GUI events require a live disclosed icon and preserve server state',async()=>{
 const h=harness(),s=h.session,actor={id:0xffffffff,areaId:0x80000001,objectType:5,playerState:{effectIcons:{1:0,600:1}}};s.phase='playing';s.areaReadySent=true;s.areaGeneration=2;s.world.areaId=actor.areaId;s.world.localObjectId=actor.id;s.world.registry.addObjectAtPos(actor.id,actor);const base={areaId:actor.areaId,areaGeneration:2,actorId:actor.id,panel:'effect',open:true},before=structuredClone(actor);
 for(const revision of [34,35]){s.serverBuild={number:8193,revision,postfix:0};await s.hudPanel({...base,effectId:1});assert.deepEqual(h.sent.at(-1),[...effectIconGuiRequest({effectId:1,includePosition:revision>=35})]);}
 await s.hudPanel({...base,effectId:600});assert.deepEqual(actor,before);
 for(const change of [{actorId:1},{areaId:0},{areaGeneration:1},{effectId:99},{effectId:65536},{effectId:1.5},{open:false}])await assert.rejects(s.hudPanel({...base,effectId:1,...change}));
 delete actor.playerState.effectIcons[1];await assert.rejects(s.hudPanel({...base,effectId:1}));s.phase='area-loading';await assert.rejects(s.hudPanel({...base,effectId:600}));assert.equal(h.sent.length,3);
});
test('container use, close/page and transfers preserve server ownership and reject stale scope',async()=>{
 const h=harness(),s=h.session,actor={id:0xffffffff,areaId:0x80000001,objectType:5,replicated:{position:[1,2,0]}},bag={id:0x80000002,objectType:6,item:{baseItem:66},inventoryLocation:{ownerId:actor.id,channel:'R'}},item={id:0x80000003,objectType:6,item:{},inventoryLocation:{ownerId:actor.id,channel:'R'}};s.phase='playing';s.areaReadySent=true;s.areaGeneration=2;s.world.areaId=actor.areaId;s.world.localObjectId=actor.id;for(const o of [actor,bag,item])s.world.registry.addObjectAtPos(o.id,o);const base={areaId:actor.areaId,areaGeneration:2,actorId:actor.id},before=structuredClone(item);
 await s.interact({...base,targetId:bag.id,action:'object.use'});assert.deepEqual(h.sent.at(-1).slice(0,3),[112,6,11]);assert.equal(s.world.containers.size,0);await assert.rejects(s.itemAction({...base,itemId:item.id,operation:'move',destinationId:bag.id}));
 s.world.apply({kind:'container-status',targetId:bag.id,primary:1});await s.itemAction({...base,itemId:item.id,operation:'move',destinationId:bag.id});assert.deepEqual(h.sent.at(-1).slice(0,3),[112,12,9]);assert.deepEqual(item,before);item.inventoryLocation={ownerId:bag.id,channel:'C'};await s.examine({...base,targetId:item.id});await s.itemAction({...base,itemId:item.id,operation:'move',destinationId:actor.id});assert.equal(item.inventoryLocation.ownerId,bag.id);
 const containerUse={...base,targetId:bag.id,operation:'use'};const containerView=structuredClone(s.world.inventories.get('C'));
 await s.containerInput(containerUse);assert.deepEqual(h.sent.at(-1),[...useObjectRequest({targetId:bag.id,flag0:false,flag1:false})]);assert.equal(s.world.containers.get('C'),bag.id);assert.deepEqual(s.world.inventories.get('C'),containerView);
 for(const change of [{actorId:1},{areaGeneration:1},{targetId:123}])await assert.rejects(s.containerInput({...containerUse,...change}));
 await s.containerInput({...base,targetId:bag.id,operation:'next'});assert.deepEqual(h.sent.at(-1),[112,25,2]);await s.containerInput({...base,targetId:bag.id,operation:'close'});assert.equal(s.world.containers.get('C'),0x7f000000);assert.equal(item.inventoryLocation.ownerId,bag.id);for(const change of [{actorId:1},{areaGeneration:1},{targetId:123}])await assert.rejects(s.containerInput({...base,targetId:bag.id,operation:'next',...change}));s.world.apply({kind:'container-status',targetId:0x7f000000,primary:1});await assert.rejects(s.itemAction({...base,itemId:item.id,operation:'move'}));
});

test('deferred container close preserves a newer primary opening of the same object',async t=>{
 const invalid=0x7f000000,areaId=0x80000001,actorId=0x80000002,targetId=0x80000003;
 const oldItem=0x80000004,newItem=0x80000005,alternateId=0x80000006,alternateItem=0x80000007;
 for(const reopen of [false,true])await t.test(reopen?'ordered same-ID reopen survives':'same opening closes through inventory refreshes',async()=>{
  const {session,peer,deliver}=harness(),gate=deferred(),sent=[];
  session.phase='playing';session.areaReadySent=true;session.areaGeneration=4;
  session.world.areaId=areaId;session.world.localObjectId=actorId;
  session.world.registry.addObjectAtPos(actorId,{id:actorId,areaId,objectType:5});
  const status=(id,primary=1)=>deliver({kind:'container-status',targetId:id,primary});
  const add=(id,channel='C')=>deliver({kind:'object-updates',records:[{action:'inventory',channel,operation:'A',id,x:2,y:6,item:{baseItem:0}}]});
  await status(targetId);await add(oldItem);
  const priorView=session.world.inventories.get('C');
  peer.sendGameMessage=bytes=>{sent.push(Array.from(bytes));return gate.promise;};
  const close=session.containerInput({areaId,areaGeneration:4,actorId,targetId,operation:'close'});
  assert.equal(sent.length,1);assert.deepEqual(sent[0].slice(0,3),[112,25,1]);
  if(reopen){await status(invalid);await status(targetId);}
  await add(newItem);await status(alternateId,0);await add(alternateItem,'c');
  const refreshed=session.world.inventories.get('C');
  assert.notEqual(refreshed,priorView);
  assert.deepEqual(refreshed.entries.map(row=>row.id),reopen?[newItem]:[oldItem,newItem]);
  gate.resolve();assert.deepEqual(await close,{sent:true});
  assert.equal(session.world.containers.get('C'),reopen?targetId:invalid);
  assert.deepEqual(session.world.inventories.get('C').entries.map(row=>row.id),reopen?[newItem]:[]);
  assert.equal(session.world.containers.get('c'),alternateId);
  assert.deepEqual(session.world.inventories.get('c').entries.map(row=>row.id),[alternateItem]);
 });
});

test('preparation uses typed server requests and never grants, readies or clears canonical spells locally',async()=>{
 const h=harness(),s=h.session,actor={id:0xffffffff,areaId:0x80000001,objectType:5,playerState:{spellbooks:{0:{memorized:{1:[null,{spell:123,ready:1}]}}}}};s.phase='playing';s.areaReadySent=true;s.areaGeneration=2;s.world.areaId=actor.areaId;s.world.localObjectId=actor.id;s.world.registry.addObjectAtPos(actor.id,actor);
 const base={areaId:actor.areaId,areaGeneration:2,actorId:actor.id,classIndex:0,slot:0},request={...base,spellId:123,domainLevel:0,metamagic:0},before=structuredClone(actor);
 await s.prepareSpell(request);assert.deepEqual(h.sent.at(-1),[...spellPreparationRequest(request)]);await s.prepareSpell({...base,clear:true,level:1});assert.deepEqual(h.sent.at(-1),[...spellPreparationClearRequest({...base,level:1})]);assert.deepEqual(actor,before);
 for(const change of [{actorId:1},{areaGeneration:1},{areaId:0},{classIndex:256},{slot:-1},{spellId:-1},{clear:1}])await assert.rejects(s.prepareSpell({...request,...change}));assert.equal(h.sent.length,2);await s.disconnect();await assert.rejects(s.prepareSpell(request),/not ready/);
});

test('item powers send native requests for the controlled inventory and preserve authoritative charges/actions',async()=>{
 const h=harness(),s=h.session,actor={id:0xffffffff,objectType:5,areaId:0x80000001,replicated:{}},item={id:0x80000002,objectType:6,item:{propertyUses:[3],properties:[{type:15,remaining:1}]},inventoryLocation:{ownerId:actor.id,channel:'R'}};s.phase='playing';s.areaReadySent=true;s.areaGeneration=2;s.world.areaId=actor.areaId;s.world.localObjectId=actor.id;for(const o of [actor,item])s.world.registry.addObjectAtPos(o.id,o);
 const r={areaId:actor.areaId,areaGeneration:2,itemId:item.id,propertyIndex:0,variant:255,targetId:actor.id,position:[0,0,0]},before=structuredClone([...s.world.registry.objects]);assert.deepEqual(await s.useItem(r),{sent:true});assert.deepEqual(h.sent.at(-1),[...itemUseRequest(r)]);assert.deepEqual([...s.world.registry.objects],before);
 for(const change of [{areaGeneration:1},{areaId:2},{itemId:123},{propertyIndex:256},{targetId:123},{position:[0,NaN,0]}])await assert.rejects(s.useItem({...r,...change}));item.inventoryLocation.ownerId=123;await assert.rejects(s.useItem(r),/source/);assert.equal(h.sent.length,1);await s.disconnect();await assert.rejects(s.useItem(r),/not ready/);
});

test('item powers cannot use a grounded source through a stale shortcut',async()=>{
 const h=harness(),session=h.session,areaId=7,areaGeneration=1,actorId=0x80000001,itemId=0x80000002;
 Object.assign(session,{phase:'playing',areaReadySent:true,areaGeneration});
 const world=session.world;
 world.areaId=areaId;world.localObjectId=actorId;
 world.registry.addObjectAtPos(actorId,{id:actorId,objectType:5,areaId,replicated:{position:[1,2,0]}});
 const item={baseItem:0,properties:[{type:15,remaining:1}]};
 const disclose={action:'inventory',channel:'R',operation:'A',id:itemId,x:0,y:0,item};
 await h.deliver({kind:'object-updates',records:[disclose],complete:true});
 world.quickbar[0]={type:1,itemId};
 const request={areaId,areaGeneration,itemId,propertyIndex:0,targetId:actorId,position:[0,0,0]};
 await session.useItem(request);
 assert.deepEqual(h.sent[0],[...itemUseRequest(request)]);

 await h.deliver({kind:'object-updates',records:[{action:'create',objectType:6,id:itemId,state:{position:[1,2,0]}}],complete:true});
 const ground=world.registry.get(itemId);
 assert.deepEqual([ground.areaId,ground.inventoryLocation,ground.equipmentOwnerId,ground.inventoryLocationStatus,world.quickbar[0].itemId],[areaId,null,null,'current',itemId]);
 const before=structuredClone(ground);
 await assert.rejects(session.useItem(request),/source is unavailable/);
 assert.equal(h.sent.length,1);
 assert.deepEqual(world.registry.get(itemId),before);

 await h.deliver({kind:'object-updates',records:[disclose],complete:true});
 await session.useItem(request);
 assert.deepEqual(h.sent[1],[...itemUseRequest(request)]);
 const otherId=0x80000003;
 world.registry.addObjectAtPos(otherId,{id:otherId,objectType:6,areaId:0x7f000000,replicated:{}});
 world.quickbar[1]={type:1,itemId:otherId};
 await session.useItem({...request,itemId:otherId});
 assert.deepEqual(h.sent[2],[...itemUseRequest({...request,itemId:otherId})]);
 const equippedId=0x80000004;
 world.registry.addObjectAtPos(equippedId,{id:equippedId,objectType:6,areaId:0x7f000000,inventoryLocation:{ownerId:actorId,channel:'I'},equipmentOwnerId:actorId,inventoryLocationStatus:'current'});
 await session.useItem({...request,itemId:equippedId});
 assert.deepEqual(h.sent[3],[...itemUseRequest({...request,itemId:equippedId})]);
 await session.disconnect();
});

test('inventory panel request clears only GUI repository entries before transport can deliver the fresh page',async()=>{
 const h=harness(),s=h.session,actor={id:0xffffffff,objectType:5,areaId:0x80000001,replicated:{}};s.phase='playing';s.areaReadySent=true;s.areaGeneration=2;s.world.areaId=actor.areaId;s.world.localObjectId=actor.id;s.world.registry.addObjectAtPos(actor.id,actor);s.world.inventories.set('R',{entries:[{id:0x80000002,x:0,y:0}]});const before=structuredClone([...s.world.registry.objects]);let observed=false;h.peer.sendGameMessage=async()=>{observed=true;assert.deepEqual(s.world.inventories.get('R').entries,[]);};await s.inventoryPanel({areaId:actor.areaId,areaGeneration:2,panel:0});assert.ok(observed);assert.deepEqual([...s.world.registry.objects],before);s.world.inventories.get('R').entries=[{id:0x80000002}];await assert.rejects(s.inventoryPanel({areaId:actor.areaId,areaGeneration:2,panel:256}));assert.equal(s.world.inventories.get('R').entries.length,1,'invalid input does not clear the current panel');
});

test('associate requests require current control and canonical targets but leave ownership, AI and unpossession to the server',async()=>{
 const h=harness(),s=h.session,actor={id:0x80000002,areaId:0x80000001,objectType:5,replicated:{master:0xffffffff,field908:3}},target={id:0xffffffff,areaId:0x80000003,objectType:5,replicated:{}};
 s.phase='playing';s.areaReadySent=true;s.areaGeneration=2;s.world.areaId=actor.areaId;s.world.localObjectId=actor.id;for(const o of [actor,target])s.world.registry.addObjectAtPos(o.id,o);
 const r={areaId:actor.areaId,areaGeneration:2,actorId:actor.id,targetId:actor.id,command:-13},before=structuredClone([...s.world.registry.objects]);
 assert.deepEqual(await s.associateCommand(r),{sent:true});assert.deepEqual(h.sent.at(-1),[...associateCommandRequest(r)]);assert.equal(s.world.localObjectId,actor.id);
 await s.associateCommand({...r,targetId:target.id,command:-5});assert.deepEqual([...s.world.registry.objects],before,'no native ownership/AI/control result is synthesized');
 const n=h.sent.length;for(const change of [{areaId:actor.areaId+1},{areaGeneration:1},{actorId:target.id},{targetId:0x7f000000},{command:2147483648}])await assert.rejects(s.associateCommand({...r,...change}));assert.equal(h.sent.length,n);
 target.replicationRemoved=true;await assert.rejects(s.associateCommand({...r,targetId:target.id}));await s.disconnect();await assert.rejects(s.associateCommand(r),/not ready/);
});
function harness(overrides={}){
 const peer=new EventEmitter(),sent=[],diagnostics=[],events=[],states=[];let identityDisposals=0,buildDisposals=0,disconnects=0;
 peer.connect=async()=>({kind:'test-peer'});peer.sendGameMessage=async bytes=>{sent.push(Array.from(bytes));};peer.disconnect=async()=>{disconnects++;peer.emit('closed');};
 const resolver={getResource:async()=>Uint8Array.of(7).buffer};
 const session=new NetworkGameSession({peer,identity:{dispose:()=>identityDisposals++},build:{build:capture.clientBuild,dispose:()=>buildDisposals++},resources:{findFile:async()=>'/private/module.nwm'},language:0,openModule:async()=>resolver,loadRules:async()=>({}),decodeMessage:m=>m,onDiagnostic:d=>diagnostics.push(d),...overrides});
 session.on('message',m=>events.push(m));session.on('state',s=>states.push(s));
 const deliver=async m=>{peer.emit('message',m);await session.delivery;};
 return{session,peer,sent,diagnostics,events,states,deliver,disposals:()=>[identityDisposals,buildDisposals,disconnects]};
}

test('global quickchat and server-owned associate shortcuts use current control without local AI or ownership mutation',async()=>{
 const h=harness(),s=h.session,actor={id:0xffffffff,areaId:0x80000001,objectType:5,replicated:{},familiarId:0x80000002};s.phase='playing';s.areaReadySent=true;s.areaGeneration=2;s.world.areaId=actor.areaId;s.world.localObjectId=actor.id;s.world.registry.addObjectAtPos(actor.id,actor);
 const r={areaId:actor.areaId,areaGeneration:2,actorId:actor.id},before=structuredClone(actor);await s.quickChat({...r,quickChat:22});assert.deepEqual(h.sent.at(-1),[...quickChatRequest({quickChat:22})]);
 for(const change of [{actorId:0x80000002},{areaGeneration:1},{quickChat:65536}])await assert.rejects(s.quickChat({...r,quickChat:22,...change}));
 for(const [button,expected]of [[{type:38},[112,6,19]],[{type:42,intParam:65558},[...quickChatRequest({quickChat:22})]],[{type:39,intParam:65528,associateType:3,associateId:123},[...associateCommandRequest({targetId:actor.familiarId,command:-8})]],[{type:39,intParam:-9,associateType:2},[...associateCommandRequest({targetId:0x7f000000,command:-9})]]]){s.world.quickbar[10]=button;assert.deepEqual(await s.activateQuickbar({...r,index:10}),{sent:true});assert.deepEqual(h.sent.at(-1),expected);}
 s.world.quickbar[10]={type:39,intParam:-8,associateType:0};const n=h.sent.length;assert.deepEqual(await s.activateQuickbar({...r,index:10}),{sent:false});assert.equal(h.sent.length,n);assert.deepEqual(actor,before);await s.disconnect();await assert.rejects(s.quickChat({...r,quickChat:22}),/not ready/);
});

test('server character rejection retains its native reason and never admits or exposes the character payload',async()=>{
 const h=harness();await h.session.selectCharacter(bic());await h.deliver({kind:'character-rejected',major:2,minor:18,reason:66222});assert.equal(h.session.phase,'character-rejected');assert.equal(h.session.state().characterConfirmed,false);assert.equal(h.session.state().areaReady,false);assert.deepEqual(h.diagnostics,[{code:'network.character-rejected',reason:'The server rejected the selected character',strRef:66222}]);await h.session.disconnect();
});
test('spell input uses module metadata, current canonical targets and no local gameplay or slot mutation',async()=>{
 const h=harness(),s=h.session,id=0xffffffff,areaId=0x80000001;s.phase='playing';s.areaReadySent=true;s.areaGeneration=2;s.world.areaId=areaId;s.world.localObjectId=id;s.world.registry.addObjectAtPos(id,{id,objectType:5,areaId,replicated:{},playerState:{spellbooks:{0:{memorized:{0:[{spell:123,ready:1}]}}}}});s.objectRules.spellInputInfo=n=>n===123?{targetType:9}:null;
 const itemId=0x80000002;s.world.registry.addObjectAtPos(itemId,{id:itemId,objectType:6,areaId:0x7f000000,inventoryLocation:{channel:'R',ownerId:id}});const before=structuredClone([...s.world.registry.objects]),r={areaId,areaGeneration:2,spellId:123,classIndex:0,domainLevel:0,metamagic:0,spontaneous:false,targetId:id,position:[1,2,3],targetType:0};
 for(const targetId of [id,itemId,0x7f000000]){assert.deepEqual(await s.castSpell({...r,targetId}),{sent:true});assert.deepEqual(h.sent.at(-1),[...spellCastRequest({...r,targetId,targetType:9})]);}assert.deepEqual([...s.world.registry.objects],before);
 for(const change of [{areaGeneration:1},{areaId:areaId+1},{targetId:0x80000003},{spellId:124},{classIndex:256},{position:[0,0,Infinity]}])await assert.rejects(s.castSpell({...r,...change}));assert.equal(h.sent.length,3);await s.disconnect();await assert.rejects(s.castSpell(r),/not ready/);
});

test('feat/mode input uses only the current controlled session and never spends or grants replicated resources',async()=>{
 const h=harness(),s=h.session,id=0xffffffff,areaId=0x80000001;s.phase='playing';s.areaReadySent=true;s.areaGeneration=2;s.world.areaId=areaId;s.world.localObjectId=id;s.world.registry.addObjectAtPos(id,{id,objectType:5,areaId,replicated:{},playerState:{feats:[303],featUses:{303:1}}});s.objectRules.featInputInfo=n=>n===303?{}:null;
 const base={areaId,areaGeneration:2},r={...base,featId:303,targetId:id},before=structuredClone([...s.world.registry.objects]);await s.useFeat(r);assert.deepEqual(h.sent.at(-1),[...featUseRequest(r)]);await s.changeMode({...base,modeId:3});assert.deepEqual(h.sent.at(-1),[...modeChangeRequest({modeId:3})]);assert.deepEqual([...s.world.registry.objects],before);
 for(const change of [{areaGeneration:1},{areaId:areaId+1},{targetId:123},{featId:304},{auxiliary:65536}])await assert.rejects(s.useFeat({...r,...change}));await assert.rejects(s.changeMode({...base,modeId:256}));await assert.rejects(s.changeMode({...base,modeId:5,targetId:123}));assert.equal(h.sent.length,2);await assert.rejects(s.possessFamiliar({...base,areaGeneration:1}));await s.possessFamiliar(base);assert.deepEqual(h.sent.at(-1),[112,6,19]);assert.deepEqual([...s.world.registry.objects],before);await s.disconnect();await assert.rejects(s.useFeat(r),/not ready/);
});

test('innate input requires current canonical targets and leaves server ability pools untouched',async()=>{
 const h=harness(),s=h.session,id=0xffffffff,areaId=0x80000001;s.phase='playing';s.areaReadySent=true;s.areaGeneration=2;s.world.areaId=areaId;s.world.localObjectId=id;s.world.registry.addObjectAtPos(id,{id,objectType:5,areaId,replicated:{},playerState:{specialAbilities:[{spell:123,level:7,state:1}]}});s.objectRules.spellInputInfo=n=>n===123?{targetType:1}:null;
 const r={areaId,areaGeneration:2,spellId:123,casterLevel:7,targetId:id,position:[1,2,3]},before=structuredClone([...s.world.registry.objects]);
 for(const targetId of [id,0x7f000000]){assert.deepEqual(await s.castSpellLike({...r,targetId}),{sent:true});assert.deepEqual(h.sent.at(-1),[...spellLikeCastRequest({...r,targetId})]);}assert.deepEqual([...s.world.registry.objects],before);
 for(const change of [{areaGeneration:1},{areaId:areaId+1},{targetId:0x80000003},{spellId:124},{casterLevel:256},{position:[0,0,Infinity]}])await assert.rejects(s.castSpellLike({...r,...change}));assert.equal(h.sent.length,2);await s.disconnect();await assert.rejects(s.castSpellLike(r),/not ready/);
});
test('quickbar assignment and paired activation use only the controlled session and never create a local gameplay action',async()=>{
 const h=harness(),s=h.session,id=0xffffffff,areaId=0x80000001;s.phase='playing';s.areaReadySent=true;s.areaGeneration=2;s.world.areaId=areaId;s.world.localObjectId=id;s.world.registry.addObjectAtPos(id,{id,objectType:5,areaId,replicated:{}});
 s.objectRules.quickbarItemInfo=()=>({container:0,equipableSlots:16});
 for(const itemId of [0x80000002,0x80000003])s.world.registry.addObjectAtPos(itemId,{id:itemId,objectType:6,item:{},inventoryLocation:{ownerId:id,channel:'R'}});
 const request={areaId,areaGeneration:2,index:4,button:{type:1,itemId:0x80000002,secondaryItemId:0x80000003,intParam:255}};assert.equal((await s.assignQuickbar(request)).sent,true);assert.deepEqual(h.sent[0].slice(0,3),[112,30,2]);assert.equal(s.world.quickbar[4].secondaryItemId,0x80000003);
 assert.equal((await s.activateQuickbar({areaId,areaGeneration:2,index:4})).sent,true);assert.deepEqual(h.sent[1].slice(0,3),[112,12,11]);assert.equal(s.world.registry.get(id).objectActionState,undefined);
 await assert.rejects(s.assignQuickbar({...request,areaGeneration:1}),/not ready/);await assert.rejects(s.assignQuickbar({...request,button:{...request.button,itemId:0x80000009}}),/item is unavailable/);await assert.rejects(s.activateQuickbar({areaId,areaGeneration:2,index:36}),/index/);assert.equal(h.sent.length,2);
 await s.assignQuickbar({...request,index:5,button:{type:2,classIndex:0,intParam:1,metamagic:0,domainLevel:0}});await assert.rejects(s.activateQuickbar({areaId,areaGeneration:2,index:5}),/not connected/);assert.ok(h.diagnostics.some(d=>d.code==='network.quickbar-action-unhandled'));assert.equal(h.sent.length,3);
 s.objectRules.quickbarItemInfo=()=>({container:1,equipableSlots:16});await s.activateQuickbar({areaId,areaGeneration:2,index:4});assert.deepEqual(h.sent.at(-1).slice(0,3),[112,6,11]);
 for(const info of [{container:0,equipableSlots:0},null]){s.objectRules.quickbarItemInfo=()=>info;await assert.rejects(s.activateQuickbar({areaId,areaGeneration:2,index:4}),/not connected/);assert.equal(h.sent.length,4);}
 h.peer.sendGameMessage=async()=>{s.areaGeneration++;};await assert.rejects(s.assignQuickbar({...request,index:7}),/not ready/);assert.equal(s.world.quickbar[7].type,0);
});

test('admission waits for resources and unchanged character; area entry waits for renderer acknowledgement',async()=>{
 const h=harness();const input=bic(),unchanged=Uint8Array.from(input);await h.session.selectCharacter(input);assert.deepEqual(input,unchanged);assert.equal(h.sent.length,0);
 await h.session.connect({});assert.deepEqual(h.sent,[[112,1,0]]);
 await h.deliver(wireMessage('server-resources'));assert.equal(h.sent.length,2);assert.deepEqual(h.sent[1].slice(0,3),[112,2,1]);assert.equal(h.session.character,null);
 await h.deliver({kind:'character-needed'});assert.equal(h.sent.length,2);
 await h.deliver(wireMessage('character-confirmed'));await h.deliver(wireMessage('module-info'));assert.deepEqual(h.sent.at(-1),[112,3,2]);
 await h.deliver(wireMessage('client-area'));assert.equal(h.sent.length,3);assert.equal(h.session.phase,'area-loading');assert.equal(h.events.at(-1).areaGeneration,1);
 await assert.rejects(h.session.areaReady(0),/stale/);assert.equal(h.sent.length,3);await h.session.areaReady(1);assert.deepEqual(h.sent.at(-1),[112,4,3]);assert.equal(h.session.phase,'playing');
 await assert.rejects(h.session.areaReady(1),/stale/);assert.equal(h.sent.length,4);
 assert.equal(JSON.stringify([h.states,h.events]).includes('/private'),false);
 await h.session.disconnect();await h.session.disconnect();assert.deepEqual(h.disposals(),[1,1,1]);assert.equal(h.session.phase,'closed');
});

test('unavailable content or invalid active rules cannot admit a character or report resource readiness',async()=>{
 for(const overrides of [{resources:{findFile:async()=>null}},{loadRules:async()=>{throw new Error('Invalid server table');}}]){
  const h=harness(overrides);await h.session.connect({});await h.session.selectCharacter(bic());
  const message=wireMessage('server-resources');
  await h.deliver(message);assert.equal(h.sent.length,1);assert.equal(h.session.state().resourcesReady,false);assert.equal(h.session.phase,'resources-unavailable');assert.ok(h.diagnostics.length);
  await h.session.disconnect();
 }
});

test('a custom server without a campaign NWM opens the advertised context before decoding or uploading a character',async()=>{
 const selected=[],resolver={getResource:async()=>new ArrayBuffer(0)},requirements={advertisement:null,haks:['server_rules'],customTlk:'custom',nwmResourceName:'',reserved:''};
 const h=harness({resources:{findFile:async(kind,name)=>({kind,name})},openModule:async(module,resolved,wire)=>{assert.equal(module,null);assert.equal(wire,requirements);selected.push(resolved.map(r=>r.name));return resolver;},loadRules:async current=>{assert.equal(current,resolver);return{skillCount:32};}});
 await h.session.selectCharacter(bic());await h.deliver({kind:'server-resources',requirements});assert.deepEqual(selected,[['server_rules','custom']]);assert.equal(h.session.state().resourcesReady,true);assert.equal(h.session.objectRules.skillCount,32);assert.equal(h.sent.length,1);assert.equal(h.session.phase,'character');await h.session.disconnect();
});

test('resource context initializes once per connection and pending archive reads cannot cross context replacement',async()=>{
 const h=harness();await h.deliver(wireMessage('server-resources'));const resolver=h.session.resolver;await h.deliver(wireMessage('server-resources'));assert.equal(h.session.resolver,resolver);assert.ok(h.diagnostics.some(d=>d.code==='network.resource-repeat-ignored'));
 const pending=deferred();h.session.resolver={getResource:()=>pending.promise};const read=h.session.getResource('spells',RESOURCE_TYPE.TWO_DA);h.session.resolver={getResource:async()=>Uint8Array.of(1).buffer};pending.resolve(Uint8Array.of(2).buffer);await assert.rejects(read,/stale/);await h.session.disconnect();
});

test('disconnect during resource lookup cancels pending admission and renderer publication',async()=>{
 const lookup=deferred(),h=harness({resources:{findFile:()=>lookup.promise}});await h.session.connect({});await h.session.selectCharacter(bic());
 h.peer.emit('message',wireMessage('server-resources'));await Promise.resolve();await h.session.disconnect();const count=h.states.length;
 lookup.resolve('/private/module.nwm');await h.session.delivery;assert.equal(h.sent.length,1);assert.equal(h.events.length,0);assert.equal(h.states.length,count);assert.equal(h.session.resolver,null);assert.deepEqual(h.disposals(),[1,1,1]);
});

test('old renderer acknowledgement cannot change the phase of a newer area',async()=>{
 const h=harness(),send=deferred();await h.deliver(wireMessage('client-area'));h.peer.sendGameMessage=()=>send.promise;
 const ready=h.session.areaReady(1);await h.deliver(wireMessage('client-area'));send.resolve();await ready;
 assert.equal(h.session.areaGeneration,2);assert.equal(h.session.phase,'area-loading');assert.equal(h.session.areaReadySent,false);await h.session.disconnect();
});

test('archive resource IPC permits resource keys and rejects paths, unknown types and closed sessions',async()=>{
 const h=harness();await h.deliver(wireMessage('server-resources'));assert.deepEqual(new Uint8Array(await h.session.getResource('a_model',RESOURCE_TYPE.MDL)),Uint8Array.of(7));
 assert.equal(RESOURCE_TYPE.SHD,2069);assert.deepEqual(new Uint8Array(await h.session.getResource('inc_keyhole',RESOURCE_TYPE.SHD)),Uint8Array.of(7));
 for(const name of ['padded_name ','archive-key'])assert.deepEqual(new Uint8Array(await h.session.getResource(name,RESOURCE_TYPE.MDL)),Uint8Array.of(7));
 for(const name of ['../key','C:\\secret','a/b','','a'.repeat(33),'model\0','model\n'])await assert.rejects(h.session.getResource(name,RESOURCE_TYPE.MDL),/Invalid/);
 await assert.rejects(h.session.getResource('model',999999),/Invalid/);await h.session.disconnect();await assert.rejects(h.session.getResource('model',RESOURCE_TYPE.MDL),/unavailable/);
});

test('unsupported envelopes and malformed wire messages remain observable',async()=>{
 const h=harness({decodeMessage:m=>{if(m.invalid)throw new Error('not exposed');return m;}});
 await h.deliver({invalid:true,length:9});await h.deliver({kind:'unsupported',major:18,minor:11,length:20});
 assert.deepEqual(h.diagnostics.map(d=>d.code),['network.game-message-invalid','network.game-message-unhandled']);assert.equal(h.events.length,1);await h.session.disconnect();
});

test('original local-server session run admits the caster and preserves authoritative spell state through logout',()=>{
 const report=JSON.parse(fs.readFileSync(new URL('../backups/animations/local-network-session-v1.json',import.meta.url)));
 assert.equal(report.loginAccepted,true);assert.equal(report.failure,undefined);assert.equal(report.beforeDisconnect.phase,'playing');assert.equal(report.beforeDisconnect.resourcesReady,true);assert.equal(report.beforeDisconnect.characterConfirmed,true);
 assert.equal(report.beforeDisconnect.world.objects,33);assert.equal(report.beforeDisconnect.world.localObjectId,0xffffffff);assert.equal(report.afterDisconnect.closed,true);assert.equal(report.peer.admitted,false);
 const books=Object.values(report.playerState.spellbooks);assert.equal(books.reduce((n,b)=>n+b.known.length,0),43);assert.equal(books.flatMap(b=>Object.values(b.memorized).flat()).filter(Boolean).length,34);
 assert.equal(report.messages.filter(m=>m.kind==='object-updates').every(m=>m.complete),true);assert.equal(report.diagnostics.some(d=>/failed|invalid|record-unhandled/.test(d.code)),false);
 assert.ok(report.packets.some(p=>p.direction==='out'&&p.tag==='BNDM'&&!p.encrypted));assert.ok(report.packets.some(p=>p.tag==='M'&&p.encrypted));
});

test('keyboard drive/turn/stop require the current area and actor and preserve canonical server state',async()=>{
 const h=harness();for(const message of capture.transport.messages)await h.deliver(message);await h.session.areaReady(h.session.areaGeneration);
 const s=h.session,actor=s.world.registry.get(s.world.localObjectId),r={areaId:s.world.areaId,areaGeneration:s.areaGeneration,actorId:actor.id,operation:'drive',position:[6,2],heading:900,flags:3},before=structuredClone(actor);
 for(const change of [{areaId:r.areaId+1},{areaGeneration:0},{actorId:1},{flags:64},{operation:'unknown'},{transmit:'false'}])await assert.rejects(s.keyboardMove({...r,...change}));
 const first=await s.keyboardMove(r);assert.deepEqual(h.sent.at(-1).slice(0,3),[112,6,29]);
 const count=h.sent.length,reserved=await s.keyboardMove({...r,transmit:false});assert.equal(h.sent.length,count);assert.equal(reserved.sent,false);assert.equal(reserved.sequence,(first.sequence+1)&255);
 const next=await s.keyboardMove(r);assert.equal(next.sequence,(reserved.sequence+1)&255);assert.equal(h.sent.length,count+1);
 await s.keyboardMove({...r,operation:'turn',position:[0,1]});assert.deepEqual(h.sent.at(-1).slice(0,3),[112,6,28]);
 await s.keyboardMove({...r,operation:'stop'});assert.deepEqual(h.sent.at(-1),[112,6,33]);assert.deepEqual(actor,before);
 await s.disconnect();await assert.rejects(s.keyboardMove(r),/not ready/);
});
test('movement requires the current area and controlled creature; requests never mutate authoritative state',async()=>{
 const h=harness();for(const message of capture.transport.messages)await h.deliver(message);await h.session.areaReady(h.session.areaGeneration);
 const areaId=h.session.world.areaId,actor=h.session.world.registry.get(h.session.world.localObjectId),before=structuredClone(actor),areaGeneration=h.session.areaGeneration;
 await assert.rejects(h.session.walkTo({areaId:areaId+1,areaGeneration,position:[6,2,0]}),/not ready/);
 await assert.rejects(h.session.walkTo({areaId,areaGeneration:areaGeneration-1,position:[6,2,0]}),/not ready/);
 const start=h.sent.length;assert.deepEqual(await h.session.walkTo({areaId,areaGeneration,position:[6,2,0],run:true}),{sequence:1});assert.deepEqual(h.sent.at(-1).slice(0,3),[112,6,1]);assert.equal(h.sent.length,start+1);assert.deepEqual(actor,before);
 h.session.movementSequences.set(actor.id,255);assert.deepEqual(await h.session.walkTo({areaId,areaGeneration,position:[6,3,0],run:false}),{sequence:0});assert.deepEqual(actor,before);
 actor.playerState={...actor.playerState,playerFlags:0x80};
 h.session.movementSequences.set(actor.id,255);await h.session.walkTo({areaId,areaGeneration,position:[6,3,0],run:true});
 const forcedWalk=h.sent.at(-1);
 h.session.movementSequences.set(actor.id,255);await h.session.walkTo({areaId,areaGeneration,position:[6,3,0],run:false});
 assert.deepEqual(forcedWalk,h.sent.at(-1));
 await h.session.disconnect();await assert.rejects(h.session.walkTo({areaId,areaGeneration,position:[6,3,0]}),/not ready/);
});

test('native interactions reject stale areas and targets and leave all canonical actors unchanged',async()=>{
 const h=harness();for(const message of capture.transport.messages)await h.deliver(message);await h.session.areaReady(h.session.areaGeneration);
 const {world}=h.session,areaId=world.areaId,areaGeneration=h.session.areaGeneration,door=[...world.registry.objects.values()].find(o=>o.objectType===10),npc=[...world.registry.objects.values()].find(o=>o.objectType===5&&o.id!==world.localObjectId),placeable=[...world.registry.objects.values()].find(o=>o.objectType===9);
 const before=structuredClone([...world.registry.objects.values()]);
 for(const [targetId,action,minor] of [[door.id,'door.open',3],[door.id,'door.close',3],[npc.id,'conversation.start',8],[npc.id,'combat.attack',2],[placeable.id,'object.use',11]]){
  assert.deepEqual(await h.session.interact({areaId,areaGeneration,targetId,action}),{sent:true});assert.deepEqual(h.sent.at(-1).slice(0,3),[112,6,minor]);
 }
 assert.deepEqual([...world.registry.objects.values()],before);
 for(const change of [{areaId:areaId+1},{areaGeneration:areaGeneration-1},{targetId:0x80001234},{targetId:npc.id},{action:'spell.fake'}])await assert.rejects(h.session.interact({areaId,areaGeneration,targetId:door.id,action:'door.open',...change}));
 npc.replicationRemoved=true;await assert.rejects(h.session.interact({areaId,areaGeneration,targetId:npc.id,action:'conversation.start'}),/unavailable/);
 await h.session.disconnect();await assert.rejects(h.session.interact({areaId,areaGeneration,targetId:door.id,action:'door.open'}),/not ready/);
});

test('dialog replies echo server-owned choices and entry IDs and reject stale UI selections',async()=>{
 const h=harness();for(const message of capture.transport.messages)await h.deliver(message);await h.session.areaReady(h.session.areaGeneration);
 const areaId=h.session.world.areaId,areaGeneration=h.session.areaGeneration,ownerId=0x80000013,request={areaId,areaGeneration,entryId:32,replyId:0};
 await assert.rejects(h.session.replyDialog(request),/unavailable/);
 await h.deliver({kind:'dialog-entry',ownerId,speakerId:ownerId,text:{text:'server text'}});await h.deliver({kind:'dialog-replies',entryId:32,end:0,secondCount:0,replies:[{id:0,text:{text:'server reply'}}]});
 for(const change of [{entryId:31},{replyId:99},{abort:2},{areaGeneration:areaGeneration-1}])await assert.rejects(h.session.replyDialog({...request,...change}));
 const before=structuredClone([...h.session.world.registry.objects.values()]);assert.deepEqual(await h.session.replyDialog(request),{sent:true});assert.deepEqual(h.sent.at(-1).slice(0,3),[112,20,3]);assert.deepEqual([...h.session.world.registry.objects.values()],before);
 await h.deliver({kind:'dialog-replies',entryId:33,end:1,secondCount:1,replies:[{id:7,text:{text:'end'}}]});await h.session.replyDialog({...request,entryId:33,abort:true,replyId:0xffffffff});
 const p=h.sent.at(-1);assert.equal(new DataView(Uint8Array.from(p).buffer).getUint32(11,true),7);assert.equal(p[15],0);
 await h.deliver({kind:'dialog-close'});await assert.rejects(h.session.replyDialog({...request,entryId:33}),/unavailable/);await h.session.disconnect();
});

test('door transition sends the original targeted waypoint and never changes the area or canonical actor locally',async()=>{
 const h=harness();for(const message of capture.transport.messages)await h.deliver(message);await h.session.areaReady(h.session.areaGeneration);
 const world=h.session.world,areaId=world.areaId,areaGeneration=h.session.areaGeneration,door=[...world.registry.objects.values()].find(o=>o.objectType===10),r={areaId,areaGeneration,targetId:door.id,action:'door.transition'};
 await assert.rejects(h.session.interact(r),/unavailable/);await h.deliver({kind:'object-updates',complete:true,records:[{action:'update',objectType:10,id:door.id,state:{animation:50,hasTransition:1}}]});const before=structuredClone([...world.registry.objects.values()]);
 assert.deepEqual(await h.session.interact(r),{sent:true});assert.deepEqual(h.sent.at(-1).slice(0,3),[112,6,1]);assert.equal(world.areaId,areaId);assert.deepEqual([...world.registry.objects.values()],before);assert.equal(h.session.movementSequences.size,0);
 await h.deliver({...wireMessage('client-area'),area:{...wireMessage('client-area').area,id:areaId+1}});await assert.rejects(h.session.interact(r),/not ready/);await h.session.disconnect();
});

test('inventory window and panel requests require the current controlled PC and never mutate server state',async()=>{
 const h=harness();for(const message of capture.transport.messages)await h.deliver(message);await h.session.areaReady(h.session.areaGeneration);
 const areaId=h.session.world.areaId,areaGeneration=h.session.areaGeneration,r={areaId,areaGeneration},before=structuredClone([...h.session.world.registry.objects]);
 for(const open of [true,false]){assert.deepEqual(await h.session.inventoryWindow({...r,open}),{sent:true});assert.deepEqual(h.sent.at(-1).slice(0,3),[112,13,1]);}
 assert.deepEqual(await h.session.inventoryPanel({...r,panel:3}),{sent:true});assert.deepEqual(h.sent.at(-1).slice(0,3),[112,13,2]);assert.deepEqual([...h.session.world.registry.objects],before);
 for(const change of [{ownerId:0x80000013},{areaId:areaId+1},{areaGeneration:areaGeneration-1},{open:1}])await assert.rejects(h.session.inventoryWindow({...r,open:true,...change}));
 await assert.rejects(h.session.inventoryPanel({...r,panel:256}));await h.session.disconnect();await assert.rejects(h.session.inventoryWindow({...r,open:true}),/not ready/);
});

test('item actions require canonical current PC items and send requests without local equipment or repository mutation',async()=>{
 const h=harness();for(const message of capture.transport.messages)await h.deliver(message);await h.session.areaReady(h.session.areaGeneration);
 const world=h.session.world,areaId=world.areaId,areaGeneration=h.session.areaGeneration,base={areaId,areaGeneration},repository=0x800f0001,equipped=0x800f0002,ground=0x800f0003;
 await h.deliver({kind:'object-updates',complete:true,records:[{action:'inventory',channel:'R',operation:'A',id:repository,x:0,y:0,item:{}},{action:'inventory',channel:'I',operation:'A',id:equipped,slot:16,item:{}},{action:'create',id:ground,objectType:6,state:{}}]});const before=structuredClone([...world.registry.objects]),views=structuredClone(world.inventories);
 for(const [itemId,operation,minor,fields]of [[repository,'equip',1,{slot:16}],[repository,'drop',3,{}],[ground,'pickup',5,{}],[equipped,'unequip',7,{}],[repository,'move',9,{x:2,y:3}],[repository,'toggle',11,{}]]){assert.deepEqual(await h.session.itemAction({...base,itemId,operation,...fields}),{sent:true});assert.deepEqual(h.sent.at(-1).slice(0,3),[112,12,minor]);}
 assert.deepEqual([...world.registry.objects],before);assert.deepEqual(world.inventories,views);
 for(const change of [{areaGeneration:areaGeneration-1},{areaId:areaId+1},{itemId:0x800f0004},{itemId:world.localObjectId},{slot:3},{slot:0x40000},{operation:'fake'}])await assert.rejects(h.session.itemAction({...base,itemId:repository,operation:'equip',slot:16,...change}));
 await assert.rejects(h.session.itemAction({...base,itemId:ground,operation:'equip',slot:16}));await assert.rejects(h.session.itemAction({...base,itemId:repository,operation:'unequip'}));await assert.rejects(h.session.itemAction({...base,itemId:repository,operation:'pickup'}));
 await h.deliver({kind:'object-updates',complete:true,records:[{action:'delete',id:ground,objectType:6,remove:1}]});await assert.rejects(h.session.itemAction({...base,itemId:ground,operation:'pickup'}));await h.session.disconnect();await assert.rejects(h.session.itemAction({...base,itemId:repository,operation:'drop'}),/not ready/);
});

test('server disconnect reason survives session resource retirement',()=>{
 const h=harness(),s=h.session;s.peer.emit('closed',{failed:false,reason:{strRef:10452,text:'Test rejection'}});
 assert.equal(s.closed,true);assert.deepEqual(s.state().disconnectReason,{strRef:10452,text:'Test rejection'});
});
