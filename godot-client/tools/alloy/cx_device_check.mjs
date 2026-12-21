import test from 'node:test';
import assert from 'node:assert/strict';
import {EventEmitter} from 'node:events';
import {NetworkGameSession} from '../../../electron/network_game_session.mjs';
import {writeGff,gffRecord} from '../../../src/gff_writer.js';
import {NativeMessageWriter} from '../../../src/native_message.js';
import {deviceEchoResponse} from '../../../src/network_runtime_messages.js';

const confirmation=Uint8Array.of(80,2,5);
const frame=(minor,...payload)=>Uint8Array.of(80,54,minor,...payload);
function wire(major,minor,write){
 const writer=new NativeMessageWriter(1);
 writer.create(32,0xffffffff,1);write(writer);
 writer.setPrefix(Uint8Array.of(80,major,minor));
 return Uint8Array.from(writer.getWriteMessage().data);
}
function fixture(){
 const peer=new EventEmitter(),sent=[],events=[],diagnostics=[];
 peer.sendGameMessage=async packet=>sent.push(Uint8Array.from(packet));
 peer.disconnect=async()=>{};
 const session=new NetworkGameSession({peer,identity:{dispose(){}},build:{build:{},dispose(){}},
  resources:{},onDiagnostic:value=>diagnostics.push(value)});
 session.on('message',event=>events.push(event.message));
 const receive=async(...packets)=>{
  for(const packet of packets)peer.emit('message',packet);
  await session.delivery;
 };
 const submit=async()=>{
  session.resolver={};session.resourceResult={ready:true};
  await session.selectCharacter(writeGff('BIC ',gffRecord({})));
  sent.length=0;
 };
 return {session,receive,submit,sent,events,diagnostics};
}

test('CX receives opaque device frames in order only between real confirmation and withdrawal',async()=>{
 const {session,submit,receive,events,diagnostics,sent}=fixture();
 const packets=[Buffer.from([9,80,54,68,49,50,51,9]).subarray(1,7),frame(66,0,255,44),frame(71,240,159,141,142,0),frame(68)];
 const accepted=[];
 session.nativeCxDevice=bytes=>{accepted.push([...bytes]);return true;};
 await receive(confirmation,packets[0]); // A server confirmation without a submission cannot admit a character.
 await submit();
 await receive(packets[1],confirmation,...packets,wire(2,18,w=>w.writeDword(1)),packets[2]);
 assert.deepEqual(accepted,packets.map(p=>[...p]));
 assert.equal(session.characterConfirmed,false);
 assert.deepEqual(events.map(m=>m.kind),['character-confirmed','unsupported','unsupported','character-confirmed','character-rejected','unsupported']);
 assert.deepEqual(events.filter(m=>m.kind==='unsupported'),packets.slice(0,3).map(p=>({kind:'unsupported',major:54,minor:p[2],length:p.length})));
 const unsupported=p=>({code:'network.game-message-unhandled',reason:'Native game-message handler is unavailable',major:54,minor:p[2],length:p.length});
 assert.deepEqual(diagnostics,[unsupported(packets[0]),unsupported(packets[1]),
  {code:'network.character-rejected',reason:'The server rejected the selected character',strRef:1},unsupported(packets[2])]);
 assert.deepEqual(sent,[]);
 await session.disconnect();
 assert.equal(session.nativeCxDevice,null);
});

test('Unconfigured and unclaimed frames keep native decoding, device echo and transfer guards',async()=>{
 const {session,submit,receive,events,sent}=fixture();
 await submit();
 await receive(confirmation,frame(68,1));
 const seen=[];
 session.nativeCxDevice=bytes=>{seen.push(bytes[2]);return bytes[2]===71?1:false;};
 const echo=Uint8Array.of(80,54,71,0,255);
 await receive(frame(66,2),frame(71,3),frame(72),Uint8Array.of(112,54,71),[80,54,68],
  wire(54,2,w=>{w.writeDword(echo.length);w.writeOpaqueBytes(echo);}));
 session.phase='transferring';
 await receive(frame(68,4));
 assert.deepEqual(seen,[66,71]);
 assert.deepEqual(events.filter(m=>m.kind==='unsupported').map(m=>m.minor),[68,66,71,72,68]);
 assert.equal(session.deviceEchoReplies,1);
 assert.deepEqual(sent,[deviceEchoResponse(echo)]);
 await session.disconnect();
});

test('A native receiver exception closes the owner without exposing callback text or later frames',async()=>{
 const {session,submit,receive,events,diagnostics}=fixture();
 await submit();
 let calls=0;
 session.nativeCxDevice=bytes=>{calls++;throw Error('private callback '+bytes.join(','));};
 await receive(confirmation,frame(68,17,17),frame(71));
 assert.equal(calls,1);
 assert.equal(session.closed,true);
 assert.equal(session.clientFailure.cause.reason,'Native CX device delivery failed');
 assert.deepEqual(events.map(m=>m.kind),['character-confirmed']);
 assert.equal(diagnostics.length,1);
 assert.doesNotMatch(JSON.stringify([diagnostics,events,session.state()]),/private callback|80,54,68/);
});
