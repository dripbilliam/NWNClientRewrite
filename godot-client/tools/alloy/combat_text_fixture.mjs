// Controlled additions to the client's ordinary registry for packet checks.
import assert from 'node:assert/strict';
import {receivedTextHost} from '../native-script-floating-received-fixture.mjs';
import {NativeMessageWriter} from '../../../src/native_message.js';
import {decodeServerGameMessage} from '../../../src/network_game_messages.js';
import {NetworkWorld} from '../../../src/network_world.js';
import {NativeTextEventScope} from '../native-text-event-scope.cjs';
import {RawCombatEvents} from '../raw-combat-events.cjs';

const build={number:8193,revision:37,postfix:17};
const pc=0xffffffff,other=0x80000005,areaId=0x80000001;
const generation=4,connection=11;

function receive(major,minor,write){
 const w=new NativeMessageWriter(1);
 w.create(64,pc,1);
 w.setPrefix(Uint8Array.of(80,major,minor));
 write(w);
 return decodeServerGameMessage(w.getWriteMessage().data,{clientBuild:build,serverBuild:build});
}

function fixture(identities=new RawCombatEvents()){
 const world=new NetworkWorld(),events=new NativeTextEventScope(identities);
 world.areaId=areaId;
 const add=id=>{
  const packet=receive(5,1,w=>{
   w.writeByte(65);w.writeByte(5);w.writeObjectIdClient(id);
   for(const value of [1,2,0,1,0,0])w.writeFloat(value);
   w.writeWord(0);w.writeInt(0);w.writeInt(0);
  });
  assert.equal(packet.complete,true);
  world.apply(packet);
 };
 const capture=message=>events.floatyTargets(world,message,generation,connection);
 const reference=id=>{
  const actor=world.registry.get(id);
  const row=world.entityDisclosures.transportRow(actor,identities.object(actor));
  return {id,objectType:row.objectType,areaId:row.areaId,nativeLifetime:row.nativeLifetime,knownLifetime:row.clientKnownLifetime};
 };
 return {world,identities,events,add,capture,reference};
}

export {fixture,receive,pc,other,areaId,generation,connection};

// CC6 cases 613 and 625 from native-network-attack-feedback-wire.json,
// plus the original 26c6e573 CC9 and CC12 writer cases. The object data
// is controlled, so only input ownership and recipient order are checked.
export function noticeReceipts(){
 const ingress=receivedTextHost();
 const {world,add,reference}=fixture(ingress.identities);
 const caster=0x8000002a,opponent=0x8000002b;
 const ids=[pc,0xfffffffe,caster,opponent];
 for(const id of ids)add(id);
 const cases=[];
 for(const [hex,recipients] of [
  ['50120612000000fffffffffeffffff800000a01005',[pc]],
  ['50120612000000fffffffffeffffff00eafdb41bc5',[pc]],
  ['501209110000002a00008016010000fd001332',[caster]],
  ['501209110000002a00008016010000fd051333',[caster]],
  ['501209110000002a0000801d01000080001ffe',[caster]],
  ['50120c170000002a0000802b000080770300007903000085',[opponent,caster]],
  ['50120c170000002a0000802b000080770300007903000095',[opponent,caster]]
 ]){
  const decoded=decodeServerGameMessage(Buffer.from(hex,'hex'),{clientBuild:build,serverBuild:build});
  const frames=[];
  ingress.receive({world},connection,generation,decoded,frame=>frames.push(frame));
  assert.equal(frames.length,1);
  const frame=frames[0];
  assert.equal(frame.kind,'ui-protocol');
  assert.deepEqual(frame.message.nativeFloatyTargets.sources,recipients.map(reference));
  cases.push({frame,recipients});
 }
 assert.deepEqual(ingress.report,{});
 const objects=ids.map(id=>{
  const actor=world.registry.get(id);
  return world.entityDisclosures.transportRow(actor,ingress.identities.object(actor));
 });
 return {scope:{connection,generation,areaId},objects,cases};
}

export function whirlwindReceipts(){
 // NWN:EE 26c6e573 writer 0x1404e2680. Original packet, controlled
 // disclosures. No historical lifetimes or live rendering implied.
 const packet=Buffer.from('5022021e0000002a000080032b0000800e00fa00022c0000800b00940306e1c3','hex');
 const message=decodeServerGameMessage(packet);
 assert.equal(message.kind,'whirlwind-attack');
 const {world,identities,add}=fixture(),id=message.sourceId;
 for(const victim of message.records)add(victim.targetId);
 const send=()=>identities.whirlwind(world,generation,connection,message);
 const snapshot=()=>{
  const actor=world.registry.get(id);
  return structuredClone(world.entityDisclosures.transportRow(actor,identities.object(actor)));
 };
 const missing=send();
 assert.deepEqual(missing.events.map(row=>row.action),['whirlwind-reaction','whirlwind-reaction']);
 add(id);
 const current=send(),first=snapshot(),late=send();
 world.applyObjectUpdates([{action:'delete',objectType:5,id,remove:1}]);
 add(id);
 const fresh=send(),second=snapshot();
 assert.equal(current.events[2].sourceKnownLifetime,first.clientKnownLifetime);
 assert.equal(late.events[2].sourceKnownLifetime,first.clientKnownLifetime);
 assert.equal(fresh.events[2].sourceKnownLifetime,second.clientKnownLifetime);
 assert.equal(first.nativeLifetime,second.nativeLifetime);
 assert.notEqual(first.clientKnownLifetime,second.clientKnownLifetime);
 for(const receipt of [current,late,fresh]){
  assert.deepEqual(receipt.events.map(row=>row.action),['whirlwind-reaction','whirlwind-reaction','whirlwind-cue']);
  assert.deepEqual(receipt.events.slice(0,2).map(row=>row.record),message.records);
  assert.equal(receipt.events[2].id,id);
 }
 return {scope:{connection,generation,areaId},first,second,current,late,fresh};
}
