import test from 'node:test';
import {readFileSync} from 'node:fs';
import {NetworkMessageInflater} from '../../../electron/network_message_inflater.mjs';
import {NetworkMessageAssembler,packetizeUncompressedMessage} from '../../../src/network_messages.js';
import assert from 'node:assert/strict';
import {EventEmitter,once} from 'node:events';
import {NativeCommandPump} from '../native-command-pump.mjs';
import {createCxDeviceLink} from './cx_device_link.mjs';
import nui from './nui_receipts.cjs';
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
 const session=new NetworkGameSession({peer,identity:{dispose(){}},build:{build:{number:8193,revision:37,postfix:17},dispose(){}},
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

const moduleInfo=wire(3,1,w=>{
 w.writeStringBytes(Buffer.from('module'));
 w.writeBool(false);w.writeStringBytes(Buffer.from('Module'));
 w.writeByte(2);w.writeCResRef(Buffer.alloc(16));w.writeDword(0);w.writeByte(0);
 for(let i=0;i<4;i++)w.writeBool(false);
});
const enabled={kind:'cx-property',name:'CX_ENABLED',value:1};
const version={kind:'cx-property',name:'cx_version',value:2003004};
const capability={kind:'cx-property',name:'cx_cap_palette',value:1};
const complete={kind:'cx-login-complete'};
const contact={kind:'cx-contact',minor:70,ascii:'test@example.invalid'};
const event={kind:'cx-ui-event',minor:72,ascii:'menu;'};

function linkFixture(timeoutMs,propertySent){
 const f=fixture(),{session}=f,connection=3,privateFrames=[],receipts=[];
 session.peer.host='192.0.2.31';
 session.peer.port=5135;
 const link=createCxDeviceLink({timeoutMs,receipts,propertySent,current:(owner,id)=>owner===session&&id===connection&&!session.closed&&session.phase!=='transferring',
  send:(id,value)=>{assert.equal(id,connection);privateFrames.push(value);}});
 link.attach(session,connection);
 const command=async data=>{
  const message={connection,...data};
  if(!link.admit(session,message))return false;
  await link.dispatch(session,message);
  return true;
 };
 return {...f,connection,link,command,privateFrames,receipts};
}

function checkProperty(packet,{name,value}){
 const bytes=Buffer.from(packet);
 assert.deepEqual([...bytes.subarray(0,3)],[112,54,1]);
 assert.equal(bytes.length,20+name.length);
 assert.equal(bytes.readUInt32LE(3),bytes.length-1);
 assert.equal(bytes.readUInt32LE(7),name.length);
 assert.equal(bytes.toString('ascii',11,11+name.length),name);
 assert.equal(bytes.readInt32LE(11+name.length),1);
 assert.equal(bytes.readInt32LE(15+name.length),value);
 assert.equal(bytes.at(-1)>>>5,3);
}

test('CX announcements precede module-ready, with exact device properties, optional contact and live withdrawal',async()=>{
 const observed=[];
 const {session,submit,receive,link,connection,sent,command,privateFrames,receipts}=
  linkFixture(undefined,(id,login,name,value)=>observed.push({id,login,name,value}));
 await submit();
 assert.equal(await command(enabled),false);
 const opened=once(session,'message');
 const delivery=receive(confirmation,moduleInfo);
 await opened;
 assert.deepEqual(privateFrames,[{kind:'cx-device-open',feedbackMinors:[20,8,9,11,18,37],endpoint:'192.0.2.31:5135'}]);
 assert.equal(session.moduleReadySent,undefined);
 assert.equal(await command({...enabled,connection:4}),false);
 const pending=Promise.withResolvers(),started=Promise.withResolvers();
 const original=session.peer.sendGameMessage;
 session.peer.sendGameMessage=async bytes=>{
  if(bytes[2]===70){started.resolve();await pending.promise;}
  await original(bytes);
 };
 const errors=[];
 const pump=new NativeCommandPump(message=>link.dispatch(session,message),error=>errors.push(error));
 const queue=data=>{
  const message={connection,...data};
  assert.equal(link.admit(session,message),true);
  return pump.push(message);
 };
 queue(enabled);queue(version);queue(capability);queue(contact);
 const completion=queue(complete);
 await started.promise;
 assert.equal(sent.length,3);
 assert.equal(session.moduleReadySent,undefined);
 pending.resolve();
 await completion;await delivery;
 assert.deepEqual(errors,[]);
 assert.equal(sent.length,5);
 [enabled,version,capability].forEach((property,i)=>checkProperty(sent[i],property));
 assert.deepEqual(sent[3],Uint8Array.of(112,54,70,...Buffer.from(contact.ascii)));
 assert.deepEqual([...sent[4]],[112,3,2]);
 assert.deepEqual(receipts,[{connection,result:'sent',stage:'complete'}]);
 assert.equal(session.nativeCxLogin,null);
 await command({...capability,value:0});checkProperty(sent[5],{...capability,value:0});
 await command(event);assert.deepEqual(sent[6],Uint8Array.of(112,54,72,...Buffer.from(event.ascii)));
 assert.deepEqual(observed,[enabled,version,capability,{...capability,value:0}].map(({name,value},i)=>
  ({id:connection,login:i<3,name,value})));
 await receive(confirmation);
 assert.equal(privateFrames.length,1);
 await session.disconnect();
});

test('CX Interact policy reaches the confirmed device unchanged before area admission',async()=>{
 const {session,submit,receive,command,privateFrames}=linkFixture();
 const hold=frame(71,...Buffer.from('interact.doorkey=F9\ninteract.cycle=1'));
 const release=frame(71,...Buffer.from('interact.*='));
 await submit();
 await receive(hold);
 assert.deepEqual(privateFrames,[]);
 const opened=once(session,'message'),delivery=receive(confirmation,hold,release);
 await opened;
 await command(enabled);await command(version);await command(complete);await delivery;
 assert.equal(session.moduleReadySent,undefined);
 assert.equal(privateFrames[0].kind,'cx-device-open');
 assert.deepEqual(privateFrames.slice(1),[hold,release].map(bytes=>({
  kind:'cx-device',data:Buffer.from(bytes).toString('base64')
 })));
 const retired=session.nativeCxDevice;
 await session.disconnect();
 assert.equal(retired(hold),false);
 assert.equal(privateFrames.length,3);
});

test('CX installed NUI login keeps the original capabilities across refreshes',
 {skip:!process.env.NWNANALOG_CHECK_CHILD},async()=>{
 const batches=JSON.parse(readFileSync(process.env.NWNANALOG_CHECK_CHILD+'.login.json','utf8'));
 assert.equal(batches.length,3);
 const {session,submit,receive,command,connection,sent}=linkFixture();
 const report={endpoint:'127.0.0.1:5135',serverNuiTravel:true};
 nui.attach(report,session,connection,null,null,()=>!session.closed);
 try{
  await submit();
  const opened=once(session,'message'),delivery=receive(confirmation);
  await opened;
  for(const [i,properties] of batches.entries()){
   for(const {Key:name,Value:value} of properties){
    const field={kind:'cx-property',name,value};
    const before=sent.length;
    assert.equal(await command(field),true);
    assert.equal(sent.length,before+1);
    checkProperty(sent[before],field);
   }
   if(!i){await command(complete);await delivery;}
   assert.equal(nui.verifyLogin(report.serverNuiProof),true);
  }
  const proof=report.serverNuiProof;
  assert.equal(proof.versionMessage.value,18006);
  assert.equal(nui.verifyLogin({...proof,versionMessage:{...proof.versionMessage,value:18005}}),false);
  for(const name of ['cx_cap_sky','cx_cap_lut']){
   assert.equal(nui.verifyLogin({...proof,announcements:proof.announcements.filter(p=>p.name!==name)}),false);
  }
  assert.equal(proof.announcements.length+1,batches[0].length);
  assert.equal(proof.updatedProperties,batches[1].length+batches[2].length);
  const card=proof.announcements.find(item=>item.name==='cx_cap_card');
  assert.equal(card.value,10);
  assert.equal(nui.verifyLogin({...proof,announcements:[...proof.announcements,card]}),false);
  assert.equal(nui.verifyLogin({...proof,announcements:proof.announcements.filter(item=>item!==card)}),false);
  assert.equal(nui.verifyLogin({...proof,announcements:proof.announcements.map(item=>item===card?{...item,value:9}:item)}),false);
 }finally{await session.disconnect();}
});

test('CX menu policy event survives the native transport unchanged',async()=>{
 const {session,submit,receive,command,sent}=linkFixture();
 await submit();
 const opened=once(session,'message'),delivery=receive(confirmation);
 await opened;
 await command(enabled);await command(version);await command(complete);await delivery;
 const inflater=new NetworkMessageInflater();
 try{
  const receipt=process.env.NWNANALOG_SPELL_PLAYERS;
  const body=receipt?readFileSync(receipt+'.menu-event'):null;
  const maximum='menu;row\t'+'x'.repeat(65536-6);
  if(body)assert.ok(body.equals(Buffer.from(maximum,'ascii')),'Changed native CX menu output');
  for(const ascii of ['menu;row\tid','menu;'+'x'.repeat(65534),body?body.toString('ascii'):maximum]){
   const count=sent.length;
   assert.equal(await command({...event,ascii}),true);
   assert.equal(sent.length,count+1);
   const assembler=new NetworkMessageAssembler();
   for(const fragment of packetizeUncompressedMessage(sent.at(-1)))assembler.push(fragment);
   const received=assembler.drain();
   assert.equal(received.length,1);
   assert.ok(Buffer.from(await inflater.decode(received[0].bytes)).equals(Buffer.from('p6H'+ascii,'ascii')));
  }
  const count=sent.length;
  for(const ascii of ['','menu;\0','menu;\r','menu;\n','menu;é'])
   await assert.rejects(command({...event,ascii}));
  assert.equal(sent.length,count);
 }finally{inflater.close();await session.disconnect();}
});

test('CX sky reports keep their four signed integer fields in order on the admitted connection',async()=>{
 const {session,submit,receive,command,sent}=linkFixture();
 await submit();
 const opened=once(session,'message'),delivery=receive(confirmation);
 await opened;
 const properties=[['cx_sky_state',2],['cx_sky_refused',0],['cx_sky_held',0x7fffffff],['cx_sky_report',7]];
 await assert.rejects(command({...version,name:properties[0][0]}));
 await command(enabled);await command({...version,value:18006});await command(complete);await delivery;
 for(const [name,value] of properties){
  const field={kind:'cx-property',name,value};
  await command(field);
  checkProperty(sent.at(-1),field);
 }
 for(const name of ['cx_sky','cx_sky_report2','cx_sky_state\n','cx_sky_active','cx_sky_report\0'])
  await assert.rejects(command({...version,name}));
 await assert.rejects(command({...version,name:'cx_sky_report',value:-1}));
 await session.disconnect();
 assert.equal(await command({...version,name:'cx_sky_report'}),false);
});

test('Only a confirmed character with an actual peer endpoint opens a CX device',async()=>{
 for(const missing of [{host:''},{port:undefined}]){
  const {session,submit,receive,privateFrames}=linkFixture();
  Object.assign(session.peer,missing);
  await receive(confirmation);
  assert.deepEqual(privateFrames,[]);
  assert.equal(session.closed,false);
  await submit();
  await receive(confirmation);
  assert.deepEqual(privateFrames,[]);
  assert.equal(session.closed,true);
  assert.equal(session.clientFailure.cause.reason,'Missing CX server endpoint');
 }
});

test('CX player input belongs to one admitted area and disclosed actor',async()=>{
 const {session,submit,receive,command,privateFrames}=linkFixture();
 const {useObjectRequest}=await import('../../../src/network_player_requests.js');
 const packet=useObjectRequest({targetId:0x80000008});
 const input=()=>session.peer.emit('playerInput',packet);
 input();
 assert.deepEqual(privateFrames,[]);
 await submit();
 const opened=once(session,'message'),delivery=receive(confirmation);
 await opened;
 await command(enabled);await command(version);await command(complete);await delivery;
 input();
 assert.equal(privateFrames.length,1);
 const actor={id:0xffffffff,areaId:0x80000001,objectType:5};
 const world=session.world;
 world.areaId=actor.areaId;
 world.localObjectId=actor.id;
 world.registry.addObjectAtPos(actor.id,actor);
 const lifetime=world.entityDisclosures.token(actor);
 assert.ok(Number.isSafeInteger(lifetime)&&lifetime>0);
 session.phase='playing';session.areaReadySent=true;session.areaGeneration=2;
 input();
 assert.deepEqual(privateFrames[1],{kind:'cx-player-input',generation:2,areaId:actor.areaId,
  actorId:actor.id,lifetime,data:Buffer.from(packet).toString('base64')});
 actor.replicationRemoved=true;
 input();
 actor.replicationRemoved=false;
 session.areaReadySent=false;
 input();
 session.areaReadySent=true;
 session.phase='transferring';
 input();
 assert.equal(privateFrames.length,2);
 await session.disconnect();
 input();
 assert.equal(privateFrames.length,2);
 assert.equal(session.peer.listenerCount('playerInput'),0);
});

test('Only admissible CX fields reach the peer, old queued sends expire and completion needs no contact',async()=>{
 const {session,submit,receive,link,command,connection,privateFrames,sent}=linkFixture();
 await submit();
 const opened=once(session,'message'),delivery=receive(confirmation);
 await opened;
 for(const invalid of [version,capability,complete,event,contact,{...enabled,value:0},{...enabled,extra:1}])
  await assert.rejects(command(invalid));
 await command(enabled);await command(version);
 for(const name of ['gui_scale','cx_enabled','cx_cap_','cx_cap_not allowed','cx_cap_x\n','cx_version\0','cx_cap_1','cx_cap_'+ 'x'.repeat(100)])
  await assert.rejects(command({...version,name}));
 for(const value of [-1,0x80000000,0.5,true,'1'])
  await assert.rejects(command({...capability,value}));
 for(const invalid of [enabled,{...contact,minor:72},{...contact,ascii:'x\nx'}, {...complete,extra:1}])
  await assert.rejects(command(invalid));
 await command(complete);await delivery;
 for(const invalid of [complete,enabled,contact,{...event,minor:70}])await assert.rejects(command(invalid));
 const old={connection,...event};
 assert.equal(link.admit(session,old),true);
 await receive(wire(2,18,w=>w.writeDword(1)));
 assert.equal(privateFrames.at(-1).kind,'cx-device-close');
 assert.equal(await command(enabled),false);
 await submit();
 session.peer.host='192.0.2.72';
 session.peer.port=5121;
 const reopened=once(session,'message'),retry=receive(confirmation);
 await reopened;
 assert.equal(privateFrames.at(-1).endpoint,'192.0.2.72:5121');
 await command(enabled);await command(version);await command(complete);await retry;
 await link.dispatch(session,old);
 assert.equal(sent.length,2);
 session.phase='transferring';
 assert.equal(await command(event),false);
 await session.disconnect();
});

test('Interrupted CX admission cannot release a later module-ready, ordinary sessions do not wait',async()=>{
 for(const operation of ['disconnect','retire','timeout']){
  const {session,submit,receive,link,sent,receipts,connection}=linkFixture(operation==='timeout'?10:undefined);
  await submit();
  const opened=once(session,'message'),delivery=receive(confirmation,moduleInfo);
  await opened;
  if(operation==='disconnect')await session.disconnect();
  else if(operation==='retire')link.retire(session);
  else await new Promise(resolve=>setTimeout(resolve,30));
  await delivery;
  assert.equal(session.closed,true);
  assert.equal(session.nativeCxLogin,null);
  assert.equal(session.nativeCxDevice,null);
  assert.equal(sent.length,0);
  assert.deepEqual(receipts,[{connection,result:operation==='timeout'?'timeout':'retired',stage:'waiting-for-client'}]);
  if(operation==='timeout')assert.equal(session.clientFailure.cause.reason,'Native CX login announcement failed');
  else assert.equal(session.clientFailure,undefined);
 }
 const {session,submit,receive,sent}=fixture();
 await submit();await receive(confirmation,moduleInfo);
 assert.deepEqual(sent,[Uint8Array.of(112,3,2)]);
 await session.disconnect();
});

test('CX login reports the stopped step without recording properties or peer errors',async t=>{
 for(const [stage,result] of [['command-queue','timeout'],['peer-send','timeout'],['waiting-for-completion','timeout'],
   ['validation','failed'],['peer-send','failed']]){
  await t.test(stage+' '+result,async()=>{
   const {session,submit,receive,link,connection,receipts,sent}=linkFixture(result==='timeout'?15:undefined);
   await submit();
   const opened=once(session,'message'),delivery=receive(confirmation,moduleInfo);
   await opened;
   const pending=Promise.withResolvers();
   if(stage==='peer-send')session.peer.sendGameMessage=async()=>{
    if(result==='failed')throw Error('private peer failure');
    await pending.promise;
   };
   const pump=new NativeCommandPump(message=>link.dispatch(session,message),(_,message)=>{
    if(link.owns(session,message))link.retire(session,'failed');
   });
   const queue=data=>{
    const message={connection,...data};
    assert.equal(link.admit(session,message),true);
    return pump.push(message);
   };
   if(stage==='command-queue')pump.queue=pending.promise;
   const command=queue(stage==='validation'?contact:enabled);
   if(stage==='peer-send'||stage==='command-queue')queue(complete);
   if(result==='timeout')await new Promise(resolve=>setTimeout(resolve,35));
   await delivery;
   assert.equal(session.closed,true);
   assert.equal(session.moduleReadySent,undefined);
   assert.deepEqual(receipts,[{connection,result,stage}]);
   pending.resolve();
   await command;
   await pump.queue;
   assert.equal(sent.length,stage==='waiting-for-completion'?1:0);
   assert.deepEqual(receipts,[{connection,result,stage}]);
  });
 }
});
