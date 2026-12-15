import assert from 'node:assert/strict';
import { createHash } from 'node:crypto';
import { mkdir, readFile, writeFile } from 'node:fs/promises';
import path from 'node:path';
import { fileURLToPath } from 'node:url';

import { openServerResourceContext } from '../electron/server_resource_context.mjs';
import { loadAreaWalkmesh, parse2da, parseTileset } from '../src/area.js';
import { parseGff } from '../src/gff.js';
import { gffField as field, gffRecord, typedGff, writeGff } from '../src/gff_writer.js';
import { parseScriptApi } from '../src/ncs.js';
import { decodeResourceText, parseErf, RESOURCE_TYPE } from '../src/resource_archive.js';
import { buildDensePerfTravelDialog } from './denseperf-travel-dialog.mjs';
import { densePerfTravelArrivals, densePerfTravelMenu } from './denseperf-travel-routes.mjs';
import { writeMod } from './native-oracle-data.mjs';

const stationTag = 'sh_travel_board';
const stationName = 'DensePerf Travel';
const signAppearance = 87;
const portalAppearance = 28;
const archiveHash = bytes => createHash('sha256').update(bytes).digest('hex');
const point = row => ({x: row.XPosition ?? row.X, y: row.YPosition ?? row.Y, z: row.ZPosition ?? row.Z});
const flatDistance = (a, b) => Math.hypot(a.x - b.x, a.y - b.y);
const spatialDistance = (a, b) => Math.hypot(a.x - b.x, a.y - b.y, a.z - b.z);

function menuForRooms(items, available) {
  return items.flatMap(item => {
    if (!item.children) return available.has(item.destination) ? [item] : [];
    const children = menuForRooms(item.children, available);
    return children.length ? [{...item, children}] : [];
  });
}

function floorHeight(triangles, x, y, around) {
  let best = null;
  for (const {vertices: [a, b, c]} of triangles) {
    // The reader maps NWN north to negative Godot Z. The Y component is height.
    const cross = (u, v) => (v[0] - u[0]) * (-y - u[2]) - (v[2] - u[2]) * (x - u[0]);
    const area = (b[0] - a[0]) * (c[2] - a[2]) - (b[2] - a[2]) * (c[0] - a[0]);
    if (Math.abs(area) < 1e-8) continue;
    const weights = [cross(b, c) / area, cross(c, a) / area, cross(a, b) / area];
    if (weights.some(weight => weight < -1e-5)) continue;
    const z = weights[0] * a[1] + weights[1] * b[1] + weights[2] * c[1];
    if (best === null || Math.abs(z - around) < Math.abs(best - around)) best = z;
  }
  return best;
}

function nearTransition(position, trigger) {
  if (!trigger.LinkedTo || Math.abs(position.z - trigger.ZPosition) > 1.5) return false;
  const local = trigger.Geometry ?? [];
  if (!local.length) return flatDistance(position, point(trigger)) < 1.5;
  const xs = local.map(vertex => trigger.XPosition + vertex.PointX);
  const ys = local.map(vertex => trigger.YPosition + vertex.PointY);
  return position.x >= Math.min(...xs) - 0.6 && position.x <= Math.max(...xs) + 0.6 &&
    position.y >= Math.min(...ys) - 0.6 && position.y <= Math.max(...ys) + 0.6;
}

function stationPosition(triangles, arrival, blockers, remainingTriggers) {
  const start = point(arrival);
  const forward = Math.atan2(arrival.YOrientation || 0, arrival.XOrientation || 0);
  for (const distance of [2.4, 3.2, 4.2]) {
    for (const offset of [45, -45, 0, 90, -90, 135, -135, 180]) {
      const angle = forward + offset * Math.PI / 180;
      const x = start.x + Math.cos(angle) * distance;
      const y = start.y + Math.sin(angle) * distance;
      const z = floorHeight(triangles, x, y, start.z);
      if (z === null || Math.abs(z - start.z) > 0.75) continue;
      const candidate = {x, y, z};
      if (blockers.some(blocker => flatDistance(candidate, blocker) < 1.35 && Math.abs(z - blocker.z) < 1.5)) continue;
      if (remainingTriggers.some(trigger => nearTransition(candidate, trigger))) continue;
      const directWalk = [0.25, 0.5, 0.75].every(fraction => {
        const expectedZ = start.z + (z - start.z) * fraction;
        const sampleX = start.x + (x - start.x) * fraction;
        const sampleY = start.y + (y - start.y) * fraction;
        const height = floorHeight(triangles, sampleX, sampleY, expectedZ);
        return height !== null && Math.abs(height - expectedZ) <= 0.55 &&
          !remainingTriggers.some(trigger => nearTransition({x: sampleX, y: sampleY, z: height}, trigger));
      });
      if (directWalk) return candidate;
    }
  }
  throw new Error('No reachable Travel Directory position near ' + arrival.Tag);
}

function travelStation(position, arrival, onUsed) {
  const B = value => field(0, value);
  const F = value => field(8, value);
  const S = value => field(10, value);
  const R = value => field(11, value);
  const T = value => field(12, value);
  return gffRecord({
    Tag: S(stationTag), LocName: T(stationName),
    Description: T('Open the travel directory to warp to a DensePerf test room.'),
    TemplateResRef: R(''), Appearance: field(4, signAppearance),
    X: F(position.x), Y: F(position.y), Z: F(position.z),
    Bearing: F(Math.atan2(arrival.YPosition - position.y, arrival.XPosition - position.x)),
    Static: B(0), Useable: B(1), HasInventory: B(0), Plot: B(1),
    HP: field(3, 20), CurrentHP: field(3, 20), Hardness: field(3, 5), Faction: field(4, 2),
    AnimationState: B(0), InventoryList: field(15, []), OnUsed: R(onUsed),
  }, 9);
}

export async function convertDensePerfTravel(source, catalog, api) {
  const resources = new Map(source);
  const areas = parseGff(source.get('module:2014'), 'IFO ').root.Mod_Area_list.map(row => row.Area_Name);
  assert(areas.includes('dense_a') && areas.includes('sh_hub'), 'Expected the shared DensePerf Hub module.');
  const arrivals = new Set(areas.map(area => {
    const tag = densePerfTravelArrivals[area];
    assert(tag, 'Missing travel route for ' + area);
    return tag;
  }));
  assert.equal(arrivals.size, areas.length, 'Each test area needs its own waypoint.');
  const dialog = await buildDensePerfTravelDialog(api, menuForRooms(densePerfTravelMenu, arrivals));
  assert.deepEqual(new Set(dialog.proof.destinations.map(item => item.destination)), arrivals);
  for (const [key, bytes] of dialog.resources) {
    assert(!resources.has(key), 'Travel resource already exists: ' + key);
    resources.set(key, bytes);
  }
  const rules = parse2da(decodeResourceText(await catalog.getResource('placeables', RESOURCE_TYPE.TWO_DA))).orderedRows;
  assert.equal(rules[signAppearance]?.ModelName.toLowerCase(), 'plc_l05');
  const tilesets = new Map();
  const stations = [];
  const retired = [];
  const retainedTransitions = [];
  for (const area of areas) {
    const key = area + ':2023';
    const original = parseGff(source.get(key), 'GIT ').root;
    assert(original['Placeable List'].every(prop => prop.Tag !== stationTag), 'A travel station already exists in ' + area);
    const arrival = original.WaypointList.find(row => row.Tag === densePerfTravelArrivals[area]);
    assert(arrival, 'Missing travel waypoint in ' + area);
    const placeables = original['Placeable List'];
    const triggers = original.TriggerList;
    const usedProps = new Set();
    const usedTriggers = new Set();
    for (const [index, trigger] of triggers.entries()) {
      if (!trigger.LinkedTo || trigger.LinkedToFlags !== 2) continue;
      const matches = placeables.map((prop, number) => ({prop, number})).filter(({prop}) =>
        prop.Appearance === portalAppearance && prop.Useable && prop.OnUsed &&
        spatialDistance(point(prop), point(trigger)) < 0.05);
      assert(matches.length <= 1, 'Ambiguous travel portal in ' + area + ' for ' + trigger.Tag);
      if (matches.length === 0) {
        retainedTransitions.push({area, tag: trigger.Tag, destination: trigger.LinkedTo});
        continue;
      }
      const [{prop, number}] = matches;
      assert(!usedProps.has(number), 'Portal paired with more than one travel trigger: ' + prop.Tag);
      usedProps.add(number);
      usedTriggers.add(index);
      retired.push({area, portal: prop.Tag, trigger: trigger.Tag, destination: trigger.LinkedTo});
    }

    const remainingTriggers = triggers.filter((_, index) => !usedTriggers.has(index));
    const remainingProps = placeables.filter((_, index) => !usedProps.has(index));
    const layout = parseGff(source.get(area + ':2012'), 'ARE ').root;
    if (!tilesets.has(layout.Tileset)) {
      tilesets.set(layout.Tileset, parseTileset(decodeResourceText(
        await catalog.getResource(layout.Tileset, RESOURCE_TYPE.SET))));
    }
    const tiles = tilesets.get(layout.Tileset);
    const walk = await loadAreaWalkmesh({
      resRef: area, width: layout.Width, tileHeight: tiles.transition,
      tiles: layout.Tile_List.map(tile => ({model: tiles.tiles[tile.Tile_ID].model,
        orientation: tile.Tile_Orientation, height: tile.Tile_Height})),
    }, catalog);
    assert.equal(walk.missing.length, 0, area + ' walkmesh');
    const positions = remainingProps.concat(original['Creature List'] ?? [], original.DoorList ?? []).map(point);
    const position = stationPosition(walk.triangles, arrival, positions, remainingTriggers);
    const git = typedGff(original);
    git.fields['Placeable List'].value = remainingProps.map(prop => typedGff(prop));
    git.fields['Placeable List'].value.push(travelStation(position, arrival, dialog.onUsed));
    git.fields.TriggerList.value = remainingTriggers.map(trigger => typedGff(trigger));
    const bytes = writeGff('GIT ', git);
    const expected = parseGff(bytes, 'GIT ').root;
    const {['Placeable List']: props, TriggerList: actualTriggers, ...unchanged} = expected;
    const {['Placeable List']: previousProps, TriggerList: previousTriggers, ...previous} = original;
    assert.deepEqual(unchanged, previous, area + ' fixture objects or waypoints changed');
    assert.deepEqual(actualTriggers, remainingTriggers, area + ' retained triggers changed');
    assert.deepEqual(props.slice(0, -1), remainingProps, area + ' retained placeables changed');
    assert.equal(props.at(-1).OnUsed, dialog.onUsed);
    stations.push({area, waypoint: arrival.Tag, position});
    resources.set(key, bytes);
  }
  assert(retired.length > 0, 'No linked physical portals found in this fixture.');
  return {resources, travel: {stations, retired, retainedTransitions, dialog: dialog.proof}};
}

function pack(entries) {
  return writeMod([...entries].map(([key, bytes]) => {
    const [name, type] = key.split(':');
    return [name, Number(type), Buffer.from(bytes)];
  }));
}

async function main() {
  const [inputArg, outputArg] = process.argv.slice(2);
  assert(inputArg && outputArg && process.argv.length === 4,
    'Usage: node scripts/denseperf-travel.mjs <existing DensePerfHub.mod> <staged DensePerfHub.mod>');
  const input = path.resolve(inputArg), output = path.resolve(outputArg);
  assert.notEqual(input.toLowerCase(), output.toLowerCase(), 'Choose a separate staging path.');
  assert.equal(path.basename(output).toLowerCase(), 'denseperfhub.mod');
  const sourceBytes = await readFile(input);
  const source = parseErf(sourceBytes).entries;
  const workspace = path.resolve(path.dirname(fileURLToPath(import.meta.url)), '..');
  const catalog = await openServerResourceContext({install: path.resolve(workspace, '../FullDecomp/NwnRootInstall')});
  const api = parseScriptApi(decodeResourceText(await catalog.getResource('nwscript', RESOURCE_TYPE.NSS)));
  const {resources, travel} = await convertDensePerfTravel(source, catalog, api);
  const bytes = pack(resources);
  const decoded = parseErf(bytes).entries;
  assert.equal(decoded.size, resources.size);
  for (const [key, expected] of resources) {
    assert(decoded.has(key) && Buffer.from(decoded.get(key)).equals(Buffer.from(expected)), key);
  }
  const receipt = {input: archiveHash(sourceBytes), output: archiveHash(bytes), resources: decoded.size, ...travel};
  await mkdir(path.dirname(output), {recursive: true});
  await writeFile(output, bytes, {flag: 'wx'});
  await writeFile(output + '.travel.json', JSON.stringify(receipt, null, 2) + '\n', {flag: 'wx'});
  console.log(JSON.stringify({output, sha256: receipt.output, stations: travel.stations.length,
    replacedPortals: travel.retired.length, keptTerrainTransitions: travel.retainedTransitions.length}));
}

if (process.argv[1] && path.resolve(process.argv[1]).toLowerCase() === fileURLToPath(import.meta.url).toLowerCase()) {
  await main();
}
