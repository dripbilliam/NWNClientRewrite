import assert from 'node:assert/strict';
import { createHash } from 'node:crypto';
import { mkdir, readFile, writeFile } from 'node:fs/promises';
import path from 'node:path';
import { fileURLToPath } from 'node:url';

import { openServerResourceContext } from '../electron/server_resource_context.mjs';
import { OracleScript, writeMod } from './native-oracle-data.mjs';
import { loadAreaWalkmesh, parse2da } from '../src/area.js';
import { parseGff } from '../src/gff.js';
import { gffField as field, gffRecord, typedGff, writeGff } from '../src/gff_writer.js';
import { NCS_OP, parseNcs, parseScriptApi } from '../src/ncs.js';
import { NwScriptVm } from '../src/nwscript_vm.js';
import { parseModel } from '../src/model_parser.js';
import { decodeResourceText, parseErf } from '../src/resource_archive.js';

const workspace = path.resolve(path.dirname(fileURLToPath(import.meta.url)), '..');
const [destination, extra] = process.argv.slice(2);
if (extra !== undefined || !destination?.startsWith('--output=') || destination.length <= '--output='.length)
  throw new Error('Usage: node scripts/create-settings-hub-fixture.mjs --output=<path-to-DensePerfHub.mod>');
const output = path.resolve(workspace, destination.slice('--output='.length));
assert.equal(path.basename(output).toLowerCase(), 'denseperfhub.mod', 'Select an explicit path named DensePerfHub.mod');
const manifest = output + '.manifest.json';
const input = path.join(workspace, 'runtime-logs/dense-performance-cx-server/modules/DensePerfCx.mod');
const stockSha = '140e0d4e63a0399d6441771d8ebe65e698566f295699dcb2923387f9b267f6e6';
const changed = ['dense_a:2023', 'module:2014'];

const B = value => field(0, value);
const W = value => field(2, value);
const H = value => field(3, value);
const D = value => field(4, value);
const I = value => field(5, value);
const F = value => field(8, value);
const S = value => field(10, value);
const R = value => field(11, value);
const T = value => field(12, value);
const L = values => field(15, values);
const hash = bytes => createHash('sha256').update(Buffer.from(bytes)).digest('hex');
const call = (name, ...args) => ({call: name, args});
const object = tag => call('GetObjectByTag', tag, 0);
const scriptKey = name => name.replace('sh_particle', 'sh_part').replace('sh_feedback', 'sh_feed');
const user = call('GetLastUsedBy');
const entering = call('GetEnteringObject');
const situation = {float: 0};
const standing = {x: 25, y: 7};
const exit = {x: 25, y: 4.5};
const targetHP = 100;
const baselineBytes = await readFile(input);
assert.equal(hash(baselineBytes), stockSha, 'DensePerfCX input changed');
const baseline = parseErf(baselineBytes).entries;
const resources = new Map(baseline);
const read = key => parseGff(resources.get(key)).root;
const clone = key => typedGff(read(key));
const catalog = await openServerResourceContext({install: path.resolve(workspace, '../FullDecomp/NwnRootInstall')});
const fromStock = name => catalog.getResource(name, 2017);
const ruleTables = {};
for (const name of ['placeables', 'appearance', 'visualeffects', 'lightcolor']) {
  const raw = await fromStock(name);
  ruleTables[name] = {sha: hash(raw), rows: parse2da(decodeResourceText(raw)).orderedRows};
}
const nwscript = await catalog.getResource('nwscript', 2009);
const api = parseScriptApi(decodeResourceText(nwscript));
const programMap = new Map();
const modelProof = new Map();
const gates = [];
const layouts = new Map();

// Same zero-local STORESTATE and continuation used by the existing Showcase.
class HubScript extends OracleScript {
  assigned(actor, command) {
    this.byte(NCS_OP.STORESTATE, 16);
    this.i32(0);
    this.i32(0);
    const branch = this.code.length;
    this.byte(NCS_OP.JMP, 0);
    this.i32(0);
    this.statement(command);
    this.byte(NCS_OP.RETN, 0);
    this.patchBranch(branch, this.code.length);
    this.expr(actor);
    const action = this.api.get('AssignCommand');
    assert.deepEqual(action.args.map(arg => arg.type), ['object', 'action']);
    this.byte(NCS_OP.ACTION, 0, action.id >>> 8, action.id & 255, 2);
  }
}

function add(resref, type, bytes) {
  assert.match(resref, /^[a-z0-9_]{1,16}$/);
  const key = [resref, type].join(':');
  assert(!resources.has(key), key + ' already exists');
  resources.set(key, bytes);
}

function onUse(name, body) {
  script(name, user, body);
}

function script(name, actor, body) {
  const code = new HubScript(api);
  code.ifThen(call('GetIsPC', actor), () => body(code));
  const bytes = code.finish();
  programMap.set(scriptKey(name), parseNcs(bytes, scriptKey(name)));
  add(scriptKey(name), 2010, bytes);
}

function travel(code, actor, tag) {
  const target = call('GetWaypointByTag', tag);
  code.ifThen(call('GetIsObjectValid', target), () => code.assigned(actor,
    call('JumpToLocation', call('GetLocation', target))));
}

const specs = [
  {key: 'sh_hub', name: 'Settings Test Hub', entry: 'sh_hub_in',
    intro: 'Choose a test room. Return gates lead here. The south gate leads back to Dense Performance.'},
  {key: 'sh_gore', name: 'Blood and Gore', entry: 'sh_gore_in',
    intro: 'Compare the corpse and bloodstain first. Start a weapon attack to see live impact blood. Reset stops the attack and restores the target.'},
  {key: 'sh_aa', name: 'Anti-aliasing', entry: 'sh_aa_in',
    intro: 'Stand at the marked viewpoint, keep the camera fixed and compare narrow rails and diagonals at different AA settings.'},
  {key: 'sh_light', name: 'Light and Shadow', entry: 'sh_light_in',
    intro: 'Compare the bench, opaque prop, and floor with the light on and off. Reset restores an illuminated brazier and the entry position.'},
  {key: 'sh_particle', name: 'Particles', entry: 'sh_particle_in',
    intro: 'Compare flame and smoke, trails, ribbons, and fountain spray. Rain and clear controls keep the examples fixed.'},
  {key: 'sh_feedback', name: 'Feedback', entry: 'sh_feedback_in',
    intro: 'The switches exercise ordinary weapon hits, a nonlethal damage event, healing, and independent scripted text.'},
];

const byKey = new Map(specs.map(room => [room.key, room]));
const roomState = key => layouts.get(key);
const assets = {
  portal: [28, 'plc_d07'], sign: [87, 'plc_l05'], push: [24, 'plc_d03'],
  chest: [7, 'plc_a08'], chest2: [8, 'plc_a09'], chest3: [9, 'plc_a10'],
  corpse: [109, 'plc_o01'], bloodstain: [146, 'plc_t01'],
  fence: [324, 'plc_x0_fr1'], grate: [300, 'plc_x0_grw'], rack: [105, 'plc_n03'],
  bench: [629, 'tnp_benc_a01'], wood: [18, 'plc_b09'], bag: [13, 'plc_b04'],
  brazier: [57, 'plc_i05'], flame: [149, 'plc_t04'], trail: [159, 'plc_u04'],
  mist: [791, 'tnp_gmist'], fountain: [64, 'plc_j02'],
};

function place(layout, kind, tag, label, x, y, {use = '', description = '', bearing = 0} = {}) {
  const [appearance, model] = assets[kind];
  const row = ruleTables.placeables.rows[appearance];
  assert.equal(row?.ModelName.toLowerCase(), model);
  assert(catalog.hasResource(model, 2002), model + ' is unavailable');
  layout.props.push({tag, label, appearance, model, x, y, use: scriptKey(use)});
  layout.git.fields['Placeable List'].value.push(gffRecord({
    Tag: S(tag), LocName: T(label), Description: T(description), TemplateResRef: R(''),
    Appearance: D(appearance), X: F(x), Y: F(y), Z: F(0), Bearing: F(bearing),
    Static: B(use ? 0 : 1), Useable: B(use ? 1 : 0), HasInventory: B(0), Plot: B(1),
    HP: H(20), CurrentHP: H(20), Hardness: B(5), Faction: D(2), AnimationState: B(0),
    InventoryList: L([]), OnUsed: R(scriptKey(use)),
  }, 9));
}

function gate(layout, tag, label, destination, x, y) {
  const use = 's_' + tag;
  onUse(use, code => travel(code, user, destination));
  place(layout, 'portal', tag, label, x, y, {use, description: 'Travel to ' + label + '.'});
  layout.git.fields.TriggerList.value.push(gffRecord({
    Tag: S(tag + '_walk'), TemplateResRef: R(''), LocalizedName: T(label), Type: I(1), Faction: D(2),
    Cursor: B(1), HighlightHeight: F(0), LinkedTo: S(destination), LinkedToFlags: B(2),
    LoadScreenID: W(0), TrapFlag: B(0), XPosition: F(x), YPosition: F(y), ZPosition: F(0),
    XOrientation: F(0), YOrientation: F(0), ZOrientation: F(0),
    Geometry: L([[-1.3,-1.3],[1.3,-1.3],[1.3,1.3],[-1.3,1.3]]
      .map(([dx,dy]) => gffRecord({PointX:F(dx), PointY:F(dy), PointZ:F(0)}, 3))),
  }, 1));
  gates.push({area: layout.key, tag, script: scriptKey(use), destination, x, y});
}

function waypoint(layout, tag, label, x, y) {
  const original = clone('dense_move_lab:2023').fields.WaypointList.value[0];
  Object.assign(original.fields, {Tag:S(tag), LocalizedName:T(label), XPosition:F(x), YPosition:F(y), ZPosition:F(0)});
  layout.git.fields.WaypointList.value.push(original);
}

function creature(layout, tag, label, x, y) {
  const donor = clone('dense_move_lab:2023').fields['Creature List'].value[0];
  Object.assign(donor.fields, {Tag:S(tag), FirstName:T(label), TemplateResRef:R(''),
    Description:T('A resettable test target. Client settings remain yours to change.'),
    XPosition:F(x), YPosition:F(y), ZPosition:F(0), Plot:B(0), IsImmortal:B(1), FactionID:W(1), WalkRate:I(0),
    HitPoints:H(targetHP), CurrentHitPoints:H(targetHP), MaxHitPoints:H(targetHP)});
  layout.git.fields['Creature List'].value.push(donor);
}

const dense = {key:'dense_a', git:clone('dense_a:2023'), props:[]};
gate(dense, 'sh_dense_link', 'Settings Test Hub', 'sh_hub_in', 61.5, 39.6);
for (const room of specs) {
  const area = clone('dense_move_lab:2012');
  const git = clone('dense_move_lab:2023');
  const layout = {key:room.key, area, git, props:[]};
  layouts.set(room.key, layout);
  for (const key of ['Creature List', 'Placeable List', 'Door List', 'Encounter List',
    'List', 'SoundList', 'StoreList', 'TriggerList', 'WaypointList']) git.fields[key] = L([]);
  Object.assign(area.fields, {
    Tag:S(room.key), ResRef:R(room.key), Name:T(room.name), OnEnter:R(scriptKey(room.key + '_enter')),
    Comments:S('Authored private settings fixture. Installed assets are referenced by name.'),
  });
  waypoint(layout, room.entry, room.name + ' entry', standing.x, standing.y);
  gate(layout, room.key + '_out', room.key === 'sh_hub' ? 'Dense Performance' : 'Settings Test Hub',
    room.key === 'sh_hub' ? 'entry_a' : 'sh_hub_in', exit.x, exit.y);
  place(layout, 'sign', room.key + '_sign', room.name, 25, 11, {description:room.intro});
  script(room.key + '_enter', entering, code => {
    if (room.key === 'sh_light') code.statement(call('SetPlaceableIllumination', object('sh_key_light'), 1));
    code.statement(call('SendMessageToPC', entering, room.intro));
  });
}

const hub = roomState('sh_hub');
const links = [[10,18], [17.5,26], [25,30], [32.5,26], [40,18]];
for (const [index, room] of specs.slice(1).entries()) {
  gate(hub, room.key + '_link', room.name, room.entry, ...links[index]);
}

const gore = roomState('sh_gore');
place(gore, 'corpse', 'sh_gore_corpse', 'Arrow corpse | Low Gore witness', 15, 20,
  {description:'Compare this with the Violence Level set to Low and Full.'});
place(gore, 'bloodstain', 'sh_gore_stain', 'Bloodstain | Low Gore witness', 23, 20);
creature(gore, 'sh_gore_target', 'Blood test target', 33, 23);

const aa = roomState('sh_aa');
waypoint(aa, 'sh_aa_view', 'AA viewpoint', 25, 15);
place(aa, 'fence', 'sh_aa_fence', 'Thin fence edges', 21, 23, {bearing:0.4});
place(aa, 'grate', 'sh_aa_grate', 'Diagonal grate edges', 26, 25, {bearing:0.77});
place(aa, 'rack', 'sh_aa_rack', 'Thin weapon rack edges', 32, 28, {bearing:0.25});
place(aa, 'wood', 'sh_aa_bg', 'Opaque contrast prop', 26, 29);

const light = roomState('sh_light');
place(light, 'bench', 'sh_light_bench', 'Bench shadow | Visible and hidden caster Parts', 24, 24);
place(light, 'wood', 'sh_light_wood', 'Opaque prop and floor shadow', 28, 26);
place(light, 'bag', 'sh_light_bag', 'Opaque geometric shadow control', 17, 23);
place(light, 'brazier', 'sh_key_light', 'Pale yellow point light', 20, 26);
for (const [enabled, label, x] of [[1,'Light On',17], [0,'Light Off',20]]) {
  const name = enabled ? 'sh_light_on' : 'sh_light_off';
  onUse(name, code => code.statement(call('SetPlaceableIllumination', object('sh_key_light'), enabled)));
  place(light, 'chest', name, label, x, 14, {use:name});
}

const particles = roomState('sh_particle');
place(particles, 'flame', 'sh_p_flame', 'Blended smoke and additive flame', 13, 22);
place(particles, 'trail', 'sh_p_trail', 'Blue motion-blur trails', 21, 25);
place(particles, 'mist', 'sh_p_mist', 'Linked mist ribbons', 29, 25);
place(particles, 'fountain', 'sh_p_spray', 'World-Z fountain spray', 37, 22);
for (const [weather, label, x] of [[1,'Rain',17], [0,'Clear',20]]) {
  const name = weather ? 'sh_particle_rain' : 'sh_particle_clear';
  onUse(name, code => code.statement(call('SetWeather', call('GetArea', user), weather)));
  place(particles, 'chest', name, label, x, 14, {use:name});
}

const feedback = roomState('sh_feedback');
creature(feedback, 'sh_feed_target', 'Feedback test target', 27, 22);
const hit = (code, tag) => code.ifThen(call('GetIsObjectValid', object(tag)), () =>
  code.assigned(user, call('ActionAttack', object(tag), 0)));
for (const [layout, name, tag, x] of [[gore,'sh_blood_hit','sh_gore_target',31],
                                      [feedback,'sh_melee_hit','sh_feed_target',14]]) {
  onUse(name, code => hit(code, tag));
  place(layout, 'push', name, 'Start weapon attack', x, 14, {use:name});
}
for (const [name, effect, amount, label, x] of [
  ['sh_small_damage','EffectDamage',8,'Nonlethal damage',19],
  ['sh_small_heal','EffectHeal',8,'Heal test target',24],
]) {
  const args = effect === 'EffectDamage' ? [amount,4096,6] : [amount];
  onUse(name, code => code.statement(call('ApplyEffectToObject', 0, call(effect, ...args), object('sh_feed_target'), situation)));
  place(feedback, 'chest', name, label, x, 14, {use:name});
}
onUse('sh_feed_text', code => {
  code.statement(call('FloatingTextStringOnCreature', 'Settings hub floating text', user, 0, 1));
  code.statement(call('SendMessageToPC', user, 'Settings hub system line'));
});
place(feedback, 'chest2', 'sh_feed_text', 'Scripted overhead text and system line', 29, 14, {use:'sh_feed_text'});

for (const room of specs) {
  const name = room.key + '_reset';
  onUse(name, code => {
    code.statement(call('ClearAllActions', 1, user));
    if (room.key === 'sh_gore' || room.key === 'sh_feedback') {
      const target = object(room.key === 'sh_gore' ? 'sh_gore_target' : 'sh_feed_target');
      code.ifThen(call('GetIsObjectValid', target), () => code.statement(call('SetCurrentHitPoints', target, targetHP)));
    }
    if (room.key === 'sh_light') code.statement(call('SetPlaceableIllumination', object('sh_key_light'), 1));
    if (room.key === 'sh_particle') code.statement(call('SetWeather', call('GetArea', user), 0));
    travel(code, user, room.key === 'sh_aa' ? 'sh_aa_view' : room.entry);
    code.statement(call('SendMessageToPC', user, 'Station reset.'));
  });
  place(roomState(room.key), 'chest3', name, 'Reset ' + room.name, 35, 11, {use:name});
}

for (const {key, area, git} of layouts.values()) {
  add(key, 2012, writeGff('ARE ', area));
  add(key, 2023, writeGff('GIT ', git));
}
resources.set('dense_a:2023', writeGff('GIT ', dense.git));
const ifo = clone('module:2014');
for (const room of specs) ifo.fields.Mod_Area_list.value.push(gffRecord({Area_Name:R(room.key)}, 6));
resources.set('module:2014', writeGff('IFO ', ifo));

const packed = writeMod([...resources].map(([key, bytes]) => {
  const [resref, type] = key.split(':');
  return [resref, Number(type), Buffer.from(bytes)];
}));
const decoded = parseErf(packed).entries;
assert.deepEqual([...decoded.keys()], [...resources.keys()]);
for (const [key, bytes] of baseline) if (!changed.includes(key)) assert.deepEqual(decoded.get(key), bytes, key);
const originalDense = parseGff(baseline.get('dense_a:2023')).root;
const newDense = parseGff(decoded.get('dense_a:2023')).root;
assert.equal(newDense.TriggerList.pop().Tag, 'sh_dense_link_walk');
assert.equal(newDense['Placeable List'].pop().Tag, 'sh_dense_link');
assert.deepEqual(newDense, originalDense);
const originalIfo = parseGff(baseline.get('module:2014')).root;
const newIfo = parseGff(decoded.get('module:2014')).root;
assert.deepEqual(newIfo.Mod_Area_list.splice(originalIfo.Mod_Area_list.length).map(area => ({...area})), specs.map(room => ({Area_Name:room.key})));
assert.deepEqual(newIfo, originalIfo);

const allWaypoints = new Map();
for (const key of [...layouts.keys(), 'dense_a']) {
  const area = parseGff(decoded.get(key + ':2012')).root;
  const git = parseGff(decoded.get(key + ':2023')).root;
  assert.equal(area.Tile_List.length, area.Width * area.Height);
  if (key !== 'dense_a') assert(area.Tile_List.every(tile => tile.Tile_ID === 246 && tile.Tile_Orientation === 0));
  for (const q of git.WaypointList) {
    assert(!allWaypoints.has(q.Tag));
    allWaypoints.set(q.Tag, {area:key, x:q.XPosition, y:q.YPosition, z:q.ZPosition});
  }
  for (const prop of git['Placeable List']) {
    assert(prop.X >= 0 && prop.X < area.Width * 10 && prop.Y >= 0 && prop.Y < area.Height * 10);
    if (prop.OnUsed) assert(decoded.has(prop.OnUsed + ':2010'), prop.OnUsed + ' missing');
  }
  for (const {tag, destination} of gates.filter(gate => gate.area === key)) {
    assert.equal(git.TriggerList.find(row => row.Tag === tag + '_walk').LinkedTo, destination);
  }
}
assert.equal(gates.length, 12);
for (const gate of gates) assert(allWaypoints.has(gate.destination), gate.destination + ' missing');

const denseTiles = parseGff(baseline.get('dense_a:2012')).root.Tile_List;
const walk = await loadAreaWalkmesh({resRef:'dense_a', width:10, tileHeight:5, tiles:denseTiles.map(tile => ({
  model:'ttr01_g01_01', orientation:tile.Tile_Orientation, height:tile.Tile_Height,
}))}, catalog);
assert.equal(walk.missing.length, 0);
function inside([x,z], [a,b,c]) {
  const cross = (u,v) => (v[0]-u[0])*(z-u[2])-(v[2]-u[2])*(x-u[0]);
  const d = [cross(a,b),cross(b,c),cross(c,a)];
  return d.every(n => n >= -1e-5) || d.every(n => n <= 1e-5);
}
const sourceGate = gates[0];
for (const [dx,dy] of [[0,0],[-1.3,-1.3],[1.3,-1.3],[-1.3,1.3],[1.3,1.3]]) {
  assert(walk.triangles.some(({vertices}) => inside([sourceGate.x+dx,-sourceGate.y-dy],vertices)));
}
const grass = await loadAreaWalkmesh({resRef:'sh_hub', width:1, tileHeight:5,
  tiles:[{model:'tall_b01_01', orientation:0, height:0}]}, catalog);
assert.equal(grass.missing.length, 0);
assert.equal(grass.triangles.length, 2);
assert(grass.triangles.every(face => face.vertices.every(p => p[1] === 0)));

for (const [appearance, low] of [[109,'plc_o04'],[146,'plc_w02']]) {
  const row = ruleTables.placeables.rows[appearance];
  assert.equal(row.LowGore.toLowerCase(), low);
  assert(catalog.hasResource(low, 2002));
}
assert.equal(ruleTables.appearance.rows[6].BLOODCOLR, 'R');
assert.equal(ruleTables.visualeffects.rows[109].LowViolence, '106');
assert.equal(ruleTables.visualeffects.rows[109].Imp_Impact_Node, 'vwp_s_blood_red');
assert.equal(ruleTables.visualeffects.rows[106].Imp_Impact_Node, 'vwp_s_low_red');
assert.equal(ruleTables.placeables.rows[57].LightColor, '6');
for (const model of new Set([...Object.values(assets).map(([,name]) => name),
  'plc_o04', 'plc_w02', 'vwp_s_blood_red', 'vwp_s_low_red'])) {
  const bytes = await catalog.getResource(model, 2002);
  const parsed = parseModel(bytes);
  modelProof.set(model, {sha256:hash(bytes), parts:parsed.nodes.filter(node => node.type === 'trimesh').length,
    emitters:parsed.nodes.filter(node => node.type === 'emitter').map(node => [node.properties.render, node.properties.blend])});
}
for (const [model, render, blend] of [['plc_t04','Normal','Lighten'],['plc_u04','Motion_Blur','Lighten'],
  ['tnp_gmist','Linked','Lighten'],['plc_j02','Billboard_to_World_Z','Lighten']]) {
  assert(modelProof.get(model).emitters.some(pair => pair[0] === render && pair[1] === blend), model);
}

const actorId = 2;
const stationId = 3;
const areaId = 4;
const objects = new Map([...allWaypoints.keys(), 'sh_gore_target', 'sh_feed_target', 'sh_key_light']
  .map((tag,index) => [tag,index+7]));

async function execute(name, isPC = true) {
  const receipt = [];
  const tokens = new Map([...objects].map(([tag,id]) => [id,tag]));
  const commands = {
    GetIsPC: ([actor]) => Number(isPC && actor === actorId),
    GetLastUsedBy: () => actorId,
    GetEnteringObject: () => actorId,
    GetIsObjectValid: ([id]) => Number(tokens.has(id)),
    GetWaypointByTag: ([tag]) => objects.get(tag) ?? 0x7f000000,
    GetObjectByTag: ([tag, index]) => { assert.equal(index,0); return objects.get(tag) ?? 0x7f000000; },
    GetArea: ([actor]) => { assert.equal(actor,actorId); return areaId; },
    GetLocation: ([id]) => ({tag:tokens.get(id)}),
    AssignCommand: async ([actor, action]) => {
      assert.equal(actor,actorId);
      const resumed = await vm.run(action.program, actor, {situation:action, depth:1});
      assert.equal(resumed.stack.length,0);
    },
    JumpToLocation: ([location], frame) => { assert.equal(frame.self,actorId); receipt.push(['travel',location.tag]); },
    ClearAllActions: args => receipt.push(['clear',...args]),
    ActionAttack: ([target, passive], frame) => {
      assert.equal(frame.self,actorId); receipt.push(['attack',tokens.get(target),passive]);
    },
    SetCurrentHitPoints: ([target, hp]) => receipt.push(['HP',tokens.get(target),hp]),
    SetWeather: args => receipt.push(['weather',...args]),
    SetPlaceableIllumination: ([target, on]) => receipt.push(['light',tokens.get(target),on]),
    EffectDamage: args => ({kind:'damage',args}),
    EffectHeal: args => ({kind:'heal',args}),
    ApplyEffectToObject: ([duration, effect, target, seconds]) => receipt.push(['apply',duration,effect,tokens.get(target),seconds]),
    SendMessageToPC: args => receipt.push(['chat',...args]),
    FloatingTextStringOnCreature: args => receipt.push(['floating',...args]),
  };
  const vm = new NwScriptVm({api, command: name => commands[name], instructionLimit:300});
  const finished = await vm.run(programMap.get(scriptKey(name)), stationId);
  assert.equal(finished.stack.length,0, name + ' leaves a stack value');
  return receipt;
}

for (const row of gates) {
  assert.deepEqual(await execute(row.script), [['travel',row.destination]]);
}
const resets = [];
for (const room of specs) {
  const receipt = await execute(room.key + '_reset');
  const expected = [['clear',1,actorId]];
  if (room.key === 'sh_gore' || room.key === 'sh_feedback') {
    expected.push(['HP',room.key === 'sh_gore' ? 'sh_gore_target' : 'sh_feed_target',targetHP]);
  }
  if (room.key === 'sh_light') expected.push(['light','sh_key_light',1]);
  if (room.key === 'sh_particle') expected.push(['weather',areaId,0]);
  expected.push(['travel',room.key === 'sh_aa' ? 'sh_aa_view' : room.entry], ['chat',actorId,'Station reset.']);
  assert.deepEqual(receipt, expected);
  resets.push({area:room.key, script:scriptKey(room.key + '_reset'), expected});
  const intro = await execute(room.key + '_enter');
  assert.deepEqual(intro.at(-1), ['chat',actorId,room.intro]);
}
for (const name of programMap.keys()) assert.deepEqual(await execute(name, false), [], name + ' ran without a player');
assert.deepEqual(await execute('sh_blood_hit'), [['attack','sh_gore_target',0]]);
assert.deepEqual(await execute('sh_melee_hit'), [['attack','sh_feed_target',0]]);
assert.deepEqual(await execute('sh_light_on'), [['light','sh_key_light',1]]);
assert.deepEqual(await execute('sh_light_off'), [['light','sh_key_light',0]]);
assert.deepEqual(await execute('sh_particle_rain'), [['weather',areaId,1]]);
assert.deepEqual(await execute('sh_particle_clear'), [['weather',areaId,0]]);
assert.deepEqual(await execute('sh_small_damage'), [['apply',0,{kind:'damage',args:[8,4096,6]},'sh_feed_target',0]]);
assert.deepEqual(await execute('sh_small_heal'), [['apply',0,{kind:'heal',args:[8]},'sh_feed_target',0]]);
assert.deepEqual(await execute('sh_feed_text'), [
  ['floating','Settings hub floating text',actorId,0,1], ['chat',actorId,'Settings hub system line'],
]);

const result = {
  schema:1, scope:'Authored scratch fixture. Static archive and bytecode VM checks. Runtime acceptance pending.',
  module:'DensePerfHub',
  archive:{relativeFile:path.basename(output), sha256:hash(packed), bytes:packed.length, resources:decoded.size},
  baseline:{sha256:stockSha, resources:baseline.size, onlyChanged:changed, identicalPayloads:baseline.size-changed.length},
  installed:{nwscriptSha256:hash(nwscript), ruleTableSha256:Object.fromEntries(Object.entries(ruleTables).map(([name,row]) => [name,row.sha])), models:Object.fromEntries(modelProof)},
  rooms:specs.map(room => ({...room, tiles:25, playerArrival:allWaypoints.get(room.entry), stations:roomState(room.key).props})),
  gates:gates.map(gate => ({...gate, landsAt:allWaypoints.get(gate.destination)})),
  resetScripts:resets,
  verified:{parseAreaLists:6, travelScripts:gates.length, resetScripts:resets.length, playerGuardScripts:programMap.size,
    endpointAndSettingsOwnedBySeparateRuntimeHarness:true, duplicateBuildsExpectedByteIdentical:true, noServerLaunched:true},
};
assert.equal(hash(await readFile(input)),stockSha);
const manifestBytes = Buffer.from(JSON.stringify(result, null, 2) + '\n');
await assertOutputAvailable(output, packed);
await assertOutputAvailable(manifest, manifestBytes);
await mkdir(path.dirname(output), {recursive:true});
await outputExact(output, packed);
await outputExact(manifest, manifestBytes);
console.log(JSON.stringify({output, sha256:result.archive.sha256, bytes:packed.length,
  rooms:specs.map(room => room.key), gates:gates.length, scripts:programMap.size, originalPayloads:result.baseline.identicalPayloads}));

async function outputExact(filename, bytes) {
  try {
    await writeFile(filename, bytes, {flag:'wx'});
  } catch (error) {
    if (error.code !== 'EEXIST') throw error;
    assert.deepEqual(await readFile(filename), bytes, 'Existing different fixture output: ' + filename);
  }
}

async function assertOutputAvailable(filename, bytes) {
  try {
    assert.deepEqual(await readFile(filename), bytes, 'Existing different fixture output: ' + filename);
  } catch (error) {
    if (error.code !== 'ENOENT') throw error;
  }
}
