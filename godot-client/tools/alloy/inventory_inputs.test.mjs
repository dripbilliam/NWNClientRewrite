import test from 'node:test';
import assert from 'node:assert/strict';
import {EventEmitter} from 'node:events';
import {readFileSync} from 'node:fs';
import {pathToFileURL} from 'node:url';
import {compileFunction} from 'node:vm';
import {NetworkGameSession} from '../../../electron/network_game_session.mjs';
import {groundItemModelPlan,itemDropSound} from '../../../src/item_model.js';
import {spellCastRequest,spellLikeCastRequest,spellPreparationRequest,spellPreparationClearRequest} from '../../../src/network_spell_input.js';
import {quickbarAssignmentRequest} from '../../../src/network_quickbar.js';
import {cancelActionRequest,doorActionRequest,dropItemRequest,equipItemRequest,examineRequest,inventoryPanelRequest,mergeItemRequest,moveItemRequest,pickupItemRequest,splitItemRequest,walkToWaypointRequest} from '../../../src/network_player_requests.js';
import {applyPlayerState} from '../../../src/network_player_state_store.js';
import {characterSheetRequest,effectIconGuiRequest} from '../../../src/network_hud_input.js';
import {NativeMessageReader,NativeMessageWriter} from '../../../src/native_message.js';
import {decodeServerGameMessage} from '../../../src/network_game_messages.js';
import {NetworkWorld} from '../../../src/network_world.js';
import {storeRequest} from '../../../src/network_store.js';
import {barterRequest} from '../../../src/network_barter.js';
import {NativeCommandPump} from '../native-command-pump.mjs';
import {RawCombatEvents} from '../raw-combat-events.cjs';

const AREA=0x80000001,PC=0xffffffff;
function harness(stockMovementSequence=false){
 const peer=new EventEmitter(),sent=[];
 peer.sendGameMessage=async packet=>{sent.push([...packet]);};
 peer.disconnect=async()=>{};
 const s=new NetworkGameSession({peer,stockMovementSequence,identity:{dispose(){}},build:{build:{number:8193,revision:37,postfix:17},dispose(){}},resources:{},decodeMessage:m=>m});
 s.world.localObjectId=PC;s.world.areaId=AREA;
 if(stockMovementSequence){
  s.world.bindNativeClockConnection(1);
  s.world.applyObjectUpdates([{action:'create',id:PC,objectType:5,state:{position:[47,20,0]}}],{complete:true});
 }else s.world.registry.addObjectAtPos(PC,{id:PC,objectType:5,areaId:AREA,replicated:{}});
 s.phase='playing';s.areaReadySent=true;s.areaGeneration=2;
 const deliver=async message=>{peer.emit('message',message);await s.delivery;};
 return {s,peer,sent,deliver};
}

test('CX Door closes an open exit without moving, changing replicated state or using a retired area',async t=>{
 const {s,sent}=harness(),id=0x80000024;
 t.after(()=>s.disconnect());
 const door={id,objectType:10,areaId:AREA,replicated:{doorOpenState:2,animation:51,hasTransition:true,position:[12,11,0]}};
 s.world.registry.addObjectAtPos(id,door);
 const request={areaId:AREA,areaGeneration:2,targetId:id,action:'door.close'};
 await s.interact(request);
 assert.deepEqual(sent,[[...doorActionRequest({targetId:id,action:22})]]);
 assert.equal(s.movementSequences.size,0);
 assert.equal(door.replicated.doorOpenState,2);
 await assert.rejects(s.interact({...request,areaGeneration:1}));
 await assert.rejects(s.interact({...request,targetId:PC}),/door target is unavailable/);
 door.replicationRemoved=true;
 await assert.rejects(s.interact(request),/target is unavailable/);
 assert.equal(sent.length,1);
});

test('native trigger walks require the CX point and keep its target, height and sequence',async t=>{
 const {s,sent}=harness(true),id=0x80000025;
 t.after(()=>s.disconnect());
 const exit={id,objectType:7,areaId:AREA,replicated:{hasTransition:true,isTrap:false,
  vertices:[[48,19,.25],[52,19,.25],[52,21,.25],[48,21,.25]]}};
 s.world.registry.addObjectAtPos(id,exit);
 const owner=s.world.nativeClockOwnerTransport(s.world.registry.get(PC));
 const request={areaId:AREA,areaGeneration:2,targetId:id,action:'trigger.transition',
  sequence:17,sequenceOwner:owner,run:true};
 await assert.rejects(s.interact(request),/approach/);
 await assert.rejects(s.interact({...request,position:[48.5,20,NaN]}),/approach/);
 const position=[48.5,20,.25];
 await assert.rejects(s.interact({...request,position,sequenceOwner:null}),/controlled creature/);
 assert.equal(sent.length,0);
 await s.interact({...request,position});
 assert.deepEqual(sent,[[...walkToWaypointRequest({areaId:AREA,position,targetId:id,sequence:17,
  run:true,clientPath:false,fractional:0})]]);
 exit.replicationRemoved=true;
 await assert.rejects(s.interact({...request,position}),/unavailable/);
 assert.equal(sent.length,1);
 assert.equal(s.world.areaId,AREA);
});

test('CX door walks keep their waypoint and target while a normal click uses the original door wrapper',async t=>{
 const {s,sent}=harness(),id=0x80000024;
 t.after(()=>s.disconnect());
 const door={id,objectType:10,areaId:AREA,replicated:{doorOpenState:0,animation:22,hasTransition:true,position:[12,11,0]}};
 s.world.registry.addObjectAtPos(id,door);
 const request={areaId:AREA,areaGeneration:2,targetId:id,action:'door.transition'};
 const position=[12.25,11.5,0];
 await assert.rejects(s.interact({...request,position}),/unavailable/);
 Object.assign(door.replicated,{animation:50,doorOpenState:1});
 await s.interact(request);
 assert.equal(s.movementSequences.size,0);
 assert.deepEqual(sent[0],[...walkToWaypointRequest({areaId:AREA,position:door.replicated.position,targetId:id,sequence:0,run:true,clientPath:false,fractional:0})]);
 await assert.rejects(s.interact({...request,position:[1,NaN,0]}),/approach/);
 await s.interact({...request,position});
 const sequence=s.movementSequences.get(PC);
 assert.ok(Number.isInteger(sequence));
 assert.deepEqual(sent[1],[...walkToWaypointRequest({areaId:AREA,position,targetId:id,sequence,run:true,clientPath:false,fractional:0})]);
 assert.equal(s.world.areaId,AREA);
});

test('an attitude press cannot migrate to a replacement character or a new party member',async()=>{
 const {s:session,sent}=harness();
 session.world.players.set(20,{playerId:20,objectId:0xfffffffe,character:{id:0xfffffffe},isDM:false});
 const press={actorId:PC,areaId:AREA,areaGeneration:2,playerId:20,targetId:0xfffffffe,likes:false};
 const player=session.world.players.get(20);
 player.character.id=0xfffffffd;
 await assert.rejects(session.playerAttitude(press),/target changed/);
 player.character.id=press.targetId;
 session.world.party.push({id:press.targetId});
 await assert.rejects(session.playerAttitude(press),/target changed/);
 assert.equal(sent.length,0);
 session.world.party.length=0;
 await session.playerAttitude(press);
 assert.equal(sent.length,1);
});

function nativeActions(session,replies,report={},alloyLiveTrial=false,alloyRenderer=alloyLiveTrial,macro=null,lobby=null){
 // Run the production dispatch, including the actorId it derives from the live
 // session. Calling the session methods alone would bypass this ownership gate.
 const host=readFileSync(new URL('../native-session-host.cjs',import.meta.url),'utf8');
 const start=host.indexOf('  const scope={areaId:message.areaId,areaGeneration:message.generation};');
 const stop=host.indexOf("  else if(message.kind==='chat')",start);
 assert.ok(start>=0&&stop>start,'native action dispatch boundaries');
 const actions=host.slice(start,stop);
 const trials=host.match(/^const (?:sheetTrial|spellActionTrial|driveTrial)=.+;$/gm);
 assert.equal(trials?.length,3,'sheet, spell and movement trial scopes');
 const dispatch=compileFunction(`
  ${trials.join('\n')}
  const actionQuickbarCheck=false,actionSpecialAttackCheck=false,actionFeatCheck=false,actionCheck=false;
  const levelClassTrial=false,levelSubmitTrial=false,voiceMenuTrial=false,actionRadialCheck=false,invitationFixture=false;
  return async message=>{${actions}};
 `,['session','send','report','alloyLiveTrial','alloyRenderer','macro','lobby'],{filename:'actual-native-action-dispatch.cjs'});
 return dispatch(session,row=>replies.push(row.message),report,alloyLiveTrial,alloyRenderer,macro,lobby);
}

test('a numeric portrait update retires the previous custom resource on the same creature',()=>{
 const world=new NetworkWorld(),id=0x80000004;
 function receive(tag,fields){
  const w=new NativeMessageWriter(1);
  w.create(64,0xffffffff,1);
  w.setPrefix(Uint8Array.of(80,5,1));
  w.writeByte(tag.charCodeAt(0));w.writeByte(5);w.writeObjectIdClient(id);
  fields(w);
  const message=decodeServerGameMessage(w.getWriteMessage().data,{clientBuild:{number:8193,revision:37,postfix:17}});
  assert.equal(message.complete,true);
  assert.equal(message.records.length,1);
  world.apply(message);
  return message.records[0].state;
 }
 receive('A',w=>{
  for(const v of [1,2,0,1,0,0])w.writeFloat(v);
  w.writeWord(0);w.writeInt(0);w.writeInt(0);
 });
 const creature=world.registry.get(id);
 const portrait=(value,name)=>receive('U',w=>{
  w.writeDword(32);w.writeWord(value);
  if(name){const ref=Buffer.alloc(16);ref.write(name);w.writeCResRef(ref);}
 });
 portrait(0xffff,'po_custom');
 assert.equal(creature.replicated.portraitRef,'po_custom');
 receive('U',w=>{w.writeDword(0x800);w.writeByte(2);});
 assert.equal(creature.replicated.portraitRef,'po_custom');
 world.takeRawWorldObjectChanges();
 assert.deepEqual(portrait(0),{portrait:0});
 assert.deepEqual(world.takeRawWorldObjectChanges(),new Set([id]));
 assert.equal(world.registry.get(id),creature);
 assert.equal(creature.replicated.portrait,0);
 assert.equal(creature.replicated.portraitRef,'');
 assert.equal(creature.replicated.damageLevel,2);
 portrait(0xfffe,'po_next');
 assert.equal(creature.replicated.portraitRef,'po_next');
});

test('CX character record sends scoped pages and rejects old clicks after the same actor ID returns',async t=>{
 const {s,sent}=harness(),replies=[],report={},actor=s.world.registry.get(PC),disclosures=s.world.entityDisclosures;
 const key='NWNANALOG_ALLOY_SHEET_CHECK',previous=process.env[key];
 t.after(()=>{if(previous===undefined)delete process.env[key];else process.env[key]=previous;return s.disconnect();});
 process.env[key]='1';
 const dispatch=nativeActions(s,replies,report,true);
 const prior=disclosures.token(actor);
 const request={kind:'native-panel',panel:'character',open:true,page:0,connection:1,generation:s.areaGeneration,
  areaId:AREA,actorId:PC,targetId:PC,recordActorLifetime:prior,recordTargetLifetime:prior};
 await dispatch(request);
 assert.equal(replies.shift().accepted,true);
 assert.deepEqual(sent[0],[...characterSheetRequest({targetId:PC,page:0})]);
 disclosures.observeAccepted([{action:'delete',id:PC}],s.world.registry);
 const current=disclosures.token(actor);
 assert.notEqual(current,prior);
 for(const change of [{page:1},{open:false},{recordActorLifetime:current},{recordTargetLifetime:current}]){
  await dispatch({...request,...change});
  assert.equal(replies.shift().accepted,false);
 }
 assert.equal(sent.length,1);
 await dispatch({...request,recordActorLifetime:current,recordTargetLifetime:current,page:2});
 assert.equal(replies.shift().accepted,true);
 assert.equal(sent.length,2);
 assert.deepEqual(sent[1],[...characterSheetRequest({targetId:PC,page:2})]);
 assert.deepEqual(report.alloySheetSends.map(r=>[r.actorLifetime,r.subjectLifetime,r.page]),[[prior,prior,0],[current,current,2]]);
});

// Use a pipe to give the real desktop the actual session buttons between
// releases. This also checks stale header rejection before native dispatch.
async function inventoryDesktop(t){
 const {spawn}=await import('node:child_process');
 const {createInterface}=await import('node:readline');
 const {once}=await import('node:events');
 const {fileURLToPath}=await import('node:url');
 const child=spawn(process.env.NWNANALOG_CHECK_SHORTCUT_RUNTIME,
  ['--headless','--audio-driver','Dummy','--no-header','--path',fileURLToPath(new URL('../../',import.meta.url)),
   '--script','res://tools/alloy/inventory_shortcut_check.gd'],{windowsHide:true,timeout:45000});
 const closed=once(child,'close'),prefix='CX desktop request=';
 let errors='';
 child.stderr.setEncoding('utf8').on('data',text=>{errors+=text});
 const lines=createInterface({input:child.stdout})[Symbol.asyncIterator]();
 t.after(async()=>{
  child.stdin.end();
  const [code]=await closed;
  assert.equal(code,0,errors);
  assert.doesNotMatch(errors,/SCRIPT ERROR|ERROR:/);
 });
 return async input=>{
  child.stdin.write(JSON.stringify(input)+'\n');
  for(;;){
   const {value,done}=await lines.next();
   if(done)throw Error('Inventory desktop stopped before submitting the release. '+errors);
   if(value.startsWith(prefix))return JSON.parse(value.slice(prefix.length));
  }
 };
}

if (process.env.NWNANALOG_CHECK_QUICKBAR_MOVES) test('CX installed bag sale preserves the opening, item and receipt',async t=>{
 const desktop=await inventoryDesktop(t);
 const {trade}=JSON.parse(readFileSync(process.env.NWNANALOG_SPELL_PLAYERS,'utf8')).find(p=>p.trade);
 const {items,player,areaId,owned}=trade.inventory;
 const [bag,child]=owned.items;
 const foreign=trade.inventory.loot.items.find(row=>row.x===child.x&&row.y===child.y&&
  row.inventoryAdmission===child.inventoryAdmission);
 assert.notEqual(foreign.owner,bag.id);
 const {s,sent}=harness(),replies=[];
 t.after(()=>s.disconnect());
 const {openLocalModule}=await import('../../../scripts/local-module.mjs');
 const {loadNetworkObjectRules}=await import('../../../src/network_object_rules.js');
 const {join}=await import('node:path');
 const root=process.env.NWNANALOG_CATALOG_TEST_INSTALL;
 s.objectRules=await loadNetworkObjectRules(await openLocalModule(root,join(root,'data/nwm/Chapter1.nwm')));
 const world=s.world=new NetworkWorld();
 world.localObjectId=player;
 world.areaId=areaId;
 world.cxInventory=true;
 world.registry.addObjectAtPos(player,{id:player,objectType:5,areaId,replicated:{}});
 const add=row=>({action:'inventory',operation:'A',id:row.id,item:row.item,...row.inventoryLocation});
 const receive=(...records)=>world.apply({kind:'object-updates',complete:true,records});
 receive(...items.map(add),add(bag));
 world.apply({kind:'container-status',primary:1,targetId:bag.id});
 receive({action:'inventory',channel:'C',operation:'P',pageCount:owned.pageCount},add(child));
 world.apply(trade.opening);
 const {store}=world;
 assert.ok(store.open);
 assert.equal(world.inventories.get('C').ownerAdmission,owned.ownerAdmission);
 assert.deepEqual(await desktop({sale:foreign.id,store}),{});
 const prefix='CX inventory bag release=';
 const releases=['session.txt','storm-model.txt'].flatMap(name=>{
  const lines=readFileSync(new URL(name,pathToFileURL(process.env.NWNANALOG_SPELL_PLAYERS)),'utf8').split(/\r?\n/);
  const visits=lines.filter(line=>line.startsWith(prefix)).map(line=>JSON.parse(line.slice(prefix.length)));
  assert.equal(visits.length,2);
  return visits;
 });
 for(const event of releases){
  assert.equal(event[0],'sell');
  assert.equal(event[1],child.id);
  assert.equal(event[5],trade.items[1].storeGeneration);
 }
 const message=await desktop({sale:releases[0][1],store});
 assert.equal(message.operation,'sell');
 const cell=message.sourceCell;
 assert.deepEqual(cell,{channel:'C',ownerId:bag.id,inventoryAdmission:child.inventoryAdmission,
  x:child.x,y:child.y,stack:child.item.field454,receipt:owned.receipt});
 const submit=nativeActions(s,replies,{},true);
 const sell=async(change,expected)=>{
  const before=sent.length;
  await submit({...message,areaId,generation:s.areaGeneration,sourceCell:{...cell,...change}});
  const result=replies.shift();
  assert.equal(result.accepted,expected,result.text);
  assert.equal(sent.length,before+Number(expected));
 };
 for(const change of [{receipt:owned.receipt+1},{inventoryAdmission:cell.inventoryAdmission+1},
  {ownerId:foreign.owner},{stack:cell.stack+1}])await sell(change,false);
 await sell({},true);
 assert.deepEqual(sent,[[...storeRequest({operation:'sell',itemId:child.id})]]);
 s.requireInventoryCell(child.id,cell,player);
 receive({action:'inventory',channel:'R',operation:'D',id:bag.id},add(bag));
 assert.notEqual(world.registry.get(bag.id).inventoryAdmission,owned.ownerAdmission);
 await sell({},false);
 world.apply({kind:'container-status',primary:1,targetId:0x7f000000});
 await sell({},false);
 console.log('CX bag sale visits=4 packet=matched foreign=quiet changed=4 replaced=quiet closed=quiet');
});

if (process.env.NWNANALOG_CHECK_QUICKBAR_MOVES) test('CX installed quickbar releases carry enchanted items and both equipped hands through the native sender',async t=>{
 const desktop=await inventoryDesktop(t);
 const sounds=new Map([[9,'it_metalbluntmed'],[14,'it_woodsmall'],[44,'it_woodsmall'],[46,'it_woodsmall'],[79,'it_genericsmall']]);
 let cues=0;
 const acknowledge=async(reply,source,replaced=false)=>{
  const resource=sounds.get(source.item.baseItem);
  assert.ok(resource);
  assert.equal((reply.accepted?reply.result:reply).itemDrop,resource);
  assert.deepEqual(await desktop({reply,item:source.id,replaced}),{played:replaced?[]:[resource],error:''});
  if(!replaced)cues++;
 };
 const cleric=JSON.parse(readFileSync(process.env.NWNANALOG_SPELL_PLAYERS,'utf8')).find(p=>p.trade);
 const {items,player,areaId,owned}=cleric.trade.inventory;
 const {openLocalModule}=await import('../../../scripts/local-module.mjs');
 const {loadNetworkObjectRules}=await import('../../../src/network_object_rules.js');
 const {join}=await import('node:path');
 const root=process.env.NWNANALOG_CATALOG_TEST_INSTALL;
 const rules=await loadNetworkObjectRules(await openLocalModule(root,join(root,'data/nwm/Chapter1.nwm')));
 const armor=items.find(row=>row.item.baseItem===16).item;
 assert.equal(itemDropSound(armor,await rules.itemShortcutTables()),'it_armorchain');
 const [bag,child,circle]=owned.items;
 assert.equal(owned.unidentified.identified,0);
 assert.equal(circle.item.identified,1);
 assert.equal(circle.item.properties[0].type,15);
 assert.equal(circle.item.properties[0].subtype,286);
 assert.deepEqual(rules.quickbarItemInfo(bag.item.baseItem),owned.bagRule);
 assert.equal(child.owner,bag.id);
 assert.deepEqual(child.item.properties,items.find(i=>i.id===owned.original).item.properties);
 const backpack=items.filter(i=>i.channel==='R');
 assert.equal(backpack.length,2);
 const prefix='CX inventory shortcut events=';
 const slots=/^CX inventory quickbar custom=(True|False) item=([0-9a-f]+) button=(\d+) policy=matched blocked=clean held=1 sticky=1$/;
 const pair=cleric.itemButtons.find(b=>b.secondaryItemId);
 assert.ok(pair);
 const hands=[pair.itemId,pair.secondaryItemId].map(id=>((id|0x80000000)>>>0));
 const worn=/^CX inventory hand custom=(True|False) item=([0-9a-f]+) button=(\d+) mask=(\d+) sticky=(True|False) policy=matched blocked=clean$/;
 let pairs=0,releases=0,variants=0,refused=0;
 for(const name of ['session.txt','storm-model.txt']){
  const lines=readFileSync(new URL(name,pathToFileURL(process.env.NWNANALOG_SPELL_PLAYERS)),'utf8').split(/\r?\n/);
  const requests=lines.filter(l=>l.startsWith(prefix));
  assert.equal(requests.length,1);
  const hits=lines.map(l=>l.match(slots)).filter(Boolean);
  assert.deepEqual(hits.map(h=>h[1]),['False','True','False','False','False','True','True','True']);
  const events=JSON.parse(requests[0].slice(prefix.length));
  const handHits=lines.map(l=>l.match(worn)).filter(Boolean);
  assert.equal(handHits.length,8);
  assert.equal(events.length,24*18);
  for(const [visit,original] of backpack.entries()){
   const {s,sent}=harness(),replies=[];
   t.after(()=>s.disconnect());
   s.world=new NetworkWorld();
   s.objectRules=rules;
   const world=s.world;
   world.localObjectId=player;world.areaId=areaId;world.cxInventory=true;
   s.areaGeneration=1;
   world.registry.addObjectAtPos(player,{id:player,objectType:5,areaId,replicated:{},appearance:{appearance:cleric.appearance}});
   world.apply({kind:'object-updates',complete:true,records:items.map(({id,item,inventoryLocation})=>
    ({action:'inventory',operation:'A',id,item,...inventoryLocation}))});
   const command=nativeActions(s,replies,{},true);
   const order=visit?[...hands].reverse():hands;
   // Each bar receives two enchanted drops followed by both hands. The
   // final four drops come from the copy and two-choice spell in the bag.
   const received=row=>({action:'inventory',operation:'A',channel:row.channel,id:row.id,x:row.x,y:row.y,item:row.item});
   for(let index=0;index<12;index++){
    const bar=index<8?Math.floor(index/4):index<10?2:3,offset=index%4;
    const equipment=bar<2 && offset>=2,paired=equipment && offset===3;
    if(index===8){
     world.apply({kind:'object-updates',complete:true,records:[received(bag)]});
     world.apply({kind:'container-status',primary:1,targetId:bag.id});
     world.apply({kind:'object-updates',complete:true,records:[
      {action:'inventory',channel:'C',operation:'P',pageCount:owned.pageCount},received(child),
      received({...circle,item:owned.unidentified})]});
    }
    const start=18*(12*visit+index);
    const release=()=>desktop({event:events.slice(start,start+18),buttons:world.quickbar});
    let message=await release();
    assert.deepEqual(message.displayed,world.quickbar[message.index]);
    const hit=hits[visit*4+bar];
    let source,expected;
    if(equipment){
     source=items.find(i=>i.id===order[offset-2]);
     assert.equal(source.channel,'I');
     const hand=handHits[visit*4+bar*2+offset-2];
     assert.equal(hand[1],hit[1]);
     assert.equal(parseInt(hand[2],16),source.id);
     assert.equal(hand[3],hit[3]);
     assert.equal(Number(hand[4]),source.inventoryLocation.slot);
     assert.equal(message.sourceCell.slot,source.inventoryLocation.slot);
     assert.equal(hand[5],visit===bar?'False':'True');
     expected=pair.intParam;
    }else if(bar===3){
     source=circle;
     expected=0; // Property zero, first child. The installed CX check resolves its icon.
     assert.equal(parseInt(hit[2],16),circle.id);
     variants++;
    }else{
     source=bar<2?original:child;
     const restoredId=bar<2?original.id:owned.original;
     const saved=cleric.itemButtons.find(b=>((b.itemId|0x80000000)>>>0)===restoredId);
     assert.ok(saved && !saved.secondaryItemId);
     const property=source.item.properties[saved.intParam&255];
     assert.equal(property.type,15);
     assert.ok(Number.isInteger(property.subtype));
     expected=saved.intParam;
     assert.equal(parseInt(hit[2],16),source.id);
    }
    assert.equal(message.index,Number(hit[3]));
    assert.equal(message.kind,'native-quickbar-assign');
    assert.equal(message.button.itemId,source.id);
    assert.equal(message.button.intParam,0xff00ff);
    assert.equal(Object.hasOwn(message.button,'spellId'),false);
    assert.equal(message.sourceCell.inventoryAdmission,source.inventoryAdmission);
    assert.equal(message.sourceCell.channel,source.channel);
    if(source===child||source===circle){
     assert.equal(message.sourceCell.ownerId,bag.id);
     assert.equal(message.sourceCell.receipt,owned.receipt);
    }
    const before=structuredClone(world.quickbar);
    if(index===10){
     assert.equal(world.registry.get(circle.id).item.identified,0);
     await command(message);
     const result=replies.shift();
     assert.equal(result.accepted,false);
     assert.match(result.text,/unidentified/i);
     await acknowledge(result,source);
     message=await release();
     assert.equal(sent.length,0);
     assert.deepEqual(world.quickbar,before);
     refused++;
     world.apply({kind:'object-updates',complete:true,records:[received(circle)]});
     assert.equal(world.registry.get(circle.id).inventoryAdmission,circle.inventoryAdmission);
    }
    for(const change of [{displayed:{...message.displayed,type:4}},
     {sourceCell:{...message.sourceCell,inventoryAdmission:source.inventoryAdmission+1}}]){
     await command({...message,...change,itemDrop:'it_softplate'});
     const rejected=replies.shift();
     assert.equal(rejected.accepted,false);
     assert.equal(rejected.itemDrop,undefined);
     assert.deepEqual(await desktop({reply:rejected,item:source.id}),{played:[],error:''});
     message=await release();
    }
    assert.equal(sent.length,0);
    assert.deepEqual(world.quickbar,before);
    await command(message);
    const result=replies.shift();
    assert.equal(result.accepted,true,result.text);
    await acknowledge(result,source,index===0);
    assert.equal(sent.length,1);
    const packet=Uint8Array.from(sent.shift());
    assert.deepEqual([...packet.slice(0,3)],[112,30,2]);
    const reader=new NativeMessageReader(1);
    assert.equal(reader.setReadMessage(packet.subarray(3),packet.length-3,0xffffffff,1),1);
    assert.equal(reader.readByte(),message.index);
    assert.equal(reader.readByte(),1);
    assert.equal(reader.readObjectIdClient(),paired?hands[0]:source.id);
    assert.equal(reader.readInt(),expected);
    assert.equal(reader.readBool(),Number(paired));
    if(paired){
     assert.equal(reader.readObjectIdClient(),hands[1]);
     assert.equal(world.quickbar[message.index].itemId,hands[0]);
     assert.equal(world.quickbar[message.index].secondaryItemId,hands[1]);
     pairs++;
    }
    releases++;
    assert.equal(reader.messageReadOverflow(),0);
    assert.equal(reader.messageReadUnderflow(),0);
    assert.equal(world.quickbar[message.index].intParam,expected);
    assert.equal(world.registry.get(source.id).inventoryAdmission,source.inventoryAdmission);
   }
  }
 }
 assert.equal(releases,48);
 assert.equal(variants,8);
 assert.equal(refused,4);
 assert.equal(pairs,8);
 assert.equal(cues,48); // 44 sends and four refusals. Four more sources retired before receipt.
 console.log('CX inventory shortcut packets=48 stale=48 enchanted=3 owned=16 saved=matched equipped=16 pairs=8 child=8 unidentified=4 cues=48 retired=4');
});

if (process.env.NWNANALOG_CHECK_QUICKBAR_MOVES) test('CX installed quickbar moves reach the two native assignments once',async t=>{
 const prefix='CX quickbar assignments=';
 const pairs=readFileSync(process.env.NWNANALOG_CHECK_QUICKBAR_MOVES,'utf8').split(/\r?\n/)
  .filter(line=>line.startsWith(prefix)).map(line=>JSON.parse(line.slice(prefix.length)));
 assert.equal(pairs.length,4);
 for(const pair of pairs){
  assert.equal(pair.length,2);
  const [fill,clear]=pair;
  assert.equal(fill.button.type,2);
  assert.equal(clear.button.type,0);
  assert.notEqual(fill.index,clear.index);
  const {s,sent}=harness(),replies=[];
  t.after(()=>s.disconnect());
  const command=nativeActions(s,replies);
  s.world.applyQuickbar({entries:[{index:clear.index,button:fill.button,items:[]}]});
  const before=structuredClone(s.world.quickbar);
  for(const message of pair){
   assert.equal(message.kind,'native-quickbar-assign');
   await command({...message,actorId:PC-1});
   assert.equal(replies.shift().accepted,false);
  }
  assert.equal(sent.length,0);
  assert.deepEqual(s.world.quickbar,before);
  for(const message of pair){
   await command(message);
   const reply=replies.shift();
   assert.equal(reply.accepted,true,reply.text);
  }
  assert.deepEqual(sent,pair.map(row=>[...quickbarAssignmentRequest(row)]));
  for(const [key,value] of Object.entries(fill.button))assert.equal(s.world.quickbar[fill.index][key],value);
  assert.equal(s.world.quickbar[clear.index].type,0);
  for(let i=0;i<before.length;i++)if(i!==fill.index&&i!==clear.index)assert.deepEqual(s.world.quickbar[i],before[i]);
 }
 console.log('CX move packets verified across four visits');
});

test('the macro probe refuses a client-only update, stale owners and unexpected exports',async t=>{
 const {s,sent}=harness(),replies=[],report={},index=12;
 const lobby={connection:7,selected:'installed:wizard.bic',session:s};
 const {trial}=await import('./macro_receipts.cjs').then(m=>m.default);
 const probe=trial(report),dispatch=nativeActions(s,replies,report,true,true,probe,lobby);
 t.after(()=>{s.pendingCharacterExport=null;return s.disconnect();});
 const slot={kind:'native-quickbar-assign',index,connection:7,generation:s.areaGeneration,areaId:AREA,actorId:PC};
 const original=structuredClone(s.world.quickbar[index]);
 const button={type:18,commandLabel:'macro',commandLine:'##macrocheck'};
 const data={QBList:Array.from({length:36},()=>({QBObjectType:0}))};
 const exported=()=>probe.exported(s,7,lobby,data);
 assert.throws(exported,/Unowned/);
 await dispatch({...slot,actorId:PC-1,button});
 assert.equal(replies.shift().accepted,false);
 assert.equal(report.macroAssignments.length,0);
 await dispatch({...slot,button});
 assert.equal(replies.shift().accepted,true);
 assert.deepEqual(sent,[[...quickbarAssignmentRequest({index,button})]]);
 assert.equal(report.macroAssignments.length,1);
 assert.equal(report.macroExports.length,0);
 assert.throws(exported,/Unowned/);
 s.pendingCharacterExport={};
 for(const other of [{connection:8},{session:{}},{selected:'installed:cleric.bic'}])
  assert.throws(()=>probe.exported(s,7,{...lobby,...other},data),/Unowned/);
 const wrong=trial({});
 wrong.assigned(s,slot,lobby,button);
 assert.throws(()=>wrong.exported(s,7,lobby,data),/server-exported/);
 data.QBList[index]={QBObjectType:18,QBCommandLabel:'macro',QBCommandLine:'##macrocheck'};
 exported();
 assert.throws(exported,/Unowned/);
 await dispatch({...slot,button:original});
 assert.equal(replies.shift().accepted,true);
 assert.deepEqual(s.world.quickbar[index],original);
 assert.deepEqual(sent[1],[...quickbarAssignmentRequest({index,button:original})]);
 data.QBList[index]={QBObjectType:0};
 exported();
 assert.deepEqual(report.macroExports.map(e=>[e.serverType,e.valid]),[[18,true],[0,true]]);
 assert.throws(exported,/Unowned/);
});

test('sheet shortcut records follow completed skill and feat sends and ignore stale actors and closed pages',async t=>{
 const {s,sent}=harness(),replies=[],report={};
 const key='NWNANALOG_ALLOY_SHEET_CHECK',previous=process.env[key];
 t.after(()=>{if(previous===undefined)delete process.env[key];else process.env[key]=previous;return s.disconnect();});
 process.env[key]='1';
 const dispatch=nativeActions(s,replies,report,true);
 const scope={connection:1,generation:s.areaGeneration,areaId:AREA,actorId:PC};
 const token=s.world.entityDisclosures.token(s.world.registry.get(PC));
 const open={...scope,kind:'native-panel',panel:'character',targetId:PC,recordActorLifetime:token,recordTargetLifetime:token};
 const index=12,slot={...scope,kind:'native-quickbar-assign',index};
 for(const [page,type,intParam] of [[1,3,20],[2,4,944]]){
  await dispatch({...open,open:true,page});
  assert.equal(replies.shift().accepted,true);
  const count=sent.length;
  await dispatch({...slot,actorId:0x80000003,button:{type,intParam}});
  assert.equal(replies.shift().accepted,false);
  assert.equal(sent.length,count);
  for(const button of [{type,intParam},{type:0}]){
   await dispatch({...slot,button});
   const reply=replies.shift();
   assert.equal(reply.accepted,true,reply.text);
   assert.deepEqual(sent.at(-1),[...quickbarAssignmentRequest({index,button})]);
  }
 }
 await dispatch({...open,open:false});
 assert.equal(replies.shift().accepted,true);
 await dispatch({...slot,button:{type:0}});
 assert.equal(replies.shift().accepted,true);
 assert.deepEqual(report.alloySheetDrops.map(r=>[r.page,r.index,r.type,r.definition,r.owner,r.sent]),[
  [1,index,3,20,PC,true],[1,index,0,null,PC,true],[2,index,4,944,PC,true],[2,index,0,null,PC,true]]);
});

test('effect clicks require the current actor, disclosure and icon addition and send only the native effect ID',async t=>{
 const {s,sent}=harness(),replies=[],report={},actor=s.world.registry.get(PC),lifetimes=s.world.entityDisclosures;
 const key='NWNANALOG_ALLOY_EFFECT_CHECK',previous=process.env[key];
 t.after(()=>{if(previous===undefined)delete process.env[key];else process.env[key]=previous;return s.disconnect();});
 process.env[key]='1';
 const command=nativeActions(s,replies,report,true),godot=nativeActions(s,replies,report);
 const icon=600,add={icon,state:0};
 actor.playerState=applyPlayerState({},{effectIcons:{added:[add],removed:[]}});
 const legacy={kind:'native-panel',panel:'effect',open:true,connection:3,generation:s.areaGeneration,areaId:AREA,actorId:PC,effectId:icon};
 const request={...legacy,effectSerial:0,clientKnownLifetime:lifetimes.token(actor)};
 const packet=[...effectIconGuiRequest({effectId:icon,includePosition:true})];
 async function submit(value,accepted,dispatch=command){
  const before=sent.length;
  await dispatch(value);
  const reply=replies.shift();
  assert.equal(reply.accepted,accepted,reply.text);
  assert.equal(sent.length,before+Number(accepted));
  if(accepted)assert.deepEqual(sent.at(-1),packet);
 }
 await submit(request,true);
 assert.deepEqual(report.alloyEffectSends,[{connection:3,generation:2,areaId:AREA,actorId:PC,effectId:icon,
  effectSerial:0,clientKnownLifetime:request.clientKnownLifetime,sent:true}]);
 for(const change of [{effectId:1},{effectSerial:1},{effectSerial:null},{clientKnownLifetime:undefined},
  {effectSerial:undefined},{actorId:0x80000012},{actorId:undefined},{generation:1},{areaId:AREA+1},{open:false}])
  await submit({...request,...change},false);
 await submit(legacy,false);
 await submit(legacy,true,godot);
 actor.playerState=applyPlayerState(actor.playerState,{effectIcons:{removed:[icon],added:[]}});
 await submit(request,false);
 await submit(legacy,false,godot);
 actor.playerState=applyPlayerState(actor.playerState,{effectIcons:{added:[{icon,state:1}],removed:[]}});
 await submit(request,false);
 const fresh={...request,effectSerial:actor.playerState.effectIconSerials[icon]};
 lifetimes.observeAccepted([{action:'delete',id:PC}],s.world.registry);
 await submit(fresh,false);
 assert.equal(lifetimes.existingToken(actor),null);
 const current={...fresh,clientKnownLifetime:lifetimes.token(actor)};
 await submit(fresh,false);
 delete process.env[key];
 await submit(current,true);
 assert.equal(report.alloyEffectSends.length,1);
});

test('actual Host queue cancellation requires the same widget, disclosure and controlled actor',async t=>{
 const {s,sent}=harness(),replies=[],report={};
 const key='NWNANALOG_ALLOY_ACTION_QUEUE_CHECK',previous=process.env[key];
 t.after(()=>{if(previous===undefined)delete process.env[key];else process.env[key]=previous;return s.disconnect();});
 process.env[key]='1';
 const command=nativeActions(s,replies,report,true);
 const actor=s.world.registry.get(PC),lifetimes=s.world.entityDisclosures;
 const add={action:'A',type:31,group:65535,target:0x80000004};
 actor.playerState=applyPlayerState({},{actionQueueChanges:[add]});
 const request={kind:'native-cancel-action',connection:3,generation:s.areaGeneration,areaId:AREA,actorId:PC,
  actionId:add.type,groupId:add.group,requestId:1,widgetSerial:0,clientKnownLifetime:lifetimes.token(actor)};
 const packet=[...cancelActionRequest(request)];
 async function submit(value,accepted){
  const before=sent.length;
  await command(value);
  const reply=replies.shift();
  assert.equal(reply.accepted,accepted,reply.text);
  assert.equal(reply.requestId,value.requestId);
  assert.equal(sent.length,before+Number(accepted));
  if(accepted)assert.deepEqual(sent.at(-1),packet);
 }
 await submit(request,true);
 assert.equal(actor.playerState.actionQueue[0].widgetSerial,0);
 assert.deepEqual(report.alloyActionQueueSends,[{connection:3,generation:2,areaId:AREA,actorId:PC,
  actionId:31,groupId:65535,widgetSerial:0,clientKnownLifetime:request.clientKnownLifetime,requestId:1,sent:true}]);
 for(const change of [{widgetSerial:1},{widgetSerial:null},{clientKnownLifetime:undefined},
  {widgetSerial:undefined},{actorId:0x80000012},{actorId:undefined},{groupId:1}]){
  await submit({...request,...change},false);
 }
 actor.playerState=applyPlayerState(actor.playerState,{actionQueueChanges:[{...add,action:'D'},add]});
 await submit(request,false);
 const fresh={...request,widgetSerial:actor.playerState.actionQueue[0].widgetSerial};
 lifetimes.observeAccepted([{action:'delete',id:PC}],s.world.registry);
 await submit(fresh,false);
 assert.equal(lifetimes.existingToken(actor),null);
 fresh.clientKnownLifetime=lifetimes.token(actor);
 await submit({...fresh,clientKnownLifetime:request.clientKnownLifetime},false);
 assert.equal(report.alloyActionQueueSends.length,1);
 delete process.env[key];
 await submit(fresh,true);
 // Counterspell cancels a group independently of the queue button.
 await submit({kind:request.kind,generation:2,areaId:AREA,actorId:PC,actionId:31,groupId:65535},true);
 assert.equal(report.alloyActionQueueSends.length,1);
});

test('actual Host spell commands cannot migrate to a replacement controlled creature in the same area',async t=>{
 const {s:session,sent:packets}=harness(),replies=[];
 t.after(()=>session.disconnect());
 const command=nativeActions(session,replies);
 const generation=session.areaGeneration,areaId=AREA,previous=PC,current=0x80000003;
 session.world.registry.addObjectAtPos(current,{id:current,areaId,objectType:5});
 session.objectRules.spellInputInfo=id=>id===123?{targetType:4}:null;
 const spell={spellId:123,classIndex:1,domainLevel:2,metamagic:1},point=[1,2,3];
 const issued=[
  [{kind:'native-cast',...spell,position:point,spontaneous:1},r=>spellCastRequest({...r,targetType:4})],
  [{kind:'native-cast',...spell,position:point,requestId:47},r=>spellCastRequest({...r,targetType:4})],
  [{kind:'native-spell-like',spellId:123,casterLevel:5,position:point},spellLikeCastRequest],
  [{kind:'native-prepare',...spell,slot:0},spellPreparationRequest],
  [{kind:'native-prepare',clear:true,classIndex:1,level:4,slot:0},spellPreparationClearRequest],
  [{kind:'native-quickbar-assign',index:8,button:{type:2,intParam:123,classIndex:1,domainLevel:2,metamagic:1}},quickbarAssignmentRequest]
 ].map(([action,encode])=>[{...action,generation,areaId,actorId:session.world.localObjectId},encode]);
 session.world.localObjectId=current;
 for(const [request,encode] of issued){
  const before=packets.length,bar=structuredClone(session.world.quickbar);
  for(const actorId of [previous,undefined]){
   await command({...request,actorId});
   const reply=replies.shift();
   assert.equal(reply.action,request.kind);assert.equal(reply.accepted,false);
   assert.match(reply.text,/old controlled creature/);
   assert.equal(packets.length,before,request.kind);assert.deepEqual(session.world.quickbar,bar);
  }
  await command({...request,actorId:current});
  const reply=replies.shift();
  assert.equal(reply.action,request.kind);assert.equal(reply.accepted,true,reply.text);
  assert.equal(packets.length,before+1);assert.deepEqual(packets.at(-1),[...encode(request)]);
 }
 assert.equal(replies.length,0);
});

test('inventory publishes same-item caption changes, clears and a clean replacement from server messages',async t=>{
 const {s,sent,deliver}=harness(),id=0x80000033;
 t.after(()=>s.disconnect());
 const world=s.world;
 world.cxInventory=true;
 const add={action:'inventory',channel:'R',operation:'A',id,x:4,y:0,item:{baseItem:1,name:{text:'Sword'}}};
 const receive=record=>deliver({kind:'object-updates',complete:true,records:[record]});
 const caption=async(mode,bytes)=>{
  const writer=new NativeMessageWriter(1);
  writer.create(64,0xffffffff,1);
  writer.setPrefix(Uint8Array.of(80,24,5));
  writer.writeObjectIdClient(id);
  writer.writeInt(mode);
  writer.writeStringBytes(Uint8Array.from(bytes));
  const message=decodeServerGameMessage(writer.getWriteMessage().data,{clientBuild:{number:8193,revision:37,postfix:17}});
  assert.equal(message.kind,'item-text-bubble-override');
  assert.equal(message.itemId,id);
  await deliver(message);
 };
 await receive(add);
 const row=world.registry.get(id), admission=row.inventoryAdmission;
 assert.ok(admission!=null);
 const inputs=row.item;
 world.takeRawWorldObjectChanges();
 for(const [mode,bytes,text] of [
  [1,[60,99,153,129,255,62,88,60,47,99,62],'<c\u2122\u0081\u00ff>X</c>'],
  [3,[88],'X'],[0,[],'']
 ]){
  await caption(mode,bytes);
  assert.deepEqual([...world.takeRawWorldObjectChanges()],[id]);
  assert.equal(row.inventoryAdmission,admission);
  assert.equal(row.item,inputs);
  assert.equal(inputs.field2b8,mode);
  assert.equal(inputs.field2c0,text);
 }
 await receive({action:'delete',objectType:6,id,remove:1});
 world.takeRawWorldObjectChanges();
 await caption(1,[88]);
 assert.deepEqual([...world.takeRawWorldObjectChanges()],[]);
 await receive(add);
 const fresh=world.registry.get(id);
 assert.notEqual(fresh.inventoryAdmission,admission);
 assert.notEqual(fresh.item,inputs);
 assert.equal(fresh.item.field2b8,undefined);
 assert.equal(fresh.item.field2c0,undefined);
 assert.equal(sent.length,0);
});

test('CX owns the away and return requests, including repeated replies to the same cell',async()=>{
 const h=harness(),s=h.s,scope={areaId:AREA,areaGeneration:2};
 s.world.cxInventory=true;
 const id=0x80000033,add={action:'inventory',channel:'R',operation:'A',id,x:4,y:0,item:{baseItem:1}};
 const disclose=()=>h.deliver({kind:'object-updates',complete:true,records:[add]});
 await s.inventoryWindow({...scope,open:true});
 await disclose();
 assert.equal(s.world.registry.get(id).inventoryLocation.addSerial,1);
 const pump=new NativeCommandPump((message,...obsolete)=>{
  assert.equal(obsolete.length,0);
  return s.inventoryPanel({...scope,panel:message.page,retainBackpackRows:true});
 },error=>{throw error;});
 await Promise.all([1,0,0].map(page=>pump.push({kind:'inventory-page',page,retainBackpackRows:true})));
 assert.deepEqual(h.sent.slice(1),[1,0,0].map(panel=>[...inventoryPanelRequest({panel})]));
 await disclose();
 assert.equal(s.world.registry.get(id).inventoryLocation.addSerial,2);
 assert.deepEqual(s.world.inventories.get('R').entries,[{id,x:4,y:0}]);
 await h.deliver({kind:'object-updates',complete:true,records:[{action:'inventory',channel:'R',operation:'M',id,x:3,y:1}]});
 assert.deepEqual(s.world.registry.get(id).inventoryLocation,{channel:'R',ownerId:PC,x:3,y:1,addSerial:2});
 await assert.rejects(s.inventoryPanel({...scope,panel:0,ownerId:1,retainBackpackRows:true}));
 await assert.rejects(s.useInventoryItem({...scope,itemId:id,targetId:0x80001234,sourceCell:{channel:'R',ownerId:PC,x:3,y:1}}));
 assert.equal(h.sent.length,4);
});

test('a CX purchase needs the same disclosed merchant membership, cell, cost and stack',async t=>{
 const {s,sent,deliver}=harness(),itemId=0x80000112;
 t.after(()=>s.disconnect());
 const w=s.world;
 w.cxInventory=true;
 w.apply({kind:'store-open',panel:0,sellRate:100,gold:500});
 const scope={areaId:AREA,areaGeneration:2,actorId:PC,storeGeneration:w.store.generation,operation:'buy',itemId};
 const add={action:'inventory',channel:'M',operation:'A',id:itemId,x:1,y:0,item:{baseItem:1,field454:2,cost:17}};
 const remove={action:'inventory',channel:'M',operation:'D',id:itemId};
 const update=(...records)=>deliver({kind:'object-updates',complete:true,records});
 const raw=new RawCombatEvents();
 const cell=()=>{
  const item=w.registry.get(itemId);
  const row=w.entityDisclosures.transportRow(item,raw.object(item));
  return {channel:'M',x:1,y:0,cost:17,stack:2,inventoryAdmission:row.inventoryAdmission};
 };
 const buy=sourceCell=>s.storeInput({...scope,sourceCell});
 await update(add);
 const held=cell();
 assert.ok(Number.isSafeInteger(held.inventoryAdmission)&&held.inventoryAdmission>0);
 await update(add);
 assert.deepEqual(cell(),held);
 await assert.rejects(buy(),/stock selection changed/);
 for(const change of [{channel:'R'},{x:2},{y:1},{stack:1},{cost:18},{inventoryAdmission:0}])
  await assert.rejects(buy({...held,...change}),/stock selection changed/);
 await update({...add,item:{...add.item,field454:1}});
 assert.equal(w.registry.get(itemId).inventoryAdmission,held.inventoryAdmission);
 await assert.rejects(buy(held),/stock selection changed/);
 await update(remove,add);
 const fresh=cell();
 assert.notEqual(fresh.inventoryAdmission,held.inventoryAdmission);
 await assert.rejects(buy(held),/stock selection changed/);
 assert.equal(sent.length,0);
 assert.equal((await buy(fresh)).sent,true);
 assert.deepEqual(sent[0].slice(0,3),[112,7,1]);
 assert.equal(w.store.gold,500);
 assert.equal(w.registry.get(itemId).inventoryLocation.channel,'M');
 await s.storeInput({...scope,operation:'panel',panel:1});
 await assert.rejects(buy(fresh),/stock selection changed/);
 await update(add);
 assert.notEqual(cell().inventoryAdmission,fresh.inventoryAdmission);
 await assert.rejects(buy(fresh),/stock selection changed/);
 assert.equal(sent.length,2);
});

test('CX Examine keeps the clicked inventory cell across dispatch, server reply and reuse',async t=>{
 const {s,deliver,sent}=harness(),id=0x80000118,w=s.world,received=[];
 t.after(()=>s.disconnect());
 w.cxInventory=true;
 const dispatch=nativeActions(s,[],{},false,true);
 const actor=w.registry.get(PC),lifetimes=w.entityDisclosures;
 const add={action:'inventory',operation:'A',id,channel:'R',x:1,y:0,item:{baseItem:16,identified:false,canUse:false}};
 const remove={action:'inventory',operation:'D',id,channel:'R'};
 const update=(...records)=>deliver({kind:'object-updates',complete:true,records});
 const click=()=>({kind:'examine',generation:s.areaGeneration,areaId:AREA,actorId:PC,actorLifetime:lifetimes.token(actor),targetId:id,
  sourceCell:{channel:'R',ownerId:PC,x:1,y:0,stack:1,inventoryAdmission:w.registry.get(id).inventoryAdmission}});
 const response={kind:'examine',targetId:id,type:'item',actorId:PC,identified:true,canUse:true};
 s.on('message',({message})=>{if(message.kind==='examine')received.push(message);});
 await update(add);
 const old=click();
 await update(remove,add);
 const current=click();
 assert.notEqual(current.sourceCell.inventoryAdmission,old.sourceCell.inventoryAdmission);
 await assert.rejects(dispatch(old),/selection changed/);
 for(const fields of [{x:2},{stack:2},{ownerId:0},{inventoryAdmission:null},{inventoryAdmission:undefined}])
  await assert.rejects(dispatch({...current,sourceCell:{...current.sourceCell,...fields}}),/selection changed/);
 assert.deepEqual(sent,[]);
 // A repeated page receipt leaves the same cell and admission intact.
 await update(add);
 await dispatch(current);
 assert.deepEqual(sent,[[...examineRequest({targetId:id})]]);
 await update(remove,add);
 const replacement=click();
 await dispatch(replacement);
 await deliver(response);
 assert.deepEqual(received,[]);
 assert.equal(w.registry.get(id).item.identified,false);
 await deliver(response);
 assert.deepEqual(received.pop(),{...response,inventoryAdmission:replacement.sourceCell.inventoryAdmission,actorLifetime:replacement.actorLifetime});
 await dispatch(replacement);
 lifetimes.observeAccepted([{action:'delete',id:PC}],w.registry);
 assert.notEqual(click().actorLifetime,replacement.actorLifetime);
 await assert.rejects(dispatch(replacement),/selection changed/);
 await deliver(response);
 assert.deepEqual(received,[]);
 assert.equal(sent.length,3);
});

test('CX hard item withdrawal retires the equipped identity before a new bag item reuses its ID',()=>{
 const w=new NetworkWorld(),id=0x80000151,other=id+1;
 w.cxInventory=true;
 w.localObjectId=PC;
 w.areaId=AREA;
 w.registry.addObjectAtPos(PC,{id:PC,objectType:5,areaId:AREA,replicated:{}});
 const actor=()=>w.registry.get(PC),item=()=>w.registry.get(id);
 const update=(...records)=>w.apply({kind:'object-updates',complete:true,records});
 const equip={action:'inventory',operation:'A',channel:'I',slot:2,id,item:{baseItem:16,properties:[{type:15}]}};
 const drop={action:'delete',objectType:6,id,remove:1};
 const bag={action:'inventory',operation:'A',channel:'R',id,x:1,y:4,item:{baseItem:46}};
 update(equip,{...equip,slot:8,id:other});
 const previous=item().inventoryAdmission;
 assert.equal(actor().clientEquipmentSlots[2],id);
 assert.throws(()=>update(drop,{...bag,id:5}),/identity/);
 assert.equal(actor().clientEquipmentSlots[2],id);
 assert.equal(item().inventoryAdmission,previous);
 update(drop,bag);
 assert.notEqual(item().inventoryAdmission,previous);
 assert.equal(item().inventoryLocation.channel,'R');
 assert.equal(actor().clientEquipmentSlots[2],0x7f000000);
 assert.equal(actor().clientEquipmentSlots[8],other);
 assert.equal(item().inventoryEquipmentSlot,undefined);
 assert.equal(item().item.properties,undefined);
 assert.equal(w.inventories.get('I').entries.some(entry=>entry.id===id),false);
 update(equip);
 assert.equal(actor().clientEquipmentSlots[2],id);
 assert.equal(item().inventoryEquipmentSlot,2);
 update({action:'inventory',operation:'D',channel:'I',slot:2,id});
 assert.equal(actor().clientEquipmentSlots[2],id);
 update(drop);
 assert.equal(actor().clientEquipmentSlots[2],0x7f000000);
 update(equip,{...drop,remove:0});
 assert.equal(actor().clientEquipmentSlots[2],id);
 assert.deepEqual(item().item.properties,[{type:15}]);
});

test('CX Examine checks worn slots and container openings while ordinary Godot keeps its packet',async t=>{
 const {s,sent,deliver}=harness(),id=0x80000142,bag=id+1;
 t.after(()=>s.disconnect());
 const update=(...records)=>deliver({kind:'object-updates',complete:true,records});
 const add={action:'inventory',operation:'A',id,channel:'I',slot:2,item:{baseItem:1}};
 const command={kind:'examine',generation:s.areaGeneration,areaId:AREA,targetId:id};
 await update(add);
 await nativeActions(s,[])(command);
 assert.deepEqual(sent,[[...examineRequest({targetId:id})]]);
 s.world.cxInventory=true;
 await update(add);
 const dispatch=nativeActions(s,[],{},false,true);
 const actorLifetime=s.world.entityDisclosures.token(s.world.registry.get(PC));
 const examine=sourceCell=>dispatch({...command,actorId:PC,actorLifetime,sourceCell});
 const admission=()=>s.world.registry.get(id).inventoryAdmission;
 const worn={channel:'I',ownerId:PC,slot:2,stack:1,inventoryAdmission:admission()};
 await assert.rejects(examine({...worn,slot:8}),/selection changed/);
 await examine(worn);
 await deliver({kind:'container-status',primary:1,targetId:bag});
 await update({action:'inventory',operation:'A',channel:'C',id,x:1,y:3,item:{baseItem:1}});
 const inside={channel:'C',ownerId:bag,x:1,y:3,stack:1,inventoryAdmission:admission(),receipt:s.world.inventories.get('C').receipt};
 await assert.rejects(examine({...inside,receipt:inside.receipt+1}),/selection changed/);
 await examine(inside);
 assert.deepEqual(sent,Array(3).fill([...examineRequest({targetId:id})]));
});

test('merchant Examine replies follow the issued stock admission through page, panel and close',async t=>{
 const {s,sent,deliver}=harness(),id=0x80000115,w=s.world;
 t.after(()=>s.disconnect());
 w.cxInventory=true;
 w.apply({kind:'store-open',panel:0});
 const scope={areaId:AREA,areaGeneration:2,actorId:PC},target={...scope,targetId:id};
 const add={action:'inventory',channel:'M',operation:'A',id,x:1,y:0,item:{baseItem:16,identified:false,canUse:false}};
 const update=(...records)=>deliver({kind:'object-updates',complete:true,records});
 const item=()=>w.registry.get(id);
 const examine=merchantAdmission=>s.examine({...target,merchantAdmission});
 const response={kind:'examine',targetId:id,type:'item',actorId:PC,identified:true,canUse:true};
 const received=[];
 s.on('message',({message})=>{if(message.kind==='examine')received.push(message);});
 await update({action:'inventory',channel:'M',operation:'P',pageCount:2},add);
 const initial=item().inventoryAdmission;
 await examine(initial);
 assert.deepEqual(sent[0],[...examineRequest({targetId:id})]);
 await update(add);
 await deliver(response);
 assert.deepEqual(received.pop(),{...response,merchantAdmission:initial});
 assert.equal(item().item.identified,true);
 for(const operation of ['page','panel','close']){
  const previous=item().inventoryAdmission;
  await examine(previous);
  w.takeRawWorldObjectChanges();
  await s.storeInput({...scope,storeGeneration:w.store.generation,operation,page:1,panel:1});
  assert.ok(w.takeRawWorldObjectChanges().has(id));
  assert.equal(item().inventoryAdmission,null);
  assert.equal(item().inventoryLocation,null);
  assert.equal(w.merchantAdmission(id),null);
  if(operation==='close')w.apply({kind:'store-open',panel:0});
  await update(add);
  const current=item().inventoryAdmission;
  assert.notEqual(current,previous);
  const before=sent.length;
  await assert.rejects(examine(previous),/selection changed/);
  assert.equal(sent.length,before);
  await examine(current);
  await deliver(response);
  assert.deepEqual(received,[]);
  assert.equal(item().item.identified,false);
  assert.equal(item().item.canUse,false);
  await deliver(response);
  assert.deepEqual(received.pop(),{...response,merchantAdmission:current});
 }
});

test('a merchant Examine cannot follow stock into the backpack or affect other responses',async t=>{
 const {s,deliver,sent}=harness(),id=0x80000116,w=s.world;
 t.after(()=>s.disconnect());
 w.cxInventory=true;
 w.apply({kind:'store-open',panel:0});
 const target={areaId:AREA,areaGeneration:2,actorId:PC,targetId:id};
 const add={action:'inventory',operation:'A',id,x:1,y:0,item:{baseItem:16,identified:false}};
 const update=channel=>deliver({kind:'object-updates',complete:true,records:[{...add,channel}]});
 const received=[];
 s.on('message',({message})=>{if(message.kind==='examine')received.push(message);});
 await update('M');
 const merchantAdmission=w.registry.get(id).inventoryAdmission;
 await s.examine({...target,merchantAdmission});
 await update('R');
 const bag=w.registry.get(id).inventoryAdmission;
 await assert.rejects(s.examine({...target,merchantAdmission}),/selection changed/);
 assert.equal(sent.length,1);
 await deliver({kind:'store-close'});
 assert.equal(w.registry.get(id).inventoryLocation.channel,'R');
 assert.equal(w.registry.get(id).inventoryAdmission,bag);
 // The user right-clicks the acquired item before the store answers the
 // original examination. Both responses refer to the same object ID.
 await s.examine(target);
 assert.equal(sent.length,2);
 const response={kind:'examine',targetId:id,type:'item',actorId:PC,identified:true};
 await deliver({...response,canUse:true});
 assert.deepEqual(received,[]);
 assert.equal(w.registry.get(id).item.identified,false);
 await deliver(response);
 assert.deepEqual(received.pop(),response);
 assert.equal(w.registry.get(id).item.identified,true);
 const unsolicited={...response,identified:false};
 await deliver(unsolicited);
 assert.deepEqual(received.pop(),unsolicited);
 assert.equal(w.registry.get(id).item.identified,false);
});

test('a backpack Examine cannot update resold stock or consume its reply',async t=>{
 const {s,deliver,sent,peer}=harness(),id=0x80000117,w=s.world;
 t.after(()=>s.disconnect());
 w.cxInventory=true;
 w.apply({kind:'store-open',panel:0});
 const target={areaId:AREA,areaGeneration:2,actorId:PC,targetId:id};
 const add=channel=>deliver({kind:'object-updates',complete:true,records:[
  {action:'inventory',operation:'A',channel,id,x:1,y:0,item:{baseItem:16,identified:false,canUse:false}}
 ]});
 const received=[];
 s.on('message',({message})=>{if(message.kind==='examine')received.push(message);});
 await add('R');
 await s.examine(target);
 await add('M');
 const merchantAdmission=w.merchantAdmission(id);
 const send=peer.sendGameMessage;
 peer.sendGameMessage=async()=>{throw Error('send failed');};
 await assert.rejects(s.examine({...target,merchantAdmission}),/send failed/);
 peer.sendGameMessage=send;
 await s.examine({...target,merchantAdmission});
 assert.equal(sent.length,2);
 const response={kind:'examine',targetId:id,type:'item',actorId:PC,identified:true,canUse:false};
 await deliver({...response,actorId:PC-1,canUse:true});
 await deliver({...response,canUse:true});
 assert.deepEqual(received,[]);
 assert.equal(w.registry.get(id).item.identified,false);
 assert.equal(w.registry.get(id).item.canUse,false);
 await deliver(response);
 assert.deepEqual(received,[{...response,merchantAdmission}]);
 assert.equal(w.registry.get(id).item.identified,true);
 const unsolicited={...response,identified:false};
 await deliver(unsolicited);
 assert.deepEqual(received.at(-1),unsolicited);
});

test('CX sales require a current backpack or equipment admission before sending',async t=>{
 const {s,sent,deliver}=harness(),itemId=0x80000113;
 t.after(()=>s.disconnect());
 const w=s.world;
 w.cxInventory=true;
 w.apply({kind:'store-open',panel:0,buyRate:100,gold:500});
 const sale={areaId:AREA,areaGeneration:2,actorId:PC,storeGeneration:w.store.generation,operation:'sell',itemId};
 const add={action:'inventory',operation:'A',id:itemId,item:{baseItem:1,field454:2,cost:17}};
 const bag={...add,channel:'R',x:3,y:1},worn={...add,channel:'I',slot:2};
 const update=(...records)=>deliver({kind:'object-updates',complete:true,records});
 const sell=sourceCell=>s.storeInput({...sale,sourceCell});
 const admission=()=>w.registry.get(itemId).inventoryAdmission;
 await update(bag);
 const held={channel:'R',ownerId:PC,x:3,y:1,stack:2,inventoryAdmission:admission()};
 await assert.rejects(s.storeInput(sale),/selection changed/);
 for(const change of [{inventoryAdmission:undefined},{inventoryAdmission:0},{inventoryAdmission:null},
  {ownerId:AREA},{channel:'C'},{x:2},{y:0},{stack:undefined},{stack:1}])
  await assert.rejects(sell({...held,...change}),/selection changed/);
 await update({...bag,item:{...bag.item,field454:1}});
 assert.equal(admission(),held.inventoryAdmission);
 await assert.rejects(sell(held),/selection changed/);
 await update({action:'inventory',channel:'R',operation:'D',id:itemId},bag);
 assert.notEqual(admission(),held.inventoryAdmission);
 await assert.rejects(sell(held),/selection changed/);
 assert.equal(sent.length,0);
 assert.equal((await sell({...held,inventoryAdmission:admission()})).sent,true);
 await update(worn);
 const slot={channel:'I',ownerId:PC,slot:2,stack:2,inventoryAdmission:admission()};
 await assert.rejects(sell({...slot,inventoryAdmission:undefined}),/selection changed/);
 await assert.rejects(sell({...slot,slot:4}),/selection changed/);
 await update({action:'inventory',channel:'I',operation:'D',slot:2,id:itemId},worn);
 assert.notEqual(admission(),slot.inventoryAdmission);
 await assert.rejects(sell(slot),/selection changed/);
 assert.equal(sent.length,1);
 assert.equal((await sell({...slot,inventoryAdmission:admission()})).sent,true);
 const wire=[...storeRequest(sale)];
 assert.deepEqual(sent,[wire,wire]);
 assert.equal(w.registry.get(itemId).inventoryLocation.channel,'I');
 assert.equal(w.store.gold,500);
});

test('the independent Godot store keeps its original sale request without CX admission',async t=>{
 const {s,sent,deliver}=harness(),itemId=0x80000114;
 t.after(()=>s.disconnect());
 s.world.apply({kind:'store-open',panel:0,buyRate:100,gold:500});
 await deliver({kind:'object-updates',complete:true,records:[
  {action:'inventory',channel:'R',operation:'A',id:itemId,x:3,y:1,item:{baseItem:1,field454:2,cost:17}}]});
 const sale={areaId:AREA,areaGeneration:2,actorId:PC,storeGeneration:s.world.store.generation,operation:'sell',itemId};
 assert.equal((await s.storeInput(sale)).sent,true);
 assert.deepEqual(sent,[[...storeRequest(sale)]]);
});

function pickupReply(itemId,success,alternate=false){
 const w=new NativeMessageWriter(1);
 w.create(32,0xffffffff,1);
 w.setPrefix(Uint8Array.of(80,12,success?5:6));
 w.writeObjectIdClient(itemId);w.writeBool(alternate);
 return decodeServerGameMessage(w.getWriteMessage().data,{clientBuild:{number:8193,revision:37,postfix:17}});
}

test('CX ground pickup publishes only a completed send and retires on the matching 12/5 or 12/6 reply',async t=>{
 const {s,peer,sent,deliver}=harness(),itemId=0x80000130,w=s.world;
 t.after(()=>s.disconnect());
 const pickup=()=>s.itemAction({operation:'pickup',itemId,areaId:AREA,areaGeneration:2});
 await deliver({kind:'object-updates',complete:true,records:[
  {action:'create',objectType:6,id:itemId,state:{position:[1,2,3],item:{baseItem:16}}}]});
 const item=w.registry.get(itemId),pending=()=>item.item.ghost===true;
 await pickup();
 assert.equal(pending(),false,'independent startup does not publish a CX ghost');
 await deliver(pickupReply(itemId,true));
 w.cxInventory=true;
 const send=peer.sendGameMessage;
 peer.sendGameMessage=async()=>{throw Error('pickup send failed');};
 await assert.rejects(pickup(),/pickup send failed/);
 assert.equal(pending(),false);
 peer.sendGameMessage=send;
 w.takeRawWorldObjectChanges();
 await pickup();
 assert.deepEqual(sent.at(-1),[...pickupItemRequest({itemId,destinationId:PC})]);
 assert.equal(pending(),true);
 assert.deepEqual(w.takeRawWorldObjectChanges(),new Set([itemId]));
 await deliver(pickupReply(itemId,false,true));
 await deliver(pickupReply(itemId+1,false));
 assert.equal(pending(),true);
 await deliver(pickupReply(itemId,false));
 assert.equal(pending(),false);
 await pickup();
 await deliver(pickupReply(itemId,true));
 assert.equal(pending(),false);
 assert.equal(item.areaId,AREA,'an acknowledgment alone never moves the item');
 assert.equal(item.inventoryLocation,null);
 peer.sendGameMessage=async packet=>{
  await send(packet);
  assert.equal(pending(),false);
  await deliver(pickupReply(itemId,true));
 };
 await pickup();
 assert.equal(pending(),false,'reply before send completion cannot re-arm pending');
});

test('CX pickup replies stay with the disclosed actor and item through withdrawal and readmission',async t=>{
 const {s,deliver}=harness(),itemId=0x80000131,w=s.world;
 t.after(()=>s.disconnect());
 w.cxInventory=true;
 const update=(...records)=>deliver({kind:'object-updates',complete:true,records});
 const create={action:'create',objectType:6,id:itemId,state:{position:[1,2,3],item:{baseItem:16}}};
 const pickup=()=>s.itemAction({operation:'pickup',itemId,areaId:AREA,areaGeneration:2});
 const pending=()=>w.registry.get(itemId).item.ghost===true;
 await update(create);
 await pickup();
 await update(create);
 assert.equal(pending(),true,'refresh alone preserves the item');
 await update({action:'delete',objectType:6,id:itemId,remove:1},create);
 assert.equal(pending(),false);
 await pickup();
 await deliver(pickupReply(itemId,false));
 assert.equal(pending(),true,'late reply from before D/A cannot retire the new pickup');
 await deliver(pickupReply(itemId,true));
 assert.equal(pending(),false);
 await pickup();
 await update({action:'inventory',channel:'R',operation:'A',id:itemId,x:1,y:2,item:{baseItem:16}},create);
 assert.equal(pending(),false,'a repository receipt ends the old ground lifetime even within one update');
 await deliver(pickupReply(itemId,true));
 await pickup();
 await deliver({kind:'object-control',major:5,minor:2,playerId:1,objectId:PC-1});
 await deliver({kind:'object-control',major:5,minor:2,playerId:1,objectId:PC});
 assert.equal(pending(),false);
 await pickup();
 await deliver(pickupReply(itemId,false));
 assert.equal(pending(),true,'old owner response cannot retire the new action');
 await s.disconnect();
 assert.equal(pending(),false);
});

test('CX stack splits require the same admission, cell and count and send only the chosen quantity',async t=>{
 const {s,sent,deliver}=harness(),itemId=0x80000120;
 t.after(()=>s.disconnect());
 s.world.cxInventory=true;
 const request={areaId:AREA,areaGeneration:2,itemId,operation:'split',amount:3};
 const update=(...records)=>deliver({kind:'object-updates',complete:true,records});
 const add={action:'inventory',channel:'R',operation:'A',id:itemId,x:2,y:0,item:{baseItem:75,field454:8}};
 const split=(sourceCell,amount=request.amount)=>s.itemAction({...request,sourceCell,amount});
 const admission=()=>s.world.registry.get(itemId).inventoryAdmission;
 await update(add);
 const original={channel:'R',ownerId:PC,x:2,y:0,stack:8,inventoryAdmission:admission()};
 await assert.rejects(split(),/selection changed/);
 await assert.rejects(s.itemAction({...request,allBackpackPages:true}),/selection changed/);
 for(const change of [{inventoryAdmission:undefined},{inventoryAdmission:null},{inventoryAdmission:0},
   {stack:undefined},{stack:7},{ownerId:AREA},{x:3},{y:1}])
  await assert.rejects(split({...original,...change}),/selection changed/);
 for(const invalid of [0,1.5,9,65536])await assert.rejects(split(original,invalid),/split amount/);
 await update({...add,item:{...add.item,field454:5}});
 assert.equal(admission(),original.inventoryAdmission);
 await assert.rejects(split(original),/selection changed/);
 await update({action:'inventory',channel:'R',operation:'D',id:itemId},add);
 assert.notEqual(admission(),original.inventoryAdmission);
 await assert.rejects(split(original),/selection changed/);
 assert.deepEqual(sent,[]);
 const current={...original,inventoryAdmission:admission()};
 await update(add);
 assert.equal((await split(current)).sent,true);
 assert.deepEqual(sent,[[...splitItemRequest(request)]]);
 assert.deepEqual(sent[0].slice(0,3),[112,6,23]);
 assert.equal(s.world.registry.get(itemId).item.field454,8);
 // A Shift-click can also split an equipped stack. Preserve the CX quantity.
 await update({action:'inventory',channel:'I',operation:'A',id:itemId,slot:2048,item:{baseItem:20,field454:9}});
 await assert.rejects(split(current),/selection changed/);
 const equipped={channel:'I',ownerId:PC,slot:2048,stack:9,inventoryAdmission:admission()};
 await split(equipped,4);
 assert.deepEqual(sent[1],[...splitItemRequest({itemId,amount:4})]);
});

function destination(w,index){
 const displayed=structuredClone(w.quickbar[index]);
 const other=displayed.type===1?w.registry.get(displayed.itemId):null;
 return {displayed,displayedAdmission:other?.inventoryAdmission??null};
}

test('armor drop sounds follow the rounded chest model and other items use the active sound row',()=>{
 const table=(columns,orderedRows)=>({columns,orderedRows,defaultValue:'****'});
 const parts=Array(19).fill(0),item={baseItem:16,parts,colors:[0,0,0,0,0,0]};
 const baseitems=table(['ModelType','ItemClass','DefaultModel','InvSoundType'],[]);
 baseitems.orderedRows[16]={ModelType:'3',InvSoundType:'0'};
 const inventorysnds=table(['InventorySound'],[{InventorySound:'****'},{InventorySound:'Local_Item_012345678'}]);
 for(const [ac,name,sound] of [
  ['1.49','gi_armor01','it_materialcloth'],['1.5','gi_armor04','it_armorleather'],
  ['3.49','gi_armor04','it_armorleather'],['3.5','gi_armor03','it_armorchain'],
  ['5.49','gi_armor03','it_armorchain'],['5.5','gi_armor02','it_armorplate']]){
  const parts_chest=table(['ACBonus'],[{ACBonus:'8'},{ACBonus:ac}]);
  parts[7]=1;
  assert.equal(groundItemModelPlan(item,{baseitems,parts_chest}).models[0].primary,name);
  assert.equal(itemDropSound(item,{baseitems,parts_chest,inventorysnds}),sound);
 }
 assert.equal(itemDropSound({baseItem:16},{baseitems,inventorysnds}),'');
 baseitems.orderedRows[17]={InvSoundType:'257'};
 assert.equal(itemDropSound({baseItem:17},{baseitems,inventorysnds}),'local_item_01234');
 baseitems.orderedRows[17].InvSoundType='0';
 assert.equal(itemDropSound({baseItem:17},{baseitems,inventorysnds}),'');
 assert.equal(itemDropSound({baseItem:18},{baseitems,inventorysnds}),'');
});

function shortcutRules(){
 const baseitems={orderedRows:[]};
 baseitems.orderedRows[75]={EquipableSlots:'16',WeaponType:'1',WeaponSize:'3',WeaponWield:'0',QBBehaviour:'0'};
 baseitems.orderedRows[76]={...baseitems.orderedRows[75],EquipableSlots:'32'};
 baseitems.orderedRows[77]={EquipableSlots:'0',QBBehaviour:'1'};
 for(const [i,row] of baseitems.orderedRows.entries())if(row)row.InvSoundType=String(i-75);
 const inventorysnds={columns:['InventorySound'],orderedRows:['Main_Hand','Off_Hand','ItemMagic'].map(InventorySound=>({InventorySound}))};
 return {baseitems,inventorysnds,appearance:{orderedRows:[{SIZECATEGORY:'3'}]},iprp_spells:{orderedRows:[{SpellIndex:'0'}]},
  spells:{columns:['SubRadSpell1','SubRadSpell2'],orderedRows:[{SubRadSpell1:'1',SubRadSpell2:'2'},{},{}]}};
}

test('CX inventory shortcuts use the item setter for variants, restrictions and equipment pairs',async t=>{
 const {s,sent,deliver}=harness(),w=s.world,replies=[],dispatch=nativeActions(s,replies,{},true);
 t.after(()=>s.disconnect());
 w.cxInventory=true;
 w.registry.get(PC).appearance={appearance:0};
 s.objectRules.itemShortcutTables=shortcutRules;
 const main=0x80000061,off=main+1,spell=main+2,unknown=main+3,unusable=main+4;
 const add=(id,baseItem,changes={})=>({action:'inventory',channel:'R',operation:'A',id,x:id-main,y:0,
  item:{baseItem,identified:1,canUse:1,field454:1,properties:[],...changes}});
 await deliver({kind:'object-updates',complete:true,records:[
  add(main,75),add(off,76),add(spell,77,{properties:[{type:2},{type:15,subtype:0}]}),
  add(unknown,75,{identified:0}),add(unusable,75,{canUse:0})]});
 const assign=async(itemId,index,accepted=true,sound=true)=>{
  const item=w.registry.get(itemId),before=sent.length;
  await dispatch({kind:'native-quickbar-assign',generation:2,areaId:AREA,actorId:PC,index,...destination(w,index),
   button:{type:1,itemId,intParam:0xff00ff},
   sourceCell:{...item.inventoryLocation,inventoryAdmission:item.inventoryAdmission,stack:1}});
  const reply=replies.shift();
  assert.equal(reply.accepted,accepted,reply.text);
  assert.equal((accepted?reply.result:reply).itemDrop,sound?['main_hand','off_hand','itemmagic'][item.item.baseItem-75]:undefined);
  assert.equal(sent.length,before+Number(accepted));
 };
 await assign(spell,1);
 assert.equal(w.quickbar[1].intParam,1,'first child of the second property');
 for(const [index,first,second] of [[2,main,off],[3,off,main]]){
  await assign(first,index);
  await assign(second,index);
  assert.equal(w.quickbar[index].itemId,main);
  assert.equal(w.quickbar[index].secondaryItemId,off);
  assert.deepEqual(sent.at(-1),[...quickbarAssignmentRequest({index,
   button:{type:1,itemId:main,secondaryItemId:off,intParam:0xff00ff}})]);
 }
 const before=structuredClone(w.quickbar);
 await assign(unknown,1,false);
 await assign(unusable,3,false);
 assert.deepEqual(w.quickbar,before);
 // A delayed catalog read must not turn an old release into a fresh pair.
 s.objectRules.itemShortcutTables=async()=>{
  w.applyQuickbar({entries:[{index:4,button:{type:1,itemId:main,secondaryItemId:0x7f000000,intParam:0xff00ff},items:[]}]});
  return shortcutRules();
 };
 await assign(off,4,false,false);
 assert.equal(w.quickbar[4].itemId,main);
 assert.equal(w.quickbar[4].secondaryItemId,0x7f000000);
});

test('CX inventory shortcuts retire a pending pair when the other hand leaves its slot',async t=>{
 const {s,sent,peer}=harness(),w=s.world,replies=[],dispatch=nativeActions(s,replies,{},true);
 t.after(()=>s.disconnect());
 w.cxInventory=true;
 w.registry.get(PC).appearance={appearance:0};
 const main=0x80000061,off=main+1;
 const equip=(id,slot,baseItem)=>({action:'inventory',channel:'I',operation:'A',id,slot,
  item:{baseItem,identified:1,canUse:1,field454:1,properties:[]}});
 const right=equip(main,16,75),left=equip(off,32,76);
 const receive=(...records)=>w.apply({kind:'object-updates',complete:true,records});
 const replace=()=>receive({...right,operation:'D'},right);
 const first={type:1,itemId:main,secondaryItemId:0x7f000000,intParam:0xff00ff};
 const seed=()=>w.applyQuickbar({entries:[{index:1,button:first,items:[]}]});
 const send=async(target=destination(w,1))=>{
  const hand=w.registry.get(off);
  await dispatch({kind:'native-quickbar-assign',generation:2,areaId:AREA,actorId:PC,index:1,...target,
   button:{type:1,itemId:off,intParam:0xff00ff},
   sourceCell:{...hand.inventoryLocation,inventoryAdmission:hand.inventoryAdmission,stack:1}});
  return replies.shift();
 };
 receive(right,left);
 seed();
 s.objectRules.itemShortcutTables=shortcutRules;
 const displayed=destination(w,1);
 w.applyQuickbar({entries:[{index:1,button:{type:0},items:[]}]});
 assert.equal((await send(displayed)).accepted,false);
 seed();
 replace();
 assert.equal((await send(displayed)).accepted,false);
 assert.equal((await send({})).accepted,false);
 assert.equal(sent.length,0);
 const admission=w.registry.get(main).inventoryAdmission;
 s.objectRules.itemShortcutTables=async()=>{replace();return shortcutRules();};
 assert.equal((await send()).accepted,false);
 assert.notEqual(w.registry.get(main).inventoryAdmission,admission);
 assert.equal(sent.length,0);
 assert.equal(w.quickbar[1].secondaryItemId,first.secondaryItemId);
 s.objectRules.itemShortcutTables=shortcutRules;
 const original=peer.sendGameMessage;
 peer.sendGameMessage=async packet=>{await original(packet);replace();};
 assert.equal((await send()).accepted,false);
 assert.equal(sent.length,1);
 assert.equal(w.quickbar[1].secondaryItemId,first.secondaryItemId);
 // A refresh of the same member is valid, as is a restored shortcut
 // disclosed by its button alone before this owner's equipment arrives.
 peer.sendGameMessage=original;
 s.objectRules.itemShortcutTables=async()=>{receive(right);return shortcutRules();};
 assert.equal((await send()).accepted,true);
 assert.equal(w.quickbar[1].secondaryItemId,off);
 const restored=main+2;
 w.applyQuickbar({entries:[{index:1,button:{...first,itemId:restored},items:[{id:restored,item:right.item}]}]});
 s.objectRules.itemShortcutTables=shortcutRules;
 assert.equal((await send()).accepted,true);
 assert.equal(w.quickbar[1].itemId,restored);
 assert.equal(w.quickbar[1].secondaryItemId,off);
 // A matching server publication settles the pair. Never overwrite a
 // different binding that arrived while the packet was being sent.
 for(const accepted of [true,false]){
  seed();
  const button=accepted?{...first,secondaryItemId:off}:{type:4,intParam:12};
  peer.sendGameMessage=async packet=>{
   await original(packet);
   w.applyQuickbar({entries:[{index:1,button,items:[]}]});
  };
  const reply=await send();
  assert.equal(reply.accepted,accepted);
  assert.equal(accepted?reply.result.itemDrop:reply.itemDrop,accepted?'off_hand':undefined);
  for(const key in button)assert.equal(w.quickbar[1][key],button[key]);
 }
});

test('CX inventory shortcuts follow the original item and current owned bag through native dispatch',async t=>{
 const {s,sent,deliver,peer}=harness(),bag=0x80000121,itemId=0x80000122,partner=0x80000123;
 t.after(()=>s.disconnect());
 const w=s.world,replies=[],dispatch=nativeActions(s,replies,{},true);
 w.cxInventory=true;
 const update=(...records)=>deliver({kind:'object-updates',complete:true,records});
 s.objectRules.itemShortcutTables=shortcutRules;
 const add={action:'inventory',channel:'R',operation:'A',id:itemId,x:1,y:3,item:{baseItem:75,field454:2,identified:1,canUse:1}};
 const remove={...add,operation:'D'};
 const btn={type:1,itemId,intParam:0xff00ff};
 const msg={kind:'native-quickbar-assign',connection:1,generation:2,areaId:AREA,actorId:PC,button:btn,index:1};
 const cell=()=>{
  const o=w.registry.get(itemId),where=o.inventoryLocation;
  return {...where,inventoryAdmission:o.inventoryAdmission,stack:2,
   ...(where.channel==='C'?{receipt:w.inventories.get('C').receipt}:{})};
 };
 const send=async(sourceCell,accepted,index=1)=>{
  const count=sent.length;
  await dispatch({...msg,index,sourceCell,...destination(w,index)});
  const result=replies.shift();
  assert.equal(result.accepted,accepted,result.text??'unexpected assignment');
  if(accepted)assert.deepEqual(sent.slice(count),[[...quickbarAssignmentRequest({index,button:btn})]]);
  else assert.equal(sent.length,count);
 };
 await update(add);
 const held=cell();
 await update(remove,add);
 assert.notEqual(held.inventoryAdmission,cell().inventoryAdmission);
 await send(held,false);
 await send({...cell(),stack:1},false);
 await send({...cell(),inventoryAdmission:undefined},false);
 await send(cell(),true);
 // The existing shortcut cannot make a new inventory drag eligible.
 await update(remove,{...add,channel:'I',slot:16});
 await send(held,false);
 await send(cell(),true,25);
 const open=()=>deliver({kind:'container-status',primary:1,targetId:bag});
 const contained={...add,channel:'C'};
 await open();
 await update({...remove,channel:'I',slot:16},contained);
 await send(cell(),false);
 const parent={action:'inventory',channel:'R',operation:'A',id:bag,x:0,y:0,item:{baseItem:24}};
 const erase={...parent,operation:'D'};
 s.objectRules.quickbarItemInfo=id=>({container:Number(id===parent.item.baseItem)});
 await update(parent);
 const first=cell();
 await send(first,true,4);
 await open();
 await update(contained);
 const current=cell();
 assert.notEqual(first.receipt,current.receipt);
 await send({...current,receipt:first.receipt},false);
 await send(current,true,4);
 // Keep the child and its opening unchanged while the bag ID is recycled.
 await update(erase,parent);
 assert.deepEqual(cell(),current);
 await send(current,false);
 await open();
 await update(contained);
 await send(cell(),true,4);
 await update(erase,{...parent,item:{baseItem:75}});
 await open();
 await update(contained);
 await send(cell(),false);
 await update(erase,parent);
 await open();
 await update(contained);
 const oldBar=structuredClone(w.quickbar);
 const sendGameMessage=peer.sendGameMessage;
 peer.sendGameMessage=async()=>{await update(erase,parent);};
 await dispatch({...msg,index:7,sourceCell:cell(),...destination(w,7)});
 assert.equal(replies.shift().accepted,false);
 assert.deepEqual(w.quickbar,oldBar);
 peer.sendGameMessage=sendGameMessage;
 await update({...remove,channel:'C'},add);
 w.registry.addObjectAtPos(partner,{id:partner,objectType:5,areaId:AREA});
 const before=structuredClone(w.quickbar[6]);
 peer.sendGameMessage=async()=>{w.localObjectId=partner;};
 await dispatch({...msg,index:6,sourceCell:cell(),...destination(w,6)});
 assert.equal(replies.shift().accepted,false);
 assert.deepEqual(w.quickbar[6],before);
});

test('CX splits require a live owned container and its current opening receipt',async t=>{
 const {s,sent,deliver}=harness(),bag=0x80000121,itemId=0x80000122;
 t.after(()=>s.disconnect());
 s.world.cxInventory=true;
 const update=(...records)=>deliver({kind:'object-updates',complete:true,records});
 const open=()=>deliver({kind:'container-status',primary:1,targetId:bag});
 const add={action:'inventory',channel:'C',operation:'A',id:itemId,x:1,y:3,item:{baseItem:75,field454:2}};
 const request={areaId:AREA,areaGeneration:2,itemId,operation:'split',amount:1};
 const split=sourceCell=>s.itemAction({...request,sourceCell});
 const cell=()=>({channel:'C',ownerId:bag,x:1,y:3,stack:2,receipt:s.world.inventories.get('C').receipt,
  inventoryAdmission:s.world.registry.get(itemId).inventoryAdmission});
 await open();
 await update(add);
 await assert.rejects(split(cell()),/item is unavailable/);
 await update({action:'inventory',channel:'R',operation:'A',id:bag,x:0,y:0,item:{baseItem:24}});
 const first=cell();
 await open();
 await update(add);
 const current=cell();
 assert.notEqual(first.receipt,current.receipt);
 await assert.rejects(split(first),/selection changed/);
 await assert.rejects(split({...current,receipt:first.receipt}),/selection changed/);
 await assert.rejects(split({...current,receipt:undefined}),/selection changed/);
 assert.deepEqual(sent,[]);
 await split(current);
 assert.deepEqual(sent,[[...splitItemRequest(request)]]);
});

test('independent Godot stack splits keep the existing inventory request',async t=>{
 const {s,sent,deliver}=harness(),itemId=0x80000124;
 t.after(()=>s.disconnect());
 await deliver({kind:'object-updates',complete:true,records:[
  {action:'inventory',channel:'R',operation:'A',id:itemId,x:2,y:0,item:{baseItem:75,field454:2}}]});
 const request={areaId:AREA,areaGeneration:2,itemId,operation:'split',amount:1,
  sourceCell:{channel:'R',ownerId:PC,x:2,y:0,stack:2}};
 await s.itemAction(request);
 assert.deepEqual(sent,[[...splitItemRequest(request)]]);
});

test('CX world drops keep the player, target and source item admissions through dispatch',async t=>{
 const {s,sent,deliver}=harness(),itemId=0x80001022,targetId=0x80001023;
 t.after(()=>s.disconnect());
 const w=s.world,life=w.entityDisclosures,actor=w.registry.get(PC);
 w.cxInventory=true;
 actor.playerState={combat:{field898:50}};
 w.registry.addObjectAtPos(targetId,{id:targetId,objectType:5,areaId:AREA});
 const target=w.registry.get(targetId);
 await deliver({kind:'object-updates',complete:true,records:[
  {action:'inventory',channel:'R',operation:'A',id:itemId,x:1,y:0,item:{baseItem:49,field454:1}}]});
 const scope={areaId:AREA,areaGeneration:2,actorId:PC,itemId};
 const sourceCell={ownerId:PC,channel:'R',x:1,y:0,stack:1,inventoryAdmission:w.registry.get(itemId).inventoryAdmission};
 const ground={actorId:PC,actorLifetime:life.token(actor)};
 const worldDrop={...ground,targetLifetime:life.token(target)};
 const barter=pick=>s.barterInput({...scope,operation:'start',targetId,sourceCell,worldDrop:pick});
 const use=pick=>s.useInventoryItem({...scope,targetId,sourceCell,worldDrop:pick});
 const gold=pick=>s.transferGold({...scope,targetId,amount:2,worldDrop:pick});
 const drop=pick=>s.itemAction({...scope,operation:'drop',position:[1,2,3],sourceCell,worldDrop:pick});
 for(const send of [barter,use,gold])await assert.rejects(send(ground),/world target changed/);
 await assert.rejects(drop({...ground,actorId:targetId}),/world target changed/);
 assert.deepEqual(sent,[]);
 await barter(worldDrop);
 await gold(worldDrop);
 await use(worldDrop);
 await drop(ground);
 assert.equal(sent.length,4);
 life.observeAccepted([{action:'delete',id:targetId}],w.registry);
 for(const send of [barter,use,gold])await assert.rejects(send(worldDrop),/world target changed/);
 assert.equal(life.existingToken(target),null);
 const fresh={...ground,targetLifetime:life.token(target)};
 assert.notEqual(fresh.targetLifetime,worldDrop.targetLifetime);
 for(const send of [barter,use,gold])await assert.rejects(send(worldDrop),/world target changed/);
 life.observeAccepted([{action:'delete',id:PC}],w.registry);
 for(const send of [barter,use,gold])await assert.rejects(send(fresh),/world target changed/);
 await assert.rejects(drop(ground),/world target changed/);
 assert.equal(life.existingToken(actor),null);
 assert.equal(sent.length,4);
});

test('CX trade offers require the admitted backpack stack and preserve CX placement until the server replies',async t=>{
 const {s,sent,deliver}=harness(),itemId=0x80000010,partner=0xfffffffe;
 t.after(()=>s.disconnect());
 const w=s.world;
 w.cxInventory=true;
 w.registry.addObjectAtPos(partner,{id:partner,objectType:5,areaId:AREA});
 w.apply({kind:'barter-start',firstId:PC,secondId:partner});
 const add={action:'inventory',channel:'R',operation:'A',id:itemId,x:2,y:4,item:{baseItem:1,field454:2}};
 const remove={action:'inventory',channel:'R',operation:'D',id:itemId};
 const update=(...records)=>deliver({kind:'object-updates',complete:true,records});
 const raw=new RawCombatEvents(),replies=[],dispatch=nativeActions(s,replies,{},true);
 const cell=()=>{
  const item=w.registry.get(itemId),row=w.entityDisclosures.transportRow(item,raw.object(item));
  assert.equal(row.inventoryLocationStatus,'current');
  return {...row.inventoryLocation,inventoryAdmission:row.inventoryAdmission,stack:row.item.stackSize??row.item.field454??1};
 };
 await update(add);
 const stale=cell();
 await update(remove,add);
 const current=cell();
 assert.notEqual(stale.inventoryAdmission,current.inventoryAdmission);
 const request={kind:'native-barter',operation:'add',generation:2,areaId:AREA,actorId:PC,targetId:partner,
  connection:1,serial:w.barter.serial,itemId};
 let requestId=0;
 for(const sourceCell of [undefined,stale,{...current,inventoryAdmission:undefined},{...current,stack:undefined},
                          {...current,stack:1},{...current,ownerId:partner},{...current,y:1}]){
  await dispatch({...request,requestId:++requestId,sourceCell,x:0,y:8});
  const reply=replies.shift();
  assert.equal(reply.accepted,false);
  assert.equal(reply.requestId,requestId);
 }
 assert.equal(sent.length,0);
 for(const [x,y] of [[0,8],[255,255]]){
  await dispatch({...request,requestId:++requestId,sourceCell:current,x,y});
  assert.equal(replies.shift().accepted,true);
  assert.deepEqual(sent.at(-1),[...barterRequest({operation:'add',targetId:partner,itemId,x,y})]);
  assert.deepEqual(cell(),current);
 }
 assert.equal(sent.length,2);
});

test('CX trade return follows the held offer through native dispatch without predicting the backpack',async t=>{
 const {s,sent,deliver}=harness(),itemId=0x80000010,partner=0xfffffffe;
 t.after(()=>s.disconnect());
 const w=s.world;
 w.cxInventory=true;
 w.registry.addObjectAtPos(partner,{id:partner,objectType:5,areaId:AREA});
 w.apply({kind:'barter-start',firstId:PC,secondId:partner});
 const add={action:'inventory',channel:'B',operation:'A',id:itemId,x:0,y:8,item:{baseItem:1,field454:1}};
 const remove={action:'inventory',channel:'B',operation:'D',id:itemId};
 const update=(...records)=>deliver({kind:'object-updates',complete:true,records});
 const raw=new RawCombatEvents(),replies=[],dispatch=nativeActions(s,replies,{},true);
 const cell=()=>{
  const item=w.registry.get(itemId),row=w.entityDisclosures.transportRow(item,raw.object(item));
  assert.equal(row.inventoryLocationStatus,'current');
  return {...row.inventoryLocation,inventoryAdmission:row.inventoryAdmission,stack:row.item.stackSize??row.item.field454??1};
 };
 const scope={areaId:AREA,areaGeneration:2,actorId:PC,targetId:partner,itemId,serial:w.barter.serial};
 const reclaim=(sourceCell,x=2,y=4)=>s.barterInput({...scope,operation:'remove',sourceCell,x,y});
 await update(add);
 const old=cell();
 assert.equal(old.channel,'B');
 assert.ok(old.inventoryAdmission>0&&old.addSerial>0);
 await update(remove,add);
 const current=cell();
 assert.notEqual(old.inventoryAdmission,current.inventoryAdmission);
 for(const bad of [undefined,old,{...current,stack:2},{...current,ownerId:partner},{...current,x:1},
                   {...current,addSerial:old.addSerial},{...current,inventoryAdmission:old.inventoryAdmission}]){
  await assert.rejects(reclaim(bad),/offer changed/);
 }
 await assert.rejects(s.barterInput({...scope,operation:'move',sourceCell:old,x:1,y:1}),/offer changed/);
 assert.equal(sent.length,0);
 const request={kind:'native-barter',operation:'remove',generation:2,areaId:AREA,actorId:PC,targetId:partner,
  connection:1,serial:w.barter.serial,itemId,requestId:47};
 const checkReply=accepted=>{
  const reply=replies.shift();
  assert.equal(reply.accepted,accepted);
  assert.equal(reply.operation,'remove');
  assert.equal(reply.nativeBarterSerial,request.serial);
  assert.equal(reply.actorId,PC);
  assert.equal(reply.itemId,itemId);
  assert.equal(reply.requestId,request.requestId);
 };
 await dispatch({...request,sourceCell:old,x:2,y:4});
 checkReply(false);
 assert.equal(sent.length,0);
 for(const [x,y] of [[2,4],[2,10],[255,255]]){
  await dispatch({...request,sourceCell:current,x,y});
  checkReply(true);
  assert.deepEqual(sent.at(-1),[...barterRequest({operation:'remove',targetId:partner,itemId,x,y})]);
  assert.deepEqual(cell(),current);
 }
 w.apply({kind:'barter-lock',initiator:true,value:true});
 await assert.rejects(reclaim(current),/locked/);
 w.apply({kind:'barter-close',completed:false});
 await assert.rejects(reclaim(current),/stale/);
 assert.equal(sent.length,3);
});

test('a withdrawn drag cannot act on the same item re-admitted in the same cell',async t=>{
 const {s,sent,deliver}=harness(),itemId=0x80000102,partner=0x80000103;
 t.after(()=>s.disconnect());
 s.world.cxInventory=true;
 const scope={areaId:AREA,areaGeneration:2,actorId:PC,itemId};
 const add={action:'inventory',channel:'R',operation:'A',id:itemId,x:0,y:1,item:{baseItem:1,field454:2}};
 const remove={action:'inventory',channel:'R',operation:'D',id:itemId};
 const update=(...records)=>deliver({kind:'object-updates',complete:true,records});
 const raw=new RawCombatEvents(),item=()=>s.world.registry.get(itemId);
 const cell=()=>{
  const row=s.world.entityDisclosures.transportRow(item(),raw.object(item()));
  return {channel:'R',ownerId:PC,x:0,y:1,stack:2,inventoryAdmission:row.inventoryAdmission};
 };
 const position=[1,2,3],drop=sourceCell=>s.itemAction({...scope,operation:'drop',position,sourceCell});
 await update(add);
 const held=cell();
 assert.ok(Number.isSafeInteger(held.inventoryAdmission)&&held.inventoryAdmission>0);
 await update(add);
 assert.deepEqual(cell(),held,'an Add refresh is the same admission');
 await update(remove);
 await assert.rejects(drop(held),/selection changed/);
 await update(add);
 assert.notEqual(cell().inventoryAdmission,held.inventoryAdmission);
 const previous=cell();
 await update(remove,add);
 assert.notEqual(cell().inventoryAdmission,previous.inventoryAdmission,'D/A in one transaction');
 await assert.rejects(drop(previous),/selection changed/);
 await assert.rejects(s.itemAction({...scope,operation:'move',destinationId:PC,sourceCell:previous,x:1,y:1}),/selection changed/);
 await assert.rejects(s.useInventoryItem({...scope,sourceCell:previous}),/selection changed/);
 s.world.registry.addObjectAtPos(partner,{id:partner,objectType:5,areaId:AREA});
 s.world.apply({kind:'store-open',panel:0,identifyPrice:100});
 await assert.rejects(s.storeInput({...scope,operation:'sell',storeGeneration:s.world.store.generation,sourceCell:previous}),/selection changed/);
 const identify={...scope,operation:'identify',storeGeneration:s.world.store.generation,identifyPrice:100};
 await assert.rejects(s.storeInput({...identify,sourceCell:previous}),/selection changed/);
 await assert.rejects(s.storeInput({...identify,sourceCell:cell(),identifyPrice:50}),/quote changed/);
 await assert.rejects(s.storeInput(identify),/selection changed/);
 await assert.rejects(s.storeInput({...identify,sourceCell:{...cell(),inventoryAdmission:undefined}}),/selection changed/);
 await assert.rejects(s.barterInput({...scope,operation:'start',targetId:partner,sourceCell:previous}),/selection changed/);
 s.world.apply({kind:'barter-start',firstId:PC,secondId:partner});
 await assert.rejects(s.barterInput({...scope,operation:'add',serial:s.world.barter.serial,sourceCell:previous}),/selection changed/);
 const current=cell();
 for(const changes of [{ownerId:partner},{stack:1},{x:1},{inventoryAdmission:0},{inventoryAdmission:null}])
  await assert.rejects(drop({...current,...changes}),/selection changed/);
 await assert.rejects(s.itemAction({...scope,areaGeneration:1,operation:'drop',position,sourceCell:current}),/not ready/);
 assert.deepEqual(sent,[]);
 await drop(current);
 assert.deepEqual(sent,[[...dropItemRequest({itemId,position})]]);
 await update({...add,channel:'I',slot:2});
 const worn=item().inventoryAdmission;
 assert.notEqual(worn,current.inventoryAdmission);
 await update({...add,channel:'I',slot:2});
 assert.equal(item().inventoryAdmission,worn);
 await update({...add,channel:'I',slot:16});
 assert.notEqual(item().inventoryAdmission,worn);
});

test('CX alternate inventory cannot cross deletion and re-admission of either owner',async t=>{
 const {s,sent}=harness(),w=s.world,NPC=0x80000020,item=0x80000021,armor=item+1,primary=item+2;
 t.after(()=>s.disconnect());
 w.cxInventory=true;
 w.registry.addObjectAtPos(NPC,{id:NPC,objectType:5,areaId:AREA,replicated:{}});
 const status=()=>w.apply({kind:'inventory-window-status',ownerId:NPC,open:true});
 const request=()=>{
  const {ownerId,serial,receiptSerial}=w.inventoryWindows.alternate;
  return {areaId:AREA,areaGeneration:2,inventoryRole:'alternate',ownerId,windowSerial:serial,inventoryReceipt:receiptSerial};
 };
 const bag={action:'inventory',operation:'A',channel:'r',id:item,x:0,y:0,item:{baseItem:1}};
 const worn={action:'inventory',operation:'A',channel:'i',id:armor,slot:2,item:{baseItem:16}};
 const remove=id=>({action:'delete',id,objectType:5,remove:1});
 const restore=id=>({action:'create',id,objectType:5,state:{position:[2,3,4]}});
 status();
 w.applyObjectUpdates([{...bag,channel:'R',id:primary},bag,worn]);
 const first=request(),previous=w.registry.get(item).inventoryAdmission;
 const playerAdmission=w.registry.get(primary).inventoryAdmission;
 // A rejected transaction cannot revoke the server window.
 assert.throws(()=>w.applyObjectUpdates([remove(NPC),{...bag,id:PC}]),/Conflicting replicated object type/);
 assert.deepEqual(request(),first);
 assert.equal(w.registry.get(item).inventoryLocationStatus,'current');
 w.applyObjectUpdates([remove(NPC),restore(NPC)]);
 assert.equal(w.inventoryWindows.alternate.open,false);
 await assert.rejects(s.inventoryPanel({...first,panel:1}),/retired/);
 for(const id of [item,armor])assert.equal(w.registry.get(id).inventoryLocationStatus,'last-disclosed');
 assert.equal(w.registry.get(primary).inventoryAdmission,playerAdmission);
 assert.deepEqual(w.inventories.get('R').entries,[{id:primary,x:0,y:0}]);
 status();
 const second=request();
 assert.notEqual(first.windowSerial,second.windowSerial);
 assert.deepEqual(w.inventories.get('r').entries,[]);
 assert.deepEqual(w.inventories.get('i').entries,[]);
 w.applyObjectUpdates([bag,worn]);
 assert.notEqual(w.registry.get(item).inventoryAdmission,previous);
 status();
 const duplicate=request();
 assert.equal(duplicate.windowSerial,second.windowSerial);
 assert.notEqual(duplicate.inventoryReceipt,second.inventoryReceipt);
 await assert.rejects(s.inventoryPanel({...second,panel:1}),/retired/);
 assert.deepEqual(w.inventories.get('r').entries,[{id:item,x:0,y:0}]);
 w.applyObjectUpdates([remove(PC),restore(PC)]);
 assert.equal(w.inventoryWindows.alternate.open,false);
 await assert.rejects(s.inventoryPanel({...duplicate,panel:1}),/retired/);
 assert.deepEqual(sent,[]);
});

test('CX alternate inventory retires across control changes and same-area reentry',async t=>{
 const {s}=harness(),w=s.world,owner=0x80000030,item=owner+1,other=owner+2;
 t.after(()=>s.disconnect());
 w.cxInventory=true;
 for(const id of [owner,other])w.registry.addObjectAtPos(id,{id,objectType:5,areaId:AREA,replicated:{}});
 const open=()=>w.apply({kind:'inventory-window-status',ownerId:owner,open:true});
 const control=objectId=>w.apply({kind:'object-control',major:5,minor:2,playerId:1,objectId});
 const area={id:AREA,mapPins:[],sounds:[],placeableLights:[],staticPlaceables:[],time:{}};
 const enter=area=>w.apply({kind:'client-area',area,position:[1,2,3],facing:0});
 const add={action:'inventory',channel:'r',operation:'A',id:item,x:0,y:0,item:{baseItem:1}};
 // Pre-opening rows are valid disclosures even before 13/1 binds them.
 w.applyObjectUpdates([add]);
 open();
 const first=w.inventoryWindows.alternate;
 assert.equal(w.registry.get(item).inventoryLocation.ownerId,owner);
 control(PC);
 assert.equal(w.inventoryWindows.alternate,first);
 control(other);
 control(PC);
 assert.equal(w.inventoryWindows.alternate.open,false);
 assert.equal(w.registry.get(item).inventoryLocationStatus,'last-disclosed');
 open();
 assert.deepEqual(w.inventories.get('r').entries,[]);
 w.applyObjectUpdates([add]);
 const second=w.inventoryWindows.alternate;
 assert.throws(()=>enter({...area,id:owner}),/Conflicting server object types/);
 assert.equal(w.inventoryWindows.alternate,second);
 assert.equal(w.registry.get(item).inventoryLocationStatus,'current');
 enter(area);
 assert.equal(w.inventoryWindows.alternate.open,false);
 assert.equal(w.registry.get(item).inventoryLocationStatus,'last-disclosed');
 open();
 assert.notEqual(w.inventoryWindows.alternate.serial,second.serial);
 assert.deepEqual(w.inventories.get('r').entries,[]);
});

test('CX alternate panel keeps lowercase receipts only under the active server window',async t=>{
 const {s,sent,deliver}=harness(),owner=0x80000119,other=owner+1,item=owner+2,armor=owner+3;
 t.after(()=>s.disconnect());
 for(const id of [owner,other])s.world.registry.addObjectAtPos(id,{id,objectType:5,areaId:AREA});
 const status=(ownerId,open=true)=>deliver({kind:'inventory-window-status',ownerId,open});
 const request=()=>{
  const current=s.world.inventoryWindows.alternate;
  return {areaId:AREA,areaGeneration:2,ownerId:current.ownerId,inventoryRole:'alternate',
   windowSerial:current.serial,inventoryReceipt:current.receiptSerial,retainBackpackRows:true,panel:0};
 };
 const add={action:'inventory',channel:'r',operation:'A',id:item,x:1,y:0,item:{baseItem:2}};
 const gear={action:'inventory',channel:'i',operation:'A',id:armor,slot:2,item:{baseItem:3}};
 const update=(...records)=>deliver({kind:'object-updates',complete:true,records});
 await status(owner);
 const open=request();
 await assert.rejects(s.inventoryPanel(open),/primary inventory/);
 s.world.cxInventory=true;
 await assert.rejects(s.inventoryPanel({...open,ownerId:other}),/retired/);
 await assert.rejects(s.inventoryPanel({...open,inventoryRole:'primary'}),/owner/);
 await assert.rejects(s.inventoryPanel({...open,backpackSearchRestorePage:0}),/primary inventory/);
 await s.inventoryPanel(open);
 await update(add,gear);
 const first=s.world.registry.get(item).inventoryAdmission;
 assert.ok(first>0);
 await s.inventoryPanel({...open,panel:1});
 await update({...add,id:item+2,y:6});
 await s.inventoryPanel(open);
 await update(add,gear);
 assert.deepEqual(s.world.inventories.get('r').entries,[{id:item+2,x:1,y:6},{id:item,x:1,y:0}]);
 assert.equal(s.world.registry.get(item).inventoryAdmission,first);
 assert.equal(s.world.registry.get(item).inventoryLocation.addSerial,3);
 assert.equal(s.world.registry.get(armor).inventoryLocation.addSerial,2);
 assert.equal(s.world.inventories.has('R'),false);
 await status(owner);
 await assert.rejects(s.inventoryPanel(open),/retired/);
 const renewed=request();
 await status(other);
 await assert.rejects(s.inventoryPanel(renewed),/retired/);
 await update(add);
 assert.notEqual(s.world.registry.get(item).inventoryAdmission,first);
 const replacement=request();
 await status(other,false);
 await assert.rejects(s.inventoryPanel(replacement),/retired/);
 assert.deepEqual(sent,[0,1,0].map(panel=>[...inventoryPanelRequest({panel,self:false})]));
});

test('CX drops preserve equipment masks, merge order and admissions on both sides of a bag transfer',async t=>{
 const {s,sent,deliver}=harness(),itemId=0x80000041,targetItemId=itemId+1,bag=itemId+2,chest=itemId+3;
 t.after(()=>s.disconnect());
 s.world.cxInventory=true;
 s.objectRules.quickbarItemInfo=id=>({container:Number(id===62)});
 const scope={areaId:AREA,areaGeneration:2,actorId:PC};
 const update=(...records)=>deliver({kind:'object-updates',complete:true,records});
 const add=(id,x,channel='R')=>({action:'inventory',operation:'A',id,x,y:1,channel,item:{baseItem:id===bag?62:1}});
 const cell=id=>{
  const row=s.world.registry.get(id),{channel,ownerId,x,y}=row.inventoryLocation;
  return {channel,ownerId,x,y,stack:1,inventoryAdmission:row.inventoryAdmission,
   ...(channel==='C'?{receipt:s.world.inventories.get('C').receipt}:{})};
 };
 await update(add(itemId,0),add(targetItemId,1),add(bag,2));
 const sourceCell=cell(itemId),slot=0x10;
 await s.itemAction({...scope,operation:'equip',itemId,slot,sourceCell});
 await s.itemAction({...scope,operation:'merge',itemId,targetItemId,sourceCell,targetCell:cell(targetItemId)});
 assert.deepEqual(sent,[[...equipItemRequest({itemId,destinationId:PC,slot})],[...mergeItemRequest({itemId,targetItemId})]]);
 await deliver({kind:'container-status',primary:1,targetId:chest});
 await update({action:'inventory',operation:'D',channel:'R',id:itemId},
  {action:'inventory',operation:'P',channel:'C',pageCount:3},add(itemId,0,'C'));
 const move={...scope,operation:'move',itemId,sourceCell:cell(itemId),destinationId:bag,destinationCell:cell(bag)};
 await s.itemAction(move);
 assert.deepEqual(sent[2],[...moveItemRequest({itemId,destinationId:bag})]);
 await update({action:'inventory',operation:'D',channel:'R',id:bag},add(bag,2));
 await assert.rejects(s.itemAction(move),/selection changed/);
 const fresh={...move,destinationCell:cell(bag)};
 await deliver({kind:'container-status',primary:1,targetId:chest});
 await update({action:'inventory',operation:'P',channel:'C',pageCount:3},add(itemId,0,'C'));
 await assert.rejects(s.itemAction(fresh),/selection changed|container changed/);
 assert.equal(sent.length,3);
});

test('CX loot keeps disclosed pages only for the current opening and replaces the page on P',async t=>{
 const {s,peer,sent,deliver}=harness(),targetId=0x80000024,a=0x80000123,b=a+1,c=a+2;
 t.after(()=>s.disconnect());
 s.world.cxInventory=true;
 const scope={areaId:AREA,areaGeneration:2,actorId:PC,targetId};
 const status=()=>deliver({kind:'container-status',primary:1,targetId});
 const update=(...records)=>deliver({kind:'object-updates',complete:true,records});
 const view=()=>s.world.inventories.get('C'),where=id=>s.world.registry.get(id).inventoryLocation;
 const row=(operation,data)=>({action:'inventory',channel:'C',operation,...data});
 const count=row('P',{pageCount:3}),add=(id,y)=>row('A',{id,x:1,y,item:{baseItem:1}});
 await status();
 const containerReceipt=view().receipt;
 const step=operation=>s.containerInput({...scope,operation,containerReceipt});
 const take=()=>s.itemAction({...scope,itemId:a,operation:'move',containerReceipt,destinationId:0x7f000000,
  sourceCell:{channel:'C',ownerId:targetId,x:1,y:2,receipt:containerReceipt}});
 assert.equal(view().panel,0);
 await update(count,add(a,2));
 await step('previous');
 assert.equal(view().panel,2);
 assert.equal(view().pageSerial,1,'a request is not a reply');
 assert.equal(view().arrivalPanel,0,'the reply belongs to the panel before the turn');
 await update(count,add(b,10),add(c,11));
 assert.equal(view().pageSerial,2);
 assert.equal(view().arrivalPanel,2);
 assert.deepEqual(view().entries.map(e=>e.id),[a,b,c]);
 await take();
 assert.deepEqual(sent,[[112,25,3],[...moveItemRequest({itemId:a})]],'off-page take needs no page command');
 await update(row('D',{id:c}),row('M',{id:b,x:3,y:11}));
 assert.equal(where(c),null);
 assert.deepEqual(where(b),{channel:'C',ownerId:targetId,x:3,y:11,addSerial:2});
 const send=peer.sendGameMessage;
 peer.sendGameMessage=async packet=>{
  await send(packet);
  assert.equal(view().panel,0,'wrap applied before a reply received inside send');
  await update(count);
 };
 await step('next');
 peer.sendGameMessage=send;
 assert.deepEqual(view().entries,[{id:b,x:3,y:11}],'P-only revokes page zero');
 assert.equal(where(a),null);
 await assert.rejects(take(),/selection changed/);
 await update(add(a,2));
 await update(count,add(c,0));
 assert.equal(where(a),null,'page replacement revoked an omitted item');
 await update(row('P',{pageCount:1}),add(a,2));
 assert.equal(where(b),null,'retired page no longer belongs to this opening');
 await step('close');
 assert.equal(where(a),null);
 await update(count,add(a,2));
 assert.deepEqual(view().entries,[],'late rows after close cannot disclose an item');
 await status();
 await update(count,add(a,2));
 assert.equal(view().panel,0);
 assert.notEqual(view().receipt,containerReceipt);
 await assert.rejects(take(),/selection changed/);
 await assert.rejects(step('previous'),/Loot container changed/);
 assert.equal(sent.length,4);
});

test('ordinary container paging still clears its one grid on request',async t=>{
 const {s}=harness(),targetId=0x80000024,id=0x80000124;
 t.after(()=>s.disconnect());
 s.world.apply({kind:'container-status',primary:1,targetId});
 s.world.applyObjectUpdates([{action:'inventory',channel:'C',operation:'A',id,x:1,y:2,item:{baseItem:1}}]);
 assert.equal(Object.hasOwn(s.world.registry.get(id),'inventoryAdmission'),false);
 await s.containerInput({actorId:PC,areaId:AREA,areaGeneration:2,targetId,operation:'next'});
 assert.deepEqual(s.world.inventories.get('C'),{ownerId:targetId,pageCount:1,receipt:1,entries:[]});
 assert.deepEqual(s.world.registry.get(id).inventoryLocation,{channel:'C',ownerId:targetId,x:1,y:2});
});
