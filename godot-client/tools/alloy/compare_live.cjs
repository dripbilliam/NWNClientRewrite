'use strict';

// node compare_live.cjs godot.json alloy.json [godot2.json alloy2.json ...]
// node compare_live.cjs --alloy-only before.json after.json [before2.json after2.json ...]
// Offline diagnostic of first-visit wall intervals, grouped by observed crowd.
const { readFileSync } = require('node:fs');

function requireData(ok, reason) {
  if (!ok) throw new Error(reason);
}
const positive = n => Number.isSafeInteger(n) && n > 0;

function visit(report, alloy) {
  const name = alloy ? 'Alloy' : 'Godot';
  const check = alloy ? report?.alloyLiveCheck : report?.denseRendererCheck;
  const v = check?.visits?.[0];
  requireData(report?.success === true && report.nativeExit === 0 && report.sourceUnchanged === true &&
    check?.success === true && check.step === 'disconnected' && v,
    name + ' requires a completed successful live check');
  requireData(positive(v.width) && positive(v.height), name + ' has invalid dimensions');
  if (alloy) {
    requireData(report.alloyRenderer === true && v.faults === 0 && v.skipped === 0, 'Invalid Alloy renderer visit');
    requireData(v.renderWidth === v.width && v.renderHeight === v.height, 'Alloy render resolution differs from output');
    requireData(v.shadows?.requested === 4 && v.shadows.boundMaps === 4 && v.shadowMin === 4 && v.shadowLights === 4,
      'Alloy requires four active point shadow maps');
  } else {
    requireData(check.custom === false && v.disabled_3d === false && !report.alloyRenderer, 'Expected the regular Godot renderer');
    requireData(v.shadow_budget?.maximum === 4 && v.shadow_budget.active === 4,
      'Godot requires four active point shadow maps');
  }
  return v;
}

function samples(p, phase, alloy) {
  const label = (alloy ? 'Alloy ' : 'Godot ') + phase;
  requireData(positive(p?.frames) && Array.isArray(p.crowd) && p.crowd.length === p.frames,
    label + ' requires one crowd sample per measured frame');
  const counts = new Map();
  const wall = [];
  for (const row of p.crowd) {
    requireData(Array.isArray(row) && row.length === 3 && positive(row[0]) &&
      Number.isSafeInteger(row[1]) && row[1] >= 0 && row[1] <= row[0] && positive(row[2]),
      label + ' has an invalid crowd sample');
    counts.set(row[0], (counts.get(row[0]) || 0) + 1);
    wall.push(row[2]);
  }
  if (alloy) {
    // Movement samples can be a strict subset of the continuous present window.
    requireData(p.shadow_min === 4 && positive(p.window_presents) && p.window_presents >= p.frames &&
      p.point_frames === p.window_presents, label + ' needs four point maps throughout the window');
    requireData(positive(p.instances_min) && positive(p.instances_max) &&
      [...counts.keys()].every(n => n >= p.instances_min && n <= p.instances_max),
      label + ' crowd differs from the reported instance range');
  } else {
    if (phase !== 'idle') {
      requireData(p.success === true, label + ' did not complete');
      requireData(p.shadow_min === 4 && p.shadow_max === 4, label + ' needs four point maps throughout the window');
    }
    requireData(Array.isArray(p.loads) && p.loads.length, label + ' is missing load counts');
    for (const load of p.loads) {
      requireData(load?.shadows === 4 && positive(load.frames) && counts.has(load.instances),
        label + ' requires valid load counts and four point maps');
      counts.set(load.instances, counts.get(load.instances) - load.frames);
    }
    requireData([...counts.values()].every(n => n === 0), label + ' crowd differs from the reported load counts');
  }
  const raw = summarize(wall);
  for (const key of Object.keys(raw)) {
    requireData(Number.isFinite(p.wall_ms?.[key]) && Math.abs(raw[key] - p.wall_ms[key]) < 1e-6,
      label + ' crowd differs from wall_ms.' + key);
  }
  return p.crowd;
}

function summarize(wall) {
  wall.sort((a, b) => a - b);
  return { mean: wall.reduce((sum, t) => sum + t, 0) / (1000 * wall.length),
    p95: wall[Math.ceil(wall.length * 0.95) - 1] / 1000, p99: wall[Math.ceil(wall.length * 0.99) - 1] / 1000 };
}

function gcd(a, b) {
  while (b) [a, b] = [b, a % b];
  return a;
}

function matched(cells, side, equivalent) {
  if (!equivalent) return null;
  // Every frame in a shared cell gets mass min(nG,nA) / nSide. Use a common
  // integer scale for exact nearest ranks, including hits right on 95% or 99%.
  let scale = 1n;
  for (const cell of cells) {
    const n = BigInt(cell[side].length);
    scale = (scale / gcd(scale, n)) * n;
  }
  const weighted = [];
  let total = 0;
  for (const cell of cells) {
    const times = cell[side];
    const weight = (scale / BigInt(times.length)) * BigInt(cell.mass);
    for (const us of times) weighted.push({ us, weight });
    total += times.reduce((sum, t) => sum + t, 0) * cell.mass / times.length;
  }
  weighted.sort((a, b) => a.us - b.us);
  function percentile(q) {
    const target = BigInt(q) * BigInt(equivalent) * scale;
    let cumulative = 0n;
    for (const { us, weight } of weighted) {
      cumulative += weight;
      if (100n * cumulative >= target) return us / 1000;
    }
  }
  return { mean: total / (1000 * equivalent), p95: percentile(95), p99: percentile(99) };
}

function comparePhase(left, right, phase, alloyOnly) {
  const [a, b] = alloyOnly ? ['before', 'after'] : ['godot', 'alloy'];
  const groups = new Map();
  const result = {};
  for (const [side, p] of Object.entries({ [a]: left, [b]: right })) {
    const rows = p.flatMap(visit => samples(phase === 'idle' && side === 'godot' ? visit : visit[phase], phase, side !== 'godot'));
    result[side] = { frames: rows.length, raw_wall_ms: summarize(rows.map(row => row[2])) };
    for (const [instances, active_npcs, us] of rows) {
      const key = instances + '/' + active_npcs;
      if (!groups.has(key)) groups.set(key, { instances, active_npcs, [a]: [], [b]: [] });
      groups.get(key)[side].push(us);
    }
  }
  const cells = [...groups.values()].sort((a, b) => a.instances - b.instances || a.active_npcs - b.active_npcs);
  for (const cell of cells) cell.mass = Math.min(cell[a].length, cell[b].length);
  const shared = cells.filter(cell => cell.mass);
  const equivalent = shared.reduce((sum, cell) => sum + cell.mass, 0);
  for (const side of [a, b]) {
    const row = result[side];
    row.shared_frames = shared.reduce((sum, cell) => sum + cell[side].length, 0);
    row.coverage = equivalent / row.frames;
    row.matched_wall_ms = matched(shared, side, equivalent);
  }
  return {
    equivalent_frames: equivalent,
    overlap: !equivalent ? 'none' : equivalent === result[a].frames && equivalent === result[b].frames ? 'full' : 'partial',
    ...result,
    populations: cells.map(c => ({ instances: c.instances, active_npcs: c.active_npcs,
      [a + '_frames']: c[a].length, [b + '_frames']: c[b].length, equivalent_frames: c.mass })),
  };
}

function compare(reports, alloyOnly) {
  requireData(reports.length >= 2 && reports.length % 2 === 0,
    alloyOnly ? 'Provide pairs of before and after Alloy reports' : 'Provide pairs of Godot and Alloy reports');
  const left = [], right = [];
  reports.forEach((report, i) => (i % 2 ? right : left).push(visit(report, alloyOnly || i % 2 === 1)));
  const { width, height } = left[0];
  requireData([...left, ...right].every(v => v.width === width && v.height === height), alloyOnly ? 'Alloy resolutions differ' : 'Godot and Alloy resolutions differ');
  const phases = {};
  for (const phase of ['idle', 'walk', 'orbit', 'busy']) phases[phase] = comparePhase(left, right, phase, alloyOnly);
  return { width, height, point_maps: 4, pairs: left.length,
    method: 'Each shared crowd cell contributes the smaller count, spread equally across all its frames per renderer. Coverage is equivalent frames divided by measured frames.',
    phases };
}

const compareLive = (...reports) => compare(reports, false);
const compareAlloy = (...reports) => compare(reports, true);
module.exports = { compareLive, compareAlloy };

if (require.main === module) {
  try {
    const alloyOnly = process.argv[2] === '--alloy-only';
    const paths = process.argv.slice(alloyOnly ? 3 : 2);
    requireData(new Set(paths.map(p => require('node:fs').realpathSync(p))).size === paths.length, 'Repeated input file');
    const reports = paths.map(path => JSON.parse(readFileSync(path, 'utf8').replace(/^\uFEFF/, '')));
    const inputs = paths.map(p => require('node:path').basename(p));
    console.log(JSON.stringify({ inputs, ...compare(reports, alloyOnly) }, null, 2));
  } catch (error) {
    console.error(error.message);
    process.exitCode = 1;
  }
}
