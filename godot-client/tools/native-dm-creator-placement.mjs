import { DM_PERMISSION_SOURCE } from '../../src/network_dm_permission.js';
import { dmCreatureRequest, dmEncounterRequest, dmItemRequest, dmPlaceableRequest, dmPortalRequest, dmTriggerRequest, dmWaypointRequest } from '../../src/network_dm_placement.js';

const placements = new Map([
  [5, dmCreatureRequest], [6, dmItemRequest], [7, dmTriggerRequest], [9, dmPlaceableRequest],
  [12, dmWaypointRequest], [13, dmEncounterRequest], [15, dmPortalRequest]
]);
const recipientTypes = new Map([[6, [5, 9]], [7, [9, 10]]]);

export function creatorPaletteAdmission(session, actor, requestId, tree) {
  const area = session.world.registry.get(session.world.areaId);
  if (area?.objectType !== 4 || area.replicationRemoved) return null;
  const templates = new Map([...placements.keys()].map(type => [type, new Set()]));
  const pending = [...tree];
  while (pending.length) {
    const row = pending.pop();
    if (row.kind === 'folder') {
      for (const child of row.children) pending.push(child);
    } else if (typeof row.resref === 'string') {
      const expectsName = row.type === 12 || row.type === 15;
      if (expectsName === (row.resref === '')) templates.get(row.type)?.add(row.resref);
    }
  }
  return {
    requestId, generation: session.areaGeneration, areaId: session.world.areaId, actorId: actor.id,
    world: new WeakRef(session.world), actor: new WeakRef(actor), area: new WeakRef(area),
    permission: new WeakRef(session.world.gameMasterPermission), templates, commitSerial: 0
  };
}

export async function submitDmCreatorPlacement(session, admission, message, isCurrent) {
  const { requestId, commitSerial, generation, areaId, actorId, objectType, resref, name, position, creaturePosition, targetId, targetLifetime } = message;
  if (!admission || !isCurrent() || requestId !== admission.requestId || generation !== admission.generation ||
      areaId !== admission.areaId || actorId !== admission.actorId || !admission.templates.get(objectType)?.has(resref) ||
      !Number.isSafeInteger(commitSerial) || commitSerial <= admission.commitSerial) return false;

  let actor;
  try { actor = session.controlledActor(areaId, generation); }
  catch { return false; }
  const world = session.world;
  const permission = world.gameMasterPermission;
  const area = world.registry.get(areaId);
  if (world !== admission.world.deref() || actor !== admission.actor.deref() || permission !== admission.permission.deref() ||
      area !== admission.area.deref() || area?.objectType !== 4 || area.replicationRemoved ||
      permission?.source !== DM_PERMISSION_SOURCE || permission.permission !== 1) return false;

  if (targetId !== undefined) {
    const kinds = recipientTypes.get(objectType);
    if (!kinds || !Number.isInteger(targetId) || targetId < 0 || targetId > 0xffffffff ||
        !Number.isSafeInteger(targetLifetime) || targetLifetime < 1) return false;
    const recipient = world.registry.get(targetId);
    if (!recipient || recipient.id !== targetId || !kinds.includes(recipient.objectType) ||
        recipient.areaId !== areaId || recipient.replicationRemoved || recipient.destroyed ||
        world.entityDisclosures.token(recipient) !== targetLifetime) return false;
  }

  let packet;
  try {
    packet = placements.get(objectType)({ areaId, position, creaturePosition, targetId, resref, name });
  } catch { return false; }
  if (!isCurrent()) return false;
  admission.commitSerial = commitSerial;
  await session.peer.sendGameMessage(packet);
  return true;
}
