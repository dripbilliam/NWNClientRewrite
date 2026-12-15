import assert from 'node:assert/strict';

import { loadAreaWalkmesh, parse2da, parseTileset } from '../src/area.js';
import { parseGff } from '../src/gff.js';
import { gffField as field } from '../src/gff_writer.js';
import { parseModel } from '../src/model_parser.js';
import { NCS_OP, parseNcs } from '../src/ncs.js';
import { NwScriptVm } from '../src/nwscript_vm.js';
import { decodeResourceText } from '../src/resource_archive.js';
import { OracleScript } from './native-oracle-data.mjs';

export const particleEdgeRoom = {
  key: 'sh_fxedge',
  name: 'Particle Edge Lab',
  entry: 'sh_fxedge_in',
  start: [25, 17, 0],
  facing: [0, 1],
  exit: [25, 9, 0],
  sign: [19, 15, 0],
  reset: [30, 11, 0],
  returnTo: 'sh_part_fx_back',
  returnLabel: 'Particles',
  intro: 'Activate Soft Edge Smoke and zoom in where the smoke meets the pillar. The other plume is on open floor for comparison. Fireball, Acid Fog, and Dense Spell Barrage are separate spell controls.',
};

export const particleEdgeTerrain = {
  tileset: 'tds01',
  // Tile 1 has a straight wall on its east side. Reverse it on the west.
  // The tile 3 corner brings a 2 m opaque stone face into the comparison view.
  tile: (column, row) => {
    if (column === 1) return [1, 2, 0];
    if (column === 3) return [1, 0, 0];
    if (column === 2) return [row === 2 ? 3 : 4, 0, 0];
    return [5, 0, 0];
  },
};

export const particleObstacleRoom = {
  key: 'sh_fxcourse',
  name: 'Particle Obstacle Course',
  entry: 'sh_fxcourse_in',
  start: [25, 17, 0],
  facing: [0, 1],
  exit: [25, 9, 0],
  sign: [24, 15, 0],
  returnTo: particleEdgeRoom.entry,
  returnLabel: particleEdgeRoom.name,
  intro: 'Use Smoke Course for a slow comparison or Acid Fog Bursts to send faster particles into the walls. Walk north past the corners and doorway to see the crates, rails and rack. Smoke in the middle has open floor to spread across.',
};

export const particleObstacleTerrain = {
  tileset: 'tds01',
  tile(column, row) {
    if (column === 1) return [1, 0, 0];
    if (column === 3) return [row === 3 ? 6 : 1, 2, 0];
    if (column === 2) return [row === 2 || row === 3 ? 3 : 4, row === 3 ? 2 : 0, 0];
    return [5, 0, 0];
  },
};

const route = {tag: 'sh_part_fx_lab', x: 25, y: 35};
const returnPosition = [25, 32, 0];
const fireball = {id: 22, label: 'VFX_FNF_FIREBALL', model: 'vff_explfire'};
const acidFog = {id: 257, label: 'VFX_FNF_GAS_EXPLOSION_ACID', model: 'vff_gasacid'};
const acidCloud = {id: 0, label: 'VFX_PER_FOGACID', model: 'vps_fogacid', seconds: 12};
const cloudCallback = 'sh_fx_cloud_noop';
const cloudActive = 'PARTICLE_EDGE_CLOUD_ACTIVE';
const cloudResetSeconds = acidCloud.seconds + 0.5;
const softSmoke = {id: 39, label: 'VFX_PER_FOGBEWILDERMENT', model: 'vim_mentcloud', seconds: 35};
const smokeStation = 'sh_fx_smoke';
const smokeActive = 'PARTICLE_EDGE_SMOKE_ACTIVE';
const smokeResetSeconds = softSmoke.seconds + 0.5;
const smokeImpacts = {
  sh_fx_smoke_face: [20.7, 26.85, 0.1],
  sh_fx_smoke_open: [27.5, 26.85, 0.1],
};
const impacts = {
  sh_fx_open: [30, 22.6, 0.1],
  sh_fx_wall: [21.75, 27.4, 0.1],
};
const denseImpacts = Object.fromEntries([24, 29].flatMap((y, row) =>
  [15, 19, 23, 27, 31, 35].map((x, column) => ['sh_fx_d' + (row * 6 + column), [x, y, 0.1]])));
const controls = [
  {tag: 'sh_fx_fire', label: 'Fireball', x: 21, y: 17, visual: fireball},
  {tag: 'sh_fx_acid', label: 'Acid Fog', x: 23, y: 19, visual: acidFog},
  {tag: 'sh_fx_dense', label: 'Dense Spell Barrage', x: 29, y: 17},
  {tag: smokeStation, label: 'Soft Edge Smoke', x: 22.6, y: 23.2},
];
const interval = 1.5;
const pulseCount = 40;
const pulsesLeft = 'PARTICLE_EDGE_PULSES';
const pendingPulse = 'PARTICLE_EDGE_PENDING';
const pulseScript = 'sh_fx_pulse';
const courseSmokeStation = 'sh_fxo_smoke';
const courseBurstStation = 'sh_fxo_bursts';
const coursePulseScript = 'sh_fxo_pulse';
const coursePulseCount = 16;
const courseSmoke = {
  sh_fxo_west: [20.05, 24.1, 0.1],
  sh_fxo_east: [29.95, 24.1, 0.1],
  sh_fxo_corner: [20.7, 26.85, 0.1],
  sh_fxo_corner2: [28.75, 33.3, 0.1],
  sh_fxo_jamb: [32.65, 36.7, 0.1],
  sh_fxo_doorway: [32.65, 35, 0.1],
  sh_fxo_crate: [24, 40.35, 0.1],
  sh_fxo_gap: [25.05, 40.35, 0.1],
  sh_fxo_open: [24, 22.7, 0.1],
};
const courseBursts = {
  ...courseSmoke,
  sh_fxo_rail: [25, 42.25, 0.15],
  sh_fxo_rack: [27.2, 41.8, 0.15],
};
const courseProps = [
  {kind: 'crate', tag: 'sh_fxo_box_a', name: 'Stacked crates', x: 24, y: 41, z: 0},
  {kind: 'crate', tag: 'sh_fxo_box_top_a', name: 'Stacked crates', x: 24, y: 41, z: 0.75},
  {kind: 'crate', tag: 'sh_fxo_box_b', name: 'Stacked crates', x: 26.1, y: 41, z: 0},
  {kind: 'crate', tag: 'sh_fxo_box_top_b', name: 'Stacked crates', x: 26.1, y: 41, z: 0.75},
  {kind: 'fence', tag: 'sh_fxo_fence', name: 'Open rails', x: 25, y: 43, z: 0},
  {kind: 'rack', tag: 'sh_fxo_prop_rack', name: 'Weapon rack', x: 27.2, y: 42.6, z: 0},
];

const self = {self: true};
const user = {call: 'GetLastUsedBy', args: []};
const call = (name, ...args) => ({call: name, args});
const near = (point, destination) => Math.abs(point[0] - destination[0]) < 0.01
  && Math.abs(point[1] - destination[1]) < 0.01 && Math.abs(point[2] - destination[2]) < 0.01;

class ParticleLabScript extends OracleScript {
  delay(seconds, command) {
    this.byte(NCS_OP.STORESTATE, 16);
    this.i32(0);
    this.i32(0);
    const jump = this.code.length;
    this.byte(NCS_OP.JMP, 0);
    this.i32(0);
    this.statement(command);
    this.byte(NCS_OP.RETN, 0);
    this.patchBranch(jump, this.code.length);
    this.expr({float: seconds});
    const action = this.api.get('DelayCommand');
    assert.deepEqual(action.args.map(argument => argument.type), ['float', 'action']);
    this.byte(NCS_OP.ACTION, 0, action.id >>> 8, action.id & 255, 2);
  }
}

function launch(code, visual, tag) {
  const zero = {float: 0};
  const origin = call('Vector', zero, zero, zero);
  const location = call('GetLocation', call('GetWaypointByTag', tag));
  code.statement(call('ApplyEffectAtLocation', 0,
    call('EffectVisualEffect', visual.id, 0, {float: 1}, origin, origin), location, zero));
}

function launchPersistentPair(code, visual, markers) {
  for (const tag of Object.keys(markers)) {
    const location = call('GetLocation', call('GetWaypointByTag', tag));
    const effect = call('EffectAreaOfEffect', visual.id, cloudCallback, cloudCallback, cloudCallback);
    code.statement(call('ApplyEffectAtLocation', 1, effect, location, {float: visual.seconds}));
  }
}

function startAcidClouds(code) {
  code.ifThen(call('GetLocalInt', self, cloudActive), () => {}, () => {
    code.statement(call('SetLocalInt', self, cloudActive, 1));
    launchPersistentPair(code, acidCloud, impacts);
    // Leave the existing pair alone if the station is used before the old clouds expire.
    code.delay(cloudResetSeconds, call('SetLocalInt', self, cloudActive, 0));
  });
}

function toggleSoftSmoke(code, station, markers, started) {
  code.ifThen(call('GetLocalInt', self, smokeActive), () => {
    for (const tag of Object.keys(markers)) {
      const location = call('GetLocation', call('GetWaypointByTag', tag));
      const cloud = call('GetNearestObjectToLocation', 16, location, 1);
      code.ifThen(call('GetIsObjectValid', cloud), () => {
        const creator = call('GetAreaOfEffectCreator', cloud);
        const creatorTag = call('GetStringLowerCase', call('GetTag', creator));
        code.ifThen({equalString: [creatorTag, station]}, () => {
          code.statement(call('DestroyObject', cloud, {float: 0}));
        });
      });
    }
    // Keep the original deadline even if the stop request has not retired its objects yet.
    code.statement(call('SendMessageToPC', user, 'Smoke stopped. The station is ready again at the end of the current 35-second cycle.'));
  }, () => {
    code.statement(call('SetLocalInt', self, smokeActive, 1));
    launchPersistentPair(code, softSmoke, markers);
    code.delay(smokeResetSeconds, call('SetLocalInt', self, smokeActive, 0));
    code.statement(call('SendMessageToPC', user, started));
  });
}

function toggleBarrage(code, script, count, started, stopped) {
  code.ifThen(call('GetLocalInt', self, pulsesLeft), () => {
    code.statement(call('SetLocalInt', self, pulsesLeft, 0));
    code.statement(call('SendMessageToPC', user, stopped));
  }, () => {
    code.statement(call('SetLocalInt', self, pulsesLeft, count));
    code.ifThen(call('GetLocalInt', self, pendingPulse), () => {}, () => {
      code.statement(call('ExecuteScript', script, self));
    });
    code.statement(call('SendMessageToPC', user, started));
  });
}

function addAcidFogBarrage(add, api, script, markers) {
  const pulse = new ParticleLabScript(api);
  pulse.statement(call('SetLocalInt', self, pendingPulse, 0));
  pulse.ifThen(call('GetLocalInt', self, pulsesLeft), () => {
    pulse.statement(call('SetLocalInt', self, pulsesLeft, {add: [call('GetLocalInt', self, pulsesLeft), -1]}));
    for (const tag of Object.keys(markers)) launch(pulse, acidFog, tag);
    pulse.ifThen(call('GetLocalInt', self, pulsesLeft), () => {
      pulse.statement(call('SetLocalInt', self, pendingPulse, 1));
      pulse.delay(interval, call('ExecuteScript', script, self));
    });
  });
  add(script, 2010, pulse.finish());
}

function configureParticleRoom(layout) {
  Object.assign(layout.area.fields, {
    Flags: field(4, 1), WindPower: field(5, 0),
    SunAmbientColor: field(4, 0x383e46), MoonAmbientColor: field(4, 0x383e46),
    SunDiffuseColor: field(4, 0), MoonDiffuseColor: field(4, 0),
  });
}

export function populateParticleEdgeLab({roomState, place, gate, waypoint, add, api}) {
  const lab = roomState(particleEdgeRoom.key);
  const particles = roomState('sh_particle');
  configureParticleRoom(lab);
  gate(particles, route.tag, particleEdgeRoom.name, particleEdgeRoom.entry, route.x, route.y);
  waypoint(particles, particleEdgeRoom.returnTo, 'Particle Edge Lab return', ...returnPosition, [0, -1]);
  for (const [tag, location] of Object.entries({...impacts, ...denseImpacts, ...smokeImpacts})) {
    waypoint(lab, tag, 'Spell impact', ...location, [0, 1]);
  }
  for (const station of controls) {
    place(lab, 'chest', station.tag, station.label, station.x, station.y, {use: station.tag});
    const script = new ParticleLabScript(api);
    script.ifThen(call('GetIsPC', user), () => {
      if (station.visual) {
        for (const tag of Object.keys(impacts)) launch(script, station.visual, tag);
        if (station.visual === acidFog) startAcidClouds(script);
      } else if (station.tag === smokeStation) {
        toggleSoftSmoke(script, smokeStation, smokeImpacts,
          'Soft Edge Smoke is active for 35 seconds. Look for the fade where it meets the pillar.');
      } else {
        toggleBarrage(script, pulseScript, pulseCount,
          'Dense spell barrage started for one minute.', 'Dense spell barrage stopped.');
      }
    });
    add(station.tag, 2010, script.finish());
  }

  // Named empty scripts override the stock damaging enter, heartbeat and exit callbacks.
  add(cloudCallback, 2010, new ParticleLabScript(api).finish());

  addAcidFogBarrage(add, api, pulseScript, denseImpacts);
}

export function populateParticleObstacleCourse({roomState, place, waypoint, add, api}) {
  const room = roomState(particleObstacleRoom.key);
  configureParticleRoom(room);
  for (const [tag, location] of Object.entries(courseBursts)) {
    waypoint(room, tag, 'Particle source', ...location, [0, 1]);
  }
  for (const {kind, tag, name, x, y, z} of courseProps) place(room, kind, tag, name, x, y, {z});
  place(room, 'chest', courseSmokeStation, 'Smoke Course', 22.6, 18.1, {
    use: courseSmokeStation, description: 'Run smoke for 35 seconds. Use again to stop it.',
  });
  place(room, 'chest2', courseBurstStation, 'Acid Fog Bursts', 27.4, 18.1, {
    use: courseBurstStation, description: 'Pulse faster particles for 24 seconds. Use again to stop.',
  });
  const smoke = new ParticleLabScript(api);
  smoke.ifThen(call('GetIsPC', user), () => toggleSoftSmoke(smoke, courseSmokeStation, courseSmoke,
    'Smoke Course is active for 35 seconds. Compare the corner, doorway and crate gap with the open-floor plume.'));
  add(courseSmokeStation, 2010, smoke.finish());
  const bursts = new ParticleLabScript(api);
  bursts.ifThen(call('GetIsPC', user), () => toggleBarrage(bursts, coursePulseScript, coursePulseCount,
    'Acid Fog Bursts are active for 24 seconds. Watch the walls, rails and rack.', 'Acid Fog Bursts stopped.'));
  add(courseBurstStation, 2010, bursts.finish());
  addAcidFogBarrage(add, api, coursePulseScript, courseBursts);
}

function floorCoversPoint(vertices, x, y) {
  const side = (a, b) => (b[0] - a[0]) * (-y - a[2]) - (b[2] - a[2]) * (x - a[0]);
  const distances = vertices.map((a, i) => side(a, vertices[(i + 1) % 3]));
  return distances.every(d => d >= -1e-5) || distances.every(d => d <= 1e-5);
}

export async function verifyParticleEdgeLab({resources, catalog, api, visualRows}) {
  const {key, name, entry, start, returnTo} = particleEdgeRoom;
  const area = parseGff(resources.get(key + ':2012')).root;
  const lab = parseGff(resources.get(key + ':2023')).root;
  const particles = parseGff(resources.get('sh_particle:2023')).root;
  assert.equal(particles.TriggerList.find(trigger => trigger.Tag === route.tag + '_walk')?.LinkedTo, entry);
  assert.equal(lab.TriggerList.find(trigger => trigger.Tag === key + '_out_walk')?.LinkedTo, returnTo);
  const arrival = particles.WaypointList.find(marker => marker.Tag === returnTo);
  assert(near([arrival.XPosition, arrival.YPosition, arrival.ZPosition], returnPosition));
  assert.equal(area.Flags & 1, 1);
  assert.equal(area.Tileset, particleEdgeTerrain.tileset);
  assert.equal(lab['Creature List'].length, 0);

  const installedVisuals = [fireball, acidFog];
  for (const visual of installedVisuals) {
    assert.equal(visualRows[visual.id]?.Label, visual.label);
    assert.equal(visualRows[visual.id]?.Type_FD, 'F');
    assert.equal(visualRows[visual.id]?.Imp_Root_M_Node, visual.model);
    const model = parseModel(await catalog.getResource(visual.model, 2002));
    const blends = model.nodes.filter(node => node.type === 'emitter' && node.properties.texture !== 'NULL')
      .map(node => node.properties.blend);
    assert(blends.includes('Normal') && blends.includes('Lighten'), visual.model);
  }
  assert.equal(visualRows[acidFog.id].ShakeType, '****', 'The timed barrage must not shake the camera');
  const persistent = parse2da(decodeResourceText(await catalog.getResource('vfx_persistent', 2017))).orderedRows;
  const stockCloud = persistent[acidCloud.id];
  assert.deepEqual([stockCloud.LABEL, stockCloud.MODEL01, stockCloud.MODEL02, stockCloud.MODEL03],
    [acidCloud.label, acidCloud.model, acidCloud.model, acidCloud.model]);
  const cloudModel = parseModel(await catalog.getResource(acidCloud.model, 2002));
  assert(cloudModel.animations.some(animation => animation.name === 'duration' && animation.length > 0));
  assert(cloudModel.nodes.some(node => node.type === 'emitter' && node.properties.blend === 'Normal'));
  const smokeRow = persistent[softSmoke.id];
  assert.deepEqual([smokeRow.LABEL, smokeRow.MODEL01, smokeRow.MODEL02, smokeRow.MODEL03],
    [softSmoke.label, softSmoke.model, softSmoke.model, softSmoke.model]);
  const smokeModel = parseModel(await catalog.getResource(softSmoke.model, 2002));
  assert(smokeModel.animations.some(animation => animation.name === 'duration' && animation.length > 0));
  const smokeEmitters = smokeModel.nodes.filter(node => node.type === 'emitter' && node.properties.texture !== 'NULL');
  assert.equal(smokeEmitters.length, 1);
  const smoke = smokeEmitters[0].properties;
  assert(smoke.render === 'Normal' && smoke.blend === 'Normal' && !(smoke.flags & 512));
  assert(smoke.sizestart >= 1 && smoke.sizeend >= 5 && smoke.birthrate * smoke.lifeexp <= 100);

  const {tiles, transition} = parseTileset(decodeResourceText(await catalog.getResource(area.Tileset, 2013)));
  assert.equal(area.Tile_List[12].Tile_ID, 3);
  const pillarModel = parseModel(await catalog.getResource(tiles[3].model, 2002));
  const pillar = pillarModel.nodes.find(node => node.name === 'TDSmesh2034');
  assert(pillar?.render && pillar.alpha === 1 && pillar.faces.length && pillar.bitmap.toLowerCase() === 'tds01_pillar01');
  const faceX = 25 + pillar.position[0] + Math.max(...pillar.verts.map(vertex => vertex[0]));
  assert(impacts.sh_fx_wall[0] - faceX > 0 && impacts.sh_fx_wall[0] - faceX <= 0.3);
  const westX = 25 + pillar.position[0] + Math.min(...pillar.verts.map(vertex => vertex[0]));
  const frontY = 25 + pillar.position[1] + Math.min(...pillar.verts.map(vertex => vertex[1]));
  const [smokeX, smokeY, smokeZ] = smokeImpacts.sh_fx_smoke_face;
  assert(smokeX > westX && smokeX < faceX);
  assert(frontY > smokeY && frontY - smokeY <= 0.2);
  assert.deepEqual(smokeImpacts.sh_fx_smoke_open.slice(1), [smokeY, smokeZ]);
  const walk = await loadAreaWalkmesh({
    resRef: key, width: area.Width, tileHeight: transition, tiles: area.Tile_List.map(tile => ({
      model: tiles[tile.Tile_ID].model, orientation: tile.Tile_Orientation, height: tile.Tile_Height,
    })),
  }, catalog);
  assert.deepEqual(walk.missing, []);
  const stations = ['entry', 'exit', 'sign', 'reset'].map(kind => kind === 'entry' ? start : particleEdgeRoom[kind]);
  stations.push(...controls.map(({x, y}) => [x, y, 0]), ...Object.values(impacts), ...Object.values(denseImpacts),
    ...Object.values(smokeImpacts));
  for (const [x, y] of stations) {
    assert(walk.triangles.some(({vertices}) => floorCoversPoint(vertices, x, y)),
      'Particle Edge Lab station has no walkable floor at ' + [x, y]);
  }

  const courseKey = particleObstacleRoom.key, courseEntry = particleObstacleRoom.entry;
  const course = parseGff(resources.get(courseKey + ':2023')).root;
  const courseArea = parseGff(resources.get(courseKey + ':2012')).root;
  assert.equal(courseArea.Flags & 1, 1);
  assert.equal(courseArea.Tileset, area.Tileset);
  assert(course.WaypointList.some(marker => marker.Tag === courseEntry));
  assert.equal(course.TriggerList.find(trigger => trigger.Tag === courseKey + '_out_walk')?.LinkedTo, entry);
  assert.deepEqual(courseArea.Tile_List.map(tile => [tile.Tile_ID, tile.Tile_Orientation, tile.Tile_Height]),
    courseArea.Tile_List.map((_tile, index) => particleObstacleTerrain.tile(index % courseArea.Width, Math.floor(index / courseArea.Width))));
  const courseWalk = await loadAreaWalkmesh({
    resRef: courseKey, width: courseArea.Width, tileHeight: transition,
    tiles: courseArea.Tile_List.map(tile => ({
      model: tiles[tile.Tile_ID].model, orientation: tile.Tile_Orientation, height: tile.Tile_Height,
    })),
  }, catalog);
  assert.deepEqual(courseWalk.missing, []);
  assert.equal(course['Creature List'].length, 0);
  for (const prop of courseProps) {
    const actual = course['Placeable List'].find(row => row.Tag === prop.tag);
    assert(actual && near([actual.X, actual.Y, actual.Z], [prop.x, prop.y, prop.z]), prop.tag);
    assert.deepEqual([actual.Static, actual.Useable], [1, 0], prop.tag);
  }
  for (const tag of [courseSmokeStation, courseBurstStation]) {
    const control = course['Placeable List'].find(row => row.Tag === tag);
    assert(control && control.Useable && control.OnUsed === tag);
  }
  const coursePoints = [particleObstacleRoom.start, particleObstacleRoom.exit, particleObstacleRoom.sign,
    ...Object.values(courseBursts), ...course['Placeable List'].map(prop => [prop.X, prop.Y, prop.Z])];
  for (const [x, y] of coursePoints) {
    assert(courseWalk.triangles.some(({vertices}) => floorCoversPoint(vertices, x, y)),
      'Particle Obstacle Course point has no walkable floor at ' + [x, y]);
  }

  const markerIds = new Map();
  const markerTags = new Map();
  const smokeMarkers = {...smokeImpacts, ...courseSmoke};
  for (const [i, marker] of [...lab.WaypointList, ...course.WaypointList].entries()) {
    markerIds.set(marker.Tag, i + 10);
    markerTags.set(i + 10, marker.Tag);
    const expected = impacts[marker.Tag] ?? denseImpacts[marker.Tag] ?? smokeImpacts[marker.Tag] ?? courseBursts[marker.Tag];
    if (expected) assert(near([marker.XPosition, marker.YPosition, marker.ZPosition], expected), marker.Tag);
  }
  const scripts = new Map([...controls.map(station => station.tag), pulseScript, cloudCallback,
    courseSmokeStation, courseBurstStation, coursePulseScript].map(tag =>
    [tag, parseNcs(resources.get(tag + ':2010'), tag)]));
  for (const station of controls) assert.equal(lab['Placeable List'].find(prop => prop.Tag === station.tag)?.OnUsed, station.tag);

  const pc = 1, control = 2;
  const local = new Map();
  const emitted = [];
  const clouds = [];
  const smokeLaunches = [];
  const smokeOwners = new Map();
  const smokeStops = [];
  const schedule = [];
  let actorIsPC = true;
  let smokeCreatorTag = smokeStation;
  const commands = {
    GetLastUsedBy: () => pc,
    GetIsPC: ([actor]) => Number(actor === pc && actorIsPC),
    GetWaypointByTag: ([tag]) => markerIds.get(tag),
    GetLocation: ([id]) => ({tag: markerTags.get(id)}),
    Vector: values => values,
    EffectVisualEffect: ([id, missing, scale, translation, rotation]) => {
      assert.deepEqual([missing, scale, translation, rotation], [0, 1, [0, 0, 0], [0, 0, 0]]);
      return {id};
    },
    EffectAreaOfEffect: ([id, enter, heartbeat, exit]) => {
      assert([acidCloud.id, softSmoke.id].includes(id));
      assert.deepEqual([enter, heartbeat, exit], [cloudCallback, cloudCallback, cloudCallback]);
      return {id, persistent: true};
    },
    ApplyEffectAtLocation: ([duration, visual, location, seconds]) => {
      assert(location.tag);
      if (visual.persistent && visual.id === softSmoke.id) {
        assert.deepEqual([duration, seconds], [1, softSmoke.seconds]);
        assert(location.tag in smokeMarkers);
        assert(!smokeOwners.has(location.tag), 'Smoke start must never overlap a live owner from the same station');
        smokeOwners.set(location.tag, 100 + smokeLaunches.length);
        smokeLaunches.push([visual.id, location.tag]);
      } else if (visual.persistent) {
        assert.deepEqual([duration, seconds], [1, acidCloud.seconds]);
        clouds.push([visual.id, location.tag]);
      } else {
        assert.deepEqual([duration, seconds], [0, 0]);
        emitted.push([visual.id, location.tag]);
      }
    },
    GetNearestObjectToLocation: ([type, location, ordinal]) => {
      assert.deepEqual([type, ordinal], [16, 1]);
      assert(location.tag in smokeMarkers);
      return smokeOwners.get(location.tag) ?? 0x7f000000;
    },
    GetIsObjectValid: ([id]) => Number(id !== 0x7f000000),
    GetAreaOfEffectCreator: ([id]) => id === 999 ? pc : control,
    GetTag: ([id]) => id === control ? smokeCreatorTag.toUpperCase() : 'other_player',
    GetStringLowerCase: ([text]) => text.toLowerCase(),
    DestroyObject: ([id, seconds]) => {
      assert.equal(seconds, 0);
      assert.notEqual(id, 999, 'A cloud created by anyone else must never be stopped');
      const tag = [...smokeOwners].find(([, owner]) => owner === id)?.[0];
      assert(tag);
      smokeOwners.delete(tag);
      smokeStops.push(tag);
    },
    GetLocalInt: ([owner, field]) => {
      assert.equal(owner, control);
      return local.get(field) ?? 0;
    },
    SetLocalInt: ([owner, field, value]) => {
      assert.equal(owner, control);
      local.set(field, value);
    },
    SendMessageToPC: ([actor]) => assert.equal(actor, pc),
    ExecuteScript: async ([script, owner]) => {
      assert([pulseScript, coursePulseScript].includes(script));
      assert.equal(owner, control);
      await run(script);
    },
    DelayCommand: ([seconds, action]) => {
      assert.equal(seconds, local.get(smokeActive) ? smokeResetSeconds : local.get(cloudActive) ? cloudResetSeconds : interval);
      schedule.push(action);
      assert.equal(schedule.length, 1, 'Overlapping pulse timers');
    },
  };
  const vm = new NwScriptVm({api, command: command => commands[command], instructionLimit: 700});
  async function run(tag) {
    assert.equal((await vm.run(scripts.get(tag), control)).stack.length, 0);
  }
  async function nextPulse() {
    const action = schedule.shift();
    assert(action);
    assert.equal((await vm.run(action.program, control, {situation: action, depth: 1})).stack.length, 0);
  }

  actorIsPC = false;
  for (const {tag} of controls) await run(tag);
  await run(courseSmokeStation);
  await run(courseBurstStation);
  assert.deepEqual([emitted.length, clouds.length, schedule.length, smokeLaunches.length], [0, 0, 0, 0]);
  actorIsPC = true;
  await run(cloudCallback);
  assert.deepEqual([emitted.length, clouds.length, schedule.length], [0, 0, 0]);
  for (const station of controls.filter(station => station.visual)) await run(station.tag);
  assert.deepEqual(emitted.splice(0), installedVisuals.flatMap(({id}) => Object.keys(impacts).map(tag => [id, tag])));
  const cloudPair = Object.keys(impacts).map(tag => [acidCloud.id, tag]);
  assert.deepEqual(clouds, cloudPair);
  await run('sh_fx_acid');
  assert.deepEqual(clouds, cloudPair, 'Recasting must share the active clouds');
  await nextPulse();
  await run('sh_fx_acid');
  assert.deepEqual(clouds, [...cloudPair, ...cloudPair], 'Cloud station unlocks after expiry');
  await nextPulse();
  emitted.length = 0;

  const smokePair = Object.keys(smokeImpacts).map(tag => [softSmoke.id, tag]);
  await run(smokeStation);
  assert.deepEqual(smokeLaunches, smokePair);
  await run(smokeStation);
  assert.deepEqual(smokeStops, Object.keys(smokeImpacts));
  await run(smokeStation);
  assert.deepEqual(smokeLaunches, smokePair, 'Repeated use during cleanup must stay bounded');
  await nextPulse();
  await run(smokeStation);
  assert.deepEqual(smokeLaunches, [...smokePair, ...smokePair]);
  smokeOwners.set('sh_fx_smoke_open', 999);
  await run(smokeStation);
  assert.deepEqual(smokeStops, [...Object.keys(smokeImpacts), 'sh_fx_smoke_face']);
  assert.equal(smokeOwners.get('sh_fx_smoke_open'), 999, 'A foreign cloud is not stopped');
  smokeOwners.clear();
  await nextPulse();

  await run('sh_fx_dense');
  assert.deepEqual(emitted.splice(0), Object.keys(denseImpacts).map(tag => [acidFog.id, tag]));
  await run('sh_fx_dense');
  assert.equal(local.get(pulsesLeft), 0);
  await nextPulse();
  assert.deepEqual([emitted.length, schedule.length], [0, 0]);
  await run('sh_fx_dense');
  await run('sh_fx_dense');
  await run('sh_fx_dense');
  assert.equal(emitted.length, Object.keys(denseImpacts).length, 'Restart uses the existing timer');
  for (let i = 0; i < pulseCount; ++i) await nextPulse();
  assert.deepEqual([local.get(pulsesLeft), local.get(pendingPulse), schedule.length], [0, 0, 0]);
  assert.equal(emitted.length, (pulseCount + 1) * Object.keys(denseImpacts).length);
  assert.equal(clouds.length, 4, 'The barrage must use instant visuals only');
  smokeCreatorTag = courseSmokeStation;
  smokeLaunches.length = 0;
  smokeStops.length = 0;
  await run(courseSmokeStation);
  assert.deepEqual(smokeLaunches, Object.keys(courseSmoke).map(tag => [softSmoke.id, tag]));
  await run(courseSmokeStation);
  assert.deepEqual(smokeStops, Object.keys(courseSmoke));
  assert.equal(smokeOwners.size, 0);
  await nextPulse();

  emitted.length = 0;
  await run(courseBurstStation);
  for (let pulse = 1; pulse < coursePulseCount; pulse++) await nextPulse();
  assert.deepEqual([schedule.length, local.get(pendingPulse), local.get(pulsesLeft)], [0, 0, 0]);
  assert.equal(emitted.length, coursePulseCount * Object.keys(courseBursts).length);
  assert.deepEqual(emitted.slice(0, Object.keys(courseBursts).length),
    Object.keys(courseBursts).map(tag => [acidFog.id, tag]));
  emitted.length = 0;
  await run(courseBurstStation);
  await run(courseBurstStation);
  await nextPulse();
  assert.equal(emitted.length, Object.keys(courseBursts).length, 'Stopping the course cancels future pulses');

  return {key, name, route, returnTo, entry, walkableStations: stations.length,
    obstacleCourse: {key: courseKey, entry: courseEntry, smokeStation: courseSmokeStation, burstStation: courseBurstStation,
      walkablePoints: coursePoints.length, smoke: courseSmoke, bursts: courseBursts, props: courseProps},
    visuals: installedVisuals, impacts, wallFaceGap: impacts.sh_fx_wall[0] - faceX, denseImpacts,
    interval, pulseCount, timerDeduplicated: true, acidCloud: {...acidCloud, callback: cloudCallback, recastReuses: true},
    softSmoke: {...softSmoke, station: controls.find(station => station.tag === smokeStation), impacts: smokeImpacts,
      faceGap: frontY - smokeY, emitterCount: smokeEmitters.length, particlesPerCloud: smoke.birthrate * smoke.lifeexp,
      stopsOwnedOnly: true, recastBounded: true}};
}