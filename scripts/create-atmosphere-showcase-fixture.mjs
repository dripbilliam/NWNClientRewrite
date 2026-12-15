import assert from 'node:assert/strict';

import { loadAreaWalkmesh, parseTileset } from '../src/area.js';
import { parseGff } from '../src/gff.js';
import { parseModel } from '../src/model_parser.js';
import { gffField as field, gffRecord, typedGff, writeGff } from '../src/gff_writer.js';
import { decodeResourceText, RESOURCE_TYPE } from '../src/resource_archive.js';
import { torchPatrolIntro } from './denseperf-torch-patrol.mjs';

export const atmosphereRooms = [
  { key: 'sh_air', name: 'Atmospheric Effects - Woodland', entry: 'sh_air_in',
    start: [25, 14, 0], facing: [0, 1], sign: [24, 10, 0], reset: [13, 11, 0],
    intro: 'Enable Atmospheric effects under Client Options > Enhancements > World visuals. Compare ground mist along the lane with motes under the east awning. The clear, rain, and snow chests control weather. The north gate leads to the torch corridor.' },
  { key: 'sh_dust', name: 'Atmospheric Effects - Torch Corridor', entry: 'sh_dust_in',
    start: [20, 16, 0], facing: [0, 1], exit: [20, 10, 0], sign: [16, 15, 0], reset: [24, 12, 0],
    returnTo: 'sh_air_return', returnLabel: 'Atmospheric Effects - Woodland',
    intro: torchPatrolIntro },
];

export const atmosphereTerrain = {
  sh_air: {
    tileset: 'ttr01',
    tile: (col, row) => [((col === 0 || col === 4) && row > 0) || (row === 4 && col === 2) ? 109 : 120, 0, 0],
  },
  sh_dust: {
    tileset: 'tds01',
    // Opposed straight-wall tiles enclose a continuous 14 m walkable corridor.
    tile: col => col === 1 ? [1, 2, 0] : col === 2 ? [1, 0, 0] : [5, 0, 0],
  },
};

export const atmosphereAssets = {
  birch: [539, 'tnp_tree_b03'],
  boulder: [187, 'plc_c05'],
  awning: [15378, 'ds_market_16'],
  windBush: [516, 'tnp_bush_001'],
  windPalm: [362, 'plc_palm01'],
  windFlag: [122, 'plc_q01'],
};

const hubLinks = [
  { key: 'dense_a', tag: 'sh_air_direct', x: 36, y: 39.5 },
  { key: 'sh_hub', tag: 'sh_air_link', x: 40, y: 30 },
];
const waypointPositions = {
  sh_air_open: [25, 14],
  sh_air_shelter: [35, 25.5],
  sh_air_return: [25, 31],
  sh_dust_dark: [20, 35],
};
const call = (name, ...args) => ({ call: name, args });
const user = call('GetLastUsedBy');
const windElf = 'sh_air_wind_elf';

export function populateAtmosphereRooms({ roomState, place, creature, gate, waypoint, onUse, travel }) {
  const outdoor = roomState('sh_air');
  const indoor = roomState('sh_dust');
  Object.assign(outdoor.area.fields, { Flags: field(4, 0), WindPower: field(5, 1) });
  Object.assign(indoor.area.fields, {
    Flags: field(4, 1),
    WindPower: field(5, 0),
    SunAmbientColor: field(4, 0x31343a),
    MoonAmbientColor: field(4, 0x31343a),
    SunDiffuseColor: field(4, 0),
    MoonDiffuseColor: field(4, 0),
    SunFogAmount: field(0, 18),
    MoonFogAmount: field(0, 18),
    SunFogColor: field(4, 0x181818),
    MoonFogColor: field(4, 0x181818),
  });

  for (const { key, tag, x, y } of hubLinks)
    gate(roomState(key), tag, atmosphereRooms[0].name, atmosphereRooms[0].entry, x, y);
  gate(outdoor, 'sh_air_cave', atmosphereRooms[1].name, atmosphereRooms[1].entry, 25, 36);
  gate(indoor, 'sh_dust_hub', 'Settings Test Hub', 'sh_hub_in', 20, 42);

  for (const [index, x, y] of [[0, 14, 19], [1, 17, 25], [2, 13, 33], [3, 38, 17], [4, 37, 31], [5, 30, 39], [6, 19, 40]])
    place(outdoor, 'birch', 'sh_air_tree_' + index, 'Birch', x, y);
  place(outdoor, 'boulder', 'sh_air_stone', 'Granite boulder', 20, 21.5);
  place(outdoor, 'boulder', 'sh_air_farstone', 'Granite boulder', 30.5, 31.5);
  place(outdoor, 'awning', 'sh_air_cover', 'Weather shelter', 35, 25.5);
  place(outdoor, 'bench', 'sh_air_bench', 'Sheltered bench', 36.5, 26.5, { bearing: Math.PI / 2 });
  place(outdoor, 'sign', 'sh_air_wind_sign', 'Flexible foliage, flag, and hair', 26.25, 16,
    { description: 'Toggle Wind on flexible models under Client Options > Enhancements > World visuals. Watch the bush, palm, flag, and elven hair from this lane.' });
  place(outdoor, 'windBush', 'sh_air_wind_bush', 'Flexible leaf bush', 20, 18);
  place(outdoor, 'windPalm', 'sh_air_wind_palm', 'Flexible palm', 28.5, 18.5);
  place(outdoor, 'windFlag', 'sh_air_wind_flag', 'Flexible flag', 29.25, 22);
  creature(outdoor, windElf, 'Wind comparison elf', 23.5, 22);
  const windActor = outdoor.git.fields['Creature List'].value.at(-1);
  Object.assign(windActor.fields, {
    Appearance_Type: field(2, 1), Appearance_Head: field(0, 1), Race: field(0, 1), Gender: field(0, 1),
    Phenotype: field(0, 0), BodyPart_Robe: field(0, 0),
    Color_Hair: field(0, 28), Color_Cloth1: field(0, 42), Color_Cloth2: field(0, 30),
  });

  waypoint(outdoor, 'sh_air_open', 'Open woodland view', ...waypointPositions.sh_air_open, 0, [0, 1]);
  waypoint(outdoor, 'sh_air_shelter', 'Sheltered woodland view', ...waypointPositions.sh_air_shelter, 0, [-1, 0]);
  waypoint(outdoor, 'sh_air_return', 'Woodland corridor return', ...waypointPositions.sh_air_return, 0, [0, -1]);
  waypoint(indoor, 'sh_dust_dark', 'Far corridor view', ...waypointPositions.sh_dust_dark, 0, [0, -1]);
  const expected = new Map();
  for (const [kind, label, weather, x] of [['clear', 'Clear skies', 0, 17.5], ['rain', 'Start Rain', 1, 20.5], ['snow', 'Start Snow', 2, 27.5]]) {
    const key = 'sh_air_' + kind;
    onUse(key, code => code.statement(call('SetWeather', call('GetArea', user), weather)));
    place(outdoor, 'chest', key, label, x, 11, { use: key });
    expected.set(key, [['weather', 4, weather]]);
  }
  for (const [layout, key, label, destination, x, y] of [
    [outdoor, 'sh_air_view', 'Open woodland comparison', 'sh_air_open', 15.5, 15],
    [outdoor, 'sh_air_shade', 'Under the shelter', 'sh_air_shelter', 31, 15],
    [indoor, 'sh_dust_far', 'Far corridor comparison', 'sh_dust_dark', 24, 17],
  ]) {
    onUse(key, code => travel(code, user, destination));
    place(layout, 'push', key, label, x, y, { use: key });
    expected.set(key, [['travel', destination]]);
  }

  const lights = [
    ['sh_dust_torch_a', 16.25, 23],
    ['sh_dust_torch_b', 23.75, 23],
    ['sh_dust_torch_c', 16.25, 30],
  ];
  for (const [tag, x, y] of lights) {
    place(indoor, 'brazier', tag, 'Warm brazier', x, y);
    // Keep the stock lit animation and point light active for the comparison.
    const brazier = indoor.git.fields['Placeable List'].value.at(-1);
    Object.assign(brazier.fields, { Static: field(0, 0), LightState: field(0, 1), AnimationState: field(0, 4) });
  }
  place(indoor, 'rack', 'sh_dust_iron', 'Iron rack', 24, 27, { bearing: Math.PI / 2 });
  place(indoor, 'crate', 'sh_dust_crate', 'Wooden crate', 17, 34);
  return expected;
}

export async function verifyAtmosphereRooms(resources, catalog) {
  const results = [];
  const destinations = new Map();
  for (const key of ['dense_a', 'sh_hub', ...atmosphereRooms.map(room => room.key)]) {
    const git = parseGff(resources.get(key + ':2023')).root;
    for (const waypoint of git.WaypointList) {
      assert(!destinations.has(waypoint.Tag), waypoint.Tag);
      destinations.set(waypoint.Tag, { area: key, x: waypoint.XPosition, y: waypoint.YPosition });
    }
  }
  const ifo = parseGff(resources.get('module:2014')).root;
  for (const room of atmosphereRooms) {
    assert.equal(ifo.Mod_Area_list.filter(entry => entry.Area_Name === room.key).length, 1, room.key);
    const area = parseGff(resources.get(room.key + ':2012')).root;
    const git = parseGff(resources.get(room.key + ':2023')).root;
    const indoor = room.key === 'sh_dust';
    assert.equal((area.Flags & 1) !== 0, indoor, room.key);
    assert.equal(area.WindPower, indoor ? 0 : 1, room.key);
    const set = parseTileset(decodeResourceText(await catalog.getResource(area.Tileset, RESOURCE_TYPE.SET)));
    if (indoor) {
      assert.deepEqual([area.SunFogAmount, area.MoonFogAmount, area.SunFogColor, area.MoonFogColor],
        [18, 18, 0x181818, 0x181818]);
      const braziers = git['Placeable List'].filter(prop => prop.Tag.startsWith('sh_dust_torch_'));
      assert.equal(braziers.length, 3);
      assert.equal(git['Placeable List'].find(prop => prop.Tag === 'sh_dust_far')?.OnUsed, 'sh_dust_far');
      assert(braziers.every(prop => prop.Appearance === 57 && prop.Static === 0 && prop.LightState === 1 && prop.AnimationState === 4));
    } else {
      const naturalLane = set.tiles[120].model;
      assert.equal(naturalLane, 'ttr01_p03_01');
      const model = parseModel(await catalog.getResource(naturalLane, RESOURCE_TYPE.MDL));
      assert(model.nodes.some(node => node.render && node.bitmap?.toLowerCase() === 'ttr01_grass02'));
    }
    const mesh = await loadAreaWalkmesh({ resRef: room.key, width: area.Width, tileHeight: set.transition,
      tiles: area.Tile_List.map(tile => ({
        model: set.tiles[tile.Tile_ID].model,
        orientation: tile.Tile_Orientation,
        height: tile.Tile_Height,
      })),
    }, catalog);
    assert.equal(mesh.missing.length, 0, room.key);
    const inTriangle = ([x, y], { vertices: [a, b, c] }) => {
      const side = (u, v) => (v[0] - u[0]) * (-y - u[2]) - (v[2] - u[2]) * (x - u[0]);
      const signs = [side(a, b), side(b, c), side(c, a)];
      return signs.every(n => n >= -1e-5) || signs.every(n => n <= 1e-5);
    };
    const onWalkmesh = point => mesh.triangles.some(face => inTriangle(point, face));
    if (!indoor) {
      const actor = git['Creature List'].find(entry => entry.Tag === windElf);
      const sign = git['Placeable List'].find(entry => entry.Tag === 'sh_air_wind_sign');
      assert(sign && !sign.OnUsed && sign.Useable === 0 && sign.Static === 1);
      assert(actor && onWalkmesh([actor.XPosition, actor.YPosition]));
      assert.deepEqual([actor.Appearance_Type, actor.Appearance_Head, actor.Gender, actor.BodyPart_Robe], [1, 1, 1, 0]);
      assert(catalog.hasResource('pfe0_head001', RESOURCE_TYPE.MDL));
    }
    for (const prop of git['Placeable List']) {
      assert(onWalkmesh([prop.X, prop.Y]), prop.Tag + ' is off the walkmesh');
      if (prop.OnUsed) assert(resources.has(prop.OnUsed + ':2010'), prop.OnUsed);
    }
    for (const waypoint of git.WaypointList) {
      assert(onWalkmesh([waypoint.XPosition, waypoint.YPosition]), waypoint.Tag + ' is off the walkmesh');
      assert(git.TriggerList.every(trigger => Math.abs(trigger.XPosition - waypoint.XPosition) > 1.3 ||
        Math.abs(trigger.YPosition - waypoint.YPosition) > 1.3), waypoint.Tag + ' is inside a transition');
    }
    for (const trigger of git.TriggerList) {
      assert(destinations.has(trigger.LinkedTo), trigger.LinkedTo);
      assert(trigger.Geometry.every(point => onWalkmesh([trigger.XPosition + point.PointX, trigger.YPosition + point.PointY])),
        trigger.Tag + ' is off the walkmesh');
      assert(git.TriggerList.every(other => other === trigger || Math.abs(other.XPosition - trigger.XPosition) > 2.6 ||
        Math.abs(other.YPosition - trigger.YPosition) > 2.6), trigger.Tag + ' overlaps another transition');
    }
    const pathX = indoor ? 20 : 25;
    for (let y = room.start[1]; y <= (indoor ? 42 : 36); y += 0.25)
      assert(onWalkmesh([pathX, y]), room.key + ' loses its comparison path at ' + y);
    results.push({ key: room.key, indoor, tileset: area.Tileset, props: git['Placeable List'].length,
      walkableTriangles: mesh.triangles.length, cameraTriangles: mesh.cameraTriangles.length,
      arrivals: git.WaypointList.map(waypoint => waypoint.Tag) });
  }
  for (const { key, tag } of hubLinks) {
    const git = parseGff(resources.get(key + ':2023')).root;
    assert.equal(git.TriggerList.find(trigger => trigger.Tag === tag + '_walk')?.LinkedTo, 'sh_air_in');
    assert.equal(git['Placeable List'].find(prop => prop.Tag === tag)?.OnUsed, 's_' + tag);
  }
  return results;
}

// Apply only the authored additions to a built Hub that may already carry NWSync
// or local stations absent from the canonical generator's input archive.
export function mergeAtmosphereRooms(active, generated) {
  const updated = new Map(active);
  const resources = new Set();
  function clone(map, key) {
    assert(map.has(key), 'Missing Hub resource ' + key);
    return typedGff(parseGff(map.get(key)).root);
  }
  for (const room of atmosphereRooms) {
    const areaKey = room.key + ':2012';
    const gitKey = room.key + ':2023';
    const area = parseGff(generated.get(areaKey)).root;
    const git = parseGff(generated.get(gitKey)).root;
    for (const key of [areaKey, gitKey, area.OnEnter + ':2010']) resources.add(key);
    for (const prop of git['Placeable List']) if (prop.OnUsed) resources.add(prop.OnUsed + ':2010');
    for (const actor of git['Creature List']) {
      for (const [key, script] of Object.entries(actor)) {
        if (key.startsWith('Script') && script && generated.has(script + ':2010')) resources.add(script + ':2010');
      }
    }
  }
  for (const { key, tag } of hubLinks) {
    const resourceKey = key + ':2023';
    const base = clone(active, resourceKey);
    const authored = clone(generated, resourceKey);
    for (const [list, entryTag] of [['Placeable List', tag], ['TriggerList', tag + '_walk']]) {
      assert(!base.fields[list].value.some(row => row.fields.Tag.value === entryTag), entryTag + ' already exists');
      const row = authored.fields[list].value.find(row => row.fields.Tag.value === entryTag);
      assert(row, 'Missing authored entry ' + entryTag);
      base.fields[list].value.push(row);
    }
    resources.add('s_' + tag + ':2010');
    updated.set(resourceKey, writeGff('GIT ', base));
  }
  const ifoKey = 'module:2014';
  const module = clone(active, ifoKey);
  for (const room of atmosphereRooms) {
    assert(!module.fields.Mod_Area_list.value.some(row => row.fields.Area_Name.value === room.key), room.key + ' already exists');
    module.fields.Mod_Area_list.value.push(gffRecord({ Area_Name: field(11, room.key) }, 6));
  }
  updated.set(ifoKey, writeGff('IFO ', module));
  for (const key of resources) {
    assert(!active.has(key), key + ' already exists in active Hub');
    assert(generated.has(key), 'Missing authored asset ' + key);
    updated.set(key, generated.get(key));
  }
  return updated;
}
