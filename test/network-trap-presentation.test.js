import assert from 'node:assert/strict';
import test from 'node:test';
import {NativeMessageWriter} from '../src/native_message.js';
import {decodeServerGameMessage} from '../src/network_game_messages.js';
import {NetworkWorld} from '../src/network_world.js';

const areaId = 0x80000001;
const id = 0x8000000f;
const world = () => Object.assign(new NetworkWorld({onDiagnostic:() => {}}), {areaId});
const create = (objectType, state = {}) => ({action:'create',objectType,id,state});
const update = (objectType, interactionFlags) => ({action:'update',objectType,id,state:{interactionFlags}});
const project = owner => owner.registry.get(id)?.replicated.trapPresentation;

function receive(owner, write) {
 const writer = new NativeMessageWriter(1);
 writer.create(128,0xffffffff,1);
 writer.setPrefix(Uint8Array.of(80,5,1));
 write(writer);
 const clientBuild = {number:8193,revision:37,postfix:17};
 const objectRules = {objectState:objectId => owner.registry.get(objectId)?.replicated};
 const message = decodeServerGameMessage(writer.getWriteMessage().data,{clientBuild,objectRules});
 assert.equal(message.complete,true);
 owner.apply(message);
}

function header(writer, tag, kind) {
 writer.writeType(4);
 writer.writeByte(tag.charCodeAt(0));
 writer.writeByte(kind);
 writer.writeObjectIdClient(id);
}

test('original server object-message decoder transports a floor trap and ordered update bits', () => {
 const owner = world();
 receive(owner, writer => {
  header(writer,'A',7);
  writer.writeBool(1);
  writer.writeByte(0,1);
  writer.writeDword(2438);
  writer.writeBool(1);
  writer.writeBool(0);
  writer.writeByte(0);
  writer.writeBool(1);
  writer.writeFloat(1.5);
  writer.writeByte(3);
  for (const component of [0,0,0,2,0,0,0,2,0]) writer.writeFloat(component);
 });
 assert.deepEqual(project(owner),{revealed:true,hostile:true,revision:1});
 receive(owner, writer => {
  header(writer,'U',7);
  writer.writeDword(0x10);
  writer.writeBool(0);
  writer.writeBool(1);
 });
 assert.deepEqual(project(owner),{revealed:true,hostile:false,revision:2});
});

test('accepted world floor traps consume exactly the creation and U hostility bits', () => {
 const owner = world();
 owner.applyObjectUpdates([create(7,{isTrap:1,reaction:0,vertices:[[0,0,0],[2,0,0],[0,2,0]]})]);
 assert.deepEqual(project(owner), {revealed:true,hostile:false,revision:1});
 owner.applyObjectUpdates([update(7,[1,0]),update(7,[1,0])]);
 assert.deepEqual(project(owner), {revealed:true,hostile:true,revision:3});
 owner.applyObjectUpdates([update(7,[0,1]),update(7,[1])]);
 assert.deepEqual(project(owner), {revealed:true,hostile:false,revision:4});
});

for (const [kind, length] of [[9,5],[10,6]]) {
 test(`attached trap type ${kind} consumes color only at an authoritative reveal edge`, () => {
  const owner = world();
  const flags = (hostile, reveal) => [hostile,reveal,...Array(length - 2).fill(0)];
  owner.applyObjectUpdates([create(kind,{reaction:1})]);
  assert.equal(project(owner), null);
  owner.applyObjectUpdates([update(kind,flags(0,1)),update(kind,flags(1,1))]);
  assert.deepEqual(project(owner), {revealed:true,hostile:false,revision:1});
  owner.applyObjectUpdates([update(kind,flags(1,0)),update(kind,flags(1,1))]);
  assert.deepEqual(project(owner), {revealed:true,hostile:true,revision:3});
  owner.applyObjectUpdates([{action:'delete',objectType:kind,id,remove:1},update(kind,flags(1,1))]);
  assert.equal(project(owner), undefined);
  owner.applyObjectUpdates([create(kind)]);
  assert.equal(project(owner), null);
 });
}

test('ordinary triggers and uncreated, out-of-area or rejected records cannot reveal a trap', () => {
 const owner = world();
 owner.applyObjectUpdates([update(7,[1,0]),update(7,[1,0])]);
 assert.equal(project(owner), undefined);
 owner.applyObjectUpdates([create(7,{isTrap:0,hasTransition:1}),update(7,[1])]);
 assert.equal(project(owner), null);
 const elsewhere = world();
 elsewhere.applyObjectUpdates([create(7,{isTrap:1,reaction:1,areaId:2})]);
 assert.equal(project(elsewhere), undefined);
 owner.applyObjectUpdates([{...update(7,[0]),state:{trapPresentation:{revealed:true,hostile:true,revision:8}}}]);
 assert.equal(project(owner), null);
 owner.applyObjectUpdates([{action:'delete',objectType:7,id,remove:0},update(7,[1,1])]);
 assert.equal(project(owner), undefined);
 assert.throws(() => owner.applyObjectUpdates([create(7,{isTrap:1,reaction:1}),create(9)]), /Conflicting/);
 assert.equal(project(owner), undefined);
 owner.applyObjectUpdates([create(7,{isTrap:1,reaction:0})]);
 assert.deepEqual(project(owner), {revealed:true,hostile:false,revision:1});
});
