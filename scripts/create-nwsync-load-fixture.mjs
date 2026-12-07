import assert from 'node:assert/strict';
import { createHash } from 'node:crypto';
import { mkdir, readFile, writeFile } from 'node:fs/promises';
import path from 'node:path';

import { decodeNWSyncBlob } from '../electron/nwsync_content.mjs';
import { NWSyncReader } from '../electron/nwsync_reader.mjs';
import { parse2da } from '../src/area.js';
import { parseGff } from '../src/gff.js';
import { gffField as field, gffRecord, typedGff, writeGff } from '../src/gff_writer.js';
import { NCS_OP, parseNcs } from '../src/ncs.js';
import { decodeResourceText } from '../src/resource_archive.js';
import { OracleScript } from './native-oracle-data.mjs';

const B = v => field(0, v), W = v => field(2, v), H = v => field(3, v), D = v => field(4, v);
const I = v => field(5, v), F = v => field(8, v), S = v => field(10, v), R = v => field(11, v);
const T = v => field(12, v), L = v => field(15, v);
const call = (name, ...args) => ({call: name, args});
const self = {self: true};
const sha = (bytes, algorithm = 'sha256') => createHash(algorithm).update(bytes).digest('hex');
const ruleTables = ['placeables', 'appearance', 'visualeffects', 'baseitems', 'genericdoors', 'doortypes', 'progfx'];

export const syncLoadRoom = {key: 'sync_load', name: 'NWSync Load Lab', entry: 'sync_load_in'};

const motionProbe = {
  index: 1, tag: 'sync_motion_probe', name: 'NWSync Motion Probe', startDelaySeconds: 1,
  startTag: 'sync_motion_start', endTag: 'sync_motion_end', start: [37, 30], end: [37, 23],
};

// Matches the zero-local continuation used by the private Hub scripts.
class LoadLabScript extends OracleScript {
  expr(node) {
    if (!node?.floatAtLeast) return super.expr(node);
    this.expr(node.floatAtLeast[0]);
    this.expr({float: node.floatAtLeast[1]});
    this.byte(NCS_OP.GEQ, 0x21);
  }

  continuation(name, argument, body) {
    this.byte(NCS_OP.STORESTATE, 16);
    this.i32(0);
    this.i32(0);
    const jump = this.code.length;
    this.byte(NCS_OP.JMP, 0);
    this.i32(0);
    body();
    this.byte(NCS_OP.RETN, 0);
    this.patchBranch(jump, this.code.length);
    this.expr(argument);
    const action = this.api.get(name);
    assert.deepEqual(action.args.map(arg => arg.type), [name === 'AssignCommand' ? 'object' : 'float', 'action']);
    this.byte(NCS_OP.ACTION, 0, action.id >>> 8, action.id & 255, 2);
  }
}

export function buildNwsyncEntryMotionScripts(api, delay) {
  const entering = call('GetEnteringObject');
  const busy = 'SYNC_MOTION_BUSY';
  const begin = new LoadLabScript(api);
  begin.ifThen(call('GetIsPC', entering), () => {
    begin.ifThen(call('GetLocalInt', self, busy), () => {}, () => {
      begin.statement(call('SetLocalInt', self, busy, 1));
      begin.continuation('DelayCommand', {float: motionProbe.startDelaySeconds}, () => {
        begin.statement(call('ExecuteScript', 'sync_motion_walk', self));
      });
    });
    begin.ifThen(call('GetLocalInt', self, 'SYNC_WALK_ARMED'), () => {}, () => {
      begin.statement(call('SetLocalInt', self, 'SYNC_WALK_ARMED', 1));
      begin.statement(call('SendMessageToPC', entering, 'NPC wandering starts after the ' + delay + '-second loading window.'));
      begin.continuation('DelayCommand', {float: delay}, () => {
        begin.statement(call('SetLocalInt', self, 'SYNC_WALKING', 1));
      });
    });
  });

  const walk = new LoadLabScript(api);
  const actor = call('GetObjectByTag', motionProbe.tag, 0);
  const start = call('GetWaypointByTag', motionProbe.startTag);
  const end = call('GetWaypointByTag', motionProbe.endTag);
  function walkTo(waypoint) {
    walk.continuation('AssignCommand', actor, () => {
      walk.statement(call('ClearAllActions', 0, self));
      walk.statement(call('ActionMoveToLocation', call('GetLocation', waypoint), 0));
    });
  }
  walk.ifThen(call('GetIsObjectValid', actor), () => {
    walk.ifThen(call('GetIsObjectValid', start), () => {
      walk.ifThen(call('GetIsObjectValid', end), () => {
        // Use the start marker when the probe is already near the end.
        const fromEnd = call('GetDistanceBetween', actor, end);
        walk.ifThen({floatAtLeast: [fromEnd, 3.5]}, () => walkTo(end), () => walkTo(start));
      });
    });
  });
  walk.continuation('DelayCommand', {float: 6}, () => {
    walk.statement(call('SetLocalInt', self, busy, 0));
  });
  return [['sync_walk_begin', begin], ['sync_motion_walk', walk]];
}

function capturedWorld(timeline) {
  const objects = new Map();
  const actorEffects = new Map();
  let area, start, end, connection, generation;
  for (const line of timeline.toString('utf8').trim().split('\n')) {
    const event = JSON.parse(line);
    if (event.kind !== 'frame') continue;
    const frame = event.value;
    if (frame.kind === 'raw-world-begin' && frame.data.bridgeMode !== 'delta') {
      if (area && frame.data.area?.id !== area.id) break;
      area ??= frame.data.area;
      connection ??= frame.connection;
      generation ??= frame.generation;
      start ??= event.at;
    }
    if (!area || frame.connection !== connection || frame.generation !== generation) continue;
    end = event.at;
    if (frame.kind === 'raw-world-begin') {
      if (frame.data.bridgeMode !== 'delta') objects.clear();
      for (const id of frame.data.removedObjectIds ?? []) objects.delete(id);
    }
    if (frame.kind === 'raw-world-chunk') {
      for (const object of frame.objects) objects.set(object.id, object);
    }
    if (frame.kind === 'raw-visual-events') {
      for (const effect of frame.events) {
        if (effect.kind !== 'loop') continue;
        const active = actorEffects.get(effect.id) ?? [];
        for (const change of effect.changes) {
          if (change.visualId === 65535) continue;
          if (change.action === 'A') active.push(change.visualId);
          else if (change.action === 'R') {
            const index = active.indexOf(change.visualId);
            if (index >= 0) active.splice(index, 1);
          } else throw Error('Unrecognized captured effect update');
        }
        actorEffects.set(effect.id, active);
      }
    }
  }
  assert(area && area.width === 8 && area.height === 6 && area.tiles.length === 48);
  return {area, objects, actorEffects, delay: Math.ceil((end - start) / 1000)};
}

async function matchInstalledRules(capture, recorded, directory) {
  const recordedRules = new Map();
  for (const name of ruleTables) {
    const entry = recorded.resources[name + ':2017'];
    if (!entry || entry.missing) continue;
    assert.match(entry.sha256, /^[a-f0-9]{64}$/);
    const bytes = await readFile(path.join(capture, 'objects', entry.sha256));
    assert.equal(sha(bytes), entry.sha256);
    recordedRules.set(name, sha(bytes, 'sha1'));
  }
  const { DatabaseSync } = await import('node:sqlite');
  const db = new DatabaseSync(path.join(directory, 'nwsyncmeta.sqlite3'), {readOnly: true});
  let matches;
  try {
    const manifests = db.prepare('SELECT DISTINCT manifest_sha1 FROM manifest_resrefs WHERE resref=? AND restype=2017 AND resref_sha1=?');
    // These three overrides distinguish the captured content from the stock install.
    for (const name of ['placeables', 'appearance', 'visualeffects']) {
      assert(recordedRules.has(name), 'Capture is missing ' + name);
      const candidates = new Set(manifests.all(name, recordedRules.get(name)).map(row => row.manifest_sha1));
      matches = matches ? matches.intersection(candidates) : candidates;
    }
  } finally { db.close(); }
  assert.equal(matches.size, 1, 'Could not uniquely identify the installed recording manifest');
  const [manifest] = matches;
  const reader = new NWSyncReader(directory);
  try {
    const catalog = await reader.manifest(manifest);
    assert(catalog?.entries?.length);
    const inventory = await reader.inventory();
    assert(catalog.entries.every(entry => inventory.has(entry.hash)), 'The selected manifest is incomplete in local SQLite');
    const tables = new Map();
    for (const [name, expected] of recordedRules) {
      const entry = catalog.catalog.get(name + ':2017');
      if (!entry) continue;
      assert.equal(entry.hash, expected, name + ' differs from the captured rule table');
      const encoded = await reader.blob(entry.hash);
      assert(encoded, 'Missing SQLite payload for ' + name);
      const bytes = encoded.subarray(0, 4).toString('ascii') === 'NSYC'
        ? await decodeNWSyncBlob(encoded, {decompressZstd: (data, size) => reader.decompress(data, size)})
        : encoded;
      assert.equal(sha(bytes, 'sha1'), entry.hash);
      tables.set(name, {bytes, rows: parse2da(decodeResourceText(bytes)).orderedRows});
    }
    return {manifest, tables, rows: catalog.entries.length};
  } finally { reader.close(); }
}

export async function buildNwsyncLoadRoom({capture, directory, baseline, api, stock}) {
  const marker = JSON.parse(await readFile(path.join(capture, 'recording.json'), 'utf8'));
  const timeline = await readFile(path.join(capture, 'timeline.jsonl'));
  assert(marker.complete && marker.version === 1 && marker.catalogs.length === 1);
  assert.equal(sha(timeline), marker.timelineSha256);
  const catalogPath = path.join(capture, 'catalog-1');
  const catalogBytes = await readFile(path.join(catalogPath, 'manifest.json'));
  assert.equal(sha(catalogBytes), marker.catalogs[0].sha256);
  const native = await matchInstalledRules(catalogPath, JSON.parse(catalogBytes), directory);
  const {area: source, objects, actorEffects, delay} = capturedWorld(timeline);
  assert(delay >= 10 && delay <= 180, 'Capture needs a bounded world-entry interval');

  const clone = key => typedGff(parseGff(baseline.get(key)).root);
  const area = clone('dense_move_lab:2012');
  const flat = area.fields.Tile_List.value[0];
  Object.assign(area.fields, {
    Tag: S(syncLoadRoom.key), ResRef: R(syncLoadRoom.key), Name: T(syncLoadRoom.name),
    Comments: S('Private authored load lab with original wall placement and locally installed NWSync resources.'),
    Width: I(source.width), Height: I(source.height), OnEnter: R('sync_walk_begin'),
    Tile_List: L(Array.from({length: source.width * source.height}, () => flat)),
  });
  const git = clone('dense_move_lab:2023');
  const entry = git.fields.WaypointList.value[0];
  Object.assign(entry.fields, {Tag:S(syncLoadRoom.entry), LocalizedName:T('Benchmark viewpoint'), XPosition:F(40), YPosition:F(24)});
  const probeWaypoint = (tag, label, [x, y]) => gffRecord({
    ...entry.fields, Tag:S(tag), LocalizedName:T(label), XPosition:F(x), YPosition:F(y),
  }, entry.type);
  const probeWaypoints = [probeWaypoint(motionProbe.startTag, 'Motion probe start', motionProbe.start),
    probeWaypoint(motionProbe.endTag, 'Motion probe end', motionProbe.end)];

  // The fixed scatter uses the full rectangular footprint, with a central
  // walking area and two blocked side sectors. It is independent of the input map.
  const slots = [];
  for (let row = 0; row < 37; row++) for (let column = 0; column < 48; column++) {
    const x = 1.9 + column * 1.64, y = 2 + row * 1.53;
    if (x < 23 || x > 57 || y > 48) slots.push([x, y]);
  }
  let seed = 180041;
  for (let i = slots.length - 1; i > 0; i--) {
    seed = (Math.imul(1664525, seed) + 1013904223) >>> 0;
    const swap = seed % (i + 1);
    [slots[i], slots[swap]] = [slots[swap], slots[i]];
  }
  const prop = (tag, name, appearance, x, y, bearing, stationary, usable = false) => gffRecord({
    Tag:S(tag), LocName:T(name), TemplateResRef:R(''), Appearance:D(appearance),
    X:F(x), Y:F(y), Z:F(0), Bearing:F(bearing), Static:B(stationary ? 1 : 0), Useable:B(usable ? 1 : 0),
    HasInventory:B(0), Plot:B(1), HP:H(20), CurrentHP:H(20), Hardness:B(5), Faction:D(2),
    AnimationState:B(0), InventoryList:L([]),
  }, 9);
  const statics = new Map(source.staticPlaceables.map(row => [row.id, row]));
  const appearances = native.tables.get('placeables').rows;
  const headings = orientation => orientation?.length >= 2 ? Math.atan2(orientation[1], orientation[0]) : 0;
  const props = [];
  const models = new Set();
  let highlightableProps = 0;
  for (const row of objects.values()) {
    if (row.objectType !== 9) continue;
    const fixed = statics.get(row.id) ?? row.staticState;
    const info = fixed ?? row.replicated ?? row.lightState;
    const name = appearances[info?.appearance]?.ModelName?.toLowerCase();
    assert(name && name !== '****', 'Missing placeable definition in the installed manifest');
    models.add(name);
    const index = props.length;
    assert(slots[index]);
    // The client admits dynamic placeables to Highlight All from this wire
    // flag. Static scenery and visual-only props keep their captured behavior.
    const usable = !fixed && !row.replicationRemoved && Boolean(row.replicated?.field264);
    highlightableProps += Number(usable);
    props.push(prop('sync_p_' + index, 'Benchmark prop', info.appearance, ...slots[index], headings(info.orientation), !!fixed, usable));
  }
  const propCount = props.length;
  const wallModel = appearances[252]?.ModelName?.toLowerCase();
  assert.equal(wallModel, 'plc_x0_wds');
  assert(stock.hasResource(wallModel, 2053), 'Stone barrier needs its stock placeable walkmesh');
  for (const x of [25, 55]) for (let y = 16; y <= 43; y += 3) {
    props.push(prop('sync_wall_' + props.length, 'Stone partition', 252, x, y, Math.PI / 2, true));
  }

  const scripts = [];
  function saveScript(name, code) {
    const bytes = code.finish();
    parseNcs(bytes, name);
    scripts.push([name, 2010, bytes]);
  }
  const wandering = call('GetLocalInt', call('GetArea', self), 'SYNC_WALKING');
  const heartbeat = new OracleScript(api);
  heartbeat.ifThen(wandering, () => heartbeat.ifThen({ge:[call('GetCurrentAction', self),65535]},
    () => heartbeat.statement(call('ActionRandomWalk'))));
  saveScript('sync_walk_tick', heartbeat);

  for (const [name, script] of buildNwsyncEntryMotionScripts(api, delay)) saveScript(name, script);

  const actors = [];
  let effects = 0;
  for (const row of objects.values()) {
    if (row.objectType !== 5) continue;
    const index = actors.length;
    const look = row.appearance ?? {};
    const actor = clone('dense_move_lab:2023').fields['Creature List'].value[0];
    const spawn = 'sync_fx_' + index;
    const code = new OracleScript(api);
    const origin = call('Vector', {float:0}, {float:0}, {float:0});
    for (const effect of actorEffects.get(row.id) ?? []) {
      assert(native.tables.get('visualeffects').rows[effect], 'Missing installed visual effect ' + effect);
      code.statement(call('ApplyEffectToObject', 2, call('EffectVisualEffect', effect, 0, {float:1}, origin, origin), self, {float:0}));
      effects++;
    }
    saveScript(spawn, code);
    const angle = headings(row.replicated?.orientation);
    const probe = index === motionProbe.index;
    Object.assign(actor.fields, {
      Tag:S(probe ? motionProbe.tag : 'sync_actor_' + index),
      FirstName:T(probe ? motionProbe.name : 'Benchmark NPC ' + (index + 1)), Description:T(''),
      Appearance_Type:W(look.appearance ?? 6), Phenotype:I(look.phenotype ?? 0),
      Appearance_Head:B(look.head ?? 1), Gender:B(look.gender ?? 0),
      XPosition:F(31 + index % 4 * 6), YPosition:F(30 + Math.floor(index / 4) * 4),
      XOrientation:F(Math.cos(angle)), YOrientation:F(Math.sin(angle)),
      WalkRate:I(4), ScriptSpawn:R(spawn), ScriptHeartbeat:R('sync_walk_tick'),
    });
    if (probe) actor.fields.LastName = T('');
    actors.push(actor);
  }
  Object.assign(git.fields, {'Creature List':L(actors), 'Placeable List':L(props), WaypointList:L([entry, ...probeWaypoints]), TriggerList:L([])});
  assert.equal(propCount, 883);
  assert.equal(actors.length, 16);
  return {area, git, scripts, native, report:{manifest:native.manifest, manifestRows:native.rows,
    footprint:[source.width,source.height], props:propCount, propModels:models.size, highlightableProps, walls:props.length-propCount,
    actors:actors.length, persistentEffectRequests:effects, wanderDelaySeconds:delay, motionProbe}};
}

export async function writeNwsyncServerInputs(home, fixture) {
  const override = path.join(home, 'override');
  await mkdir(override, {recursive:true});
  // The server needs the original rules for these numeric appearances. The
  // client obtains models, textures, and rules through the installed SQLite cache.
  for (const [name, table] of fixture.native.tables) {
    await writeExact(path.join(override, name + '.2da'), table.bytes);
  }
  await writeExact(path.join(home, 'nwsync-lab.json'), Buffer.from(JSON.stringify(fixture.report, null, 2) + '\n'));
}

async function writeExact(filename, bytes) {
  try { await writeFile(filename,bytes,{flag:'wx'}); }
  catch(error) {
    if(error.code !== 'EEXIST') throw error;
    assert.deepEqual(await readFile(filename),bytes,'Existing benchmark input differs: ' + filename);
  }
}
