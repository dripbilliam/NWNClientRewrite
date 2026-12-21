import test from 'node:test';
import assert from 'node:assert/strict';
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

function fixture(){
 const world=new NetworkWorld(),identities=new RawCombatEvents(),events=new NativeTextEventScope(identities);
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
 return {world,events,add,capture,reference};
}

function damage(){
 // Same CC3 shape as the solo GodotFeedback1 command. The damage source
 // is not required to be a disclosed creature.
 return receive(18,3,w=>{
  w.writeObjectIdClient(0x80000000);w.writeObjectIdClient(pc);
  for(let i=0;i<32;i++){
   w.writeBool(i===8);
   if(i===8)w.writeWord(3,14);
  }
  w.writeBool(false);
 });
}

test('CC3 is scoped to the damaged actor through same-ID withdrawal, redisclosure and replacement',()=>{
 const {world,events,add,capture,reference}=fixture();
 const message=damage(),original=structuredClone(message);
 assert.equal(message.targetId,pc);
 assert.equal(message.damage[8],3);
 assert.deepEqual(capture(message).sources,[null]);
 add(pc);
 const first=capture(message);
 assert.deepEqual(first,{connection,generation,areaId,sources:[reference(pc)]});
 const saved=JSON.stringify(first);
 add(pc);
 assert.deepEqual(capture(message),first);
 world.applyObjectUpdates([{action:'delete',objectType:5,id:pc,remove:1}]);
 assert.deepEqual(capture(message).sources,[null]);
 add(pc);
 const again=capture(message).sources[0];
 assert.deepEqual(again,reference(pc));
 assert.equal(again.nativeLifetime,first.sources[0].nativeLifetime);
 assert.notEqual(again.knownLifetime,first.sources[0].knownLifetime);
 assert.equal(world.registry.delete(pc).status,0);
 add(pc);
 const replacement=capture(message).sources[0];
 assert.deepEqual(replacement,reference(pc));
 assert.notEqual(replacement.nativeLifetime,again.nativeLifetime);
 assert.notEqual(replacement.knownLifetime,again.knownLifetime);
 assert.equal(JSON.stringify(first),saved);
 assert.deepEqual(message,original);
 assert.equal(events.serial,0);
});

test('CC5/6 and CC9 follow the source, CC12 retains both recipients in native notice order',()=>{
 const {events,add,capture,reference}=fixture();
 add(pc);
 const counter=receive(18,12,w=>{
  w.writeObjectIdClient(pc);w.writeObjectIdClient(other);
  w.writeDword(8127);w.writeDword(1502);w.writeBool(false);
 });
 assert.deepEqual(capture(counter).sources,[null,reference(pc)]);
 add(other);
 assert.deepEqual(capture(counter).sources,[reference(other),reference(pc)]);
 const skill=receive(18,9,w=>{
  w.writeObjectIdClient(other);w.writeDword(278);w.writeByte(12,5);w.writeByte(0);
  w.writeByte(10,7);w.writeBool(false);w.writeByte(1);
 });
 assert.deepEqual(capture(skill).sources,[reference(other)]);
 for(const minor of [5,6]){
  const attack=receive(18,minor,w=>{
   w.writeObjectIdClient(other);w.writeObjectIdClient(pc);
   w.writeByte(0);w.writeByte(14,5);w.writeByte(3,4);
   if(minor===6)w.writeWord(867);
   w.writeByte(0,4);
   for(let i=0;i<(minor===5?7:5);i++)w.writeBool(false);
  });
  assert.equal(attack.kind,'attack-feedback');
  assert.deepEqual(capture(attack).sources,[reference(other)]);
 }
 assert.equal(events.serial,0);
});

test('Unavailable disclosure identities never bind, unrelated messages keep their original scopes',()=>{
 const {world,events,add,capture}=fixture();
 add(pc);
 const actor=world.registry.get(pc),message=damage();
 world.areaId=areaId+1;
 assert.deepEqual(capture(message).sources,[null]);
 world.areaId=areaId;
 const disclosures=world.entityDisclosures;
 world.entityDisclosures=null;
 assert.deepEqual(capture(message).sources,[null]);
 world.entityDisclosures=disclosures;
 assert.equal(disclosures.existingToken(actor),null);
 const script={kind:'combat-feedback',type:94,data:{objects:[pc]}};
 for(const row of [script,{...script,type:93},{kind:'whirlwind-feedback',sourceId:pc},
  {kind:'spell-feedback',sourceId:pc},{kind:'initiative-feedback',sourceId:pc},{kind:'server-speech',objectId:pc}]){
  assert.equal(capture(row),null);
 }
 assert.equal(disclosures.existingToken(actor),null);
 assert.equal(events.capture(world,message,generation,connection),null);
 const original=events.capture(world,script,generation,connection);
 assert.equal(original.serial,1);
 assert.deepEqual(original.source,capture(message).sources[0]);
 assert.equal(events.serial,1);
});
