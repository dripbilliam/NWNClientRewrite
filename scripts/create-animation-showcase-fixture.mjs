import assert from 'node:assert/strict';
import { loadAreaWalkmesh, parse2da, parseTileset } from '../src/area.js';
import { parseGff } from '../src/gff.js';
import { gffField as field } from '../src/gff_writer.js';
import { NCS_OP, parseNcs, parseScriptApi } from '../src/ncs.js';
import { decodeResourceText, RESOURCE_TYPE } from '../src/resource_archive.js';
import { findWalkableHeight, moveOnWalkmesh } from '../src/walkmesh.js';

const call = (name, ...args) => ({call: name, args});
const object = tag => call('GetObjectByTag', tag, 0);
const player = call('GetLastUsedBy');

export const animationRoom = {
  key: 'sh_anim',
  name: 'Animation Test Room',
  entry: 'sh_anim_in',
  returnTo: 'sh_anim_back',
  returnLabel: 'Return to Dense Performance',
  start: [25, 15, 0],
  facing: [0, 1],
  intro: 'Use the chair for seated transitions or use Floor Sit and Stand / Cancel. Walk forward, reverse without turning, then stop in the centre lane. Use Move to Far Marker for a queued walk. Equip a different weapon from the supplies and attack either immortal target. Cancel during the windup using the action queue. Use NPC Attack and NPC Cancel to watch a remote creature attack and recover. Use an unarmed stock Monk for a linked swing. For a re-entry check, have a second player watch as you take the Foot Placement Course portal and return.',
};

const rampStart = [17.5, 27.5, 4.483];
const rampEnd = [20.5, 27.5, 5];
const stepStart = [32, 31.5, 5];
const stepEnd = [32, 29.45, 4.839];

export const footPlacementRoom = {
  key: 'sh_foot',
  name: 'Foot Placement Course',
  entry: 'sh_foot_in',
  returnTo: 'sh_foot_back',
  returnLabel: 'Return to Animation Test Room',
  start: stepStart,
  facing: [0, -1],
  exit: [37.5, 34.5, 5],
  sign: [35, 35, 5],
  reset: [36, 33, 5],
  intro: 'Walk south from the entrance to cross the low stone lip. Use Ramp Start to face uphill, then walk east toward the sign. Zoom in to watch the feet adjust as you cross each surface.',
};

export function populateFootPlacementCourse({layout, place, waypoint, onUse, travel}) {
  waypoint(layout, 'sh_foot_ramp_in', 'Slope start', ...rampStart, [1, 0]);
  waypoint(layout, 'sh_foot_ramp_end', 'Slope finish', ...rampEnd);
  waypoint(layout, 'sh_foot_step_end', 'Low step landing', ...stepEnd);

  for (const [tag, destination, label, x, y] of [
    ['sh_foot_ramp', 'sh_foot_ramp_in', 'Ramp Start', 34, 31.7],
    ['sh_foot_step', footPlacementRoom.entry, 'Low Step Start', 34.5, 33.5],
  ]) {
    onUse(tag, code => travel(code, player, destination));
    place(layout, 'push', tag, label, x, y, {use: tag, z: 5});
  }
  place(layout, 'sign', 'sh_foot_ramp_mark', 'Slope finish', 20.5, 28.6, {z: 5});
}

export async function verifyFootPlacementCourse(decoded, catalog) {
  const area = parseGff(decoded.get('sh_foot:2012')).root;
  const originalTerrain = parseGff(decoded.get('sh_tex:2012')).root;
  assert.equal(area.Tileset, originalTerrain.Tileset);
  assert.deepEqual(area.Tile_List, originalTerrain.Tile_List);
  const set = parseTileset(decodeResourceText(await catalog.getResource(area.Tileset, RESOURCE_TYPE.SET)));
  const mesh = await loadAreaWalkmesh({resRef: footPlacementRoom.key, width: area.Width, tileHeight: set.transition,
    tiles: area.Tile_List.map(tile => ({model: set.tiles[tile.Tile_ID].model, orientation: tile.Tile_Orientation, height: tile.Tile_Height}))}, catalog);
  assert.deepEqual(mesh.missing, []);
  const ground = (x, y, z = 5) => findWalkableHeight(mesh.triangles, x, -y, z);
  const surfaces = [
    {name: 'slope', start: rampStart, end: rampEnd},
    {name: 'low-step', start: stepStart, end: stepEnd},
  ].map(({name, start, end}) => {
    const walk = (from, to) => {
      const [x, y, z] = from;
      const h = ground(x, y, z);
      assert(h !== null && Math.abs(h - z) < 0.002, name + ' marker is off the floor');
      const reached = moveOnWalkmesh(mesh.triangles, [x, h, -y], to[0] - x, y - to[1], 0.22, 0.28);
      assert(reached && Math.abs(reached[1] - to[2]) < 0.002, name + ' route is blocked');
    };
    walk(start, end);
    walk(end, start);
    return {name, start, end, heightChange: ground(end[0], end[1]) - ground(start[0], start[1])};
  });
  assert(surfaces[0].heightChange > 0.45 && surfaces[0].heightChange < 0.6);
  const lip = ground(32, 30.05) - ground(32, 29.95);
  assert(lip > 0.1 && lip < 0.18, 'Expected a small walkable ledge');
  return {terrains: area.Tileset, slope: surfaces[0], step: {...surfaces[1], lip}, walkableTriangles: mesh.triangles.length};
}

export async function populateAnimationRoom({layout, place, creature, waypoint, onUse, add, catalog, nwscript}) {
  const expected = new Map();
  function station(tag, label, x, y, build, receipt) {
    onUse(tag, build);
    place(layout, 'push', tag, label, x, y, {use: tag});
    expected.set(tag, receipt);
  }

  const chairScript = 'x2_plc_used_sit';
  const sitting = await catalog.getResource(chairScript, 2010);
  const api = parseScriptApi(decodeResourceText(nwscript));
  const chairCommands = [...parseNcs(sitting).instructions.values()]
    .filter(instruction => instruction.op === NCS_OP.ACTION)
    .map(instruction => api[instruction.command].name);
  assert.deepEqual(chairCommands, ['GetSittingCreature', 'GetIsObjectValid', 'ActionSit', 'GetLastUsedBy', 'AssignCommand']);
  add(chairScript, 2010, sitting);
  place(layout, 'chair', 'sh_anim_chair', 'Stock sitting chair', 20, 21, {use: chairScript});

  station('sh_anim_floor', 'Floor Sit (3 seconds)', 22, 21, code =>
    code.assigned(player, call('ActionPlayAnimation', 7, {float: 1}, {float: 3})),
  [['animation', 'player', 7, 1, 3]]);
  station('sh_anim_stop', 'Stand / Cancel', 18, 21, code =>
    code.assigned(player, call('ClearAllActions', 1, {self: true})),
  [['clear', 1, 'player']]);

  waypoint(layout, 'sh_anim_far', 'End of animation lane', 25, 35);
  place(layout, 'sign', 'sh_anim_marker', 'Far Marker', 27, 35);
  station('sh_anim_walk', 'Move to Far Marker', 27, 18, code =>
    code.assigned(player, call('ActionMoveToObject', call('GetWaypointByTag', 'sh_anim_far'), 0, {float: 0.5})),
  [['walk', 'player', 'sh_anim_far', 0, 0.5]]);

  creature(layout, 'sh_anim_biped', 'Immortal Humanoid Target', 31, 25);
  creature(layout, 'sh_anim_golem', 'Immortal Iron Golem Target', 35, 29);
  const iron = parse2da(decodeResourceText(await catalog.getResource('appearance', 2017))).orderedRows[89];
  assert.deepEqual([iron.LABEL, iron.RACE, iron.MODELTYPE], ['Golem_Iron', 'c_goliron', 'L']);
  assert(catalog.hasResource(iron.RACE, 2002));
  layout.git.fields['Creature List'].value.at(-1).fields.Appearance_Type = field(2, 89);

  const npcAttackerTag = 'sh_anim_npc';
  const npcAttackTargetTag = 'sh_anim_biped';
  creature(layout, npcAttackerTag, 'Animation Test Attacker', 29.65, 25);
  const npcAttacker = layout.git.fields['Creature List'].value.at(-1).fields;
  npcAttacker.FactionID = field(2, 2);
  for (const key of Object.keys(npcAttacker)) {
    if (key.startsWith('Script')) npcAttacker[key] = field(11, '');
  }
  station('sh_anim_npc_hit', 'NPC Attack', 27, 21, code =>
    code.assigned(object(npcAttackerTag), call('ActionAttack', object(npcAttackTargetTag), 0)),
  [['npc-attack', npcAttackerTag, npcAttackTargetTag, 0]]);
  station('sh_anim_npc_stop', 'NPC Cancel', 29, 21, code =>
    code.assigned(object(npcAttackerTag), call('ClearAllActions', 1, {self: true})),
  [['clear', 1, npcAttackerTag]]);

  const supplies = [
    ['nw_wswls001', 1],
    ['nw_wswss001', 1],
    ['nw_wbwln001', 1],
    ['nw_wamar001', 40],
    ['nw_aarcl001', 1],
  ];
  place(layout, 'chest', 'sh_anim_chest', 'Weapon and armour supplies', 32, 18);
  const chest = layout.git.fields['Placeable List'].value.at(-1);
  Object.assign(chest.fields, {Static: field(0, 0), Useable: field(0, 1), HasInventory: field(0, 1), Locked: field(0, 0)});
  const stockItems = [];
  for (const [resref, count] of supplies) {
    const item = parseGff(await catalog.getResource(resref, 2025)).root;
    assert.equal(item.Tag.toLowerCase(), resref);
    stockItems.push({resref, count, tag: item.Tag, baseItem: item.BaseItem});
  }
  station('sh_anim_stock', 'Restock test equipment', 34, 18, code => {
    for (const {resref, count, tag} of stockItems) {
      const container = object('sh_anim_chest');
      code.ifThen(call('GetIsObjectValid', call('GetItemPossessedBy', container, tag)), () => {},
        () => code.statement(call('SetIdentified', call('CreateItemOnObject', resref, container, count, ''), 1)));
    }
  }, stockItems.flatMap(({resref, count}) => [['create', resref, 'sh_anim_chest', count, ''], ['identified', 1]]));

  return {expected, proof: {chairCommands, chairScript, chairTag: 'sh_anim_chair', stockItems,
    targets: [{tag: 'sh_anim_biped', modelType: 'P'}, {tag: 'sh_anim_golem', model: iron.RACE, modelType: iron.MODELTYPE}],
    npcCombat: {attackerTag: npcAttackerTag, targetTag: npcAttackTargetTag,
      attackStation: 'sh_anim_npc_hit', cancelStation: 'sh_anim_npc_stop'},
    walkDestination: 'sh_anim_far'}};
}
