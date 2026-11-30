import { loadDmCreatorTree } from '../../src/dm_creator_tree.js';

// JSON lines can expand every code unit to six bytes. Leave room for the
// scoped envelope under the existing 1 MiB bridge limit.
const fragmentLength = 96 * 1024;

export function* creatorTreeFrames(reply) {
  if (!reply.accepted) { yield reply; return; }
  const { result: { tree }, ...header } = reply;
  const encoded = JSON.stringify(tree);
  for (let start = 0, fragmentIndex = 0; start < encoded.length; fragmentIndex++) {
    let end = Math.min(start + fragmentLength, encoded.length);
    const tail = encoded.charCodeAt(end - 1);
    if (end < encoded.length && tail >= 0xd800 && tail <= 0xdbff) end--;
    yield { ...header, fragmentIndex, lastFragment: end === encoded.length, fragment: encoded.slice(start, end) };
    start = end;
  }
}

export async function creatorTreeReply(session, message, isCurrentConnection) {
  const { requestId, generation, areaId, actorId } = message;
  if (!Number.isSafeInteger(requestId) || requestId <= 0 || !isCurrentConnection()) return null;

  const world = session.world;
  let actor;
  try { actor = session.controlledActor(areaId, generation); }
  catch { return null; }
  if (actor.id !== actorId) return null;

  const permission = world.gameMasterPermission;
  const owns = () => isCurrentConnection() && !session.closed && session.phase === 'playing' &&
    session.areaReadySent && session.areaGeneration === generation && session.world === world &&
    world.areaId === areaId && world.localObjectId === actorId && world.registry.get(actorId) === actor &&
    actor.areaId === areaId && !actor.replicationRemoved && world.gameMasterPermission === permission;
  const reply = { kind: 'native-action-result', action: 'native-dm-creator-tree', requestId, generation, areaId, actorId };
  try {
    const tree = await loadDmCreatorTree({ session, isCurrent: owns });
    if (!owns()) return null;
    return tree === null ? { ...reply, accepted: false } : { ...reply, accepted: true, result: { tree } };
  } catch {
    return owns() ? { ...reply, accepted: false } : null;
  }
}
