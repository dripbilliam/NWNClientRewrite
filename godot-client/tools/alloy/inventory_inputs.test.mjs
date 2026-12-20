import test from 'node:test';
import assert from 'node:assert/strict';
import {EventEmitter} from 'node:events';
import {NetworkGameSession} from '../../../electron/network_game_session.mjs';
import {inventoryPanelRequest,moveItemRequest} from '../../../src/network_player_requests.js';
import {NativeCommandPump} from '../native-command-pump.mjs';

const AREA=0x80000001,PC=0xffffffff;
function harness(){
 const peer=new EventEmitter(),sent=[];
 peer.sendGameMessage=async packet=>{sent.push([...packet]);};
 peer.disconnect=async()=>{};
 const s=new NetworkGameSession({peer,identity:{dispose(){}},build:{build:{number:8193,revision:37,postfix:17},dispose(){}},resources:{},decodeMessage:m=>m});
 s.world.localObjectId=PC;s.world.areaId=AREA;
 s.world.registry.addObjectAtPos(PC,{id:PC,objectType:5,areaId:AREA,replicated:{}});
 s.phase='playing';s.areaReadySent=true;s.areaGeneration=2;
 const deliver=async message=>{peer.emit('message',message);await s.delivery;};
 return {s,peer,sent,deliver};
}

test('CX owns the away and return requests, including repeated replies to the same cell',async()=>{
 const h=harness(),s=h.s,scope={areaId:AREA,areaGeneration:2};
 s.world.cxInventory=true;
 const id=0x80000033,add={action:'inventory',channel:'R',operation:'A',id,x:4,y:0,item:{baseItem:1}};
 const disclose=()=>h.deliver({kind:'object-updates',complete:true,records:[add]});
 await s.inventoryWindow({...scope,open:true});
 await disclose();
 assert.equal(s.world.registry.get(id).inventoryLocation.addSerial,1);
 const pump=new NativeCommandPump((message,scanSignal)=>s.inventoryPanel({...scope,panel:message.page,retainBackpackRows:true,scanSignal}),error=>{throw error;});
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
 await update(count,add(b,10),add(c,11));
 assert.equal(view().pageSerial,2);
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
 await s.containerInput({actorId:PC,areaId:AREA,areaGeneration:2,targetId,operation:'next'});
 assert.deepEqual(s.world.inventories.get('C'),{ownerId:targetId,pageCount:1,receipt:1,entries:[]});
 assert.deepEqual(s.world.registry.get(id).inventoryLocation,{channel:'C',ownerId:targetId,x:1,y:2});
});
