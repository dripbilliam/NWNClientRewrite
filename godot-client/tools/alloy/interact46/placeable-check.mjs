import test from 'node:test';
import assert from 'node:assert/strict';
import {NativeMessageWriter} from '../../../../src/native_message.js';
import {decodeServerGameMessage} from '../../../../src/network_game_messages.js';
import {NetworkWorld} from '../../../../src/network_world.js';
import {placeableUsable} from '../../../../src/placeable_hit_mesh.js';
import {highlightEligible} from '../../../../src/world_highlight.js';

const areaId=0x80000001,id=0x80000002;
function message(minor,write){
 const w=new NativeMessageWriter(1);
 w.create(128,0xffffffff,1);
 w.setPrefix(Uint8Array.of(80,5,minor));
 write(w);
 const packet=decodeServerGameMessage(Uint8Array.from(w.getWriteMessage().data),{serverBuild:{number:8193,revision:37,postfix:17}});
 if(minor===1)assert.equal(packet.complete,true);
 return packet;
}
const admission=bit=>message(8,w=>{w.writeObjectIdClient(id);w.writeBool(bit);});
const common=(bit,type=9)=>message(1,w=>{
 w.writeByte(85);w.writeByte(type);w.writeObjectIdClient(id);
 w.writeDword(bit===undefined?0:0x400000);
 if(bit===undefined)return;
 for(const c of [1,0,0])w.writeFloat(c);
 w.writeInt(0);w.writeBool(bit);w.writeInt(0);w.writeInt(0);w.writeStringBytes(new Uint8Array());
});
const create=bit=>message(1,w=>{
 w.writeByte(65);w.writeByte(9);w.writeObjectIdClient(id);
 w.writeBool(0);w.writeStringBytes(new Uint8Array());
 w.writeByte(0);w.writeBool(0);w.writeWord(57);w.writeWord(0);w.writeBool(0);
 // Plot remains true even when Useable is cleared.
 for(const flag of [1,bit,0,0,0,0,0,0])w.writeBool(flag);
 w.writeInt(0);w.writeInt(0);
});

test('placeable Useable follows the last explicit A, U/common or 5/8 without rewriting decoded records',()=>{
 const world=new NetworkWorld();world.areaId=areaId;
 const initial=create(0),update=common(1);
 world.takeRawWorldObjectChanges();
 const accept=(packet,bit)=>{
  assert.equal(world.apply(packet),true);
  assert.deepEqual([...world.takeRawWorldObjectChanges()],[id]);
  const object=world.registry.get(id);
  assert.equal(object.replicated.fieldFC,1);
  assert.equal(object.replicated.field264,bit);
  assert.equal(object.replicated.nativeHighlightAdmission,Boolean(bit));
  assert.equal(placeableUsable(object),Boolean(bit));
  assert.equal(highlightEligible(object,{areaId}),Boolean(bit));
  return object;
 };
 const owner=accept(initial,0);
 owner.usable=true;
 assert.equal(accept(update,1),owner);
 accept(admission(0),0);
 accept(common(),0);
 assert.equal(owner.replicated.light.field264,1);
 accept(admission(1),1);
 accept(common(0),0);
 accept(common(),0);
 accept(admission(1),1);
 accept(common(),1);
 assert.equal(owner.replicated.light.field264,0);
 assert.equal(initial.records[0].state.field264,0);
 assert.equal(update.records[0].state.light.field264,1);
 assert.equal(Object.hasOwn(update.records[0].state,'field264'),false);
});

test('placeable U/16 changes Locked independently of trap, usability and the door fields',()=>{
 const world=new NetworkWorld();world.areaId=areaId;
 assert.equal(world.apply(create(1)),true);
 const owner=world.registry.get(id);
 // One disclosed brazier under SetLocked(1), then SetLocked(0).
 for(const bit of [1,0]){
  const flags=[0,0,bit,1,1];
  const decoded=message(1,w=>{
   w.writeByte(85);w.writeByte(9);w.writeObjectIdClient(id);w.writeDword(16);
   for(const value of flags)w.writeBool(value);
  });
  assert.deepEqual(decoded.records[0].state.interactionFlags,flags);
  assert.equal(world.apply(decoded),true);
  assert.equal(world.apply(common()),true);
  assert.equal(world.registry.get(id),owner);
  assert.equal(owner.replicated.field378,bit);
  assert.equal(owner.replicated.field264,1);
  assert.equal(owner.replicated.trapPresentation,null);
  assert.equal(Object.hasOwn(owner.replicated,'field424'),false);
 }
});

test('admission does not create, re-admit or change the type of a client proxy',()=>{
 const world=new NetworkWorld();world.areaId=areaId;
 assert.equal(world.apply(admission(1)),false);
 assert.equal(world.apply(create(0)),true);
 const owner=world.registry.get(id);
 assert.equal(world.apply(message(1,w=>{w.writeByte(68);w.writeByte(9);w.writeObjectIdClient(id);w.writeBool(0);})),true);
 world.apply(admission(1));
 assert.equal(world.registry.get(id),owner);
 assert.equal(owner.replicationRemoved,true);
 assert.equal(highlightEligible(owner,{areaId}),false);
 assert.equal(world.apply(create(0)),true);
 assert.equal(owner.replicated.field264,0);
 assert.equal(owner.replicated.nativeHighlightAdmission,false);
 assert.equal(world.apply(admission(1)),true);
 assert.equal(highlightEligible({...owner,staticState:{}},{areaId}),false);
 const other=new NetworkWorld();other.areaId=areaId;
 assert.equal(other.apply(common(1,10)),true);
 assert.equal(other.apply(admission(0)),false);
 const door=other.registry.get(id).replicated;
 assert.equal(door.nativeHighlightAdmission,true);
 assert.equal(Object.hasOwn(door,'field264'),false);
});
