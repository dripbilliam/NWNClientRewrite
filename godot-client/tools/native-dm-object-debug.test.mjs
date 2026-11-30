import assert from 'node:assert/strict';
import {test} from 'node:test';
import {NativeMessageWriter} from '../../src/native_message.js';
import {NetworkWorld} from '../../src/network_world.js';
import {decodeServerGameMessage} from '../../src/network_game_messages.js';
import {NetworkDmObjectDebug} from '../../src/network_dm_debug_info.js';
import {debugInfoRequest} from '../../src/network_hud_input.js';

const areaId = 0x80000007;
const actorId = 0x8000000a;
const targetId = 0x8000002a;
const kinds = [
 [1, 5, 'dm-creature-debug-info'],
 [2, 6, 'dm-item-debug-info'],
 [3, 9, 'dm-placeable-debug-info'],
 [6, 10, 'dm-door-debug-info'],
 [7, 7, 'dm-trigger-debug-info'],
];
const empty = new Uint8Array();
const text = (writer, value) => writer.writeStringBytes(Buffer.from(value));

function packet(minor, extra = false) {
 const writer = new NativeMessageWriter(1);
 writer.create(64, 0xffffffff, 1);
 writer.writeObjectIdClient(targetId);
 if (minor === 4) text(writer, 'Area tag');
 if (minor === 1) {
  text(writer, 'Creature');
  text(writer, 'Faction');
  writer.writeCResRef(new Uint8Array(16));
  for (let index = 0; index < 3; index++) {
   writer.writeType(6);
   writer.raw(20 + index, 2);
  }
  writer.writeInt(0);
  writer.writeFloat(-0, 1, 32);
  text(writer, 'Area tag');
  writer.writeDword(1);
  text(writer, 'Equipped');
  writer.writeDword(1);
  text(writer, 'Stored');
 }
 if (minor === 2) {
  text(writer, 'Item');
  writer.writeInt(1);
  writer.writeWord(42);
 }
 if ([3, 6, 7].includes(minor)) {
  writer.writeBool(false);
  text(writer, 'Name');
  writer.writeStringBytes(empty);
 }
 if ([3, 6].includes(minor)) {
  writer.writeByte(0);
  writer.writeType(6);
  writer.raw(1, 2);
  for (let index = 0; index < 3; index++) writer.writeByte(0);
  writer.writeCResRef(new Uint8Array(16));
  text(writer, 'Faction');
  if (minor === 6) text(writer, 'Key');
 }
 if (extra) writer.writeByte(9);
 writer.setPrefix(Uint8Array.of(80, 33, minor));
 return writer.getWriteMessage().data;
}

function setup(type) {
 const world = new NetworkWorld();
 const sent = [];
 const peer = {closed: false, sendGameMessage: async bytes => { sent.push(bytes); }};
 const session = {world, peer, phase: 'playing', closed: false, areaReadySent: true, areaGeneration: 1};
 const owner = new NetworkDmObjectDebug();
 const record = (id, objectType, action) => ({id, objectType, action, state: {areaId}, remove: 1});
 const apply = (...records) => {
  world.apply({kind: 'object-updates', records, complete: true});
  owner.observe(session);
 };
 const permission = value => {
  world.apply({kind: 'game-master-permission', permission: value, field114: 0, parameter: 0});
  owner.observe(session);
 };
 const request = () => ({
  areaId, areaGeneration: session.areaGeneration, actorId, targetId, targetType: type,
  actorLifetime: world.entityDisclosures.token(world.registry.get(actorId)),
  targetLifetime: world.entityDisclosures.token(world.registry.get(targetId)),
 });
 world.areaId = areaId;
 world.beginClientConnection(16);
 apply(record(actorId, 5, 'create'), record(targetId, type, 'create'));
 world.localObjectId = actorId;
 return {world, session, owner, sent, record, apply, permission, request};
}

test('exact typed object replies decode and require current request admission', async () => {
 for (const [minor, type, kind] of kinds) {
  const {session, owner, sent, permission, request} = setup(type);
  const decoded = decodeServerGameMessage(packet(minor));
  assert.equal(decoded.kind, kind);
  assert.equal(decoded.targetId, targetId);
  assert.equal(decoded.major, 33);
  assert.equal(decoded.minor, minor);
  assert.throws(() => decodeServerGameMessage(packet(minor, true)), /Invalid native .*debug.*fields/);
  await assert.rejects(owner.send(session, request()), /requires the current admitted DM/);
  assert.deepEqual(sent, []);
  permission(1);
  assert.equal(owner.receive(session, decoded), null);
  const scope = request();
  assert.deepEqual(await owner.send(session, scope), {sent: true, serverAcknowledged: false});
  assert.deepEqual(sent, [debugInfoRequest(targetId)]);
  await assert.rejects(owner.send(session, scope), /pending reply/);
  assert.equal(owner.receive(session, {...decoded, kind: 'dm-area-debug-info'}), null);
  assert.equal(owner.receive({...session}, decoded), null);
  const admitted = owner.receive(session, decoded);
  assert.deepEqual(admitted, {...decoded, ...scope, ...(minor === 1 ? {challengeRatingNegativeZero: true} : {})});
  if (minor === 1) {
   assert(Object.is(decoded.challengeRating, -0));
   assert.equal(JSON.parse(JSON.stringify(admitted)).challengeRatingNegativeZero, true);
  }
  assert.equal(owner.receive(session, decoded), null);
 }
 assert.deepEqual(decodeServerGameMessage(packet(4)), {
  kind: 'dm-area-debug-info', areaId: targetId, areaTag: 'Area tag', major: 33, minor: 4,
 });
});

test('same-ID disclosure replacement cannot receive an older reply', async () => {
 const {world, session, owner, record, apply, permission, request} = setup(10);
 const reply = decodeServerGameMessage(packet(6));
 permission(1);
 const original = request();
 const proxy = world.registry.get(targetId);
 await owner.send(session, original);
 apply(record(targetId, 10, 'create'));
 assert.deepEqual(request(), original);
 apply(record(targetId, 10, 'delete'), record(targetId, 10, 'create'));
 assert.equal(world.registry.get(targetId), proxy);
 assert.notEqual(request().targetLifetime, original.targetLifetime);
 await assert.rejects(owner.send(session, request()), /pending reply/);
 assert.equal(owner.receive(session, reply), null);
 await assert.rejects(owner.send(session, original), /requires the current admitted DM/);
 await owner.send(session, request());
 apply(record(actorId, 5, 'delete'), record(actorId, 5, 'create'));
 assert.equal(owner.receive(session, reply), null);
 await owner.send(session, request());
 assert.equal(owner.receive(session, reply).targetId, targetId);
});

test('authority withdrawal, area change and peer retirement invalidate pending replies', async () => {
 const {session, owner, permission, request} = setup(9);
 const reply = decodeServerGameMessage(packet(3));
 permission(1);
 await owner.send(session, request());
 permission(0);
 permission(1);
 await assert.rejects(owner.send(session, request()), /pending reply/);
 assert.equal(owner.receive(session, reply), null);
 await owner.send(session, request());
 session.areaGeneration++;
 owner.observe(session);
 assert.equal(owner.receive(session, reply), null);
 await owner.send(session, request());
 const oldSession = {...session};
 session.peer = {closed: false, sendGameMessage: async () => {}};
 assert.equal(owner.receive(oldSession, reply), null);
 assert.equal(owner.receive(session, reply), null);
 await assert.rejects(owner.send(session, request()), /requires the current admitted DM/);
 owner.clear();
 await owner.send(session, request());
 assert(owner.receive(session, reply));
});

test('an uncertain send reserves its typed reply slot until old data retires', async () => {
 const {session, owner, permission, request} = setup(7);
 const reply = decodeServerGameMessage(packet(7));
 permission(1);
 session.peer.sendGameMessage = async () => { throw Error('peer send failed'); };
 await assert.rejects(owner.send(session, request()), /peer send failed/);
 session.peer.sendGameMessage = async () => {};
 await assert.rejects(owner.send(session, request()), /pending reply/);
 assert.equal(owner.receive(session, {...reply, kind: 'dm-door-debug-info'}), null);
 assert.equal(owner.receive(session, reply), null);
 await owner.send(session, request());
 assert(owner.receive(session, reply));
 for (const invalid of [
  {targetId: 0xff000000}, {targetType: 8}, {actorLifetime: 0}, {targetLifetime: 1.25}, {areaGeneration: 4},
 ]) await assert.rejects(owner.send(session, {...request(), ...invalid}), /requires the current admitted DM/);
});
