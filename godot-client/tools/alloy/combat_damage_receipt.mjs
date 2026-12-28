// The packet stream is an original server capture. The isolated connection
// and both disclosure tokens belong to this run of the current client.
import assert from 'node:assert/strict';
import {createHash} from 'node:crypto';
import {readFile} from 'node:fs/promises';
import path from 'node:path';
import {decodeServerGameMessage} from '../../../src/network_game_messages.js';
import {loadNetworkObjectRules} from '../../../src/network_object_rules.js';
import {NetworkWorld} from '../../../src/network_world.js';
import {openLocalModule} from '../../../scripts/local-module.mjs';
import {receivedTextHost} from '../native-script-floating-received-fixture.mjs';

export async function receivedDamage(file, install) {
  const bytes = await readFile(file);
  assert.equal(createHash('sha256').update(bytes).digest('hex'),
    '1101186de5ab760214fdfe710db4eb7c2f1283a12ccdda9d91f156f88e087bad');
  const {wireMessages, states, connected} = JSON.parse(bytes);
  assert.ok(connected && states.at(-1).phase === 'closed' && wireMessages.length === 1016);
  const module = await openLocalModule(install, path.join(install, 'data/nwm/Prelude.nwm'));
  const rules = await loadNetworkObjectRules(module);
  const world = new NetworkWorld();
  const build = {number:8193, revision:37, postfix:17};
  const objectRules = {...rules, objectState:id => world.registry.get(id)?.replicated};
  const ingress = receivedTextHost();
  for (let i = 0; i <= 191; ++i) {
    const message = decodeServerGameMessage(Buffer.from(wireMessages[i], 'hex'),
      {clientBuild:build, serverBuild:build, objectRules});
    world.apply(message);
    if (message.kind !== 'damage-feedback') continue;
    assert.equal(i, 191);
    assert.equal(message.targetId, world.localObjectId);
    assert.equal(message.damage[12], 1);
    const state = states.find(s => s.areaGeneration === 2 && s.world.areaId === world.areaId);
    assert.equal(state.world.localObjectId, message.targetId);
    const frames = [];
    ingress.receive({world}, 1, state.areaGeneration, message, frame => frames.push(frame));
    assert.deepEqual(ingress.report, {});
    assert.equal(frames.length, 1);
    const frame = frames[0];
    assert.equal(frame.kind, 'ui-protocol');
    assert.equal(frame.generation, state.areaGeneration);
    const target = world.registry.get(message.targetId);
    const row = world.entityDisclosures.transportRow(target, ingress.identities.object(target));
    assert.ok(!row.replicationRemoved && row.areaId === world.areaId && row.objectType === 5);
    assert.deepEqual(frame.message.nativeFloatyTargets, {connection:1, generation:frame.generation,
      areaId:world.areaId, sources:[{id:row.id, areaId:row.areaId, objectType:row.objectType,
        nativeLifetime:row.nativeLifetime, knownLifetime:row.clientKnownLifetime}]});
    return {frame, row};
  }
  throw Error('Missing original CC3 packet.');
}
