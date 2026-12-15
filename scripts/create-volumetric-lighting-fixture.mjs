import assert from 'node:assert/strict';

import { loadAreaWalkmesh, parse2da, parseTileset } from '../src/area.js';
import { parseGff } from '../src/gff.js';
import { gffField as field } from '../src/gff_writer.js';
import { parseModel } from '../src/model_parser.js';
import { NCS_OP, parseNcs } from '../src/ncs.js';
import { NwScriptVm } from '../src/nwscript_vm.js';
import { decodeResourceText } from '../src/resource_archive.js';
import { rotateTilePoint } from '../src/tile_surface_mesh.js';
import { OracleScript } from './native-oracle-data.mjs';

export const lightingGalleryCamera = {yawDegrees:28, pitch:87, distance:8};
const galleryYaw = lightingGalleryCamera.yawDegrees * Math.PI / 180;

export const lightingGalleryRoom = {
  key: 'sh_volum',
  name: 'Shadowed Lighting Gallery',
  entry: 'sh_volum_in',
  start: [24.9, 27.1, 0],
  facing: [Math.cos(galleryYaw), Math.sin(galleryYaw)],
  exit: [18, 25, 0],
  sign: [22, 27, 0],
  returnTo: 'sh_light_in',
  returnLabel: 'Light & Shadow',
  intro: 'Look toward the cyan light behind the gate and the amber light in the open. Keep the camera still while you switch Shadowed Volumetric Lighting between Off and High. Watch the gaps between the bars and the patrol as it crosses the lights.',
};

const northReceiverColumns = [1, 2, 3];
const eastReceiverRows = [1, 2, 3];

export const lightingGalleryTerrain = {
  tileset: 'tdm01',
  tile(column, row) {
    if (row === 3 && northReceiverColumns.includes(column)) return [1, 3, 0];
    // The west face of this rock wall is the dark backdrop behind the gallery.
    if (column === 3 && eastReceiverRows.includes(row)) return [1, 2, 0];
    // The east wall has a north/south opening at Y=25.
    if (column === 2) return [row === 2 ? 6 : 1, 0, 0];
    return [4, 0, 0];
  },
};

export const lightingGalleryAssets = {
  cageWall: [306, 'plc_x0_cwl'],
  blueLight: [15107, 'dag_invisible'],
  orangeLight: [15109, 'dag_invisible'],
  galleryCrystal: [451, 'px2_d08'],
};

const B = value => field(0, value);
const I = value => field(5, value);
const D = value => field(4, value);
const F = value => field(8, value);
const R = value => field(11, value);
const T = value => field(12, value);
const call = (name, ...args) => ({call: name, args});
const self = {self: true};

const caveAmbient = 0x0c0907;
const brightness = {
  Flags: D(1), DayNightCycle: B(0), IsNight: B(0),
  SunAmbientColor: D(caveAmbient), MoonAmbientColor: D(caveAmbient),
  SunDiffuseColor: D(0), MoonDiffuseColor: D(0), SunShadows: B(0), MoonShadows: B(0),
  SunFogAmount: B(18), MoonFogAmount: B(18), SunFogColor: D(0x181818), MoonFogColor: D(0x181818),
  ChanceRain: I(0), ChanceSnow: I(0), ChanceLightning: I(0), WindPower: I(0),
};

const patrol = {
  tag: 'sh_volum_guard',
  script: 'sh_volum_walk',
  start: {tag: 'sh_volum_south', position: [26.6, 21.7, 0.25]},
  end: {tag: 'sh_volum_north', position: [26.6, 28.3, 0.25]},
};

const gate = {position:[27.65, 25], bearing:Math.PI / 2};

const lamps = [
  {kind:'blueLight', tag:'sh_volum_cold', name:'Cyan point light', position:[28.45, 25.0, 1.4], appearance:15107, color:13},
  {kind:'orangeLight', tag:'sh_volum_warm', name:'Amber point light', position:[26.75, 21.8, 1.85], appearance:15109, color:29},
];

function patrolScript(api) {
  class WalkScript extends OracleScript {
    expr(node) {
      if (!node?.floatAtLeast) return super.expr(node);
      this.expr(node.floatAtLeast[0]);
      this.expr({float: node.floatAtLeast[1]});
      this.byte(NCS_OP.GEQ, 0x21);
    }
  }
  const code = new WalkScript(api);
  const start = call('GetWaypointByTag', patrol.start.tag);
  const end = call('GetWaypointByTag', patrol.end.tag);
  const walk = endpoint => code.statement(call('ActionMoveToLocation', call('GetLocation', endpoint), 0));
  code.ifThen({ge: [call('GetCurrentAction', self), 65535]}, () => {
    code.ifThen(call('GetIsObjectValid', start), () => {
      code.ifThen(call('GetIsObjectValid', end), () => {
        code.ifThen({floatAtLeast: [call('GetDistanceBetween', self, end), 1]}, () => walk(end), () => walk(start));
      });
    });
  });
  return code.finish();
}

export function populateLightingGallery({layout, place, creature, waypoint, add, api}) {
  Object.assign(layout.area.fields, brightness);
  place(layout, 'cageWall', 'sh_volum_bars', 'Barred cyan light', ...gate.position, {bearing:gate.bearing});
  place(layout, 'galleryCrystal', 'sh_volum_blue_crystal', 'Cyan cave crystal', ...lamps[0].position.slice(0, 2));
  place(layout, 'galleryCrystal', 'sh_volum_amber_crystal', 'Amber cave crystal', ...lamps[1].position.slice(0, 2), {z:0.25});
  for (const light of lamps) {
    const [x, y, z] = light.position;
    place(layout, light.kind, light.tag, light.name, x, y, {z});
    Object.assign(layout.git.fields['Placeable List'].value.at(-1).fields, {
      Static: B(0), LightState: B(1),
    });
  }

  waypoint(layout, patrol.start.tag, 'Patrol south', ...patrol.start.position, [0, 1]);
  waypoint(layout, patrol.end.tag, 'Patrol north', ...patrol.end.position, [0, -1]);
  creature(layout, patrol.tag, 'Gallery Patrol', ...patrol.start.position.slice(0, 2));
  const actor = layout.git.fields['Creature List'].value.at(-1);
  for (const fieldName of Object.keys(actor.fields)) {
    if (fieldName.startsWith('Script')) actor.fields[fieldName] = R('');
  }
  Object.assign(actor.fields, {
    LastName: T(''), Description: T('Walks across the gallery lights.'),
    ZPosition: F(patrol.start.position[2]), WalkRate: I(4),
    ScriptSpawn: R(patrol.script), ScriptHeartbeat: R(patrol.script),
  });
  add(patrol.script, 2010, patrolScript(api));
}

const vectorMinus = (a, b) => a.map((value, axis) => value - b[axis]);
const vectorPlus = (a, b) => a.map((value, axis) => value + b[axis]);
const vectorScale = (value, factor) => value.map(component => component * factor);
const dot = (a, b) => a.reduce((sum, value, axis) => sum + value * b[axis], 0);
const cross = ([x, y, z], [a, b, c]) => [y*c - z*b, z*a - x*c, x*b - y*a];

function modelTriangles(model, placeVertex, shadowOnly = true) {
  return model.nodes.filter(node => node.type === 'trimesh' && node.render && (node.shadow || !shadowOnly)
  ).flatMap(node => {
    const vertices = node.verts.map(vertex => {
      let point = vertex;
      for (let current = node; current; current = model.nodes[current.parentIndex]) {
        point = vectorScale(point, current.scale ?? 1);
        const [x, y, z, w] = current.orientation;
        const imaginary = [x, y, z];
        const offset = cross(imaginary, point);
        const rotation = vectorScale(vectorPlus(vectorScale(offset, w), cross(imaginary, offset)), 2);
        point = vectorPlus(vectorPlus(point, rotation), current.position);
      }
      return placeVertex(point);
    });
    return node.faces.map(face => face.slice(0, 3).map(index => vertices[index]));
  });
}

function nearestHit(ray, triangles) {
  const [origin, direction] = ray;
  let nearest = Infinity;
  for (const [a, b, c] of triangles) {
    const edge1 = vectorMinus(b, a);
    const edge2 = vectorMinus(c, a);
    const perpendicular = cross(direction, edge2);
    const determinant = dot(edge1, perpendicular);
    if (Math.abs(determinant) < 1e-7) continue;
    const offset = vectorMinus(origin, a);
    const u = dot(offset, perpendicular) / determinant;
    const otherPerpendicular = cross(offset, edge1);
    const v = dot(direction, otherPerpendicular) / determinant;
    if (u < 0 || v < 0 || u + v > 1) continue;
    const distance = dot(edge2, otherPerpendicular) / determinant;
    if (distance > 1e-6) nearest = Math.min(nearest, distance);
  }
  return nearest;
}

function transformPlaceable(object, [x, y, z]) {
  const cosine = Math.cos(object.Bearing);
  const sine = Math.sin(object.Bearing);
  return [object.X + x*cosine - y*sine, object.Y + x*sine + y*cosine, object.Z + z];
}

function caveAreaGeometry(area, tiles, models) {
  return area.Tile_List.flatMap((tile, index) => {
    const column = index % area.Width;
    const row = Math.floor(index / area.Width);
    const model = models.get(tiles.tiles[tile.Tile_ID].model);
    return modelTriangles(model, ([dx, dy, z]) => [
      ...rotateTilePoint({x:column, y:row, orientation:tile.Tile_Orientation},
        [10 * column + 5 + dx, 10 * row + 5 + dy], false), z,
    ], false);
  });
}

function comparePointLightPaths({cave, props, iron}, viewProfile) {
  const pitch = viewProfile.pitch * Math.PI / 180;
  const forward = [Math.cos(galleryYaw) * Math.sin(pitch), Math.sin(galleryYaw) * Math.sin(pitch), -Math.cos(pitch)];
  const right = [Math.sin(galleryYaw), -Math.cos(galleryYaw), 0];
  const up = cross(right, forward);
  const eye = vectorMinus([lightingGalleryRoom.start[0], lightingGalleryRoom.start[1], 1],
    vectorScale(forward, viewProfile.distance));
  const focal = 0.5 / Math.tan(43 * Math.PI / 360);
  const obstacles = [...cave, ...props];
  const open = [];
  const occluded = [];
  for (const y of Array.from({length:31}, (_, index) => 23.5 + index * 0.10)) {
    const point = [26.35, y, 1.3];
    const sight = [eye, vectorMinus(point, eye)];
    const depth = dot(sight[1], forward);
    const view = [0.5 + focal * dot(sight[1], right) / (1.6 * depth), 0.5 - focal * dot(sight[1], up) / depth];
    if (depth <= 0 || view[0] <= 0.48 || view[0] >= 0.89 || view[1] <= 0.26 || view[1] >= 0.68) continue;
    const background = nearestHit(sight, obstacles);
    if (!Number.isFinite(background) || background <= 1 || nearestHit(sight, iron) <= 1) continue;
    const ray = [lamps[0].position, vectorMinus(point, lamps[0].position)];
    if (nearestHit(ray, obstacles) <= 1) continue;
    const blocked = nearestHit(ray, iron) < 1;
    const receiver = vectorPlus(eye, vectorScale(sight[1], background));
    (blocked ? occluded : open).push({point, view, receiver});
  }
  assert(open.length >= 2 && occluded.length >= 2,
    'The gallery view must expose illuminated air and a gate shadow against visible cave geometry');
  const amberPoint = [25.5, 22.25, 1.70];
  const amberRay = [lamps[1].position, vectorMinus(amberPoint, lamps[1].position)];
  assert(nearestHit(amberRay, [...obstacles, ...iron]) > 1, 'The amber comparison has an open air path');
  return {eye, cyan:{open, occluded}, amber:{receiver:amberPoint, clearAir:true}};
}
export async function verifyLightingGallery(resources, catalog, api) {
  const key = lightingGalleryRoom.key;
  const area = parseGff(resources.get(key + ':2012'), 'ARE ').root;
  const git = parseGff(resources.get(key + ':2023'), 'GIT ').root;
  for (const [name, field] of Object.entries(brightness)) assert.equal(area[name], field.value, name);
  assert.equal(area.Tileset, lightingGalleryTerrain.tileset);
  assert.deepEqual([area.Width, area.Height], [5, 5]);
  const doorway = area.Tile_List[12];
  assert.deepEqual([doorway.Tile_ID, doorway.Tile_Orientation, doorway.Tile_Height], [6, 0, 0]);
  const placeables = parse2da(decodeResourceText(await catalog.getResource('placeables', 2017))).orderedRows;
  const colors = parse2da(decodeResourceText(await catalog.getResource('lightcolor', 2017))).orderedRows;
  const tiles = parseTileset(decodeResourceText(await catalog.getResource(area.Tileset, 2013)));
  const readModel = async name => parseModel(await catalog.getResource(name, 2002));
  const grate = git['Placeable List'].find(row => row.Tag === 'sh_volum_bars');
  assert.deepEqual([grate.Appearance, grate.Static, grate.Useable], [306, 1, 0]);
  assert.equal(placeables[grate.Appearance].ModelName.toLowerCase(), 'plc_x0_cwl');
  const bars = await readModel('plc_x0_cwl');
  const visibleBars = bars.nodes.find(node => node.name === 'Object46');
  assert(visibleBars.shadow && visibleBars.render);
  const barSpans = Array.from({length: 7}, (_, index) => {
    const xs = visibleBars.verts.slice(index * 4, index * 4 + 4).map(vertex => vertex[0]);
    return [Math.min(...xs), Math.max(...xs)];
  }).sort((a, b) => a[0] - b[0]);
  assert(barSpans.every(([left, right], index) =>
    right - left > 0.09 && (index === 0 || left - barSpans[index - 1][1] > 0.14)));
  const opening = tiles.tiles[doorway.Tile_ID].model;
  assert.equal(opening, 'tdm01_a13_01');
  const tileNames = [...new Set(area.Tile_List.map(tile => tiles.tiles[tile.Tile_ID].model))];
  const models = new Map(await Promise.all(tileNames.map(async name => [name, await readModel(name)])));
  assert(models.get(opening).nodes.some(node => node.render && node.shadow && node.bitmap === 'TDM01_rock01'));
  assert(area.Tile_List.every(tile => tile.Tile_MainLight1 === 0 && tile.Tile_MainLight2 === 0));
  const decorativeTags = ['sh_volum_sign', 'sh_volum_blue_crystal', 'sh_volum_amber_crystal', 'sh_travel_board'];
  const props = (await Promise.all(git['Placeable List'].filter(row => decorativeTags.includes(row.Tag)).map(async row => {
    const model = await readModel(placeables[row.Appearance].ModelName.toLowerCase());
    return modelTriangles(model, vertex => transformPlaceable(row, vertex), false);
  }))).flat();
  const cave = caveAreaGeometry(area, tiles, models);
  const iron = modelTriangles(bars, vertex => transformPlaceable(grate, vertex));
  const galleryView = {
    arrival:comparePointLightPaths({cave, props, iron}, {pitch:50, distance:20}),
    side:comparePointLightPaths({cave, props, iron}, lightingGalleryCamera),
  };
  const lighting = await readModel('fx_placeable01');
  assert(lighting.nodes.some(node => node.type === 'light' && node.properties.shadow === 1));
  const lightColors = lamps.map(light => {
    const object = git['Placeable List'].find(row => row.Tag === light.tag);
    assert.deepEqual([object.Appearance, object.Static, object.LightState], [light.appearance, 0, 1]);
    assert(Math.abs(object.Z - light.position[2]) < 1e-5);
    assert.equal(Number(placeables[object.Appearance].LightColor), light.color);
    return ['RED', 'GREEN', 'BLUE'].map(channel => Number(colors[light.color][channel]));
  });
  assert(lightColors[0][2] > lightColors[0][0] && lightColors[1][0] > lightColors[1][2]);

  const walkmesh = await loadAreaWalkmesh({
    resRef: key, width: area.Width, tileHeight: tiles.transition,
    tiles: area.Tile_List.map(tile => ({model: tiles.tiles[tile.Tile_ID].model,
      orientation: tile.Tile_Orientation, height: tile.Tile_Height})),
  }, catalog);
  assert.equal(walkmesh.missing.length, 0);
  const [x, south, startHeight] = patrol.start.position;
  const [, north, endHeight] = patrol.end.position;
  const floorFaces = walkmesh.triangles.map(({vertices}) => vertices.map(([wx, height, inverseY]) => [wx, -inverseY, height]));
  const walkableHeight = (px, py) => 5 - nearestHit([[px, py, 5], [0, 0, -1]], floorFaces);
  const lane = Array.from({length:17}, (_, index) => walkableHeight(x, south + (north - south) * index / 16));
  assert(lane.every((height, index) => Number.isFinite(height) && (index === 0 || Math.abs(height - lane[index - 1]) <= 0.3)),
    'Patrol lane must have continuous walkable ground');
  assert(Math.abs(lane[0] - startHeight) <= 0.04 && Math.abs(lane.at(-1) - endHeight) <= 0.04,
    'Patrol endpoints must match the rock floor');
  assert(Math.abs(walkableHeight(...lightingGalleryRoom.start.slice(0,2)) - lightingGalleryRoom.start[2]) <= 0.04,
    'Arrival marker must be grounded');
  const actor = git['Creature List'].find(row => row.Tag === patrol.tag);
  assert.deepEqual([actor.ScriptSpawn, actor.ScriptHeartbeat, actor.WalkRate], [patrol.script, patrol.script, 4]);
  const run = async (action, distance, waypointMissing = false) => {
    const moves = [];
    const commands = {
      GetCurrentAction: () => action,
      GetWaypointByTag: ([tag]) => tag === patrol.start.tag ? 2 : waypointMissing ? 0x7f000000 : 3,
      GetIsObjectValid: ([id]) => Number(id === 2 || id === 3),
      GetDistanceBetween: () => distance,
      GetLocation: ([id]) => ({id}),
      ActionMoveToLocation: ([location, run], frame) => {
        assert.equal(frame.self, 1);
        moves.push([location.id, run]);
      },
    };
    const vm = new NwScriptVm({api, command: name => commands[name]});
    const result = await vm.run(parseNcs(resources.get(patrol.script + ':2010'), patrol.script), 1);
    assert.equal(result.stack.length, 0);
    return moves;
  };
  assert.deepEqual(await run(65535, 6.6), [[3, 0]]);
  assert.deepEqual(await run(65535, 0.1), [[2, 0]]);
  assert.deepEqual(await run(0, 6.6), []);
  assert.deepEqual(await run(65535, 6.6, true), []);
  return {tileset:area.Tileset, aperture:opening, bars:barSpans.length, galleryView, lightColors,
    lamps, patrol, checkedLaneSamples:lane.length, directionalLight:false};
}
