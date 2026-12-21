import test from 'node:test';
import assert from 'node:assert/strict';
import {EventEmitter} from 'node:events';
import {NetworkGameSession} from '../../electron/network_game_session.mjs';
import {NativeMessageWriter} from '../../src/native_message.js';
import {dialogReplyRequest} from '../../src/network_player_requests.js';
import {submitNativeDialogReply} from './native-dialog-input.mjs';
test('offered dialogue choice retains the ordinary validated server request',async()=>{
 const input={entryId:3,replyId:4},seen=[],ui=[];const session={replyDialog:async request=>{seen.push(request);return{sent:true}}};
 assert.deepEqual(await submitNativeDialogReply(session,input,value=>ui.push(value)),{sent:true});assert.deepEqual(seen,[input]);assert.deepEqual(ui,[]);
});
test('a server-closed dialogue dismisses its stale projection without sending another choice',async()=>{
 const ui=[],session={dialog:null,replyDialog:async()=>{throw Error('Native dialog reply is stale or unavailable')}};
 assert.deepEqual(await submitNativeDialogReply(session,{},value=>ui.push(value)),{sent:false,resynchronized:true});assert.deepEqual(ui,[{kind:'dialog-close'}]);
});
test('an advanced dialogue reprojects only current received entry/replies with isolated data',async()=>{
 const replies={kind:'dialog-replies',entryId:8,replies:[{id:9,text:{text:'Current offer'}}]},session={dialog:{kind:'dialog-entry',ownerId:7,text:{text:'Current'},replies},replyDialog:async()=>{throw Error('Native dialog reply is stale or unavailable')}},ui=[],before=structuredClone(session.dialog);
 await submitNativeDialogReply(session,{},value=>ui.push(value));assert.equal(ui[0].kind,'dialog-entry');assert.equal(ui[0].replies,undefined);assert.deepEqual(ui[1],replies);ui[1].replies[0].id=99;assert.deepEqual(session.dialog,before);
});
test('unrelated protocol errors remain errors',async()=>{
 await assert.rejects(submitNativeDialogReply({replyDialog:async()=>{throw Error('Connection retired')}},{},()=>{}),/Connection retired/);
});

const actorId=0xffffffff,ownerId=0x80000011,speakerId=0x80000012,entryId=0xf0000033;
const fresh=0xfffffffe,old=0x80000008;
const scope={areaId:0x80000001,areaGeneration:2,actorId,ownerId,entryId};

async function dialogSession(t,{end=false,available=[fresh],history=[old]}={}){
 const peer=new EventEmitter(),sent=[],ui=[];
 peer.sendGameMessage=async bytes=>{sent.push(bytes);};
 peer.disconnect=async()=>{};
 const session=new NetworkGameSession({peer,identity:{dispose(){}},resources:{},
  build:{build:{number:8193,revision:37,postfix:17},dispose(){}}});
 t.after(()=>session.disconnect());
 session.phase='playing';session.areaReadySent=true;session.areaGeneration=scope.areaGeneration;
 session.world.localObjectId=actorId;session.world.areaId=scope.areaId;
 session.world.registry.addObjectAtPos(actorId,{id:actorId,areaId:scope.areaId,objectType:5,replicated:{}});
 // Feed the normal 20/1 and 20/2 decoders. The speaking NPC does not own this dialogue.
 const deliver=async(minor,fields)=>{
  const w=new NativeMessageWriter(1);
  w.create(64,0xffffffff,1);w.setPrefix(Uint8Array.of(80,20,minor));fields(w);
  peer.emit('message',w.getWriteMessage().data);
  await session.delivery;
 };
 const label=(w,text)=>{w.writeBool(0);w.writeStringBytes(Buffer.from(text));};
 await deliver(1,w=>{
  w.writeObjectIdClient(ownerId);w.writeObjectIdClient(speakerId);w.writeObjectIdClient(actorId);
  label(w,'Entry');
 });
 await deliver(2,w=>{
  w.writeDword(entryId);w.writeBool(Number(end));w.writeBool(0);w.writeObjectIdClient(actorId);
  w.writeDword(available.length);w.writeDword(history.length);
  for(const id of [...available,...history]){label(w,'Reply');w.writeDword(id);}
 });
 assert.equal(session.dialog?.ownerId,ownerId);
 assert.equal(session.dialog.speakerId,speakerId);
 assert.equal(session.dialog.replies?.entryId,entryId);
 const submit=(fields,alloyRenderer=true)=>submitNativeDialogReply(session,{...scope,...fields},row=>ui.push(row),{alloyRenderer});
 return {sent,ui,submit};
}

test('CX abort with one historical reply stays an unsigned 20/3 abort, Godot still chooses the first',async t=>{
 const {sent,ui,submit}=await dialogSession(t);
 const escape={replyId:0xffffffff,abort:true};
 assert.deepEqual(await submit(escape),{sent:true});
 assert.deepEqual(sent.shift(),dialogReplyRequest({ownerId,entryId,...escape}));
 // A request field cannot change the renderer selected at startup.
 assert.deepEqual(await submit({...escape,alloyRenderer:true,ownerId:speakerId},false),{sent:true});
 assert.deepEqual(sent.shift(),dialogReplyRequest({ownerId,entryId,replyId:fresh,abort:false}));
 assert.deepEqual(ui,[]);
});

test('CX continue sends the exact offered ID without applying an Escape policy',async t=>{
 const {sent,ui,submit}=await dialogSession(t,{end:true,history:[]});
 assert.deepEqual(await submit({replyId:fresh,abort:false}),{sent:true});
 assert.deepEqual(sent,[dialogReplyRequest({ownerId,entryId,replyId:fresh,abort:false})]);
 assert.deepEqual(ui,[]);
});

test('CX resyncs stale owners, actors, pages, history and invalid sentinel pairs without sending',async t=>{
 const {sent,ui,submit}=await dialogSession(t);
 for(const invalid of [{ownerId:speakerId},{ownerId:undefined},{actorId:speakerId},{actorId:undefined},
    {entryId:entryId-1},{replyId:old},{replyId:42},{replyId:-1},{abort:1},{abort:undefined},
    {replyId:0xffffffff},{abort:true},{abort:true,replyId:-1},{ownerId:speakerId,abort:true,replyId:0xffffffff}]){
  assert.deepEqual(await submit({replyId:fresh,abort:false,...invalid}),{sent:false,resynchronized:true});
  assert.equal(ui.shift().ownerId,ownerId);
  assert.equal(ui.shift().entryId,entryId);
 }
 assert.deepEqual(sent,[]);
 assert.deepEqual(ui,[]);
 await assert.rejects(submit({replyId:fresh,abort:false,areaGeneration:1}),/controlled creature/);
 assert.deepEqual(sent,[]);
});

test('CX may submit the explicitly offered end row as a normal reply',async t=>{
 const replyId=0xffffffff;
 const {sent,submit}=await dialogSession(t,{end:true,available:[replyId],history:[]});
 assert.deepEqual(await submit({replyId,abort:false}),{sent:true});
 assert.deepEqual(sent,[dialogReplyRequest({ownerId,entryId,replyId,abort:false})]);
});

test('A historical end row is not a current offer',async t=>{
 const {sent,submit}=await dialogSession(t,{end:true,available:[fresh],history:[0xffffffff]});
 assert.deepEqual(await submit({replyId:0xffffffff,abort:false}),{sent:false,resynchronized:true});
 assert.deepEqual(sent,[]);
});

test('CX cannot submit the local End Dialog control as a wire reply',async t=>{
 const {sent,submit}=await dialogSession(t,{end:true,available:[],history:[]});
 for(const abort of [false,true])
  assert.deepEqual(await submit({replyId:0xffffffff,abort}),{sent:false,resynchronized:true});
 assert.deepEqual(sent,[]);
});
