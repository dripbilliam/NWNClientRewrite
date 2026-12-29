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
  const hits = await replay(file, install, {
    digest:'1101186de5ab760214fdfe710db4eb7c2f1283a12ccdda9d91f156f88e087bad',
    packets:1016, generation:2, first:191, last:191
  });
  assert.equal(hits.length, 1);
  const [hit] = hits;
  assert.equal(hit.index, 191);
  assert.equal(hit.frame.message.damage[12], 1);
  assert.equal(hit.row.id, hit.local);
  return hit;
}

export async function receivedAttack(file, install) {
  const hits = await replay(file, install, {
    digest:'b939d5b41ad2e8fce8d143c345f537dbbe7d529458e21d867e1d82b3fb294074',
    packets:57, generation:1, first:28, last:36
  });
  assert.deepEqual(hits.map(h => [h.index, h.frame.message.minor, h.row.objectType]), [[28,5,5],[31,3,9]]);
  const [attack, damage] = hits;
  const m = attack.frame.message;
  assert.equal(m.sourceId, attack.local);
  assert.equal(m.sourceId, damage.frame.message.sourceId);
  assert.equal(m.targetId, damage.row.id);
  assert.equal(m.result, 3);
  assert.equal(m.confirmation, 18);
  assert.deepEqual(damage.frame.message.damage.filter(n => n > 0), [24]);
  assert.equal(damage.withdrawnAt, 36);
  assert.notEqual(attack.row.nativeLifetime, damage.row.nativeLifetime);
  return hits;
}

async function replay(file, install, {digest, packets, generation, first, last}) {
  const bytes = await readFile(file);
  assert.equal(createHash('sha256').update(bytes).digest('hex'), digest);
  const {wireMessages, states, connected} = JSON.parse(bytes);
  assert.ok(connected && states.at(-1).phase === 'closed' && wireMessages.length === packets);
  const module = await openLocalModule(install, path.join(install, 'data/nwm/Prelude.nwm'));
  const rules = await loadNetworkObjectRules(module);
  const world = new NetworkWorld();
  const build = {number:8193, revision:37, postfix:17};
  const objectRules = {...rules, objectState:id => world.registry.get(id)?.replicated};
  const ingress = receivedTextHost();
  const hits = [];
  for (let i = 0; i <= last; ++i) {
    const message = decodeServerGameMessage(Buffer.from(wireMessages[i], 'hex'),
      {clientBuild:build, serverBuild:build, objectRules});
    world.apply(message);
    if (i < first) continue;
    if (message.kind !== 'attack-feedback' && message.kind !== 'damage-feedback') {
      if (hits.length === 2) {
        const removed = world.registry.get(hits[1].row.id).replicationRemoved;
        assert.equal(removed, i === last);
        if (removed) hits[1].withdrawnAt = i;
      }
      continue;
    }
    const local = world.localObjectId;
    assert.ok(states.some(s => s.areaGeneration === generation && s.world.areaId === world.areaId &&
      s.world.localObjectId === local));
    const frames = [];
    ingress.receive({world}, 1, generation, message, frame => frames.push(frame));
    assert.deepEqual(ingress.report, {});
    assert.equal(frames.length, 1);
    const frame = frames[0];
    assert.equal(frame.kind, 'ui-protocol');
    assert.equal(frame.generation, generation);
    const target = world.registry.get(message.kind === 'attack-feedback' ? message.sourceId : message.targetId);
    const row = world.entityDisclosures.transportRow(target, ingress.identities.object(target));
    assert.ok(!row.replicationRemoved && row.areaId === world.areaId);
    assert.deepEqual(frame.message.nativeFloatyTargets, {connection:1, generation,
      areaId:world.areaId, sources:[{id:row.id, areaId:row.areaId, objectType:row.objectType,
        nativeLifetime:row.nativeLifetime, knownLifetime:row.clientKnownLifetime}]});
    hits.push(structuredClone({index:i, local, frame, row}));
  }
  return hits;
}
