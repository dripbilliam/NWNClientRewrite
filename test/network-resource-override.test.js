import assert from 'node:assert/strict';
import test from 'node:test';
import {NativeMessageWriter} from '../src/native_message.js';
import {decodeServerGameMessage} from '../src/network_game_messages.js';

function packet(action,type,source,replacement='',extra=false){
 const writer=new NativeMessageWriter(1);
 writer.create(40,0xffffffff,1);
 writer.writeType(4);
 writer.raw(action.charCodeAt(0),1);
 writer.writeType(6);
 writer.raw(type,2);
 const writeRef=name=>writer.writeCResRef(Buffer.from(name.padEnd(16,'\0'),'latin1'));
 writeRef(source);
 if(action==='S')writeRef(replacement);
 if(extra)writer.writeByte(0x55);
 writer.setPrefix(Uint8Array.of(80,0x34,1));
 return Uint8Array.from(writer.getWriteMessage().data);
}

test('native resource override sets and clears one type using case-insensitive names',()=>{
 const set=packet('S',0x7d1,'TWC03_Floor01','Demo_Slate');
 assert.equal(set.length,43);
 assert.deepEqual(decodeServerGameMessage(set),{
  kind:'resource-override',major:52,minor:1,operation:'set',resourceType:0x7d1,
  source:'twc03_floor01',replacement:'demo_slate'
 });
 const clear=packet('C',0xfffe,'TWC03_Floor01');
 assert.deepEqual(decodeServerGameMessage(clear),{
  kind:'resource-override',major:52,minor:1,operation:'clear',resourceType:0xfffe,
  source:'twc03_floor01',replacement:null
 });
 assert.deepEqual(decodeServerGameMessage(packet('S',0x7d1,'tile','slate',true)),
  decodeServerGameMessage(packet('S',0x7d1,'tile','slate')));
});

test('native resource override claims only supported actions and complete safe names',()=>{
 const set=packet('S',0x7d1,'tile','slate');
 for(let length=3;length<set.length;length++)assert.throws(()=>decodeServerGameMessage(set.subarray(0,length)));
 for(const name of ['', '../tile', '..\\tile', 'path:tile']){
  assert.throws(()=>decodeServerGameMessage(packet('C',0x7d1,name)),/resource override reference/);
  assert.throws(()=>decodeServerGameMessage(packet('S',0x7d1,'tile',name)),/resource override reference/);
 }
 const unknown=packet('X',0x7d1,'tile');
 assert.deepEqual(decodeServerGameMessage(unknown),{kind:'unsupported',major:52,minor:1,length:unknown.length});
});
