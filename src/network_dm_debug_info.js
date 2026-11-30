import {decodeGffText} from './gff_text.js';
import {GAME_OBJECT_TYPE, OBJECT_INVALID} from './game_object_array.js';
import {DM_PERMISSION_SOURCE} from './network_dm_permission.js';
import {debugInfoRequest} from './network_hud_input.js';

// Original 33/4 sends a client-namespace area ID followed by its Area Tag.
// The connected message owner validates the reader and the current area lease
// before publishing this plain text field to the game message log.
export function readNetworkAreaDebugInfo(reader) {
 const areaId = reader.readObjectIdClient();
 const tag = reader.readCExoString(32);
 return {kind: 'dm-area-debug-info', areaId, areaTag: tag.bytes ? decodeGffText(tag.bytes) : ''};
}

function readDebugText(reader) {
 const start = reader.byteCursor44;
 const value = reader.readCExoString(32);
 if (reader.byteCursor44 < start + 4 || reader.byteCursor44 > reader.byteSize40)
  throw new Error('Invalid native debug info text fields');
 return value.bytes ? decodeGffText(value.bytes) : '';
}

function readDebugName(reader) {
 return reader.readBool()
  ? {gender: reader.readByte(1, 1), strRef: reader.readDword(32)}
  : {text: readDebugText(reader)};
}

function readDebugResRef(reader) {
 const bytes = reader.readCResRef();
 return decodeGffText(bytes.subarray(0, bytes.indexOf(0)));
}

// Stock 33/7 carries the same localized value used by normal NWN labels.
// The presentation owner resolves TLK references when it displays the reply.
export function readNetworkTriggerDebugInfo(reader) {
 const targetId = reader.readObjectIdClient();
 const name = readDebugName(reader);
 const tag = readDebugText(reader);
 if (targetId === OBJECT_INVALID || reader.messageReadOverflow() || reader.messageReadUnderflow())
  throw new Error('Invalid native trigger debug info fields');
 return {kind: 'dm-trigger-debug-info', targetId, name, tag};
}

// Stock 33/3 and 33/6 carry the same fields through Faction. A Door reply
// also carries its Key Tag. The receiver gets Appearance from its object.
function readEnvironmentObjectDebugInfo(reader, isDoor) {
 const targetId = reader.readObjectIdClient();
 const name = readDebugName(reader);
 const tag = readDebugText(reader);
 const hardness = reader.readByte();
 const hitPoints = reader.readShort();
 const fortitudeSave = reader.readByte();
 const reflexSave = reader.readByte();
 const willSave = reader.readByte();
 const templateResRef = readDebugResRef(reader);
 const faction = readDebugText(reader);
 const result = {kind: isDoor ? 'dm-door-debug-info' : 'dm-placeable-debug-info',
  targetId, name, tag, hardness, hitPoints, fortitudeSave, reflexSave, willSave, templateResRef, faction};
 if (isDoor) result.keyTag = readDebugText(reader);
 if (targetId === OBJECT_INVALID || reader.messageReadOverflow() || reader.messageReadUnderflow())
  throw new Error('Invalid native environment object debug info fields');
 return result;
}

export function readNetworkPlaceableDebugInfo(reader) {
 return readEnvironmentObjectDebugInfo(reader, false);
}

export function readNetworkDoorDebugInfo(reader) {
 return readEnvironmentObjectDebugInfo(reader, true);
}

// Stock 33/2 sends the item Tag and the passive property type IDs.
// The rest of the report comes from the current item and installed tables.
export function readNetworkItemDebugInfo(reader) {
 const targetId = reader.readObjectIdClient();
 const tag = readDebugText(reader);
 const count = reader.readInt(32);
 if (targetId === OBJECT_INVALID || count < 0 || count > Math.floor((reader.byteSize40 - reader.byteCursor44) / 2))
  throw new Error('Invalid native item debug info fields');
 const passivePropertyTypes = [];
 for (let index = 0; index < count; index++) passivePropertyTypes.push(reader.readWord(16));
 if (reader.messageReadOverflow() || reader.messageReadUnderflow())
  throw new Error('Invalid native item debug info fields');
 return {kind: 'dm-item-debug-info', targetId, tag, passivePropertyTypes};
}

// Stock 33/1 publishes stable server fields plus an 18-slot equipment mask
// and current repository names. Other display lines come from the live actor.
export function readNetworkCreatureDebugInfo(reader) {
 const targetId = reader.readObjectIdClient();
 const tag = readDebugText(reader);
 const faction = readDebugText(reader);
 const conversation = readDebugResRef(reader);
 const hitPoints = reader.readShort();
 const maxHitPoints = reader.readShort();
 const armorClass = reader.readShort();
 const aiLevel = reader.readInt(32);
 const challengeRating = reader.readFloat(1, 32);
 const areaTag = readDebugText(reader);
 const equipmentMask = reader.readDword(32);
 if (targetId === OBJECT_INVALID || equipmentMask > (1 << 18) - 1)
  throw new Error('Invalid native creature debug info fields');
 const equippedItems = [];
 for (let slot = 0; slot < 18; slot++) {
  if (equipmentMask & (1 << slot)) equippedItems.push({slot, name: readDebugText(reader)});
 }
 const count = reader.readDword(32);
 if (count > Math.floor((reader.byteSize40 - reader.byteCursor44) / 4))
  throw new Error('Invalid native creature debug info fields');
 const repositoryItems = [];
 for (let index = 0; index < count; index++) repositoryItems.push(readDebugText(reader));
 if (reader.messageReadOverflow() || reader.messageReadUnderflow())
  throw new Error('Invalid native creature debug info fields');
 return {kind: 'dm-creature-debug-info', targetId, tag, faction, conversation, hitPoints, maxHitPoints,
  armorClass, aiLevel, challengeRating, areaTag, equippedItems, repositoryItems};
}


const objectReplyReaders = new Map([
 [1, readNetworkCreatureDebugInfo],
 [2, readNetworkItemDebugInfo],
 [3, readNetworkPlaceableDebugInfo],
 [6, readNetworkDoorDebugInfo],
 [7, readNetworkTriggerDebugInfo],
]);

const objectReplyKinds = new Map([
 [GAME_OBJECT_TYPE.creature, 'dm-creature-debug-info'],
 [GAME_OBJECT_TYPE.item, 'dm-item-debug-info'],
 [GAME_OBJECT_TYPE.placeable, 'dm-placeable-debug-info'],
 [GAME_OBJECT_TYPE.door, 'dm-door-debug-info'],
 [GAME_OBJECT_TYPE.trigger, 'dm-trigger-debug-info'],
]);

export function isNetworkObjectDebugMinor(minor) {
 return objectReplyReaders.has(minor);
}

export function readNetworkObjectDebugInfo(reader, minor) {
 const read = objectReplyReaders.get(minor);
 if (!read) throw new Error('Invalid native object debug info subtype');
 return read(reader);
}

const objectId = value => Number.isInteger(value) && value >= 0 && value <= 0xffffffff && (value & 0x7fffffff) !== OBJECT_INVALID;
const lifetimeToken = value => Number.isSafeInteger(value) && value > 0;

function currentObject(world, object, areaId, type, lifetime) {
 return object?.objectType === type && object.areaId === areaId &&
  world.registry.get(object.id) === object && !object.replicationRemoved && !object.destroyed &&
  lifetimeToken(lifetime) && world.entityDisclosures.token(object) === lifetime;
}

export class NetworkDmObjectDebug {
 #session = null;
 #peer = null;
 #pending = new Map();

 #current(session, lease) {
  const {world} = session;
  const {scope, actor, target} = lease;
  const permission = world.gameMasterPermission;
  return world === lease.world && !session.closed && !session.peer.closed &&
   session.phase === 'playing' && session.areaReadySent && session.areaGeneration === scope.areaGeneration &&
   permission?.source === DM_PERMISSION_SOURCE && permission.permission === 1 &&
   world.areaId === scope.areaId && world.localObjectId === scope.actorId &&
   currentObject(world, actor, scope.areaId, GAME_OBJECT_TYPE.creature, scope.actorLifetime) &&
   currentObject(world, target, scope.areaId, scope.targetType, scope.targetLifetime);
 }

 async send(session, {areaId, areaGeneration, actorId, actorLifetime, targetId, targetType, targetLifetime}) {
  const {world, peer} = session;
  const kind = objectReplyKinds.get(targetType);
  if (!objectId(targetId) || !kind || (this.#session && (this.#session !== session || this.#peer !== peer)))
   throw new Error('Native object debug requires the current admitted DM and target');
  const actor = world.registry.get(actorId);
  const target = world.registry.get(targetId);
  const scope = {areaId, areaGeneration, actorId, actorLifetime, targetId, targetType, targetLifetime};
  const lease = {kind, world, actor, target, scope};
  if (!this.#current(session, lease))
   throw new Error('Native object debug requires the current admitted DM and target');
  if (this.#pending.has(targetId))
   throw new Error('Native object debug already has a pending reply for this target');
  this.#session = session;
  this.#peer = peer;
  // The stock reply echoes only its target and kind. If sending fails after
  // enqueue, a reply can still arrive and must not satisfy a later request.
  this.#pending.set(targetId, lease);
  try {
   await peer.sendGameMessage(debugInfoRequest(targetId));
  } catch (error) {
   if (this.#pending.get(targetId) === lease) this.#pending.set(targetId, {kind});
   throw error;
  }
  return {sent: true, serverAcknowledged: false};
 }

 observe(session) {
  if (this.#session !== session || this.#peer !== session.peer) return;
  // Retire disclosure on authority/scope loss, but preserve the wire slot
  // until its exact typed reply arrives or the underlying peer is retired.
  for (const [targetId, lease] of this.#pending) {
   if (lease.scope && !this.#current(session, lease)) this.#pending.set(targetId, {kind: lease.kind});
  }
 }

 receive(session, reply) {
  if (this.#session !== session || this.#peer !== session.peer) return null;
  const lease = this.#pending.get(reply.targetId);
  if (!lease || lease.kind !== reply.kind) return null;
  this.#pending.delete(reply.targetId);
  if (!lease.scope || !this.#current(session, lease)) return null;
  // Preserve the IEEE sign of zero through the JSON presentation bridge.
  return {...reply, ...lease.scope, ...(Object.is(reply.challengeRating, -0) ? {challengeRatingNegativeZero: true} : {})};
 }

 clear() {
  this.#pending.clear();
  this.#session = null;
  this.#peer = null;
 }
}
