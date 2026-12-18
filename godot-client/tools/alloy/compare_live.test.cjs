'use strict';

const test = require('node:test');
const assert = require('node:assert/strict');
const { compareLive, compareAlloy } = require('./compare_live.cjs');

function phase(rows, alloy) {
  const frames = rows.length;
  const times = rows.map(r => r[2]).sort((a, b) => a - b);
  const instances = rows.map(r => r[0]);
  const p = { frames, crowd: rows.map(r => r.slice()), shadow_min: 4, wall_ms: {
    mean: times.reduce((a, b) => a + b, 0) / (frames * 1000),
    p95: times[Math.ceil(frames * .95) - 1] / 1000, p99: times[Math.ceil(frames * .99) - 1] / 1000 } };
  if (alloy) return { ...p, window_presents: frames + 2, point_frames: frames + 2,
    instances_min: Math.min(...instances), instances_max: Math.max(...instances) };
  return { ...p, success: true, shadow_max: 4, loads: [...new Set(instances)].map(n =>
    ({ instances: n, frames: instances.filter(i => i === n).length, shadows: 4 })) };
}

function fixtures(g = [[128, 0, 12000], [128, 8, 10500]], a = g) {
  const size = { width: 1280, height: 800 };
  const visit = { ...size, ...phase(g, false), disabled_3d: false, shadow_budget: { maximum: 4, active: 4 } };
  const other = { ...size, renderWidth: 1280, renderHeight: 800, faults: 0, skipped: 0,
    shadows: { requested: 4, boundMaps: 4 }, shadowMin: 4, shadowLights: 4, idle: phase(a, true) };
  for (const name of ['walk', 'orbit', 'busy']) {
    visit[name] = phase(g, false);
    other[name] = phase(a, true);
  }
  const ok = { success: true, step: 'disconnected' };
  return [{ success: true, nativeExit: 0, sourceUnchanged: true, denseRendererCheck: { ...ok, custom: false, visits: [visit] } },
    { success: true, nativeExit: 0, sourceUnchanged: true, alloyRenderer: true, alloyLiveCheck: { ...ok, visits: [other] } }];
}

test('before and after use Alloy validation on both sides and keep different cohorts separate', () => {
  const [godot, before] = fixtures([[128, 10, 19000]], [[128, 10, 20000], [128, 15, 21000]]);
  const after = fixtures([[128, 10, 19000]], [[128, 15, 16500], [129, 10, 15000]])[1];
  const { phases } = compareAlloy(before, after);
  for (const p of Object.values(phases)) {
    assert.equal(p.equivalent_frames, 1);
    assert.equal(p.before.matched_wall_ms.mean, 21);
    assert.equal(p.after.matched_wall_ms.mean, 16.5);
    assert.equal(p.populations[0].before_frames, 1);
    assert.equal(p.populations[0].after_frames, 0);
  }
  assert.throws(() => compareAlloy(godot, after), /Alloy/);
  before.alloyLiveCheck.visits[0].idle.point_frames--;
  assert.throws(() => compareAlloy(before, after), /four point maps/);
});

test('pooled reports match across runs and reject inconsistent sources or resolutions', () => {
  const one = fixtures([[128, 12, 10000]], [[127, 10, 20000]]);
  const two = fixtures([[127, 10, 12000]], [[128, 12, 18000]]);
  const { phases, pairs } = compareLive(...one, ...two);
  assert.equal(pairs, 2);
  assert.equal(phases.busy.equivalent_frames, 2);
  assert.equal(phases.walk.godot.matched_wall_ms.mean, 11);
  assert.equal(phases.idle.alloy.matched_wall_ms.mean, 19);
  assert.throws(() => compareLive(...one, two[0]), /pairs/);
  assert.throws(() => compareLive(...one, { ...two[0], sourceUnchanged: false }, two[1]), /Godot/);
  assert.throws(() => compareLive(...one, two[0], { ...two[1], nativeExit: 1 }), /Alloy/);
  two[0].denseRendererCheck.visits[0].width++;
  assert.throws(() => compareLive(...one, ...two), /resolutions/);
});

test('all four phases include stationary frames and allow longer shadow observation windows', () => {
  const { phases } = compareLive(...fixtures());
  assert.deepEqual(Object.keys(phases), ['idle', 'walk', 'orbit', 'busy']);
  for (const p of Object.values(phases)) {
    assert.equal(p.overlap, 'full');
    assert.equal(p.equivalent_frames, 2);
    assert.equal(p.godot.coverage, 1);
    assert.deepEqual(p.godot.matched_wall_ms, { mean: 11.25, p95: 12, p99: 12 });
    assert.deepEqual(p.alloy.matched_wall_ms, p.alloy.raw_wall_ms);
  }
});

test('each common cell contributes the smaller count, including slow frames from larger populations', () => {
  const g = [[128, 8, 10000], [128, 8, 30000], [129, 8, 50000], [128, 7, 99000]];
  const a = [[129, 8, 20000], [128, 8, 8000], [129, 8, 40000]];
  const { busy } = compareLive(...fixtures(g, a)).phases;
  assert.equal(busy.overlap, 'partial');
  assert.equal(busy.equivalent_frames, 2);
  assert.equal(busy.godot.shared_frames, 3);
  assert.equal(busy.godot.coverage, 0.5);
  assert.equal(busy.alloy.coverage, 2 / 3);
  assert.deepEqual(busy.godot.matched_wall_ms, { mean: 35, p95: 50, p99: 50 });
  assert.deepEqual(busy.alloy.matched_wall_ms, { mean: 19, p95: 40, p99: 40 });
  assert.equal(busy.godot.raw_wall_ms.p99, 99);
  assert.deepEqual(busy.populations.map(c => [c.instances, c.active_npcs, c.godot_frames, c.alloy_frames, c.equivalent_frames]),
    [[128, 7, 1, 0, 0], [128, 8, 2, 1, 1], [129, 8, 1, 2, 1]]);
  assert.deepEqual(compareLive(...fixtures(g.reverse(), a.reverse())).phases.busy, busy);
});

test('weighted nearest ranks keep the 95 percent boundary and the upper tail', () => {
  const g = [...Array(19).fill([128, 4, 1000]), [128, 4, 100000]];
  const { walk } = compareLive(...fixtures(g, [[128, 4, 2000]])).phases;
  assert.deepEqual(walk.godot.matched_wall_ms, { mean: 5.95, p95: 1, p99: 100 });
  assert.equal(walk.godot.shared_frames, 20);
  assert.equal(walk.equivalent_frames, 1);
});

test('no overlap reports both populations and no matched timings', () => {
  const { orbit } = compareLive(...fixtures([[128, 1, 1000]], [[128, 2, 1000]])).phases;
  assert.equal(orbit.overlap, 'none');
  assert.equal(orbit.equivalent_frames, 0);
  assert.equal(orbit.populations.length, 2);
  for (const row of [orbit.godot, orbit.alloy]) {
    assert.equal(row.coverage, 0);
    assert.equal(row.shared_frames, 0);
    assert.equal(row.matched_wall_ms, null);
  }
});

test('rejects incomplete checks, wrong paths, resolutions, and gaps in four-map activity', () => {
  for (const mutate of [
    (g, a, host) => host.success = false,
    (g, a, host) => host.denseRendererCheck.custom = true,
    (g, a, host, other) => other.alloyLiveCheck.success = false,
    (g, a) => a.faults = 1, (g, a) => a.renderWidth = 640, g => g.height++,
    g => g.shadow_budget.active--, g => g.walk.shadow_min--, g => g.busy.loads[0].shadows--,
    (g, a) => a.shadows.requested--, (g, a) => a.idle.point_frames--, (g, a) => a.orbit.shadow_min--,
  ]) {
    const [host, other] = fixtures();
    mutate(host.denseRendererCheck.visits[0], other.alloyLiveCheck.visits[0], host, other);
    assert.throws(() => compareLive(host, other), /Godot|Alloy/);
  }
});

test('rejects lost or malformed samples and inconsistencies with original timing or load summaries', () => {
  for (const mutate of [
    g => delete g.crowd, g => g.busy.crowd.pop(), g => g.orbit.loads[0].frames++,
    g => g.walk.crowd[0][1] = -1, g => g.walk.crowd[0][1] = 129,
    g => g.walk.crowd[0][0] = 1.5, g => g.walk.crowd[0].push(1),
    (g, a) => a.walk.crowd[0][2] = 0, (g, a) => a.busy.crowd[0][2] = Infinity,
    (g, a) => a.idle.crowd[0][2]++, (g, a) => a.orbit.frames++,
    (g, a) => a.walk.instances_min++, (g, a) => a.idle.wall_ms.p99++,
  ]) {
    const [host, other] = fixtures();
    mutate(host.denseRendererCheck.visits[0], other.alloyLiveCheck.visits[0]);
    assert.throws(() => compareLive(host, other), /Godot|Alloy/);
  }
});
