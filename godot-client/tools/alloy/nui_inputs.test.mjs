import test from 'node:test';
import assert from 'node:assert/strict';
import {EventEmitter} from 'node:events';
import {NetworkGameSession} from '../../../electron/network_game_session.mjs';
import {NativeMessageReader, NativeMessageWriter} from '../../../src/native_message.js';
import {readNuiJson, writeNuiJson} from '../../../src/network_nui.js';
import transport from '../native-nui-inbound-numbers.cjs';

function packet(minor, write) {
 const w = new NativeMessageWriter(1);
 w.create(64, 0xffffffff, 1);
 write(w);
 w.setPrefix(Uint8Array.of(80, 55, minor));
 return Uint8Array.from(w.getWriteMessage().data);
}
const text = (w, s) => w.writeStringBytes(new TextEncoder().encode(s));
const create = (token, id, layout) => packet(1, w => {
 w.writeInt(token); text(w, id); w.writeInt(1); writeNuiJson(w, layout);
});
const resource = (token, id, resref) => packet(1, w => {
 w.writeInt(token); text(w, id); w.writeInt(0);
 const bytes = new Uint8Array(16);
 bytes.set(new TextEncoder().encode(resref)); w.writeCResRef(bytes);
});
const destroy = token => packet(2, w => w.writeInt(token));
const binds = updates => packet(4, w => {
 w.writeInt(updates.length);
 for (const [token, name, value] of updates) {
  w.writeInt(token); text(w, name); writeNuiJson(w, value);
 }
});
const replace = (token, element, layout) => packet(5, w => {
 w.writeInt(token); text(w, element); writeNuiJson(w, layout);
});

function connection(alloy = true, observer = false) {
 const session = new NetworkGameSession({peer:new EventEmitter(), identity:{dispose(){}},
  build:{dispose(){}, build:{number:8193, revision:37, postfix:17}}, resources:{}, language:0});
 session.deferNuiResources = true;
 session.captureNuiDestroySerial = alloy;
 if (observer) {
  session.preserveNuiInboundNumbers = () => true;
  session.nativeNuiLayoutRecovery = () => true;
 }
 const windows = session.world.nui.windows;
 const deliveries = [];
 session.on('message', ({message, areaGeneration, nuiLayoutSerial}) => {
  const recovery = nuiLayoutSerial === undefined ? undefined :
   {serial:nuiLayoutSerial, current:true, generation:session.areaGeneration};
  const frame = alloy ? transport.alloyProtocolFrame(message, areaGeneration, windows, recovery) :
   transport.protocolFrame(message, areaGeneration, windows.get(message.token)?.serial, observer, recovery);
  deliveries.push({message, frame});
 });
 return {session, windows, async receive(bytes) {
  const before = deliveries.length;
  await session.receive(bytes);
  assert.equal(deliveries.length, before + 1);
  const {message, frame} = deliveries.at(-1);
  if (!frame || !alloy) return {message, frame};
  assert.deepEqual(Object.keys(frame.message), ['kind', 'nativeNuiJson']);
  assert.equal(frame.kind, 'ui-protocol');
  assert.equal(frame.generation, session.areaGeneration);
  assert.equal(frame.message.kind, message.kind);
  const json = JSON.parse(transport.frameText(frame)).message.nativeNuiJson;
  assert.equal(typeof json, 'string');
  // Read integer lexemes directly to detect precision loss across the bridge.
  const data = JSON.parse(json, (_key, value, context) =>
   typeof value === 'number' && Number.isInteger(value) && !Number.isSafeInteger(value)
    ? BigInt(context.source) : value);
  assert.equal(data.kind, message.kind);
  assert.equal(data.major, 55);
  assert.equal(data.minor, message.minor);
  assert.ok(!Object.hasOwn(data, 'nuiTiming'));
  return {message, frame, data};
 }};
}

test('55/1 and 55/4 preserve server layout, signed 64-bit numbers and duplicate ordered updates', async () => {
 const {windows, receive} = connection();
 const numbers = [-9223372036854775808n, 9223372036854775807n, -0, 0, 0.125];
 const layout = {title:'Original "Menu"\n梅', root:{type:'col', children:[
  {type:'label', value:{bind:'caption'}}, {type:'group', id:'replace', children:[]}
 ]}, data:numbers};
 const {data:first} = await receive(create(-11, 'root', layout));
 const a = windows.get(-11).serial;
 assert.deepEqual(first, {kind:'nui-create', major:55, minor:1, token:-11, id:'root', format:1, layout, nativeSerial:a});
 const {data:second} = await receive(resource(7, 'child', 'godot_nui_jui'));
 const b = windows.get(7).serial;
 assert.notEqual(a, b);
 assert.deepEqual(second, {kind:'nui-create', major:55, minor:1, token:7, id:'child', format:0,
  resref:'godot_nui_jui', nativeSerial:b});
 assert.deepEqual(windows.get(7).layout, {});
 const {data, message} = await receive(binds([[-11,'caption','first'], [7,'data',numbers],
  [999,'missing',false], [-11,'caption','last'], [7,'clear',null]]));
 assert.deepEqual(data.updates, [
  {token:-11, nativeSerial:a, bind:'caption', value:'first'},
  {token:7, nativeSerial:b, bind:'data', value:numbers},
  {token:-11, nativeSerial:a, bind:'caption', value:'last'},
  {token:7, nativeSerial:b, bind:'clear', value:null}
 ]);
 assert.equal(message.updates.length, 5);
 assert.ok(message.updates.every(u => !Object.hasOwn(u, 'nativeSerial')));
 assert.equal(windows.get(-11).bindings.get('caption'), 'last');
});

test('Alloy closes its documents before reporting a closed connection without an observer', async () => {
 const {session, windows, receive} = connection(true, false);
 await receive(create(1, 'root', {root:{type:'col', children:[]}}));
 await receive(resource(2, 'child', 'godot_nui_jui'));
 assert.equal(windows.size, 2);
 let retired = 0;
 session.on('closed', () => {
  assert.equal(session.closed, true);
  assert.equal(windows.size, 0);
  retired++;
 });
 session.finish();
 session.finish();
 assert.equal(retired, 1);
});

test('55/5 replacement, 55/2 removal and reused token retain the right window serial', async () => {
 const {receive, windows} = connection();
 const layout = {root:{type:'group', id:'replace', children:[]}};
 const {data:original} = await receive(create(8, 'root', layout));
 const body = {type:'label', value:'updated', data:-0};
 const {data:updated} = await receive(replace(8, 'replace', body));
 assert.deepEqual(updated, {kind:'nui-layout', major:55, minor:5, token:8, element:'replace',
  layout:body, nativeSerial:original.nativeSerial});
 const {data:oldBind} = await receive(binds([[8,'caption',1]]));
 const {data:retired} = await receive(destroy(8));
 assert.deepEqual(retired, {kind:'nui-destroy', major:55, minor:2, token:8, nativeSerial:original.nativeSerial});
 assert.equal(windows.has(8), false);
 for (const packet of [destroy(8), replace(8, 'replace', body), binds([[8,'caption',2]])])
  assert.equal((await receive(packet)).frame, null);
 const {data:reused} = await receive(create(8, 'root', layout));
 assert.ok(reused.nativeSerial > original.nativeSerial);
 for (const stale of [original, updated, oldBind, retired])
  assert.equal(transport.alloyProtocolFrame(stale, 0, windows), null);
 assert.equal((await receive(binds([[8,'caption',3]]))).data.updates[0].nativeSerial, reused.nativeSerial);
 assert.equal((await receive(destroy(8))).data.nativeSerial, reused.nativeSerial);
});

test('independent Godot v0 and negotiated v1 keep their original fields and scoped observer receipts', async () => {
 for (const observer of [false, true]) {
  const {receive} = connection(false, observer);
  const {frame} = await receive(create(5, 'root', {root:{type:'label', value:42}}));
  assert.equal(frame.message.nativeSerial, 1);
  assert.equal(frame.message.layout.root.value, 42);
  assert.ok(!Object.hasOwn(frame.message, 'nativeNuiJson'));
  assert.equal(Object.hasOwn(frame.message, 'stockNuiNumbers'), observer);
  assert.equal(Object.hasOwn(frame.message, 'stockNuiLayoutRecovery'), observer);
  const {frame:changed} = await receive(binds([[5,'value',-0]]));
  assert.equal(Object.hasOwn(changed.message, 'stockNuiNumbers'), observer);
  assert.ok(!Object.hasOwn(changed.message.updates[0], 'nativeSerial'));
  assert.ok(!Object.hasOwn((await receive(destroy(5))).message, 'nativeSerial'));
 }
});

function outbound() {
 const client = connection(), sent = [];
 client.session.resolver = {};
 client.session.peer.sendGameMessage = async packet => { sent.push(packet); };
 return {...client, sent};
}

function readReply(bytes, minor) {
 assert.deepEqual([...bytes.subarray(0, 3)], [112, 55, minor]);
 const r = new NativeMessageReader(1);
 assert.ok(r.setReadMessage(bytes.subarray(3), bytes.length - 3, 0xffffffff, 1));
 const string = () => new TextDecoder().decode(r.readCExoString().bytes);
 assert.equal(r.readInt(), 1);
 const token = r.readInt();
 const body = minor === 3
  ? {token, type:string(), element:string(), index:r.readInt(), payload:readNuiJson(r)}
  : {token, bind:string(), value:readNuiJson(r), index:r.readInt()};
 assert.equal(r.messageReadUnderflow(), 0);
 assert.equal(r.messageReadOverflow(), 0);
 return body;
}

test('Alloy 55/3 clicks and 55/4 whole-array edits keep session scope and signed 64-bit payloads', async () => {
 const {receive, windows, session, sent} = outbound();
 const token = -11;
 const {data:{nativeSerial:serial}} = await receive(create(token, 'rows', {root:{type:'list',
  row_count:3, row_template:[[{type:'button',id:'choose'},0],[{type:'check',value:{bind:'checks'}},0]]}}));
 await receive(create(7, 'other', {root:{type:'label'}}));
 await receive(binds([[token, 'checks', [-9223372036854775808n,9223372036854775807n,false]]]));
 // A reply is opaque to the outer bridge. Only the native NUI envelope
 // may contribute fields when the host merges it into a scoped action.
 const click = transport.alloyInput(`{"token":${token},"serial":${serial},
  "connection":91,"generation":42,"areaGeneration":18,"areaId":17,"actorId":22,"kind":"native-party",
  "events":[{"token":7,"type":"click","element":"choose","index":2,"payload":null}],"binds":[]}`);
 assert.deepEqual(click, {token, serial, events:[{token:7,type:'click',element:'choose',index:2,payload:null}], binds:[]});
 assert.deepEqual(await session.nuiInput(click), {sent:true});
 assert.deepEqual(readReply(sent[0], 3), {token, type:'click', element:'choose', index:2, payload:null});

 const echo = transport.alloyInput(`{"token":${token},"serial":${serial},"binds":[],
  "events":[{"type":"unknown-bind","element":"_window_","index":-1,"payload":{
   "bind":"info","value":[-9223372036854775808,9223372036854775807,-0,0.125]}}]}`);
 await session.nuiInput(echo);
 assert.deepEqual(readReply(sent[1], 3), {token, type:'unknown-bind', element:'_window_', index:-1,
  payload:{bind:'info', value:[-9223372036854775808n,9223372036854775807n,-0,0.125]}});

 const edit = transport.alloyInput(`{"token":${token},"serial":${serial},"events":[],
  "binds":[{"token":7,"bind":"checks","value":[-9223372036854775808,9223372036854775807,true],
   "index":2,"wholeValue":true}]}`);
 const value = [-9223372036854775808n,9223372036854775807n,true];
 assert.deepEqual(await session.nuiInput(edit), {sent:true});
 assert.equal(sent.length, 3);
 assert.deepEqual(readReply(sent[2], 4), {token, bind:'checks', value, index:2});
 assert.deepEqual(windows.get(token).bindings.get('checks'), value);
 assert.equal(windows.get(7).bindings.has('checks'), false);
});

test('Alloy replies require the current open window and cannot retire a reused token after send', async () => {
 const {receive, windows, session, sent} = outbound();
 const token = 7, layout = {root:{type:'button',id:'choose'}};
 const {data:{nativeSerial:serial}} = await receive(create(token, 'window', layout));
 const close = transport.alloyInput(JSON.stringify({token,serial,
  events:[{type:'close',element:'_window_',index:-1,payload:null}],binds:[]}));
 const edit = transport.alloyInput(JSON.stringify({token,serial,events:[],
  binds:[{bind:'old',value:true,index:-1,wholeValue:false}]}));
 const retired = /closed or replaced window/;
 await receive(destroy(token));
 await assert.rejects(session.nuiInput(edit), retired);
 await assert.rejects(session.nuiInput(close), retired);
 const {data:second} = await receive(create(token, 'window', layout));
 assert.notEqual(second.nativeSerial, serial);
 await assert.rejects(session.nuiInput(edit), retired);
 await assert.rejects(session.nuiInput(close), retired);
 assert.equal(windows.get(token).bindings.has('old'), false);
 assert.equal(sent.length, 0);

 // The server can replace a token while the transport still owns the send.
 session.peer.sendGameMessage = async bytes => {
  sent.push(bytes);
  await receive(destroy(token));
  await receive(create(token, 'window', layout));
 };
 const current = transport.alloyInput(JSON.stringify({...close,serial:second.nativeSerial}));
 assert.deepEqual(await session.nuiInput(current), {sent:true});
 assert.equal(sent.length, 1);
 assert.deepEqual(readReply(sent[0], 3), {token, type:'close', element:'_window_', index:-1, payload:null});
 assert.ok(windows.get(token).serial > second.nativeSerial);
 await assert.rejects(session.nuiInput(current), retired);
 const final = transport.alloyInput(JSON.stringify({...close,serial:windows.get(token).serial}));
 session.closed = true;
 await assert.rejects(session.nuiInput(final), retired);
 assert.equal(sent.length, 1);
});

test('Alloy input refuses invalid scopes and any reply other than one event or one bind', () => {
 const event = {type:'click',element:'choose',index:-1,payload:null};
 const reply = {token:2,serial:1,events:[event],binds:[]};
 for (const change of [{token:0},{token:2147483648},{token:'2'},{serial:0},{serial:1.5},
  {serial:9007199254740992},{events:[]},{events:[event,event]},{binds:[{bind:'a',value:1}]},
  {binds:null},{events:undefined}])
  assert.throws(() => transport.alloyInput(JSON.stringify({...reply,...change})), /Invalid native NUI reply/);
});
