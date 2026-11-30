import assert from 'node:assert/strict';
import { execFile } from 'node:child_process';
import { createHash } from 'node:crypto';
import fs from 'node:fs/promises';
import path from 'node:path';
import { promisify } from 'node:util';
import { openServerResourceContext } from '../electron/server_resource_context.mjs';
import { parse2da } from '../src/area.js';
import { parseGff } from '../src/gff.js';
import { gffField as field, gffRecord, typedGff, writeGff } from '../src/gff_writer.js';
import { parseModel } from '../src/model_parser.js';
import { NCS_OP, parseNcs, parseScriptApi } from '../src/ncs.js';
import { decodeResourceText, parseErf } from '../src/resource_archive.js';
import { parseWalkmesh } from '../src/walkmesh.js';

// Derive from the authored benchmark. All art stays in the installed catalog.
const baselinePath = path.resolve('runtime-logs/dense-performance-server/modules/DensePerf.mod');
const home = path.resolve('runtime-logs/dense-performance-cx-server');
const moduleName = 'DensePerfCx';
const areaName = 'cx_showcase';
const labName = 'dense_move_lab';
const arrivalTag = 'cx_showcase_in';
const labArrivalTag = 'dense_lab_in';
const returnTag = 'entry_a';
const baselineSha256 = 'fec1d0e61a4542216bfb8e6e16a85700f0e1a59b71cfbfb888661ea8f693b247';
const sha256 = bytes => createHash('sha256').update(bytes).digest('hex');
const B = x => field(0, x), W = x => field(2, x), H = x => field(3, x);
const D = x => field(4, x), I = x => field(5, x), F = x => field(8, x);
const S = x => field(10, x), R = x => field(11, x), T = x => field(12, x);
const L = x => field(15, x), empty = () => L([]);

const baselineBytes = await fs.readFile(baselinePath);
assert.equal(sha256(baselineBytes), baselineSha256, 'The supported DensePerf baseline changed');
const baseline = parseErf(baselineBytes).entries;
const entries = new Map(baseline);
const catalog = await openServerResourceContext({ install: path.resolve('../FullDecomp/NwnRootInstall') });
const text = async (name, type) => decodeResourceText(await catalog.getResource(name, type));
const nwscript = await text('nwscript', 2009);
const api = new Map(parseScriptApi(nwscript).map(action => [action.name, action]));
const appearances = parse2da(await text('placeables', 2017)).orderedRows;
const option = name => process.argv.slice(2).find(value => value.startsWith(`--${name}=`))?.slice(name.length + 3);
const output = path.resolve(option('output') ?? path.join(home, 'modules', `${moduleName}.mod`));
const compiler = path.resolve(option('compiler') ?? '.cache/dense-stress-bytecode-build-cxx14/compile-fixture-script.exe');
const compile = promisify(execFile);

function script(name, build) {
  const body = [];
  const code = {
    action(name) {
      const action = api.get(name);
      assert.ok(action, `Installed command ${name} is unavailable`);
      body.push(NCS_OP.ACTION, 0, action.id >> 8, action.id & 255, action.args.length);
    },
    integer(value) {
      const bytes = Buffer.alloc(4);
      bytes.writeInt32BE(value);
      body.push(NCS_OP.CONST, 3, ...bytes);
    },
    string(value) {
      const bytes = Buffer.from(value, 'ascii');
      body.push(NCS_OP.CONST, 5, bytes.length >> 8, bytes.length & 255, ...bytes);
    },
    branch(op) {
      const offset = body.length;
      body.push(op, 0, 0, 0, 0, 0);
      return () => {
        const relative = Buffer.alloc(4);
        relative.writeInt32BE(body.length - offset);
        body.splice(offset + 2, 4, ...relative);
      };
    },
    assigned(subject, actions) {
      // Zero-local STORESTATE, with the continuation body at +16. The JMP
      // skips it in the caller while AssignCommand receives that saved body.
      body.push(NCS_OP.STORESTATE, 16, 0, 0, 0, 0, 0, 0, 0, 0);
      const finishJump = code.branch(NCS_OP.JMP);
      actions();
      body.push(NCS_OP.RETN, 0);
      finishJump();
      code.action(subject);
      code.action('AssignCommand');
    },
  };
  build(code);
  body.push(NCS_OP.RETN, 0);
  const bytes = Buffer.alloc(13 + body.length);
  bytes.write('NCS V1.0');
  bytes[8] = 0x42;
  bytes.writeUInt32BE(bytes.length, 9);
  bytes.set(body, 13);
  parseNcs(bytes, name);
  entries.set(`${name}:2010`, bytes);
}

function jumpScript(name, destination) {
  script(name, code => code.assigned('GetLastUsedBy', () => {
    code.string(destination);
    code.action('GetWaypointByTag');
    code.action('GetLocation');
    code.action('JumpToLocation');
  }));
}

function weatherScript(name, weather, description) {
  script(name, code => {
    code.integer(weather);
    code.action('GetLastUsedBy');
    code.action('GetArea');
    code.action('SetWeather');
    code.string(description);
    code.action('GetLastUsedBy');
    code.action('SendMessageToPC');
  });
}

jumpScript('cx_gate_in', arrivalTag);
jumpScript('cx_gate_out', returnTag);
jumpScript('dpl_gate_in', labArrivalTag);
jumpScript('dpl_gate_out', returnTag);
weatherScript('cx_set_rain', 1, 'Rain. Compare the open smoke plume with the one under the awning.');
weatherScript('cx_set_snow', 2, 'Snow. The awning shelters the same patch of ground.');
weatherScript('cx_set_clear', 0, 'Clear skies. Compare the two plumes and look for runoff at the awning edge.');
script('cx_intro', code => {
  code.action('GetEnteringObject');
  code.action('GetIsPC');
  const end = code.branch(NCS_OP.JZ);
  code.string('CX Showcase: use a weather chest, then head north to compare open and covered smoke. The portal behind you returns to Dense Performance.');
  code.action('GetEnteringObject');
  code.action('SendMessageToPC');
  end();
});
script('dpl_intro', code => {
  code.action('GetEnteringObject');
  code.action('GetIsPC');
  const end = code.branch(NCS_OP.JZ);
  code.string('Movement and Particle Lab. Use the four switches for individual NPCs and effects. Use Particle Stress to toggle the full test preset. The gate behind you returns to Dense Performance.');
  code.action('GetEnteringObject');
  code.action('SendMessageToPC');
  end();
});

await fs.mkdir('.cache', { recursive: true });
const scriptStage = await fs.mkdtemp(path.resolve('.cache/dense-movement-lab-'));
const apiSource = path.join(scriptStage, 'nwscript.nss');
await fs.writeFile(apiSource, nwscript, { encoding: 'utf8', flag: 'wx' });
const labScripts = ['dpl_control', 'dpl_patrol', 'dpl_stress'];
for (const name of labScripts) {
  const source = path.resolve('scripts/dense-movement-lab', `${name}.nss`);
  const compiled = path.join(scriptStage, `${name}.ncs`);
  await compile(compiler, [apiSource, source, compiled], { windowsHide: true });
  const bytes = await fs.readFile(compiled);
  parseNcs(bytes, name);
  entries.set(`${name}:2010`, bytes);
}
const controlSource = await fs.readFile('scripts/dense-movement-lab/dpl_control.nss', 'utf8');
const durableEffects = new Map([...nwscript.matchAll(/^int (VFX_DUR_\w+)\s*=\s*(\d+);/gm)].map(match => [match[1], Number(match[2])]));
const visualRows = parse2da(await text('visualeffects', 2017)).orderedRows;
const labEffects = [];
for (const label of new Set(controlSource.match(/\bVFX_DUR_\w+\b/g))) {
  const id = durableEffects.get(label);
  const visual = visualRows[id];
  assert.equal(visual?.Label, label, 'Lab VFX must resolve to the installed visual row');
  const models = [];
  for (const resref of new Set(Object.values(visual))) {
    if (typeof resref !== 'string' || !/^[a-z][a-z0-9_]{0,15}$/i.test(resref) || !catalog.hasResource(resref, 2002)) continue;
    const model = parseModel(await catalog.getResource(resref, 2002));
    if (model.nodes.some(node => node.type === 'emitter')) models.push(resref);
  }
  assert.ok(models.length, `${label} has no installed particle model`);
  labEffects.push({ id, label, models });
}
assert.equal(labEffects.length, 9);

// Stock appearance rows are pinned to their model names below. Labels are the
// actual native object names so picking and Examine identify each station.
const occupied = [];
function placeable(tag, name, appearance, model, x, y, { description = '', onUse = '' } = {}) {
  assert.equal(appearances[appearance]?.ModelName.toLowerCase(), model, name);
  assert.ok(catalog.hasResource(model, 2002), `Missing installed model ${model}`);
  occupied.push({ tag, name, appearance, model, x, y, onUse });
  return gffRecord({
    Tag: S(tag), LocName: T(name), Description: T(description), TemplateResRef: R(''),
    Appearance: D(appearance), X: F(x), Y: F(y), Z: F(0), Bearing: F(0),
    Static: B(onUse ? 0 : 1), Useable: B(onUse ? 1 : 0), HasInventory: B(0),
    Plot: B(1), HP: H(20), CurrentHP: H(20), Hardness: B(5), Faction: D(2),
    AnimationState: B(0), InventoryList: empty(), OnUsed: R(onUse),
  }, 9);
}

function transition(tag, label, target, x, y) {
  return gffRecord({
    Tag: S(tag), TemplateResRef: R(''), LocalizedName: T(label), Type: I(1), Faction: D(2),
    Cursor: B(1), HighlightHeight: F(0), LinkedTo: S(target), LinkedToFlags: B(2),
    LoadScreenID: W(0), TrapFlag: B(0), XPosition: F(x), YPosition: F(y), ZPosition: F(0),
    XOrientation: F(0), YOrientation: F(0), ZOrientation: F(0),
    Geometry: L([[-1.3, -1.3], [1.3, -1.3], [1.3, 1.3], [-1.3, 1.3]].map(([px, py]) =>
      gffRecord({ PointX: F(px), PointY: F(py), PointZ: F(0) }, 3))),
  }, 1);
}

const denseA = typedGff(parseGff(baseline.get('dense_a:2023')).root);
denseA.fields['Placeable List'].value.push(placeable('cx_gate_marker_in', 'CX Particle Showcase', 28, 'plc_d07', 50, 44, {
  onUse: 'cx_gate_in', description: 'Travel to the CX Particle Showcase, then return here through its gate.',
}));
denseA.fields.TriggerList.value.push(transition('cx_gate_trigger_in', 'CX Particle Showcase', arrivalTag, 50, 44));
denseA.fields['Placeable List'].value.push(placeable('dpl_gate_marker', 'Movement and Particle Lab', 28, 'plc_d07', 57, 44, {
  onUse: 'dpl_gate_in', description: 'Travel to the lab to add or remove walking NPCs and lasting particle effects.',
}));
denseA.fields.TriggerList.value.push(transition('dpl_gate_trigger', 'Movement and Particle Lab', labArrivalTag, 57, 44));
entries.set('dense_a:2023', writeGff('GIT ', denseA));

const props = [
  placeable('cx_gate_marker_out', 'Return to Dense Performance', 28, 'plc_d07', 25, 4.5, { onUse: 'cx_gate_out' }),
  placeable('cx_sign', 'CX Showcase | Weather controls ahead', 87, 'plc_l05', 25, 9.5),
  placeable('cx_rain_box', 'Start rain', 7, 'plc_a08', 20.5, 12, { onUse: 'cx_set_rain' }),
  placeable('cx_snow_box', 'Start snow', 8, 'plc_a09', 25, 12, { onUse: 'cx_set_snow' }),
  placeable('cx_clear_box', 'Clear the sky', 9, 'plc_a10', 29.5, 12, { onUse: 'cx_set_clear' }),
  placeable('cx_brazier', 'Additive flame and blended smoke', 57, 'plc_i05', 16, 17),
  placeable('cx_flame', 'Large flame and smoke', 149, 'plc_t04', 20, 17),
  placeable('cx_cover', 'Rain shelter', 15378, 'ds_market_16', 27, 22),
  placeable('cx_smoke_cover', 'Blended smoke under the awning', 15197, 'dag_smk', 27, 22),
  placeable('cx_smoke_open', 'Blended smoke in the open', 15197, 'dag_smk', 34, 22),
  placeable('cx_trail_blue', 'Blue motion-blur trails', 159, 'plc_u04', 16, 26),
  placeable('cx_trail_cyan', 'Cyan motion-blur trails', 160, 'plc_u05', 20, 26),
  placeable('cx_mist', 'Linked mist ribbons', 791, 'tnp_gmist', 15, 32),
  placeable('cx_fountain', 'Additive water ripples and spray', 64, 'plc_j02', 33, 31),
];

// Build a flat outdoor area from the same native ARE schema as DensePerf.
const area = typedGff(parseGff(baseline.get('dense_a:2012')).root);
const tileModel = /\[TILE109\]\s*Model=ttr01_o01_01(?:\r?\n)/i;
const tileset = await text('ttr01', 2013);
assert.match(tileset, /^Interior=0\s*$/im);
assert.match(tileset, tileModel);
assert.ok(catalog.hasResource('ttr01_o01_01', 2002));
const tile = (id = 109) => gffRecord({
  Tile_ID: I(id), Tile_Orientation: I(0), Tile_Height: I(0), Tile_MainLight1: B(0), Tile_MainLight2: B(0),
  Tile_SrcLight1: B(0), Tile_SrcLight2: B(0), Tile_AnimLoop1: B(1), Tile_AnimLoop2: B(1), Tile_AnimLoop3: B(1),
}, 1);
Object.assign(area.fields, {
  Tag: S(areaName), Name: T('CX Particle Showcase'), ResRef: R(areaName),
  Comments: S('Authored outdoor CX particle comparison area'), Width: I(5), Height: I(4), Flags: D(0),
  SunAmbientColor: D(0x4a4a4a), SunDiffuseColor: D(0xffffff), SunShadows: B(1), ShadowOpacity: B(80),
  OnEnter: R('cx_intro'), Tile_List: L(Array.from({ length: 20 }, () => tile())),
});
entries.set(`${areaName}:2012`, writeGff('ARE ', area));

const git = typedGff(parseGff(baseline.get('dense_a:2023')).root);
const arrival = git.fields.WaypointList.value[0];
Object.assign(arrival.fields, { Tag: S(arrivalTag), LocalizedName: T('Showcase entry'), XPosition: F(25), YPosition: F(7) });
Object.assign(git.fields, {
  'Creature List': empty(), 'Placeable List': L(props),
  TriggerList: L([transition('cx_gate_trigger_out', 'Return to Dense Performance', returnTag, 25, 4.5)]),
  WaypointList: L([arrival]),
});
entries.set(`${areaName}:2023`, writeGff('GIT ', git));

const labArea = typedGff(parseGff(entries.get(`${areaName}:2012`)).root);
// A repeating ground tile without the showcase tile's nonwalkable patches.
assert.match(tileset, /\[TILE246\]\s*Model=tall_b01_01(?:\r?\n)/i);
const surfaceRows = parse2da(await text('surfacemat', 2017)).orderedRows;
const grass = parseWalkmesh(await catalog.getResource('tall_b01_01', 2016));
assert.equal(grass.length, 2);
assert.ok(grass.every(triangle => surfaceRows[triangle.surfaceType]?.Walk === '1' &&
  triangle.vertices.every(vertex => vertex[1] === 0)), 'Lab terrain must be flat and walkable');
Object.assign(labArea.fields, {
  Tag: S(labName), Name: T('Movement and Particle Lab'), ResRef: R(labName),
  Comments: S('Independent controls for moving creatures and permanent visual effects'),
  Height: I(5), OnEnter: R('dpl_intro'), Tile_List: L(Array.from({ length: 25 }, () => tile(246))),
});
entries.set(`${labName}:2012`, writeGff('ARE ', labArea));

const labProps = [
  placeable('dpl_return_marker', 'Return to Dense Performance', 28, 'plc_d07', 25, 4.5, { onUse: 'dpl_gate_out' }),
  placeable('dpl_npc_plus', 'NPC +1 | Spawn a walker', 7, 'plc_a08', 16, 12, { onUse: 'dpl_control' }),
  placeable('dpl_npc_minus', 'NPC -1 | Remove a walker', 8, 'plc_a09', 22, 12, { onUse: 'dpl_control' }),
  placeable('dpl_fx_plus', 'Effect +1 | Add a random persistent effect', 9, 'plc_a10', 28, 12, { onUse: 'dpl_control' }),
  placeable('dpl_fx_minus', 'Effect -1 | Remove an effect', 7, 'plc_a08', 34, 12, { onUse: 'dpl_control' }),
];
const stressSwitch = placeable('dpl_stress_preset', 'Particle Stress | Toggle', 24, 'plc_d03', 39, 12, {
  onUse: 'dpl_stress', description: 'Spawn or remove the deterministic particle benchmark. Watch chat for completion before measuring.',
});
labProps.push(stressSwitch);

// Keep most props small and unlit. Stock explosion emitters remain registered
// alongside live fountain emitters, as they do on ordinary game placeables.
const stressKinds = [
  { count: 100, south: 34, appearance: 159, model: 'plc_u04', name: 'Blue glow' },
  { count: 12, south: 4, appearance: 57, model: 'plc_i05', name: 'Brazier' },
  { count: 366, south: 211, appearance: 2, model: 'plc_a03', name: 'Crate' },
  { count: 807, south: 25, appearance: 15444, model: 'ptm_coingold01', name: 'Gold coin' },
];
const localInt = (name, value) => gffRecord({ Name: S(name), Type: D(1), Value: I(value) });
stressSwitch.fields.VarTable = L([
  localInt('DPL_STRESS_KIND_COUNT', stressKinds.length),
  ...stressKinds.map(({ count }, index) => localInt(`DPL_STRESS_KIND_${index}`, count)),
  ...stressKinds.map(({ south }, index) => localInt(`DPL_STRESS_SOUTH_${index}`, south)),
]);
const stressResources = [];
for (const [index, kind] of stressKinds.entries()) {
  const resref = `dpl_stress_${index}`;
  assert.equal(appearances[kind.appearance]?.ModelName.toLowerCase(), kind.model);
  const parsed = parseModel(await catalog.getResource(kind.model, 2002));
  const emitters = parsed.nodes.filter(node => node.type === 'emitter');
  assert.ok(emitters.length);
  const poolEstimate = emitters.reduce((total, { properties }) => {
    if (properties.update !== 'Fountain') return total;
    return total + Math.max(0, properties.birthrate) * Math.max(0, properties.lifeexp);
  }, 0);
  stressResources.push({ ...kind, resref, emitters: emitters.length, poolEstimate });
  entries.set(`${resref}:2044`, writeGff('UTP ', gffRecord({
    Tag: S(resref), LocName: T(kind.name), Description: T('Owned particle benchmark prop'), TemplateResRef: R(resref),
    Appearance: D(kind.appearance), Static: B(0), Useable: B(0), HasInventory: B(0), Plot: B(1),
    HP: H(20), CurrentHP: H(20), Hardness: B(5), Faction: D(2), AnimationState: B(0), InventoryList: empty(),
  })));
}
const stressPropCount = stressResources.reduce((total, kind) => total + kind.count, 0);
const stressEmitterCount = stressResources.reduce((total, kind) => total + kind.count * kind.emitters, 0);
const southProps = stressResources.reduce((total, kind) => total + kind.south, 0);
const southEmitters = stressResources.reduce((total, kind) => total + kind.south * kind.emitters, 0);
const southPool = stressResources.reduce((total, kind) => total + kind.south * kind.poolEstimate, 0);
assert.ok(southProps < 279 && stressPropCount - southProps < 1049, 'The sparse grid must provide a distinct slot for each prop');
assert.equal(southEmitters, 712, 'Sparse south sector census');
assert.ok(Math.abs(stressEmitterCount - 2097) < 100, 'Preset must approximate the heavy live emitter census');
const labGit = typedGff(parseGff(baseline.get('dense_a:2023')).root);
const labArrival = labGit.fields.WaypointList.value[0];
Object.assign(labArrival.fields, { Tag: S(labArrivalTag), LocalizedName: T('Lab entry'), XPosition: F(25), YPosition: F(7) });
const stand = labGit.fields['Creature List'].value[0];
Object.assign(stand.fields, {
  Tag: S('dpl_effect_stand'), FirstName: T('Effect Stand'), TemplateResRef: R(''),
  Description: T('Stationary target for persistent effects when the lab has no walking NPCs.'),
  XPosition: F(25), YPosition: F(15), ScriptHeartbeat: R(''), ScriptSpawn: R(''),
});
const runner = typedGff(parseGff(baseline.get('dense_a:2023')).root).fields['Creature List'].value[0];
Object.assign(runner.fields, {
  Tag: S('dpl_runner'), FirstName: T('Lab Walker'), TemplateResRef: R('dpl_runner'),
  Description: T('A neutral walking NPC for the local movement and particle test.'),
  WalkRate: I(4), ScriptHeartbeat: R(''), ScriptSpawn: R(''),
});
for (const name of ['XPosition', 'YPosition', 'ZPosition', 'XOrientation', 'YOrientation']) delete runner.fields[name];
entries.set('dpl_runner:2027', writeGff('UTC ', gffRecord(runner.fields)));
Object.assign(labGit.fields, {
  'Creature List': L([stand]), 'Placeable List': L(labProps),
  TriggerList: L([transition('dpl_return_trigger', 'Return to Dense Performance', returnTag, 25, 4.5)]),
  WaypointList: L([labArrival]),
});
entries.set(`${labName}:2023`, writeGff('GIT ', labGit));

const ifo = typedGff(parseGff(baseline.get('module:2014')).root);
for (const area of [areaName, labName]) ifo.fields.Mod_Area_list.value.push(gffRecord({ Area_Name: R(area) }, 6));
ifo.fields.Mod_Name = T('Dense Performance + CX Showcase');
ifo.fields.Mod_Tag = S(moduleName);
entries.set('module:2014', writeGff('IFO ', ifo));

function packModule(resources) {
  const count = resources.size;
  const keyOffset = 160;
  const tableOffset = keyOffset + count * 24;
  let payloadOffset = tableOffset + count * 8;
  const bytes = Buffer.alloc(payloadOffset + [...resources.values()].reduce((total, row) => total + row.length, 0));
  bytes.write('MOD V1.0');
  bytes.writeUInt32LE(count, 16);
  bytes.writeUInt32LE(160, 20);
  bytes.writeUInt32LE(keyOffset, 24);
  bytes.writeUInt32LE(tableOffset, 28);
  let index = 0;
  for (const [key, payload] of resources) {
    const [name, type] = key.split(':');
    assert.match(name, /^[a-z0-9_]{1,16}$/);
    bytes.write(name, keyOffset + index * 24, 16, 'ascii');
    bytes.writeUInt32LE(index, keyOffset + index * 24 + 16);
    bytes.writeUInt16LE(Number(type), keyOffset + index * 24 + 20);
    bytes.writeUInt32LE(payloadOffset, tableOffset + index * 8);
    bytes.writeUInt32LE(payload.length, tableOffset + index * 8 + 4);
    bytes.set(payload, payloadOffset);
    payloadOffset += payload.length;
    index++;
  }
  return bytes;
}

const bytes = packModule(entries);
const saved = parseErf(bytes).entries;
assert.deepEqual([...saved.keys()], [...entries.keys()]);
for (const [key, original] of baseline) {
  if (key !== 'dense_a:2023' && key !== 'module:2014') assert.deepEqual(saved.get(key), original, key);
}
const rawA = parseGff(baseline.get('dense_a:2023')).root;
const nextA = parseGff(saved.get('dense_a:2023')).root;
const labInbound = nextA.TriggerList.pop();
nextA['Placeable List'].pop();
const inbound = nextA.TriggerList.pop();
nextA['Placeable List'].pop();
assert.deepEqual(nextA, rawA, 'Dense area A must differ only by the two gates');
const oldIfo = parseGff(baseline.get('module:2014')).root;
const nextIfo = parseGff(saved.get('module:2014')).root;
assert.equal(nextIfo.Mod_Area_list.pop().Area_Name, labName);
assert.equal(nextIfo.Mod_Area_list.pop().Area_Name, areaName);
nextIfo.Mod_Name = oldIfo.Mod_Name;
nextIfo.Mod_Tag = oldIfo.Mod_Tag;
assert.deepEqual(nextIfo, oldIfo, 'Original arrival and scripted stress controls must stay intact');

const builtArea = parseGff(saved.get(`${areaName}:2012`)).root;
const builtGit = parseGff(saved.get(`${areaName}:2023`)).root;
assert.equal(builtArea.Flags, 0, 'Showcase must use outdoor area flags');
assert.equal(builtArea.Tile_List.length, builtArea.Width * builtArea.Height);
assert.equal(inbound.LinkedTo, builtGit.WaypointList[0].Tag);
assert.equal(builtGit.TriggerList[0].LinkedTo, rawA.WaypointList[0].Tag);
assert.equal(builtGit['Placeable List'].length, props.length);
for (const prop of builtGit['Placeable List']) {
  if (prop.OnUsed) assert.ok(saved.has(`${prop.OnUsed}:2010`), prop.Tag);
  assert.ok(prop.X > 0 && prop.X < builtArea.Width * 10 && prop.Y > 0 && prop.Y < builtArea.Height * 10, prop.Tag);
}

const builtLab = parseGff(saved.get(`${labName}:2012`)).root;
const builtLabGit = parseGff(saved.get(`${labName}:2023`)).root;
assert.equal(builtLab.Tile_List.length, builtLab.Width * builtLab.Height);
assert.equal(labInbound.LinkedTo, builtLabGit.WaypointList[0].Tag);
assert.equal(builtLabGit.TriggerList[0].LinkedTo, rawA.WaypointList[0].Tag);
assert.equal(builtLabGit['Creature List'].length, 1, 'Lab starts with only its stationary effect stand');
assert.deepEqual(builtLabGit['Placeable List'].filter(prop => prop.OnUsed === 'dpl_control').map(prop => prop.Tag),
  ['dpl_npc_plus', 'dpl_npc_minus', 'dpl_fx_plus', 'dpl_fx_minus']);
const builtStressSwitch = builtLabGit['Placeable List'].find(prop => prop.Tag === 'dpl_stress_preset');
assert.equal(builtStressSwitch.OnUsed, 'dpl_stress');
assert.equal(builtStressSwitch.VarTable[0].Value, stressResources.length);
for (const [index, kind] of stressResources.entries()) {
  const template = parseGff(saved.get(`${kind.resref}:2044`)).root;
  assert.equal(template.TemplateResRef, kind.resref);
  assert.equal(template.Appearance, kind.appearance);
  assert.equal(builtStressSwitch.VarTable[index + 1].Value, kind.count);
  assert.equal(builtStressSwitch.VarTable[stressResources.length + index + 1].Value, kind.south);
}
assert.equal(parseGff(saved.get('dpl_runner:2027')).root.Tag, 'dpl_runner');
for (const prop of builtLabGit['Placeable List']) assert.ok(saved.has(`${prop.OnUsed}:2010`), prop.Tag);

const expectedEmitters = [
  ['plc_d07', 'Normal', 'Lighten'], ['plc_i05', 'Normal', 'Normal'], ['plc_i05', 'Normal', 'Lighten'],
  ['dag_smk', 'Normal', 'Normal'], ['plc_u04', 'Motion_Blur', 'Lighten'],
  ['plc_u05', 'Motion_Blur', 'Lighten'], ['tnp_gmist', 'Linked', 'Lighten'],
  ['plc_j02', 'Billboard_to_World_Z', 'Lighten'],
];
for (const [model, render, blend] of expectedEmitters) {
  const parsed = parseModel(await catalog.getResource(model, 2002));
  const matching = parsed.nodes.filter(node => node.type === 'emitter' && node.properties.render === render && node.properties.blend === blend);
  assert.ok(matching.some(node => [3, 2033, 2059, 2073].some(type => catalog.hasResource(node.properties.texture, type))), `${model} lacks ${render}/${blend} with an installed atlas`);
}

await fs.mkdir(path.dirname(output), { recursive: true });
try {
  await fs.writeFile(output, bytes, { flag: 'wx' });
} catch (error) {
  if (error.code !== 'EEXIST') throw error;
  assert.deepEqual(await fs.readFile(output), bytes, 'A different showcase artifact exists; preserve it');
}
assert.equal(sha256(await fs.readFile(baselinePath)), baselineSha256);
console.log(JSON.stringify({
  module: moduleName, output, sha256: sha256(bytes), bytes: bytes.length,
  baselineUnchanged: true, areas: ['dense_a', 'dense_b', areaName, labName],
  gate: { x: 50, y: 44, to: arrivalTag }, returnGate: { x: 25, y: 4.5, to: returnTag },
  outdoor: true, stationCount: props.length, stations: occupied, expectedEmitters,
  lab: { gate: { x: 57, y: 44, to: labArrivalTag }, controls: builtLabGit['Placeable List'].map(prop => prop.Tag),
    effects: labEffects, scriptStage, stress: {
      tag: builtStressSwitch.Tag, x: builtStressSwitch.X, y: builtStressSwitch.Y,
      propCount: stressPropCount, authoredPropEmitters: stressEmitterCount, attachedActors: 3, walkingActors: 1,
      authoredFountainPoolEstimate: stressResources.reduce((total, kind) => total + kind.count * kind.poolEstimate, 0),
      sparse: { southProps, southEmitters, southPool, warm: {x: 26, y: 8}, steady: {x: 26, y: 33}, minimumWaitAtWarmSeconds: 8 },
      resources: stressResources,
    } },
}, null, 2));
