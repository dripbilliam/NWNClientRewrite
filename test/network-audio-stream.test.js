import test from 'node:test';
import assert from 'node:assert/strict';
import {NativeMessageWriter} from '../src/native_message.js';
import {decodeServerGameMessage} from '../src/network_game_messages.js';

function packet(operation,slot,write){
 const writer=new NativeMessageWriter(1);
 writer.create(64,0xffffffff,1);
 writer.writeDword(slot);
 write(writer);
 writer.setPrefix(Uint8Array.of(80,64,operation));
 return Uint8Array.from(writer.getWriteMessage().data);
}

test('server AudioStream message 64 decodes each stock command and byte gain',()=>{
 const name=new TextEncoder().encode('MUS_THEME_MAIN');
 const commands=[
  [2,w=>{w.writeStringBytes(name);w.writeBool(1);w.writeDword(850);w.writeFloat(-1);w.writeFloat(0.5);},{resref:'mus_theme_main',loop:true,fadeMs:850,offset:-1,gain:63}],
  [3,w=>w.writeDword(125),{fadeMs:125}],
  [4,w=>{w.writeBool(1);w.writeDword(250);},{paused:true,fadeMs:250}],
  [5,w=>{w.writeFloat(1.5);w.writeDword(0);},{gain:127,fadeMs:0}],
  [6,w=>w.writeFloat(25.25),{offset:25.25}]
 ];
 for(const [operation,write,expected] of commands){
  for(const slot of [0,9]){
   const data=packet(operation,slot,write);
   assert.deepEqual(decodeServerGameMessage(data),{kind:'audio-stream',operation,slot,major:64,minor:operation,...expected});
   for(let n=3;n<data.length;n++)assert.throws(()=>decodeServerGameMessage(data.subarray(0,n)));
  }
 }
});

test('audio stream admission rejects invalid slots, resource paths and nonfinite gains',()=>{
 assert.throws(()=>decodeServerGameMessage(packet(3,10,w=>w.writeDword(0))),/slot/);
 assert.throws(()=>decodeServerGameMessage(packet(5,0,w=>{w.writeFloat(NaN);w.writeDword(0);})),/gain/);
 assert.throws(()=>decodeServerGameMessage(packet(2,0,w=>{
  w.writeStringBytes(new TextEncoder().encode('../theme'));w.writeBool(0);w.writeDword(0);w.writeFloat(-1);w.writeFloat(1);
 })),/resref/);
});
