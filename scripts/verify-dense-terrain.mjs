// Offline check for the two generated DensePerf areas. No game or server startup.
// Run node scripts/create-dense-server-fixture.mjs --stage first.
import assert from 'node:assert/strict';
import {createHash} from 'node:crypto';
import fs from 'node:fs/promises';
import path from 'node:path';
import {openServerResourceContext} from '../electron/server_resource_context.mjs';
import {parse2da, parseTileset} from '../src/area.js';
import {parseGff} from '../src/gff.js';
import {nativeMessageField, tileMessageMetadata} from '../src/area_message_metadata.js';
import {parseModel} from '../src/model_parser.js';
import {decodeResourceText, parseErf, RESOURCE_TYPE as T} from '../src/resource_archive.js';
import {areaTileHeight, areaTileSurfaceMaterial, parseTileSurfaceMesh, rotateTilePoint} from '../src/tile_surface_mesh.js';

const staged = '.cache/alloy-host/denseperf';
const current = await fs.readFile('runtime-logs/dense-performance-server/modules/DensePerf.mod');
const candidate = await fs.readFile(path.join(staged, 'modules/DensePerf.mod'));
assert.ok(candidate.equals(await fs.readFile(path.join(staged, 'nwm/DensePerf.nwm'))));
const before = parseErf(current).entries;
const after = parseErf(candidate).entries;
assert.deepEqual([...after.keys()], [...before.keys()]);
for (const [key, bytes] of before) {
  if (!key.endsWith(':2012')) assert.ok(bytes.equals(after.get(key)), key + ' changed outside the tile grid');
}

const catalog = await openServerResourceContext({install:path.resolve('../FullDecomp/NwnRootInstall')});
const tileset = parseTileset(decodeResourceText(await catalog.getResource('ttr01', T.SET)));
const modelName = tileset.tiles[50].model;
assert.equal(modelName, 'ttr01_g01_01');
const {nodes} = parseModel(await catalog.getResource(modelName, T.MDL));
const surfaces = parse2da(decodeResourceText(await catalog.getResource('surfacemat', T.TWO_DA)));
const mesh = parseTileSurfaceMesh(await catalog.getResource(modelName, T.WOK), surfaces);

// CX casts against the walkable faces embedded in the MDL. The WOK is a
// separate, slightly different mesh used by the server. Sample each source
// independently at the requested XY, including the model's node transform.
const embedded = nodes.filter(node => (node.nativeNode?.flags98 & 0x200) !== 0);
assert.equal(embedded.length, 1);
const [floor] = embedded;
const offset = [5,5,0];
for (let node=floor; node; node=nodes[node.parentIndex]) {
  assert.equal(node.scale, 1);
  assert.deepEqual(node.orientation, [0,0,0,1]);
  node.position.forEach((value,k) => { offset[k] += value; });
}
const triangles = floor.nativeCollisionFaces
  .filter(face => surfaces.orderedRows[face.surfaceType]?.Walk === '1')
  .map(face => face.indices.map(i => floor.verts[i].map((v,k) => v + offset[k])));
assert.equal(triangles.length, mesh.faces.length);

function modelHeight(tile, point) {
  const [x,y] = rotateTilePoint({x:0,y:0,orientation:tile.orientation},
    [point[0]-10*tile.x, point[1]-10*tile.y], true);
  for (const [a,b,c] of triangles) {
    const dx = x-a[0], dy = y-a[1];
    const bx = b[0]-a[0], by = b[1]-a[1], cx = c[0]-a[0], cy = c[1]-a[1];
    const det = bx*cy-by*cx;
    if (det <= 0) continue;
    const u = (dx*cy-dy*cx)/det, v = (dy*bx-dx*by)/det;
    if (u >= -1e-6 && v >= -1e-6 && u+v <= 1+1e-6)
      return a[2] + u*(b[2]-a[2]) + v*(c[2]-a[2]) + tile.heightOffset;
  }
  assert.fail('No embedded walk surface at ' + point);
}

// Compare the full bank, stream bed and water spans, including height, at
// millimetre precision. MDL coordinates are centred. WOK coordinates start
// at the southwest corner. Only the installed bend's rigid nodes are used.
function profile(orientation) {
  const edges = {west:[], east:[], south:[], north:[]};
  function add(vertices, faces, material, types) {
    const points = vertices.map(([x,y,z]) => {
      const xy = rotateTilePoint({x:0,y:0,orientation}, [x,y], false);
      return [...xy,z].map(n => Math.round(n * 1000));
    });
    for (const [index,face] of faces.entries()) for (let i=0; i<3; ++i) {
      const a = points[face[i]], b = points[face[(i+1)%3]];
      for (const axis of [0,1]) {
        const along = 1-axis;
        if (a[axis] !== b[axis] || a[along] === b[along]) continue;
        const lo = a[axis] === 0, hi = a[axis] === 10000;
        if (!lo && !hi) continue;
        const edge = axis === 0 ? (lo ? 'west' : 'east') : (lo ? 'south' : 'north');
        const [p,q] = a[along] < b[along] ? [a,b] : [b,a];
        edges[edge].push([material, p[along],p[2], q[along],q[2], types ? types[index] : null]);
      }
    }
  }
  for (const node of nodes) {
    if (!node.render || !node.faces.length) continue;
    const offset = [5,5,0];
    for (let n=node; n; n=nodes[n.parentIndex]) {
      assert.equal(n.scale, 1);
      assert.deepEqual(n.orientation, [0,0,0,1]);
      n.position.forEach((v,i) => {offset[i] += v;});
    }
    add(node.verts.map(v => v.map((value,i) => value + offset[i])), node.faces, node.bitmap);
  }
  add(mesh.vertices, mesh.faces, 'walk', mesh.materials);
  add(mesh.denied.vertices, mesh.denied.faces, 'denied', mesh.denied.materials);
  for (const segments of Object.values(edges)) segments.sort();
  return edges;
}
const profiles = [0,1,2,3].map(profile);
assert.deepEqual(profiles[0].west.filter(s => s[0].toLowerCase() === 'ttr01_water01'),
  [['TTR01_water01',3000,-1000,7000,-1000,null]]);
assert.ok(profiles[0].west.some(([m,,z,,,type]) => m === 'walk' && z === -1300 && type === 6));

function grid(area) {
  assert.equal(area.Tileset, 'ttr01');
  assert.equal(area.Width, 10);
  assert.equal(area.Height, 10);
  assert.equal(area.Tile_List.length, 100);
  return area.Tile_List.map((t,i) => {
    // Use the same native fields and order as the server's area message.
    const record = tileMessageMetadata(t);
    const [id, orientation, height] = [0x14,0x24,0x18].map(offset => nativeMessageField(record,offset));
    assert.deepEqual([id,orientation,height], [50,t.Tile_Orientation,0]);
    assert.ok(Number.isInteger(orientation) && profiles[orientation]);
    return {x:i%10, y:Math.floor(i/10), orientation, heightOffset:0, mesh, ...profiles[orientation]};
  });
}
function seams(tiles) {
  const errors = {model:0, walkmesh:0};
  const physical = ([m]) => m === 'walk' || m === 'denied';
  function compare(a,b) {
    for (const key of Object.keys(errors)) {
      const belongs = s => physical(s) === (key === 'walkmesh');
      if (JSON.stringify(a.filter(belongs)) !== JSON.stringify(b.filter(belongs))) errors[key]++;
    }
  }
  for (const [i,t] of tiles.entries()) {
    if (t.x < 9) compare(t.east, tiles[i+1].west);
    if (t.y < 9) compare(t.north, tiles[i+10].south);
  }
  return errors;
}

const hash = data => createHash('sha256').update(data).digest('hex');
const report = {source:hash(current), staged:hash(candidate), modelName, areas:{}};
let client;
if (process.argv.length > 2) {
  assert.deepEqual(process.argv.slice(2), ['--client'], 'Expected --client');
  const log = await fs.readFile('.cache/alloy-host/dense_terrain_inputs_check.log', 'utf8');
  assert.doesNotMatch(log, /(?:SCRIPT )?ERROR:/);
  const rows = [...log.matchAll(/^DENSE_TERRAIN_SAMPLES (.+)$/gm)];
  assert.equal(rows.length, 1, 'Expected one completed headless client check');
  client = JSON.parse(rows[0][1]);
  assert.equal(client.staged, report.staged, 'Client used a different DensePerf module');
  assert.deepEqual(client.visits.map(v => v.area), ['dense_a','dense_b','dense_a']);
  assert.deepEqual(client.visits[0], client.visits[2]);
}
const mismatches = [];
let maxSupportDelta = 0;
let maxPickDelta = 0, maxContactDelta = 0;
const contacts = {};
for (const key of ['dense_a','dense_b']) {
  const original = parseGff(before.get(key+':2012'), 'ARE ').root;
  const area = parseGff(after.get(key+':2012'), 'ARE ').root;
  const old = grid(original), tiles = grid(area);
  const legacy = grid({...area, Tile_List:area.Tile_List.map((t,i) => ({...t,Tile_Orientation:i%4}))});
  const changed = tiles.filter((t,i) => t.orientation !== old[i].orientation).length;
  const outer = cells => cells.flatMap(t => [
    ...(t.x === 0 ? [t.west] : []), ...(t.x === 9 ? [t.east] : []),
    ...(t.y === 0 ? [t.south] : []), ...(t.y === 9 ? [t.north] : [])
  ]);
  const edges = outer(legacy);
  const perimeterChanges = outer(tiles).filter((v,i) => JSON.stringify(v) !== JSON.stringify(edges[i])).length;
  assert.equal(perimeterChanges, 8);
  const errors = seams(tiles);
  assert.deepEqual(errors, {model:0,walkmesh:0}, key);
  assert.deepEqual(seams(legacy), {model:40,walkmesh:40});
  assert.deepEqual([0,1,2,3].map(o => tiles.filter(t => t.orientation === o).length), [25,25,25,25]);
  assert.equal(tiles.filter((t,i) => t.orientation !== legacy[i].orientation).length, 40);
  for (const [i,t] of tiles.entries()) {
    if (t.x === 4 || t.x === 5) assert.equal(t.orientation, legacy[i].orientation);
    original.Tile_List[i].Tile_Orientation = t.orientation;
  }
  assert.deepEqual(original, area, 'Only Tile_Orientation may change');
  const broken = tiles.slice();
  broken[44] = {...broken[44], ...profiles[2]};
  assert.deepEqual(seams(broken), {model:4, walkmesh:4});

  const git = parseGff(after.get(key+':2023'), 'GIT ').root;
  const sample = (cells,pt) => {
    const t = cells[Math.floor(pt[1]/10)*10 + Math.floor(pt[0]/10)];
    return [areaTileHeight(t,pt),areaTileSurfaceMaterial(t,pt)];
  };
  const spawns = git['Creature List'].map(p => [p.XPosition,p.YPosition]);
  assert.equal(spawns.length, 48);
  for (const pt of spawns) assert.ok(sample(tiles,pt)[1] > 0, 'Blocked creature at ' + pt);
  const props = git['Placeable List'];
  assert.equal(props.length, 80);
  const onRock = cells => props.filter(p => !sample(cells,[p.X,p.Y])[1]).map(p => p.Tag);
  const route = [];
  for (let i=0; i<=80; ++i) route.push([50,40-i/4]);
  for (let i=-6; i<=6; ++i) route.push([50+i/4,40]);
  for (const pt of route) {
    assert.deepEqual(sample(tiles,pt),sample(legacy,pt));
    assert.ok(sample(tiles,pt)[1] > 0, 'Blocked route at ' + pt);
  }
  if (client) for (const visit of client.visits.filter(v => v.area === key)) {
    assert.equal(visit.placements, tiles.length);
    for (const [points, results] of [[route, visit.route], [spawns, visit.starts]]) {
      assert.equal(results.length, points.length);
      for (const [i, pt] of points.entries()) {
        const [x,y,z,mat,pickZ,supportZ,branch] = results[i];
        const [expectedZ,expectedMat] = sample(tiles,pt);
        const expectedModelZ = modelHeight(tiles[Math.floor(pt[1]/10)*10 + Math.floor(pt[0]/10)], pt);
        maxPickDelta = Math.max(maxPickDelta, Math.abs(pickZ-expectedModelZ));
        maxContactDelta = Math.max(maxContactDelta, Math.abs(supportZ-expectedModelZ));
        assert.ok(['original','negative_seam','positive_seam'].includes(branch), 'Missing model contact at ' + pt);
        contacts[branch] = (contacts[branch] ?? 0) + 1;
        maxSupportDelta = Math.max(maxSupportDelta, Math.abs(supportZ-expectedZ));
        if (!Number.isFinite(supportZ) || Math.abs(supportZ-expectedZ) >= 0.01 ||
            !Number.isFinite(x) || !Number.isFinite(y) ||
            Math.abs(x-pt[0]) > 0.0001 || Math.abs(y-pt[1]) > 0.0001 ||
            !Number.isFinite(z) || Math.abs(z-expectedZ) > 0.001 || mat !== expectedMat ||
            !Number.isFinite(pickZ) || Math.abs(pickZ-expectedModelZ) > 0.001 ||
            Math.abs(supportZ-expectedModelZ) > 0.001 || Math.abs(pickZ-supportZ) > 0.001)
          mismatches.push({area:key,pt,expectedZ,expectedModelZ,expectedMat,x,y,z,mat,pickZ,supportZ,branch});
      }
    }
  }
  report.areas[key] = {changed, perimeterChanges, joins:180, before:seams(old), after:errors, route:route.length,
    walkableSpawns:spawns.length, previousPropsOnRock:onRock(old), stagedPropsOnRock:onRock(tiles)};
}
if (client) {
  assert.equal(mismatches.length, 0, JSON.stringify(mismatches.slice(0, 8)));
  report.client = {visits:client.visits.length, samples:client.visits.reduce((n,v) => n + v.route.length + v.starts.length, 0), contacts, maxSupportDelta, maxPickDelta, maxContactDelta};
}
console.log(JSON.stringify(report,null,2));
