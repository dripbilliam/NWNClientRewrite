import assert from 'node:assert/strict';
import { createHash } from 'node:crypto';
import { mkdir, readFile, writeFile } from 'node:fs/promises';
import path from 'node:path';
import { fileURLToPath } from 'node:url';

import { openServerResourceContext } from '../electron/server_resource_context.mjs';
import { buildLiveLoadRoom, liveLoadRoom } from './create-live-load-fixture.mjs';
import { combatStressRoom, populateCombatStressRoom } from './create-combat-stress-fixture.mjs';
import { atmosphereAssets, atmosphereRooms, atmosphereTerrain, populateAtmosphereRooms, verifyAtmosphereRooms } from './create-atmosphere-showcase-fixture.mjs';
import { animationRoom, footPlacementRoom, populateAnimationRoom, populateFootPlacementCourse, verifyFootPlacementCourse } from './create-animation-showcase-fixture.mjs';
import { addShowcaseRainBasin, showcaseRainBasinKeys } from './denseperf-weather-basin.mjs';
import { addTorchPatrol, cloneTorchPatrolActor, torchPatrolVisualId, verifyTorchPatrol } from './denseperf-torch-patrol.mjs';
import { enhancementRooms, populateEnhancementRooms } from './create-enhancement-showcase-fixture.mjs';
import { buildNwsyncLoadRoom, syncLoadRoom, writeNwsyncServerInputs } from './create-nwsync-load-fixture.mjs';
import { particleEdgeRoom, particleEdgeTerrain, populateParticleEdgeLab, verifyParticleEdgeLab,
  particleObstacleRoom, particleObstacleTerrain, populateParticleObstacleCourse } from './create-particle-edge-fixture.mjs';
import { lightingGalleryAssets, lightingGalleryRoom, lightingGalleryTerrain,
  populateLightingGallery, verifyLightingGallery } from './create-volumetric-lighting-fixture.mjs';
import { OracleScript, writeMod } from './native-oracle-data.mjs';
import { convertDensePerfTravel } from './denseperf-travel.mjs';
import { loadAreaWalkmesh, parse2da, parseTileset } from '../src/area.js';
import { parseGff } from '../src/gff.js';
import { gffField as field, gffRecord, typedGff, writeGff } from '../src/gff_writer.js';
import { NCS_OP, parseNcs, parseScriptApi } from '../src/ncs.js';
import { NwScriptVm } from '../src/nwscript_vm.js';
import { parseModel } from '../src/model_parser.js';
import { decodeResourceText, parseErf, RESOURCE_TYPE } from '../src/resource_archive.js';

const workspace = path.resolve(path.dirname(fileURLToPath(import.meta.url)), '..');
const args = Object.fromEntries(process.argv.slice(2).map(arg => /^--([\w-]+)=(.+)$/.exec(arg)?.slice(1) ?? ['invalid', arg]));
if (!args.output || Object.keys(args).some(key => !['output','capture','nwsync-directory'].includes(key)) ||
  Boolean(args.capture) !== Boolean(args['nwsync-directory']))
  throw new Error('Usage: create-settings-hub-fixture.mjs --output=<DensePerfHub.mod> [--capture=<directory> --nwsync-directory=<directory>]');
const output = path.resolve(workspace, args.output);
assert.equal(path.basename(output).toLowerCase(), 'denseperfhub.mod', 'Select an explicit path named DensePerfHub.mod');
const manifest = output + '.manifest.json';
const input = path.join(workspace, 'runtime-logs/dense-performance-cx-server/modules/DensePerfCx.mod');
const stockSha = '140e0d4e63a0399d6441771d8ebe65e698566f295699dcb2923387f9b267f6e6';
const changed = ['dense_a:2023', 'module:2014', ...showcaseRainBasinKeys];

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
const scriptKey = name => name.replace('sh_particle', 'sh_part').replace('sh_feedback', 'sh_feed').replace('sh_fxcourse', 'sh_fxo');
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
const rainBasin = await addShowcaseRainBasin(resources, catalog, api);
const programMap = new Map();
const modelProof = new Map();
const gates = [];
const layouts = new Map();
const syncLoad = args.capture ? await buildNwsyncLoadRoom({capture:path.resolve(args.capture),
  directory:path.resolve(args['nwsync-directory']), baseline, api, stock:catalog}) : null;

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
  if (actor) code.ifThen(call('GetIsPC', actor), () => body(code));
  else body(code);
  const bytes = code.finish();
  if (actor) programMap.set(scriptKey(name), parseNcs(bytes, scriptKey(name)));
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
    intro: 'For ambient occlusion, keep the camera and brazier fixed. In Graphics > Frame-Buffer Effects, switch Enable Ambient Occlusion Off and On. Watch the crate base, bench feet, and corner seam. Use Light On and Light Off to test the brazier separately.',
    start: [24.5, 23.5, 0], sign: [26.5, 21.5, 0], reset: [29, 22, 0],
    facing: [-Math.SQRT1_2, Math.SQRT1_2]},
  {key: 'sh_particle', name: 'Particles', entry: 'sh_particle_in',
    intro: 'Compare flame and smoke, trails, ribbons, and fountain spray. Rain and clear controls keep the examples fixed.'},
  {key: 'sh_feedback', name: 'Feedback', entry: 'sh_feedback_in',
    intro: 'The switches exercise ordinary weapon hits, a nonlethal damage event, healing, and independent scripted text.'},
  {key: 'sh_tex', name: 'Texture Animations', entry: 'sh_tex_in',
    intro: 'Face the waterfall south of the stone bank. Toggle Enable Texture Animations in Graphics and watch the water while the nearby bench stays still. Use DensePerf Travel to visit Lava Bank.',
    start: [22.5, 30.5, 5], exit: [28, 34.5, 5], sign: [19.5, 35, 5], reset: [17.5, 39, 5],
    facing: [0, -1]},
  {key: 'sh_lava', name: 'Texture Animations - Lava', entry: 'sh_lava_in',
    intro: 'Face north from the marked bank. The red lava swirls with Texture Animations enabled. The floor and bench stay still. The return gate leads back to the waterfall.',
    start: [25, 27, 0], exit: [25, 20, 0], sign: [21.5, 26, 0], reset: [30.5, 24, 0],
    facing: [0, 1], returnTo: 'sh_tex_in'},
  {key: 'sh_water', name: 'Shiny Water', entry: 'sh_water_in',
    intro: 'Look north across the pond. In Graphics, compare Water wave detail and Water reflection detail at Original and High. Walk the shore to see how the reflections move. Reset returns to this bank.',
    start: [25, 4.5, 0], exit: [25, 1.75, 0], sign: [20.5, 3, 0], reset: [29.5, 3, 0],
    facing: [0, 1]},
  ...enhancementRooms,
  ...atmosphereRooms,
  particleEdgeRoom,
  particleObstacleRoom,
  lightingGalleryRoom,
  animationRoom,
  footPlacementRoom,
  combatStressRoom,
];

const textureLayouts = {
  sh_tex: {
    tileset: 'trs02',
    tile: (col, row) => row === 2 ? [col === 2 ? 473 : 154, 0, 0] : [6, 0, row < 2 ? 1 : 0],
    witness: {tileId: 473, index: 12, model: 'trs02_a82_03', texture: 'trs02_wtfall01', procedure: 'cycle'},
  },
  sh_lava: {
    tileset: 'tde01',
    tile: (_col, row) => row === 4 ? [49, 0, 0] : row === 3 ? [17, 3, 0] : [4, 0, 0],
    witness: {tileId: 17, index: 17, model: 'tde01_c02_01', texture: 'tde01_lava01', procedure: 'arturo'},
  },
};

const waterShoreRows = [
  [[10, 2], [11, 3], [11, 3], [11, 3], [10, 3]],
  [[11, 2], [20, 0], [20, 0], [20, 0], [11, 0]],
  [[11, 2], [20, 0], [20, 0], [20, 0], [11, 0]],
  [[11, 2], [20, 0], [20, 0], [20, 0], [11, 0]],
  [[10, 1], [11, 1], [11, 1], [11, 1], [10, 0]],
];
const shinyWaterLayout = {
  tileset: 'ttr01',
  tile: (col, row) => [...waterShoreRows[row][col], 0],
  witness: {tileId: 20, index: 12, model: 'ttr01_b20_01', part: 'plane165', texture: 'ttr01_water01'},
};
const ambientOcclusionLayout = {
  tileset: 'tds01',
  tile: (col, row) => [col === 2 && row === 2 ? 3 : 4, 0, 0],
  witness: {tileId: 3, index: 12, model: 'tds01_a04_01', texture: 'tds01_wall01'},
};
const installedTerrain = {...textureLayouts, sh_water:shinyWaterLayout, sh_light:ambientOcclusionLayout,
  sh_room:ambientOcclusionLayout, sh_foot:textureLayouts.sh_tex,
  [particleEdgeRoom.key]:particleEdgeTerrain, [particleObstacleRoom.key]:particleObstacleTerrain,
  [lightingGalleryRoom.key]:lightingGalleryTerrain, ...atmosphereTerrain};

const byKey = new Map(specs.map(room => [room.key, room]));
const roomState = key => layouts.get(key);
const assets = {
  ...atmosphereAssets,
  ...lightingGalleryAssets,
  portal: [28, 'plc_d07'], sign: [87, 'plc_l05'], push: [24, 'plc_d03'],
  chest: [7, 'plc_a08'], chest2: [8, 'plc_a09'], chest3: [9, 'plc_a10'],
  corpse: [109, 'plc_o01'], bloodstain: [146, 'plc_t01'],
  fence: [324, 'plc_x0_fr1'], grate: [300, 'plc_x0_grw'], rack: [105, 'plc_n03'],
  chair: [179, 'plc_x02'], bench: [629, 'tnp_benc_a01'], wood: [18, 'plc_b09'], bag: [13, 'plc_b04'], crate: [461, 'px2_f01'],
  brazier: [57, 'plc_i05'], flame: [149, 'plc_t04'], trail: [159, 'plc_u04'],
  mist: [791, 'tnp_gmist'], fountain: [64, 'plc_j02'], pillar: [78, 'plc_k06'], obelisk: [236, 'plc_x0_obe'],
};

function place(layout, kind, tag, label, x, y, {use = '', description = '', bearing = 0, z = 0} = {}) {
  const [appearance, model] = assets[kind];
  const row = ruleTables.placeables.rows[appearance];
  assert.equal(row?.ModelName.toLowerCase(), model);
  assert(catalog.hasResource(model, 2002), model + ' is unavailable');
  layout.props.push({tag, label, appearance, model, x, y, use: scriptKey(use)});
  layout.git.fields['Placeable List'].value.push(gffRecord({
    Tag: S(tag), LocName: T(label), Description: T(description), TemplateResRef: R(''),
    Appearance: D(appearance), X: F(x), Y: F(y), Z: F(z), Bearing: F(bearing),
    Static: B(use ? 0 : 1), Useable: B(use ? 1 : 0), HasInventory: B(0), Plot: B(1),
    HP: H(20), CurrentHP: H(20), Hardness: B(5), Faction: D(2), AnimationState: B(0),
    InventoryList: L([]), OnUsed: R(scriptKey(use)),
  }, 9));
}

function gate(layout, tag, label, destination, x, y, z = 0) {
  const use = 's_' + tag;
  onUse(use, code => travel(code, user, destination));
  place(layout, 'portal', tag, label, x, y, {use, z, description: 'Travel to ' + label + '.'});
  layout.git.fields.TriggerList.value.push(gffRecord({
    Tag: S(tag + '_walk'), TemplateResRef: R(''), LocalizedName: T(label), Type: I(1), Faction: D(2),
    Cursor: B(1), HighlightHeight: F(0), LinkedTo: S(destination), LinkedToFlags: B(2),
    LoadScreenID: W(0), TrapFlag: B(0), XPosition: F(x), YPosition: F(y), ZPosition: F(z),
    XOrientation: F(0), YOrientation: F(0), ZOrientation: F(0),
    Geometry: L([[-1.3,-1.3],[1.3,-1.3],[1.3,1.3],[-1.3,1.3]]
      .map(([dx,dy]) => gffRecord({PointX:F(dx), PointY:F(dy), PointZ:F(0)}, 3))),
  }, 1));
  gates.push({area: layout.key, tag, script: scriptKey(use), destination, x, y, z});
}

function waypoint(layout, tag, label, x, y, z = 0, facing) {
  const original = clone('dense_move_lab:2023').fields.WaypointList.value[0];
  Object.assign(original.fields, {Tag:S(tag), LocalizedName:T(label), XPosition:F(x), YPosition:F(y), ZPosition:F(z)});
  if (facing) {
    Object.assign(original.fields, {XOrientation:F(facing[0]), YOrientation:F(facing[1])});
  }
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
gate(dense, 'sh_live_link', 'Live Load Leyline', liveLoadRoom.entry, 54.5, 39.8);
waypoint(dense, 'sh_live_back', 'Live Load Leyline return', 54.5, 36.5);
gate(dense, 'sh_anim_link', animationRoom.name, animationRoom.entry, 40.5, 39.5);
waypoint(dense, 'sh_anim_back', 'Animation Test Room return', 40.5, 36.5);
if (syncLoad) gate(dense, 'sh_sync_link', 'NWSync Load Leyline', syncLoadRoom.entry, 47.5, 39.5);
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
  const terrain = installedTerrain[room.key];
  if (terrain) {
    area.fields.Tileset = R(terrain.tileset);
    for (const [index, tile] of area.fields.Tile_List.value.entries()) {
      const width = area.fields.Width.value;
      const [id, orientation, height] = terrain.tile(index % width, Math.floor(index / width));
      tile.fields.Tile_ID.value = id;
      tile.fields.Tile_Orientation.value = orientation;
      tile.fields.Tile_Height.value = height;
    }
  }
  const [startX, startY, startZ] = room.start ?? [standing.x, standing.y, 0];
  waypoint(layout, room.entry, room.name + ' entry', startX, startY, startZ, room.facing);
  const destination = room.returnTo ?? room.hub ?? (room.key === 'sh_hub' ? 'entry_a' : 'sh_hub_in');
  const exitLabel = room.returnLabel ?? (room.returnTo ? 'Return to the waterfall' : room.hub ? 'Client Enhancement Gallery' : room.key === 'sh_hub' ? 'Dense Performance' : 'Settings Test Hub');
  gate(layout, room.key + '_out', exitLabel, destination, ...(room.exit ?? [exit.x, exit.y]));
  const [signX, signY, signZ] = room.sign ?? [25, 11, 0];
  place(layout, 'sign', room.key + '_sign', room.name, signX, signY, {z:signZ, description:room.intro});
  script(room.key + '_enter', entering, code => {
    if (room.key === 'sh_light') code.statement(call('SetPlaceableIllumination', object('sh_key_light'), 1));
    code.statement(call('SendMessageToPC', entering, room.intro));
  });
}

const hub = roomState('sh_hub');
const links = [[10,18], [17.5,26], [25,30], [32.5,26], [40,18], [25,20], [32.5,17.5], [10,35]];
const extraRoomKeys = new Set([...atmosphereRooms.map(room => room.key), particleEdgeRoom.key]);
for (const [index, room] of specs.slice(1).filter(room => !room.returnTo && !room.hub && !extraRoomKeys.has(room.key)).entries()) {
  gate(hub, room.key + '_link', room.name, room.entry, ...links[index]);
}
const waterfall = roomState('sh_tex');
gate(waterfall, 'sh_tex_to_lava', 'Lava bank', 'sh_lava_in', 17.5, 32, 5);
place(waterfall, 'bench', 'sh_tex_control', 'Still bench | Texture control', 25, 33,
  {z:5, description:'The bench is a static comparison next to the waterfall.'});
place(roomState('sh_lava'), 'bench', 'sh_lava_control', 'Still bench | Texture control', 29, 27,
  {description:'The bench is a static comparison next to the lava.'});

const shinyWater = roomState('sh_water');
Object.assign(shinyWater.area.fields, {
  Flags: D(0), DayNightCycle: B(0), IsNight: B(0), WindPower: I(1),
  SunAmbientColor: D(0x5b5853), SunDiffuseColor: D(0xd9edff), SunShadows: B(1),
  SunFogAmount: B(0), ChanceRain: I(0), ChanceSnow: I(0), ChanceLightning: I(0),
});
place(shinyWater, 'bench', 'sh_water_bench', 'South bank bench', 19.5, 4, {bearing:1.57});
place(shinyWater, 'crate', 'sh_water_crate', 'South bank crate', 30.5, 4);
place(shinyWater, 'pillar', 'sh_water_west', 'West shore pillar', 14, 6);
place(shinyWater, 'pillar', 'sh_water_east', 'East shore pillar', 35.5, 6);
place(shinyWater, 'obelisk', 'sh_water_east_ob', 'East shore obelisk', 46.5, 14.5);
place(shinyWater, 'birch', 'sh_water_birch', 'East shore birch', 46.5, 30);
place(shinyWater, 'birch', 'sh_water_far_w', 'North shore birch', 20.5, 46.5);
place(shinyWater, 'obelisk', 'sh_water_far_c', 'North shore obelisk', 29.5, 46.5);
place(shinyWater, 'birch', 'sh_water_far_e', 'North shore birch', 36.5, 46.5);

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
place(light, 'bench', 'sh_ao_bench', 'AO contact bench', 23.35, 26.65,
  {description:'Watch the bench feet and floor directly beneath them with Ambient Occlusion Off and On.'});
place(light, 'crate', 'sh_ao_crate', 'AO contact crate', 21.65, 26.9,
  {description:'Watch the shadow below the crate and the nearby corner seam. Keep the brazier state fixed.'});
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

populateParticleEdgeLab({roomState, place, gate, waypoint, add, api});
populateParticleObstacleCourse({roomState, place, waypoint, add, api});
populateLightingGallery({layout:roomState(lightingGalleryRoom.key), place, creature, waypoint, add, api});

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

const enhancements = await populateEnhancementRooms({roomState, place, creature, gate, onUse, add, catalog, nwscript});
const atmosphereStations = populateAtmosphereRooms({roomState: key => key === 'dense_a' ? dense : roomState(key),
  place, creature, gate, waypoint, onUse, travel});
for (const [name,type,bytes] of addTorchPatrol({git:roomState('sh_dust').git,
  actor:cloneTorchPatrolActor(baseline), api, visualId:torchPatrolVisualId(ruleTables.visualeffects.rows)})) add(name,type,bytes);
const animationLayout = roomState(animationRoom.key);
const animations = await populateAnimationRoom({layout: animationLayout, place, creature, waypoint, onUse, add, catalog, nwscript});
gate(animationLayout, 'sh_foot_link', footPlacementRoom.name, footPlacementRoom.entry, 44, 35);
waypoint(animationLayout, footPlacementRoom.returnTo, 'Foot Placement Course return', 44, 32);
populateFootPlacementCourse({layout: roomState(footPlacementRoom.key), place, waypoint, onUse, travel});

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
    if (room.key === 'sh_aim') for (let index=0;index<3;index++)
      code.statement(call('SetCurrentHitPoints', object('sh_foe_'+index), targetHP));
    travel(code, user, room.key === 'sh_aa' ? 'sh_aa_view' : room.entry);
    code.statement(call('SendMessageToPC', user, 'Station reset.'));
  });
  const [x, y, z] = room.reset ?? [35, 11, 0];
  place(roomState(room.key), 'chest3', name, 'Reset ' + room.name, x, y, {use:name, z});
}

const combatStress = await populateCombatStressRoom({
  layout: roomState(combatStressRoom.key), place, creature, onUse, catalog, nwscript,
  onCreature: (name, body) => script(name, null, body),
});

const liveLoad = await buildLiveLoadRoom(baseline, catalog);
const liveLayout = {...liveLoadRoom, area:liveLoad.area, git:liveLoad.git, props:[]};
gate(liveLayout, 'sh_live_return', 'Return to Dense Performance', 'sh_live_back', 40, 18);
layouts.set(liveLoadRoom.key, liveLayout);
for (const [name, type, bytes] of liveLoad.scripts) add(name, type, bytes);
if (syncLoad) {
  const layout = {...syncLoadRoom, area:syncLoad.area, git:syncLoad.git, props:[]};
  gate(layout, 'sh_sync_return', 'Return to Dense Performance', 'entry_a', 40, 18);
  layouts.set(syncLoadRoom.key, layout);
  for (const [name, type, bytes] of syncLoad.scripts) add(name, type, bytes);
}

for (const {key, area, git} of layouts.values()) {
  add(key, 2012, writeGff('ARE ', area));
  add(key, 2023, writeGff('GIT ', git));
}
resources.set('dense_a:2023', writeGff('GIT ', dense.git));
const ifo = clone('module:2014');
const allRooms = [...specs, liveLoadRoom];
if (syncLoad) allRooms.push(syncLoadRoom);
for (const room of allRooms) ifo.fields.Mod_Area_list.value.push(gffRecord({Area_Name:R(room.key)}, 6));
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
if (syncLoad) {
  assert.equal(newDense.TriggerList.pop().Tag, 'sh_sync_link_walk');
  assert.equal(newDense['Placeable List'].pop().Tag, 'sh_sync_link');
}
assert.equal(newDense.TriggerList.pop().Tag, 'sh_air_direct_walk');
assert.equal(newDense['Placeable List'].pop().Tag, 'sh_air_direct');
assert.equal(newDense.WaypointList.pop().Tag, 'sh_anim_back');
assert.equal(newDense.TriggerList.pop().Tag, 'sh_anim_link_walk');
assert.equal(newDense['Placeable List'].pop().Tag, 'sh_anim_link');
assert.equal(newDense.WaypointList.pop().Tag, 'sh_live_back');
assert.equal(newDense.TriggerList.pop().Tag, 'sh_live_link_walk');
assert.equal(newDense['Placeable List'].pop().Tag, 'sh_live_link');
assert.equal(newDense.TriggerList.pop().Tag, 'sh_dense_link_walk');
assert.equal(newDense['Placeable List'].pop().Tag, 'sh_dense_link');
assert.deepEqual(newDense, originalDense);
const originalIfo = parseGff(baseline.get('module:2014')).root;
const newIfo = parseGff(decoded.get('module:2014')).root;
assert.deepEqual(newIfo.Mod_Area_list.splice(originalIfo.Mod_Area_list.length).map(area => ({...area})), allRooms.map(room => ({Area_Name:room.key})));
assert.deepEqual(newIfo, originalIfo);

const allWaypoints = new Map();
for (const key of [...layouts.keys(), 'dense_a']) {
  const area = parseGff(decoded.get(key + ':2012')).root;
  const git = parseGff(decoded.get(key + ':2023')).root;
  assert.equal(area.Tile_List.length, area.Width * area.Height);
  if (key !== 'dense_a' && !installedTerrain[key])
    assert(area.Tile_List.every(tile => tile.Tile_ID === 246 && tile.Tile_Orientation === 0));
  for (const q of git.WaypointList) {
    assert(!allWaypoints.has(q.Tag));
    allWaypoints.set(q.Tag, {area:key, x:q.XPosition, y:q.YPosition, z:q.ZPosition});
  }
  for (const prop of git['Placeable List']) {
    assert(prop.X >= 0 && prop.X < area.Width * 10 && prop.Y >= 0 && prop.Y < area.Height * 10);
    if (prop.OnUsed) assert(decoded.has(prop.OnUsed + ':2010'), prop.OnUsed + ' missing');
  }
  if (key === liveLoadRoom.key) {
    assert.equal(git['Placeable List'].length, 891);
    assert.equal(git['Creature List'].length, liveLoad.actors);
    assert(git['Creature List'].every(actor => decoded.has(actor.ScriptSpawn + ':2010')));
  }
  if (key === syncLoadRoom.key) {
    assert.equal(git['Placeable List'].length, syncLoad.report.props + syncLoad.report.walls + 1);
    assert.equal(git['Placeable List'].filter(prop => prop.Tag.startsWith('sync_p_') && prop.Useable && !prop.Static).length,
      syncLoad.report.highlightableProps);
    assert.equal(git['Creature List'].length, syncLoad.report.actors);
    assert(git['Creature List'].every(actor => decoded.has(actor.ScriptSpawn + ':2010') && decoded.has(actor.ScriptHeartbeat + ':2010')));
    assert(decoded.has(area.OnEnter + ':2010'));
  }
  for (const {tag, destination} of gates.filter(gate => gate.area === key)) {
    assert.equal(git.TriggerList.find(row => row.Tag === tag + '_walk').LinkedTo, destination);
  }
}
assert.equal(gates.length, (syncLoad ? 24 : 22) + enhancementRooms.length*2 + 4 + 6 + 4 + 1);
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
for (const sourceGate of gates.filter(gate => gate.area === 'dense_a')) {
  for (const [dx,dy] of [[0,0],[-1.3,-1.3],[1.3,-1.3],[-1.3,1.3],[1.3,1.3]]) {
    assert(walk.triangles.some(({vertices}) => inside([sourceGate.x+dx,-sourceGate.y-dy],vertices)), sourceGate.tag);
  }
}
for (const name of ['sh_live_back', 'sh_anim_back']) {
  const returnPoint = allWaypoints.get(name);
  assert(walk.triangles.some(({vertices}) => inside([returnPoint.x,-returnPoint.y],vertices)), name);
}
const grass = await loadAreaWalkmesh({resRef:'sh_hub', width:1, tileHeight:5,
  tiles:[{model:'tall_b01_01', orientation:0, height:0}]}, catalog);
assert.equal(grass.missing.length, 0);
assert.equal(grass.triangles.length, 2);
assert(grass.triangles.every(face => face.vertices.every(p => p[1] === 0)));

async function verifyTerrainWitness(key, {tileset, witness}, includeDescriptor = true) {
  const area = parseGff(decoded.get(key + ':2012')).root;
  const git = parseGff(decoded.get(key + ':2023')).root;
  assert.equal(area.Tileset, tileset);
  const set = parseTileset(decodeResourceText(await catalog.getResource(tileset, RESOURCE_TYPE.SET)));
  assert.equal(area.Tile_List[witness.index].Tile_ID, witness.tileId);
  assert.equal(set.tiles[witness.tileId].model, witness.model);
  const mesh = await loadAreaWalkmesh({resRef:key, width:area.Width, tileHeight:set.transition,
    tiles:area.Tile_List.map(tile => ({model:set.tiles[tile.Tile_ID].model, orientation:tile.Tile_Orientation, height:tile.Tile_Height}))}, catalog);
  assert.deepEqual(mesh.missing, []);
  const onWalkmesh = (x, y, z) => mesh.triangles.some(({vertices}) =>
    vertices.every(vertex => vertex[1] === z) && inside([x,-y], vertices));
  for (const marker of git.WaypointList) assert(onWalkmesh(marker.XPosition, marker.YPosition, marker.ZPosition), marker.Tag);
  for (const prop of git['Placeable List']) assert(onWalkmesh(prop.X, prop.Y, prop.Z), prop.Tag);
  for (const trigger of git.TriggerList) for (const point of trigger.Geometry)
    assert(onWalkmesh(trigger.XPosition + point.PointX, trigger.YPosition + point.PointY, trigger.ZPosition), trigger.Tag);
  const model = await catalog.getResource(witness.model, RESOURCE_TYPE.MDL);
  const parts = parseModel(model).nodes.filter(node =>
    node.render && node.faces.length && node.bitmap.toLowerCase() === witness.texture);
  assert(parts.length > 0, witness.texture + ' is not on rendered geometry');
  if (!includeDescriptor) return {parts, modelSha256:hash(model), walkableTriangles:mesh.triangles.length};
  const txi = await catalog.getResource(witness.texture, RESOURCE_TYPE.TXI);
  return {parts, descriptor:decodeResourceText(txi), modelSha256:hash(model), txiSha256:hash(txi),
    walkableTriangles:mesh.triangles.length};
}

const textureProof = {};
for (const [key, layout] of Object.entries(textureLayouts)) {
  const {tileset, witness} = layout;
  const {parts, descriptor, ...proof} = await verifyTerrainWitness(key, layout);
  assert.match(descriptor, new RegExp('^proceduretype\\s+' + witness.procedure + '$', 'im'));
  assert.doesNotMatch(descriptor, /^bumpyshinytexture\s+/im);
  const raster = Buffer.from(await catalog.getResource(witness.texture, RESOURCE_TYPE.TGA));
  const width = raster.readUInt16LE(12), height = raster.readUInt16LE(14);
  assert(width > 0 && height > 0);
  let atlasCells = 1;
  let uniqueCells = 1;
  if (witness.procedure === 'cycle') {
    assert.match(descriptor, /^numx\s+1$/im);
    assert.match(descriptor, /^numy\s+8$/im);
    assert.match(descriptor, /^fps\s+12$/im);
    assert.equal(raster[2], 2);
    assert.equal(height % 8, 0);
    const stride = width * (height / 8) * (raster[16] / 8);
    const pixels = raster.subarray(18 + raster[0]);
    assert.equal(pixels.length, stride * 8);
    atlasCells = 8;
    uniqueCells = new Set(Array.from({length:8}, (_, index) => hash(pixels.subarray(index * stride, (index + 1) * stride)))).size;
    assert(uniqueCells > 1);
  } else assert.match(descriptor, /^distort\s+1$/im);
  textureProof[key] = {...witness, tileset, parts:parts.map(node => node.name), width, height, atlasCells, distinctRasterCells:uniqueCells,
    ...proof, textureSha256:hash(raster)};
}

const {witness:waterWitness, tileset:waterTileset} = shinyWaterLayout;
const {parts:waterParts, descriptor:waterDescriptor, ...waterProof} = await verifyTerrainWitness('sh_water', shinyWaterLayout);
assert(waterParts.some(node=>node.name.toLowerCase()===waterWitness.part && node.faces.length===2));
const fullWaterTiles = waterShoreRows.flat().filter(([tile]) => tile === waterWitness.tileId).length;
assert.equal(fullWaterTiles, 9);
const environmentMap = waterDescriptor.match(/^bumpyshinytexture\s+(\w+)$/im)?.[1];
const bumpMap = waterDescriptor.match(/^bumpmaptexture\s+(\w+)$/im)?.[1];
assert.equal(environmentMap,'ttr01__env');
assert.equal(bumpMap,'shinywater');
const cubeDescriptor = decodeResourceText(await catalog.getResource(environmentMap, RESOURCE_TYPE.TXI));
assert.match(cubeDescriptor, /^cube\s+1$/im);
assert.match(cubeDescriptor, /^filerange\s+6$/im);
const cubeFaceSize = 16;
for (let index = 0; index < 6; index++) {
  const face = Buffer.from(await catalog.getResource(environmentMap + index, RESOURCE_TYPE.TGA));
  assert.equal(face.readUInt16LE(12), cubeFaceSize);
  assert.equal(face.readUInt16LE(14), cubeFaceSize);
}
assert(await catalog.getTextureResource(bumpMap));
const waterRaster = await catalog.getResource(waterWitness.texture, RESOURCE_TYPE.TGA);

const {parts:aoWallParts, ...aoProof} = await verifyTerrainWitness('sh_light', ambientOcclusionLayout, false);
await verifyTerrainWitness('sh_room', ambientOcclusionLayout, false);
for (const room of [...enhancementRooms, animationRoom]) {
  const git = parseGff(decoded.get(room.key + ':2023')).root;
  const arrival = allWaypoints.get(room.entry);
  const triggers = git.TriggerList;
  for (const trigger of triggers) {
    assert(Math.abs(arrival.x-trigger.XPosition) > 1.3 || Math.abs(arrival.y-trigger.YPosition) > 1.3,
      room.key+' arrives inside a travel trigger');
    for (const other of triggers) if (other !== trigger)
      assert(Math.abs(other.XPosition-trigger.XPosition) > 2.6 || Math.abs(other.YPosition-trigger.YPosition) > 2.6,
        room.key+' has overlapping travel triggers');
  }
  for (const actor of git['Creature List']) {
    assert.equal(actor.ScriptSpawn,'',actor.Tag);
    assert.equal(actor.ScriptHeartbeat,'',actor.Tag);
  }
  if (room.key === 'sh_room') continue; // Installed indoor terrain checked above.
  const onGrass = (x,y) => grass.triangles.some(({vertices}) => inside([x%10,-(y%10)],vertices));
  for (const prop of git['Placeable List']) assert(onGrass(prop.X,prop.Y),prop.Tag);
  for (const actor of git['Creature List']) assert(onGrass(actor.XPosition,actor.YPosition),actor.Tag);
  for (const trigger of triggers) for (const point of trigger.Geometry)
    assert(onGrass(trigger.XPosition+point.PointX,trigger.YPosition+point.PointY),trigger.Tag);
}
assert(aoWallParts.some(node => node.alpha === 1));
const aoFloorModel = 'tds01_a09_01';
const aoFloor = await catalog.getResource(aoFloorModel, RESOURCE_TYPE.MDL);
assert(parseModel(aoFloor).nodes.some(node =>
  node.render && node.faces.length && node.alpha === 1 && node.bitmap.toLowerCase() === 'tds01_floor01'));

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
const objects = new Map([...allWaypoints.keys(), ...[...layouts.values()].flatMap(layout =>
  [...layout.git.fields['Creature List'].value, ...layout.git.fields['Placeable List'].value].map(row=>row.fields.Tag.value))]
  .map((tag,index) => [tag,index+7]));

async function execute(name, isPC = true, stocked = false) {
  const receipt = [];
  const tokens = new Map([...objects].map(([tag,id]) => [id,tag]));
  tokens.set(actorId,'player');
  const commands = {
    GetIsPC: ([actor]) => Number(isPC && actor === actorId),
    GetLastUsedBy: (_args,frame) => { assert.equal(frame.self,stationId,'GetLastUsedBy outside the station'); return actorId; },
    GetEnteringObject: () => actorId,
    GetIsObjectValid: ([id]) => Number(tokens.has(id)),
    GetWaypointByTag: ([tag]) => objects.get(tag) ?? 0x7f000000,
    GetObjectByTag: ([tag, index]) => { assert.equal(index,0); return objects.get(tag) ?? 0x7f000000; },
    GetArea: ([actor]) => { assert.equal(actor,actorId); return areaId; },
    GetLocation: ([id]) => ({tag:tokens.get(id)}),
    AssignCommand: async ([actor, action]) => {
      assert(tokens.has(actor));
      const resumed = await vm.run(action.program, actor, {situation:action, depth:1});
      assert.equal(resumed.stack.length,0);
    },
    JumpToLocation: ([location], frame) => { assert.equal(frame.self,actorId); receipt.push(['travel',location.tag]); },
    ClearAllActions: (args,frame) => {
      if (name === animations.proof.npcCombat.cancelStation) {
        const attackerTag = animations.proof.npcCombat.attackerTag;
        assert.equal(tokens.get(frame.self), attackerTag);
        assert.equal(args[1], frame.self);
        receipt.push(['clear',args[0],attackerTag]);
      } else {
        receipt.push(['clear',...args]);
      }
    },
    ActionPlayAnimation: (args,frame) => receipt.push(['animation',tokens.get(frame.self),...args]),
    ActionMoveToObject: ([target,run,range],frame) => receipt.push(['walk',tokens.get(frame.self),tokens.get(target),run,range]),
    GetItemPossessedBy: ([container,tag]) => {
      assert.equal(tokens.get(container),'sh_anim_chest');
      assert(animations.proof.stockItems.some(item => item.tag === tag));
      return stocked ? container : 0x7f000000;
    },
    ActionAttack: ([target, passive], frame) => {
      if (name === animations.proof.npcCombat.attackStation) {
        assert.equal(tokens.get(frame.self), animations.proof.npcCombat.attackerTag);
        receipt.push(['npc-attack',tokens.get(frame.self),tokens.get(target),passive]);
      } else {
        assert.equal(frame.self,actorId); receipt.push(['attack',tokens.get(target),passive]);
      }
    },
    SetCurrentHitPoints: ([target, hp]) => receipt.push(['HP',tokens.get(target),hp]),
    SetWeather: args => receipt.push(['weather',...args]),
    SetPlaceableIllumination: ([target, on]) => receipt.push(['light',tokens.get(target),on]),
    EffectDamage: args => ({kind:'damage',args}),
    EffectHeal: args => ({kind:'heal',args}),
    ApplyEffectToObject: ([duration, effect, target, seconds]) => receipt.push(['apply',duration,effect,tokens.get(target),seconds]),
    SendMessageToPC: args => receipt.push(['chat',...args]),
    FloatingTextStringOnCreature: ([text,target,...args]) => receipt.push(['floating',text,target === actorId ? target : tokens.get(target),...args]),
    CreateItemOnObject: ([name,target,stack,tag]) => { receipt.push(['create',name,tokens.get(target),stack,tag]); return 99999; },
    SetIdentified: ([item,value]) => { assert.equal(item,99999); receipt.push(['identified',value]); },
    SpeakString: ([text,volume],frame) => receipt.push(['speech',tokens.get(frame.self),text,volume]),
    EffectHaste: args => ({kind:'EffectHaste',args}),
    EffectAbilityIncrease: args => ({kind:'EffectAbilityIncrease',args}),
    Vector: args => args,
    EffectVisualEffect: args => ({kind:'visual',args}),
    ActionStartConversation: ([target,...args],frame) => receipt.push(['conversation',tokens.get(frame.self),tokens.get(target),...args]),
    PlayVoiceChat: ([voice,target],frame) => receipt.push(['voice',tokens.get(frame.self),voice,tokens.get(target)]),
  };
  const vm = new NwScriptVm({api, command: name => commands[name], instructionLimit:300});
  const finished = await vm.run(programMap.get(scriptKey(name)), stationId);
  assert.equal(finished.stack.length,0, name + ' leaves a stack value');
  return receipt;
}

for (const row of gates) {
  assert.deepEqual(await execute(row.script), [['travel',row.destination]]);
}
assert.deepEqual(await execute('sh_foot_ramp'), [['travel','sh_foot_ramp_in']]);
assert.deepEqual(await execute('sh_foot_step'), [['travel',footPlacementRoom.entry]]);
const footPlacementProof = await verifyFootPlacementCourse(decoded, catalog);
const resets = [];
for (const room of specs) {
  const receipt = await execute(room.key + '_reset');
  const expected = [['clear',1,actorId]];
  if (room.key === 'sh_gore' || room.key === 'sh_feedback') {
    expected.push(['HP',room.key === 'sh_gore' ? 'sh_gore_target' : 'sh_feed_target',targetHP]);
  }
  if (room.key === 'sh_light') expected.push(['light','sh_key_light',1]);
  if (room.key === 'sh_particle') expected.push(['weather',areaId,0]);
  if (room.key === 'sh_aim') for(let index=0;index<3;index++) expected.push(['HP','sh_foe_'+index,targetHP]);
  expected.push(['travel',room.key === 'sh_aa' ? 'sh_aa_view' : room.entry], ['chat',actorId,'Station reset.']);
  assert.deepEqual(receipt, expected);
  resets.push({area:room.key, script:scriptKey(room.key + '_reset'), expected});
  const intro = await execute(room.key + '_enter');
  assert.deepEqual(intro.at(-1), ['chat',actorId,room.intro]);
}
for (const name of programMap.keys()) assert.deepEqual(await execute(name, false), [], name + ' ran without a player');
for (const [name,expected] of enhancements.expected) {
  // The fixed actor ID belongs to the VM harness, not to the generated module.
  const normalize = rows => rows.map(row => row.map((value,index) =>
    value === actorId && ((row[0] === 'chat' && index === 1) || (row[0] === 'floating' && index === 2)) ? 'player' : value));
  assert.deepEqual(normalize(await execute(name)), expected, name);
}
for (const [name, expected] of atmosphereStations) assert.deepEqual(await execute(name), expected, name);
const atmosphere = await verifyAtmosphereRooms(decoded, catalog);
const torchPatrol = await verifyTorchPatrol(decoded, catalog, api);
const particleEdges = await verifyParticleEdgeLab({resources:decoded, catalog, api, visualRows:ruleTables.visualeffects.rows});
const lightingGallery = await verifyLightingGallery(decoded, catalog, api);
assert.deepEqual(await execute(lightingGalleryRoom.key + '_enter'), [
  ['chat',actorId,lightingGalleryRoom.intro],
]);
const animationGit = parseGff(decoded.get(animationRoom.key + ':2023')).root;
const animationChair = animationGit['Placeable List'].find(row => row.Tag === animations.proof.chairTag);
assert.deepEqual([animationChair.Appearance, animationChair.Static, animationChair.Useable, animationChair.OnUsed],
  [179, 0, 1, animations.proof.chairScript]);
const animationChest = animationGit['Placeable List'].find(row => row.Tag === 'sh_anim_chest');
assert.deepEqual([animationChest.Static, animationChest.Useable, animationChest.HasInventory], [0, 1, 1]);
const animationCreatures = animationGit['Creature List'];
assert.deepEqual(animationCreatures.map(row => [row.Appearance_Type, row.IsImmortal]), [[6, 1], [89, 1], [6, 1]]);
const animationAttacker = animationCreatures.find(row => row.Tag === animations.proof.npcCombat.attackerTag);
assert.equal(animationAttacker.FactionID, 2);
assert(animationCreatures.some(row => row.Tag === animations.proof.npcCombat.targetTag && row.FactionID === 1));
assert(Object.entries(animationAttacker).every(([key,value]) => !key.startsWith('Script') || value === ''));
for (const [name, expected] of animations.expected) {
  const rows = (await execute(name)).map(row => row[0] === 'clear' ? [row[0], row[1], row[2] === actorId ? 'player' : row[2]] : row);
  assert.deepEqual(rows, expected, name);
}
assert.deepEqual(await execute('sh_anim_stock', true, true), [], 'Restock must skip existing items');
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

const converted = await convertDensePerfTravel(decoded, catalog, api);
const finalPacked = writeMod([...converted.resources].map(([key, bytes]) => {
  const [resref, type] = key.split(':');
  return [resref, Number(type), Buffer.from(bytes)];
}));
const finalDecoded = parseErf(finalPacked).entries;
assert.equal(finalDecoded.size, converted.resources.size);
for (const [key, bytes] of converted.resources) {
  assert(finalDecoded.has(key) && Buffer.from(finalDecoded.get(key)).equals(Buffer.from(bytes)), key);
}
const retiredPortalTags = new Set(converted.travel.retired.map(row => row.portal));
const changedBaselinePayloads = [...baseline].filter(([key, bytes]) =>
  !Buffer.from(finalDecoded.get(key)).equals(Buffer.from(bytes))).map(([key]) => key);
const result = {
  schema:1, scope:'Authored scratch fixture. Static archive and bytecode VM checks. Runtime acceptance pending.',
  module:'DensePerfHub',
  archive:{relativeFile:path.basename(output), sha256:hash(finalPacked), bytes:finalPacked.length, resources:finalDecoded.size},
  baseline:{sha256:stockSha, resources:baseline.size, onlyChanged:changedBaselinePayloads, identicalPayloads:baseline.size-changedBaselinePayloads.length},
  installed:{nwscriptSha256:hash(nwscript), ruleTableSha256:Object.fromEntries(Object.entries(ruleTables).map(([name,row]) => [name,row.sha])), models:Object.fromEntries(modelProof)},
  rooms:specs.map(room => ({...room, tiles:25, playerArrival:allWaypoints.get(room.entry),
    stations:roomState(room.key).props.filter(prop => !retiredPortalTags.has(prop.tag))})),
  enhancements:enhancements.proof,
  rainBasin,
  atmosphere,
  torchPatrol,
  particleEdges,
  lightingGallery,
  animationRoom:{...animations.proof, footPlacement:footPlacementProof},
  combatStress,
  textureAnimations:textureProof,
  shinyWater:{...waterWitness, ...waterProof, tileset:waterTileset, fullWaterTiles, environmentMap, cubeFaceSize, bumpMap, textureSha256:hash(waterRaster)},
  ambientOcclusion:{...ambientOcclusionLayout.witness, ...aoProof, tileset:ambientOcclusionLayout.tileset,
    floorModel:aoFloorModel, floorSha256:hash(aoFloor), view:allWaypoints.get('sh_light_in'),
    facing:byKey.get('sh_light').facing, contacts:['sh_ao_bench','sh_ao_crate']},
  liveLoad:{...liveLoadRoom, tiles:48, playerArrival:allWaypoints.get(liveLoadRoom.entry),
    props:liveLoad.census, propEmitters:liveLoad.propEmitters, actors:liveLoad.actors, attachedEffectRequests:liveLoad.attachedEffectRequests},
  ...(syncLoad ? {syncLoad:syncLoad.report} : {}),
  travel:converted.travel,
  resetScripts:resets,
  verified:{parseAreaLists:converted.travel.stations.length, travelScripts:converted.travel.dialog.destinations.length, resetScripts:resets.length, playerGuardScripts:programMap.size,
    enhancementStations:enhancements.expected.size, enhancementTravelGeometry:enhancementRooms.length,
    endpointAndSettingsOwnedBySeparateRuntimeHarness:true, duplicateBuildsExpectedByteIdentical:true, noServerLaunched:true},
};
assert.equal(hash(await readFile(input)),stockSha);
const manifestBytes = Buffer.from(JSON.stringify(result, null, 2) + '\n');
await assertOutputAvailable(output, finalPacked);
await assertOutputAvailable(manifest, manifestBytes);
await mkdir(path.dirname(output), {recursive:true});
await outputExact(output, finalPacked);
await outputExact(manifest, manifestBytes);
if (syncLoad) await writeNwsyncServerInputs(path.dirname(path.dirname(output)), syncLoad);
console.log(JSON.stringify({output, sha256:result.archive.sha256, bytes:finalPacked.length,
  rooms:allRooms.map(room => room.key), travelStations:converted.travel.stations.length, scripts:programMap.size,
  originalPayloads:result.baseline.identicalPayloads}));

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
