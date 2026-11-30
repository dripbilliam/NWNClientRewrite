import { normalizeOrientation } from './combat_lifecycle.js';
import { OBJECT_INVALID } from './game_object_array.js';
import { encodeGffText } from './gff_text.js';
import { NativeMessageWriter } from './native_message.js';
import { selectionReference } from './network_character_selection.js';

const finiteTriplet = value => Array.isArray(value) && value.length === 3 &&
  value.every(component => typeof component === 'number' && Number.isFinite(Math.fround(component)));

function creatorPacket(minor, objectIds, components, writeTemplate) {
  if (!objectIds.every(id => Number.isInteger(id) && id >= 0 && id <= 0xffffffff && id !== OBJECT_INVALID)) {
    throw new Error('Invalid native Creator object ID');
  }
  const writer = new NativeMessageWriter(1);
  writer.create(32, 0xffffffff, 1);
  for (const id of objectIds) writer.raw(id, 4);
  for (const component of components) writer.writeFloat(component);
  writeTemplate(writer);
  writer.setPrefix(Uint8Array.of(112, 31, minor));
  return Uint8Array.from(writer.getWriteMessage().data);
}

function placementRequest(minor, areaId, position, resref) {
  if (!finiteTriplet(position)) throw new Error('Invalid native Creator point');
  return creatorPacket(minor, [areaId], position, writer => writer.writeCResRef(selectionReference(resref)));
}

// Stock 7bd200 writes the current area, full point, and selected template.
export function dmCreatureRequest({ areaId, position, resref }) {
  return placementRequest(10, areaId, position, resref);
}

// Stock 7bd300 sends just the point and Encounter template.
export function dmEncounterRequest({ areaId, position, resref }) {
  return placementRequest(14, areaId, position, resref);
}

// Stock 7bc030 and 7bd400 send mutually exclusive recipient and point layouts.
export function dmItemRequest({ areaId, position, targetId, resref }) {
  return targetId === undefined ? placementRequest(11, areaId, position, resref) :
    creatorPacket(128, [targetId], [], writer => writer.writeCResRef(selectionReference(resref)));
}

// Stock 7bd810 includes both the active area and the trap recipient.
export function dmTriggerRequest({ areaId, position, targetId, resref }) {
  return targetId === undefined ? placementRequest(12, areaId, position, resref) :
    creatorPacket(19, [areaId, targetId], [], writer => writer.writeCResRef(selectionReference(resref)));
}

function namedPointRequest(minor, { areaId, position, name }) {
  if (!finiteTriplet(position) || typeof name !== 'string' || name.includes('\0') || (minor === 15 && !name)) {
    throw new Error('Invalid native Creator name or point');
  }
  const bytes = encodeGffText(name);
  return creatorPacket(minor, [areaId], position, writer => writer.writeStringBytes(bytes));
}

// Stock 7bd9d0 and 7bd700 write the full dialog CExoString.
export const dmWaypointRequest = options => namedPointRequest(13, options);
export const dmPortalRequest = options => namedPointRequest(15, options);

export function dmPlaceableRequest({ areaId, position, creaturePosition, resref }) {
  if (!finiteTriplet(position) || !finiteTriplet(creaturePosition)) throw new Error('Invalid native placeable location');
  const [x, y] = position.map(Math.fround);
  const dx = Math.fround(x - Math.fround(creaturePosition[0]));
  const dy = Math.fround(y - Math.fround(creaturePosition[1]));
  const squared = Math.fround(Math.fround(dx * dx) + Math.fround(dy * dy));
  if (!Number.isFinite(squared)) {
    throw new Error('Invalid native placeable orientation');
  }
  // Stock 7bd500 passes its XY displacement to the shared normalizer.
  const [forwardX, , negativeForwardY] = normalizeOrientation([dx, 0, -dy]);
  const orientation = squared === 0 ? [1, 0, 0] : [forwardX, -negativeForwardY, 0];
  return creatorPacket(16, [areaId], [...position, ...orientation], writer => writer.writeCResRef(selectionReference(resref)));
}
