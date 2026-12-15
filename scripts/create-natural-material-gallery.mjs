import assert from 'node:assert/strict';
import {createHash} from 'node:crypto';
import {mkdir, readFile, writeFile} from 'node:fs/promises';
import path from 'node:path';

import {decodeNWSyncBlob} from '../electron/nwsync_content.mjs';
import {parseGff} from '../src/gff.js';
import {gffField, typedGff, writeGff} from '../src/gff_writer.js';
import {parseModel} from '../src/model_parser.js';
import {parseNWSyncManifest} from '../src/nwsync_manifest.js';
import {parseErf} from '../src/resource_archive.js';
import {writeMod} from './native-oracle-data.mjs';

const args = Object.fromEntries(process.argv.slice(2)
  .map(argument => /^--([a-z]+)=(.+)$/.exec(argument)?.slice(1) ?? ['invalid', argument]));
assert(args.input && args.manifest && args.output && Object.keys(args).length === 3,
  'Usage: node scripts/create-natural-material-gallery.mjs --input=<DensePerfHub.mod> --manifest=<mounted NSYM file> --output=<new staging directory>');
const input = path.resolve(args.input);
const output = path.resolve(args.output);
assert.notEqual(output.toLowerCase(), path.dirname(input).toLowerCase(), 'Stage in a separate directory.');

const sha = (bytes, algorithm = 'sha256') => createHash(algorithm).update(bytes).digest('hex');
const source = await readFile(input);
const rawManifest = await readFile(path.resolve(args.manifest));
const original = parseErf(source).entries;
const inherited = parseNWSyncManifest(rawManifest);
const changes = new Map();
const add = (key, bytes) => changes.set(key, Buffer.from(bytes));
const format = value => Number(value.toFixed(6)).toString();
const point = values => values.map(format).join(' ');

function surface(name, bitmap, material, {translucent = false, shadow = true} = {}) {
  const vertices = [], coordinates = [], triangles = [];
  return {
    polygon(positions, uv, smooth = false) {
      const first = vertices.length;
      vertices.push(...positions);
      coordinates.push(...uv);
      for (let corner = 1; corner < positions.length - 1; corner++) {
        const indices = [first, first + corner, first + corner + 1];
        triangles.push([...indices, Number(smooth), ...indices, 0]);
      }
    },
    script(parent) {
      const array = (key, rows) => [key + ' ' + rows.length, ...rows.map(point)];
      return [
        'node trimesh ' + name, 'parent ' + parent,
        'position 0 0 0', 'orientation 0 0 1 0',
        'ambient 1 1 1', 'diffuse 1 1 1', 'render 1', 'shadow ' + Number(shadow),
        'transparencyhint ' + Number(translucent), 'bitmap ' + bitmap, 'materialname ' + material,
        ...array('verts', vertices), ...array('tverts', coordinates), ...array('faces', triangles), 'endnode',
      ];
    },
  };
}

const quadUV = [[0, 0, 0], [1, 0, 0], [1, 1, 0], [0, 1, 0]];
function shell(mesh, rings, smooth = false) {
  const count = rings[0].length;
  for (let band = 1; band < rings.length; band++) {
    const low = rings[band - 1], high = rings[band];
    for (let side = 0; side < count; side++) {
      const next = (side + 1) % count;
      const left = smooth ? side / count : 0;
      const right = smooth ? (side + 1) / count : 1;
      const bottom = (band - 1) / (rings.length - 1), top = band / (rings.length - 1);
      mesh.polygon([low[side], low[next], high[next], high[side]],
        [[left, bottom, 0], [right, bottom, 0], [right, top, 0], [left, top, 0]], smooth);
    }
  }
}

function cap(mesh, ring) {
  const axes = [0, 1].map(axis => ring.map(vertex => vertex[axis]));
  const min = axes.map(values => Math.min(...values));
  const max = axes.map(values => Math.max(...values));
  const uv = ring.map(vertex => [...min.map((floor, axis) => (vertex[axis] - floor) / (max[axis] - floor)), 0]);
  mesh.polygon(ring, uv);
}

function box(mesh, [x, y, z], [width, length, height], bevel, lean = 0) {
  const rings = [[0, bevel], [bevel, 0], [height - bevel, 0], [height, bevel]].map(([level, inset]) => {
    const a = width / 2 - inset, b = length / 2 - inset, corner = bevel * 0.8;
    return [[-a + corner, -b], [a - corner, -b], [a, -b + corner], [a, b - corner],
      [a - corner, b], [-a + corner, b], [-a, b - corner], [-a, -b + corner]]
      .map(([dx, dy]) => [x + dx + lean * level, y + dy, z + level]);
  });
  shell(mesh, rings);
  cap(mesh, rings[0].slice().reverse());
  cap(mesh, rings.at(-1));
}

function turned(mesh, [x, y], profile, sides, closeTop = true) {
  const rings = profile.map(([z, radius]) => Array.from({length: sides}, (_, index) => {
    const angle = Math.PI * 2 * index / sides;
    return [x + radius * Math.cos(angle), y + radius * Math.sin(angle), z];
  }));
  shell(mesh, rings, sides > 8);
  cap(mesh, rings[0].slice().reverse());
  if (closeTop) cap(mesh, rings.at(-1));
}

function model(name, surfaces) {
  const text = [
    '# Authored DensePerf material gallery', 'newmodel ' + name, 'setsupermodel ' + name + ' NULL',
    'setanimationscale 1', 'beginmodelgeom ' + name,
    'node dummy ' + name, 'parent NULL', 'endnode',
    ...surfaces.flatMap(mesh => mesh.script(name)),
    'endmodelgeom ' + name, 'donemodel ' + name, '',
  ].join('\n');
  const parsed = parseModel(new TextEncoder().encode(text).buffer);
  assert.equal(parsed.nodes.filter(node => node.type === 'trimesh').length, surfaces.length);
  assert(parsed.nodes.every(node => node.tverts.every(([u, v]) => 0 <= u && u <= 1 && 0 <= v && v <= 1)));
  add(name + ':2002', text);
}

const plinthPosition = [16.25, 25.9, 0];
const samplePosition = [.53, -.67, .96];
const lanternCenter = [-.60, -.10];
const lanternWindow = [1.11, 1.70];
const witnessEye = [20.9, 23.25, 2.9];
const witnessAim = [16.7, 25.5, 1.18];
const bronzeSample = samplePosition.map((value, axis) => plinthPosition[axis] + value + (axis === 2 ? .11 : 0));
const lanternWindowCenter = [
  plinthPosition[0] + lanternCenter[0], plinthPosition[1] + lanternCenter[1],
  (lanternWindow[0] + lanternWindow[1]) / 2,
];
const reflected = bronzeSample.map((value, axis) => (axis === 2 ? -1 : 1) * (value - witnessEye[axis]));
const intersectionTime = (lanternWindowCenter[0] - bronzeSample[0]) / reflected[0];
const reflectedPoint = bronzeSample.map((value, axis) => value + reflected[axis] * intersectionTime);
assert(intersectionTime > 0 && Math.abs(reflectedPoint[1] - lanternWindowCenter[1]) < .12
  && reflectedPoint[2] > lanternWindow[0] && reflectedPoint[2] < lanternWindow[1],
  'The bronze sample should mirror the lantern from the comparison camera.');

const stone = surface('stone_plinth', 'dp482_stone', 'dp482_stonemat');
box(stone, [0, 0, 0.02], [2.2, 3.45, 0.18], 0.045);
box(stone, [0, 0, 0.2], [1.87, 3.13, 0.56], 0.065);
box(stone, [0, 0, 0.76], [2.28, 3.47, 0.20], 0.065);
const bronze = surface('beaten_bronze', 'dp482_base', 'dp482_recipe');
turned(bronze, [0.04, 0.91], [[.96,.43], [1.01,.47], [1.08,.52], [1.15,.65], [1.23,.76],
  [1.31,.78], [1.34,.78], [1.37,.74], [1.31,.67], [1.22,.55], [1.13,.36], [1.12,.08]], 32, false);
box(bronze, samplePosition, [.72,.66,.11], .035);
const iron = surface('lantern_housing', 'dp482_iron', 'dp482_ironmat');
turned(iron, lanternCenter, [[.96,.29],[1,.31],[1.11,.28]], 8);
turned(iron, lanternCenter, [[1.70,.29],[1.76,.31],[1.87,.17],[1.91,.105],[2.02,.105]], 8);
for (let corner = 0; corner < 8; corner++) {
  const angle = Math.PI * corner / 4;
  box(iron, [lanternCenter[0] + .249*Math.cos(angle), lanternCenter[1] + .249*Math.sin(angle), 1.09], [.055,.055,.63], .009);
}
const lamp = surface('lantern_amber', 'dp482_lamp', 'dp482_lampmat', {shadow: false});
turned(lamp, [-.17,-1.04], [[1.11,.225],[1.70,.225]], 8);
model('dp482_pan', [stone, bronze, iron, lamp]);

const footing = surface('stone_sill', 'dp482_stone', 'dp482_stonemat');
box(footing, [.15,0,.02], [1.20,2.45,.24], .075);
const frame = surface('wrought_iron', 'dp482_iron', 'dp482_ironmat');
const lean = -0.31;
const bottom = .29, top = 2.03, front = .32;
for (const y of [-.98,.98]) {
  box(frame, [front,y,bottom], [.18,.18,top-bottom], .016, lean);
  box(frame, [.36,y,.26], [.64,.30,.15], .023);
}
box(frame, [front,0,bottom], [.18,2.12,.16], .016);
box(frame, [front+lean*(top-bottom-.14),0,top-.14], [.18,2.12,.14], .016);
const glass = surface('blue_green_glass', 'dp482_glassbase', 'dp482_glassmat',
  {translucent: true, shadow: false});
const pane = [[front,-.93,bottom+.08],[front,.93,bottom+.08],
  [front+lean*(top-bottom-.09),.93,top-.09],[front+lean*(top-bottom-.09),-.93,top-.09]];
glass.polygon(pane, quadUV);
glass.polygon(pane.map(([x,y,z])=>[x-.012,y,z]).reverse(), quadUV.slice().reverse());
model('dp482_glass', [footing, frame, glass]);

const pixels = 128;
const clampByte = value => Math.min(255,Math.max(0,Math.round(value)));
function targa(name, paint, alpha = false) {
  const channels = alpha ? 4 : 3;
  const bytes = Buffer.alloc(18 + pixels*pixels*channels);
  bytes[2] = 2;
  bytes.writeUInt16LE(pixels,12);
  bytes.writeUInt16LE(pixels,14);
  bytes[16] = channels * 8;
  bytes[17] = alpha ? 40 : 32;
  for (let y = 0; y < pixels; y++) {
    for (let x = 0; x < pixels; x++) {
      const [r,g,b,a] = paint(x/pixels,y/pixels), at = 18 + (x + y*pixels)*channels;
      bytes[at] = clampByte(b);
      bytes[at+1] = clampByte(g);
      bytes[at+2] = clampByte(r);
      if (alpha) bytes[at+3] = clampByte(a);
    }
  }
  add(name + ':3', bytes);
}

const tau = 2*Math.PI;
const grain = (u,v) => Math.sin(tau*(39*u+11*v))*Math.cos(tau*(9*u-17*v));
const cloud = (u,v) => .58*Math.sin(tau*(3*u+2*v)) + .28*Math.cos(tau*(5*u-3*v)) + .14*grain(u,v);
const hammer = (u,v) => .6*Math.sin(tau*(12*u+3*v))*Math.sin(tau*(6*u-9*v))
  + .25*Math.cos(tau*(21*u-13*v)) + .15*grain(u,v);
const ripple = (u,v) => Math.sin(tau*(3*u+.35*Math.sin(tau*v))) * Math.sin(tau*(3*v+u));
function normalMap(name, height) {
  targa(name, (u,v) => {
    const step = 1/pixels;
    const dx = height(u-step,v)-height(u+step,v);
    const dy = height(u,v-step)-height(u,v+step);
    const inverseLength = 1/Math.hypot(dx,dy,1);
    return [128+127*dx*inverseLength,128+127*dy*inverseLength,128+127*inverseLength];
  });
}

targa('dp482_base', (u,v) => {
  const patina = cloud(u,v), marks = hammer(u,v);
  return [139 + 22*patina + 12*marks,97 + 11*patina + 9*marks,58 - 6*patina + 6*marks];
});
normalMap('dp482_normal', (u,v) => .12*hammer(u,v) + .035*grain(u,v));
targa('dp482_spec', (u,v) => Array(3).fill(174 + 21*hammer(u,v)));
const bronzeRoughness = (u,v) => 45 + 100*(.5+.5*cloud(u,v)) + 26*Math.abs(hammer(u,v));
targa('dp482_rough', (u,v) => Array(3).fill(bronzeRoughness(u,v)));
targa('dp482_orm', (u,v) => [238 + 12*cloud(u,v),bronzeRoughness(u,v),222 + 21*cloud(u,v)]);
targa('dp482_stone', (u,v) => {
  const stoneCloud = cloud(2*u,2*v), stoneGrain = grain(u,v);
  return [98 + 17*stoneCloud + 7*stoneGrain,92 + 16*stoneCloud + 7*stoneGrain,79 + 14*stoneCloud + 7*stoneGrain];
});
normalMap('dp482_stonenor', (u,v) => .14*cloud(2*u,2*v) + .04*grain(u,v));
targa('dp482_stoneorm', (u,v) => [238 + 13*cloud(u,v),199 + 19*grain(u,v),0]);
targa('dp482_iron', (u,v) => {
  const spots = 12*cloud(u,v) + 7*grain(u,v);
  return [55+spots,48+spots,40+spots];
});
targa('dp482_glassbase', (u,v) => {
  const textured = ripple(u,v);
  const edge = (Math.abs(u-.5)**4 + Math.abs(v-.5)**4)*8;
  return [62 + 6*textured,124 + 11*textured,118 + 9*textured,153 + 8*textured + 40*edge];
}, true);
normalMap('dp482_glassnor', (u,v) => .055*ripple(u,v));
targa('dp482_glassorm', (u,v) => [253,37 + 13*ripple(u,v),0]);
const glassGlow = (u,v) => Math.sin(Math.PI * v)**2 * (.86 + .14*Math.cos(tau*5*u));
targa('dp482_lamp', (u,v) => {
  const glow = glassGlow(u,v);
  return [126 + 70*glow,64 + 51*glow,22 + 24*glow];
});
targa('dp482_emissive', (u,v) => {
  const glow = glassGlow(u,v);
  return [105 + 145*glow,48 + 98*glow,17 + 36*glow];
});

function material(name, base, {normal, spec, roughness, emissive, orm, metal, rough, glow, transparency} = {}) {
  const lines = ['renderhint NormalAndSpecMapped', 'customShaderVS vslit_nm', 'customShaderFS fslit_nm',
    'texture0 ' + base];
  for (const [slot, texture] of [[1,normal], [2,spec], [3,roughness], [5,emissive], [11,orm]]) {
    if (texture) lines.push('texture' + slot + ' ' + texture);
  }
  if (orm) lines.push('parameter int CxOrm 1');
  if (metal !== undefined) lines.push('parameter float CxMetallic ' + metal);
  if (rough !== undefined) lines.push('parameter float CxRoughness ' + rough);
  if (glow !== undefined) lines.push('parameter float CxEmissiveStrength ' + glow);
  if (transparency) lines.push('transparency 1');
  add(name + ':2072', lines.join('\n') + '\n');
}
material('dp482_recipe','dp482_base',{normal:'dp482_normal',spec:'dp482_spec',roughness:'dp482_rough',
  orm:'dp482_orm',metal:.94,rough:.92});
material('dp482_glassmat','dp482_glassbase',{normal:'dp482_glassnor',orm:'dp482_glassorm',
  metal:0,rough:.7,transparency:true});
material('dp482_stonemat','dp482_stone',{normal:'dp482_stonenor',orm:'dp482_stoneorm',metal:0,rough:.91});
material('dp482_ironmat','dp482_iron',{metal:.46,rough:.53});
material('dp482_lampmat','dp482_lamp',{emissive:'dp482_emissive',glow:1.35,metal:0,rough:.38});

const roomKey = 'sh_light:2023';
const originalRoom = parseGff(original.get(roomKey), 'GIT ').root;
const room = typedGff(originalRoom);
const roomProps = room.fields['Placeable List'].value;
for (const [tag, name, x, y] of [
  ['dp482_metal','Bronze basin on dressed stone',...plinthPosition.slice(0,2)],
  ['dp482_blended','Framed cast glass',15.65,29.5],
]) {
  const prop = roomProps.find(row => row.fields.Tag.value === tag).fields;
  for (const [key, value] of Object.entries({LocName:name,X:x,Y:y,Z:0})) {
    prop[key] = gffField(prop[key].type,value);
  }
}
const sign = roomProps.find(row => row.fields.Tag.value === 'sh_light_sign').fields;
const content = structuredClone(sign.Description.value);
const entry = content.entries.find(row => row.languageId === 0);
assert(entry.text.includes('\n\nMaterial test:'));
entry.text = entry.text.split('\n\nMaterial test:')[0]
  + '\n\nMaterial test: Face west from this side of the room toward the stone plinth and framed glass. '
  + 'Compare Enhanced material shading Off, Materials, and Local reflections from a fixed camera. '
  + 'Look for the lantern in the bronze basin as you turn the camera after the comparison.';
sign.Description = gffField(sign.Description.type,content);
const roomResource = writeGff('GIT ',room);

const entries = new Map([...original, ...changes, [roomKey,roomResource]]);
const archive = writeMod([...entries].map(([key,bytes]) => {
  const [name,type] = key.split(':');
  return [name,Number(type),Buffer.from(bytes)];
}));
const archiveEntries = parseErf(archive).entries;
for (const [key, bytes] of entries) {
  assert(Buffer.from(archiveEntries.get(key)).equals(Buffer.from(bytes)), key);
}
const updatedRoom = parseGff(archiveEntries.get(roomKey), 'GIT ').root;
const changedTags = new Set(['dp482_metal','dp482_blended','sh_light_sign']);
const unmodified = props => props.filter(prop=>!changedTags.has(prop.Tag));
assert.deepEqual(unmodified(updatedRoom['Placeable List']), unmodified(originalRoom['Placeable List']));
for (const key of Object.keys(originalRoom).filter(key=>key!=='Placeable List')) {
  assert.deepEqual(updatedRoom[key],originalRoom[key],key);
}
const otherChanged = [...original].filter(([key,bytes]) =>
  !Buffer.from(archiveEntries.get(key)).equals(Buffer.from(bytes))).map(([key])=>key);
assert(otherChanged.every(key=>key===roomKey || changes.has(key)));

const primaryCount = rawManifest.readUInt32LE(8);
const mappingOffset = 16 + primaryCount*42;
const rows = Buffer.from(rawManifest.subarray(16,mappingOffset));
const mappings = rawManifest.subarray(mappingOffset);
const newRows = [], blobs = new Map();
const manifestHead = Buffer.from(rawManifest.subarray(0,16));
for (const [key, bytes] of changes) {
  const originalRow = inherited.catalog.get(key);
  const index = inherited.entries.indexOf(originalRow);
  assert(!originalRow || (index >= 0 && index < primaryCount), key + ' must be a direct manifest entry.');
  const row = originalRow ? rows.subarray(index*42,(index+1)*42) : Buffer.alloc(42);
  const [name, type] = key.split(':');
  assert(name.length <= 16);
  const hash = sha(bytes,'sha1');
  row.write(hash,0,20,'hex');
  row.writeUInt32LE(bytes.length,20);
  row.write(name,24,16,'ascii');
  row.writeUInt16LE(Number(type),40);
  if (!originalRow) newRows.push(row);
  const header = Buffer.alloc(16);
  header.write('NSYC');
  header.writeUInt32LE(3,4);
  header.writeUInt32LE(bytes.length,12);
  const blob = Buffer.concat([header,bytes]);
  assert.deepEqual(await decodeNWSyncBlob(blob), bytes, key);
  blobs.set(hash,blob);
}
manifestHead.writeUInt32LE(primaryCount + newRows.length,8);
const rewritten = Buffer.concat([manifestHead, rows, ...newRows, mappings]);
const parsedManifest = parseNWSyncManifest(rewritten);
for (const [key, row] of inherited.catalog) {
  if (!changes.has(key)) assert.deepEqual(parsedManifest.catalog.get(key),row,key);
}
for (const [key, bytes] of changes) {
  assert.equal(parsedManifest.catalog.get(key).hash,sha(bytes,'sha1'));
}
const manifestHash = sha(rewritten,'sha1');
const receipt = {
  success:true, room:'sh_light', endpoint:'127.0.0.1:5134',
  inputSha256:sha(source), archiveSha256:sha(archive),
  previousManifest:sha(rawManifest,'sha1'), manifest:manifestHash,
  resourceCount:archiveEntries.size, changedOriginalResources:otherChanged,
  authoredResources:[...changes.keys()], byteIdenticalManifestEntries:inherited.catalog.size -
    [...changes.keys()].filter(key=>inherited.catalog.has(key)).length,
  ordinaryTravelAndOtherAreasVerified:true,
  reflectionWitness:{eye:witnessEye, aim:witnessAim, bronzeSample, lanternWindowCenter, reflectedPoint},
};
await mkdir(path.join(output,'modules'),{recursive:true});
await mkdir(path.join(output,'content','manifests'),{recursive:true});
await mkdir(path.join(output,'content','objects'),{recursive:true});
await writeFile(path.join(output,'modules','DensePerfHub.mod'),archive,{flag:'wx'});
await writeFile(path.join(output,'content','manifests',manifestHash),rewritten,{flag:'wx'});
for (const [hash, blob] of blobs) await writeFile(path.join(output,'content','objects',hash),blob,{flag:'wx'});
await writeFile(path.join(output,'receipt.json'),JSON.stringify(receipt,null,2)+'\n',{flag:'wx'});
console.log(JSON.stringify({output,...receipt},null,2));
