'use strict';
// Compare completed host reports. A .native.dense.json can exist before a
// failed shutdown and cannot establish success by itself.
const fs = require('node:fs');
const path = require('node:path');
const {isDeepStrictEqual} = require('node:util');

const phases = ['idle', 'walk', 'orbit', 'busy'];
const fields = ['wall_ms', 'viewport_cpu_ms', 'viewport_gpu_ms'];
const customFields = ['prepare_ms', 'admission_ms', 'actor_ms', 'actor_match_ms', 'world_cpu_ms', 'world_gpu_ms'];
const stats = ['mean', 'p95', 'p99'];

function check(value, message) {
  if (!value) throw Error(message);
}

function parseArgs(args) {
  const options = args.filter(arg => arg.startsWith('--'));
  check(options.length <= 1 && options.every(arg => arg === '--instances=128' || arg === '--instances=129'),
    'Use --instances=128 or --instances=129 at most once');
  return {instances: options.length ? Number(options[0].split('=')[1]) : 128,
    files: args.filter(arg => !arg.startsWith('--'))};
}

function readRun(host, name, instances = 128) {
  check(instances === 128 || instances === 129, 'Expected 128 or 129 instances');
  const result = host.denseRendererCheck;
  check(host.success === true && host.nativeExit === 0 && result?.success === true &&
    typeof result.custom === 'boolean' && result.visits?.length === 2, name + ' needs a successful final host report');
  const visit = result.visits[0];
  const config = host.renderConfiguration;
  const performance = host.performanceConfiguration;
  check(!result.detailed_profiling && performance?.requested?.['detailed-profiling']?.value !== 'on',
    name + ' has diagnostic profiling enabled and cannot be used for frame comparisons');
  check(visit.travel?.success && visit.disabled_3d === result.custom && visit.interaction?.success &&
    visit.shadow_budget?.active === 4 && visit.shadow_budget.selected?.length === 4 &&
    visit.shadow_budget.selected.every(row => row.visible && row.shadow_enabled && row.admitted) &&
    visit.grass?.enabled && visit.busy?.particle_members === 336 &&
    config?.maximum_lights === 32 && config.point_shadow_lights === 4 && performance?.runtime,
    name + ' needs a four-shadow DensePerf run with interaction and travel');
  const settings = {screen: result.screen, width: visit.width, height: visit.height, vsync: visit.vsync,
    max_fps: visit.max_fps, focused: visit.focused, grass: [visit.grass.mode, visit.grass.density],
    runtime: performance.runtime, thread: performance.renderThread, config};
  const metrics = result.custom ? [...fields, ...customFields] : fields;
  const windows = phases.map(phase => {
    const full = phase === 'idle' ? visit : visit[phase];
    const where = name + ' ' + phase;
    check(full?.frames > 0 && Array.isArray(full.loads) &&
      full.loads.reduce((n, load) => n + load.frames, 0) === full.frames, where + ' has incomplete load counts');
    if (phase !== 'idle') check(full.success && full.shadow_min === 4 && full.shadow_max === 4,
      where + ' did not retain four active shadows');
    const match = full.loads.find(l => l.instances === instances && l.admitted_lights === 32 &&
      l.shadows === 4 && l.emitters === 336);
    const count = match?.frames ?? 0;
    const accepted = count >= 30 && 2 * count >= full.frames;
    // A homogeneous window stores its timings once at the top level.
    const matched = accepted ? (full.loads.length === 1 ? full : match) : null;
    for (const row of matched ? [full, matched] : [full]) {
      check(row.viewport_cpu_samples === row.frames && row.viewport_gpu_samples === row.frames &&
        (!result.custom || row.world_samples === row.frames), where + ' has missing CPU or GPU samples');
      for (const key of metrics) check(stats.every(s => Number.isFinite(row[key]?.[s]) && row[key][s] >= 0),
        where + ' lacks ' + key);
    }
    return {full, matched, count};
  });
  return {name, instances, settings, custom: result.custom, metrics, windows};
}

function median(values) {
  values.sort((a, b) => a - b);
  const center = (values.length - 1) / 2;
  return Number(((values[Math.floor(center)] + values[Math.ceil(center)]) / 2).toFixed(3));
}

function compare(runs) {
  check(runs.length >= 2 && new Set(runs.map(r => r.name)).size === runs.length, 'Provide distinct final reports');
  const {settings, instances} = runs[0];
  check(runs.every(run => run.instances === instances), 'Cannot mix requested instance counts');
  for (const run of runs) check(isDeepStrictEqual(run.settings, settings), 'Different client settings in ' + run.name);
  const samples = runs.map(run => ({name: run.name, custom: run.custom,
    phases: Object.fromEntries(phases.map((phase, i) => {
      const {count, full, matched} = run.windows[i];
      return [phase, {matched: count, total: full.frames, included: !!matched}];
    }))}));
  const byRenderer = {};
  for (const custom of [true, false]) {
    const set = runs.filter(r => r.custom === custom);
    check(set.length, 'Both custom and Godot reports are required');
    const outcome = {};
    for (const [i, phase] of phases.entries()) {
      const windows = set.map(r => r.windows[i]);
      const summarize = rows => rows.length ? Object.fromEntries(set[0].metrics.map(key =>
        [key, Object.fromEntries(stats.map(stat => [stat, median(rows.map(row => row[key][stat]))]))])) : null;
      const matched = windows.map(w => w.matched).filter(Boolean);
      outcome[phase] = {runs: set.length, included: matched.length,
        full: summarize(windows.map(w => w.full)), matched: summarize(matched)};
    }
    byRenderer[custom ? 'custom' : 'godot'] = outcome;
  }
  return {instances, settings, samples, byRenderer};
}

if (require.main === module) {
  try {
    const {files, instances} = parseArgs(process.argv.slice(2));
    const runs = files.map(file => readRun(JSON.parse(fs.readFileSync(file, 'utf8')), path.basename(file), instances));
    console.log(JSON.stringify(compare(runs), null, 2));
  } catch (error) {
    console.error(error.message);
    process.exitCode = 1;
  }
}
module.exports = {readRun, compare, parseArgs};
