// Run after director_capture_check.gd. Read-only check of one DensePerf visit.
// Accept a takes directory, never a private network recording.
import assert from 'node:assert/strict';
import { createHash } from 'node:crypto';
import { readFileSync, readdirSync, existsSync } from 'node:fs';
import { join } from 'node:path';

const root = process.argv[2] ?? '.cache/director-dense';
const json = file => JSON.parse(readFileSync(file, 'utf8'));
const captures = readdirSync(root).map(dir => join(root, dir, 'manifest.json'))
  .filter(existsSync).map(json).filter(m => m.complete && m.source === 'private_area_check');
const take = captures.find(m => m.take_id === process.argv[3]);
assert.equal(take?.mode, 'take', 'Specify the private take ID as the second argument');
const snapshot = captures.find(m => m.area_visit_id === take.area_visit_id && m.mode === 'snapshot');
assert.ok(snapshot, 'No matching snapshot');
for (const m of [snapshot, take]) {
  const file = name => join(root, m.take_id, name);
  assert.equal(m.format, 'nwnanalog.director');
  assert.equal(m.version, 1);
  assert.equal(m.ended_by, m.mode === 'snapshot' ? 'snapshot' : 'stop');
  assert.equal(m.duration_us, m.mode === 'snapshot' ? 0 : 750000);
  assert.deepEqual(m.dropped_intervals, []);
  for (const name of ['initial.json','events.jsonl','resources.json']) {
    const source = readFileSync(file(name));
    assert.equal(createHash('sha256').update(source).digest('hex'), m.hashes[name]);
    assert.doesNotMatch(source.toString(), /"(?:password|cdkey|account|connection|chat|playerId|objectId|nativeLifetime|knownLifetime|replicated|input|traffic)"\s*:/i);
  }
  const initial = json(file('initial.json'));
  assert.equal(initial.last_seq, 0);
  assert.equal(initial.t_us, 0);
  const ids = new Map(initial.objects.map(o => [o.id, o]));
  const seen = new Set(ids.keys());
  assert.equal(seen.size, initial.objects.length);
  const objects = kind => [...ids.values()].filter(o => o.kind === kind);
  const labels = () => objects('actor').map(x => x.data.modelName).sort();
  assert.deepEqual(labels(), ['Corin Ash','Iria Vale']);
  const tiles = objects('tile');
  assert.equal(new Set(tiles.map(o => o.data.index)).size, 100);
  assert.equal(new Set(tiles.map(o => o.data.orientation)).size, 4);
  assert.equal(objects('prop').length, 80);
  assert.equal(objects('piece').length, 30);
  const lamps = objects('light').filter(o => o.data.colour.some(x => x > 0));
  assert.equal(lamps.length, 48);
  assert.equal(new Set(lamps.map(o => o.data.position.join(','))).size, 48);
  assert.equal(objects('environment').length, 1);
  const environment = objects('environment')[0].data;
  assert.ok(environment.ambient.some(x => x > 0) && environment.diffuse.some(x => x > 0));
  assert.equal(m.presented_updates, m.mode === 'snapshot' ? 1 : 16);
  const catalog = json(file('resources.json')).resources;
  assert.equal(catalog.length, m.resource_count);
  const resources = new Map(catalog.map(r => [r.id,r]));
  for (const r of catalog) {
    assert.match(r.sha256, /^[0-9a-f]{64}$/);
    assert.ok(r.dependencies.every(dep => resources.has(dep)));
  }
  const pose = value => {
    if (!value) return;
    assert.equal(value.space, 'world');
    assert.ok(Math.abs(Math.hypot(...value.rotation)-1) < 0.0001);
    assert.ok(value.position.every(Number.isFinite));
  };
  initial.objects.forEach(o => pose(o.pose));
  const events = readFileSync(file('events.jsonl'),'utf8').split('\n').filter(Boolean).map(JSON.parse);
  assert.equal(events.length, m.last_seq);
  if (m.mode === 'snapshot') {
    assert.equal(events.length, 0);
    assert.equal(m.duration_us, 0);
    continue;
  }
  assert.ok(objects('run').some(o => o.data.clip === 'walk' && o.data.phase_us > 0));
  const first = objects('actor').find(o => o.data.modelName === 'Iria Vale');
  let seq = 0, clock = 0, distance = 0;
  const counts = {};
  for (const { t_us, seq: index, kind, id, data } of events) {
    assert.equal(index, ++seq);
    assert.ok(t_us >= clock && t_us <= m.duration_us);
    clock = t_us;
    counts[kind] = (counts[kind] || 0) + 1;
    const [channel, operation] = kind.split('.');
    if (operation === 'start') {
      assert.ok(!seen.has(id));
      seen.add(id);
      ids.set(id,{kind:channel,id,data});
    } else {
      const current = ids.get(id);
      assert.ok(current, 'Unknown or expired ' + id);
      if (kind === 'pose') {
        pose(data);
        if (id === first.id) distance = Math.max(distance, data.position[1] - first.pose.position[1]);
      } else if (kind !== 'animation.event') {
        assert.equal(channel, current.kind);
        if (operation === 'stop') ids.delete(id);
        else { assert.equal(operation,'update'); current.data = data; }
      }
    }
  }
  assert.deepEqual(m.sample_counts, counts);
  assert.ok(distance > .25);
  assert.ok(!ids.has(first.id));
  assert.deepEqual(labels(), ['Corin Ash','Néa Vale']);
  assert.equal(objects('piece').length, 30);
  for (const piece of objects('piece')) assert.ok(ids.has(piece.data.owner));
  console.log({ snapshot:snapshot.take_id, take:m.take_id, seq, distance, labels:labels(), resources:resources.size });
}
