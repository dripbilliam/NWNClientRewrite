import assert from 'node:assert/strict';

import {loadAreaWalkmesh, parse2da, parseTileset} from '../src/area.js';
import {parseGff} from '../src/gff.js';
import {gffField as field, typedGff} from '../src/gff_writer.js';
import {parseModel} from '../src/model_parser.js';
import {NCS_OP, parseNcs} from '../src/ncs.js';
import {NwScriptVm} from '../src/nwscript_vm.js';
import {decodeResourceText, RESOURCE_TYPE} from '../src/resource_archive.js';
import {OracleScript} from './native-oracle-data.mjs';

const actorTag = 'sh_dust_patrol';
const spawnScript = 'sh_dust_pat_init';
const walkScript = 'sh_dust_pat_walk';
const visualLabel = 'VFX_DUR_LIGHT_BLUE_10';
const visualModel = 'fx_light_clr';
const south = {tag:'sh_dust_pat_s', x:21.5, y:28, z:0, facing:1};
const north = {tag:'sh_dust_pat_n', x:21.5, y:37.5, z:0, facing:-1};
const self = {self:true};
const call = (name, ...args) => ({call:name, args});
const getPoint = waypoint => call('GetWaypointByTag', waypoint.tag);
const walkTo = waypoint => call('ActionMoveToLocation', call('GetLocation', waypoint), 0);
const description = 'From Far Corridor, keep the camera fixed. The blue lantern patrol walks between the two ends of the north lane. Watch its light and shadows move across the stone while the braziers stay still.';

export const torchPatrolIntro = 'Use Far Corridor to watch the blue lantern patrol. Keep the camera fixed and compare its moving light and shadows against the stationary braziers. Toggle Atmospheric effects to compare the dust.';

class TorchScript extends OracleScript {
  expr(node) {
    if (!node?.distanceAtLeast) return super.expr(node);
    this.expr(node.distanceAtLeast);
    this.expr({float:1});
    this.byte(NCS_OP.GEQ, 0x21);
  }
}

function makeScripts(api, visualId) {
  const spawn = new TorchScript(api);
  const zero = call('Vector', {float:0}, {float:0}, {float:0});
  const light = call('EffectVisualEffect', visualId, 0, {float:1}, zero, zero);
  spawn.statement(call('ApplyEffectToObject', 2, light, self, {float:0}));
  const northPoint = getPoint(north);
  const southPoint = getPoint(south);
  spawn.ifThen(call('GetIsObjectValid', northPoint), () => spawn.statement(walkTo(northPoint)));

  const walk = new TorchScript(api);
  walk.ifThen({ge:[call('GetCurrentAction', self), 65535]}, () => {
    walk.ifThen(call('GetIsObjectValid', southPoint), () => {
      walk.ifThen(call('GetIsObjectValid', northPoint), () => {
        walk.ifThen({distanceAtLeast:call('GetDistanceBetween', self, northPoint)},
          () => walk.statement(walkTo(northPoint)), () => walk.statement(walkTo(southPoint)));
      });
    });
  });
  return [[spawnScript, 2010, spawn.finish()], [walkScript, 2010, walk.finish()]];
}

export function makeTorchCorridorEnter(api) {
  const code = new OracleScript(api);
  const player = call('GetEnteringObject');
  code.ifThen(call('GetIsPC', player), () => code.statement(call('SendMessageToPC', player, torchPatrolIntro)));
  return code.finish();
}

export function addTorchPatrol({git, actor, api, visualId}) {
  assert(Number.isInteger(visualId), 'Resolve the stock blue lantern effect first.');
  assert(!git.fields['Creature List'].value.some(row => row.fields.Tag.value === actorTag));
  for (const name of Object.keys(actor.fields)) {
    if (name.startsWith('Script')) actor.fields[name] = field(11, '');
  }
  Object.assign(actor.fields, {
    Tag:field(10, actorTag), FirstName:field(12, 'Blue Lantern Patrol'), LastName:field(12, ''),
    Description:field(12, description), TemplateResRef:field(11, ''),
    XPosition:field(8, south.x), YPosition:field(8, south.y), ZPosition:field(8, south.z),
    XOrientation:field(8, 0), YOrientation:field(8, south.facing),
    IsImmortal:field(0, 1), Plot:field(0, 0), FactionID:field(2, 1), WalkRate:field(5, 4),
    ScriptSpawn:field(11, spawnScript), ScriptHeartbeat:field(11, walkScript),
  });
  git.fields['Creature List'].value.push(actor);

  const pathMarkers = git.fields.WaypointList.value;
  const far = pathMarkers.find(row => row.fields.Tag.value === 'sh_dust_dark');
  assert(far, 'The far corridor viewpoint is missing.');
  for (const waypoint of [south, north]) {
    assert(!pathMarkers.some(row => row.fields.Tag.value === waypoint.tag));
    const marker = structuredClone(far);
    Object.assign(marker.fields, {
      Tag:field(10, waypoint.tag), LocalizedName:field(12, waypoint.facing > 0 ? 'Lantern patrol south' : 'Lantern patrol north'),
      XPosition:field(8, waypoint.x), YPosition:field(8, waypoint.y), ZPosition:field(8, waypoint.z),
      XOrientation:field(8, 0), YOrientation:field(8, waypoint.facing),
    });
    pathMarkers.push(marker);
  }
  for (const tag of ['sh_dust_sign', 'sh_dust_far']) {
    const placeable = git.fields['Placeable List'].value.find(row => row.fields.Tag.value === tag);
    assert(placeable, tag + ' is missing.');
    placeable.fields.Description = field(12, description);
  }
  return makeScripts(api, visualId);
}

export function torchPatrolVisualId(visuals) {
  const id = visuals.findIndex(row => row.Label === visualLabel);
  assert(id >= 0 && visuals[id].Type_FD === 'D', 'Stock blue duration light is unavailable.');
  return id;
}

function containsWalkPoint([x,y], {vertices:[a,b,c]}) {
  const side = (u, v) => (v[0] - u[0]) * (-y - u[2]) - (v[2] - u[2]) * (x - u[0]);
  const signs = [side(a,b), side(b,c), side(c,a)];
  return signs.every(n => n >= -1e-5) || signs.every(n => n <= 1e-5);
}

export async function verifyTorchPatrol(resources, catalog, api) {
  const read = key => parseGff(resources.get(key)).root;
  const area = read('sh_dust:2012');
  const git = read('sh_dust:2023');
  assert.equal(area.OnEnter, 'sh_dust_enter');
  assert.equal(area.Flags & 1, 1);
  const actors = git['Creature List'].filter(entry => entry.Tag === actorTag);
  assert.equal(actors.length, 1);
  const [actor] = actors;
  assert.deepEqual([actor.XPosition, actor.YPosition, actor.ZPosition], [south.x, south.y, south.z]);
  assert.deepEqual([actor.ScriptSpawn, actor.ScriptHeartbeat, actor.WalkRate], [spawnScript, walkScript, 4]);
  for (const waypoint of [south, north]) {
    const entries = git.WaypointList.filter(row => row.Tag === waypoint.tag);
    assert.equal(entries.length, 1);
    const [entry] = entries;
    assert.deepEqual([entry.XPosition, entry.YPosition, entry.ZPosition], [waypoint.x, waypoint.y, waypoint.z]);
  }
  for (const tag of ['sh_dust_sign', 'sh_dust_far']) {
    assert.equal(git['Placeable List'].find(row => row.Tag === tag)?.Description.entries[0]?.text, description);
  }

  const table = async name => parse2da(decodeResourceText(await catalog.getResource(name, RESOURCE_TYPE.TWO_DA))).orderedRows;
  const visuals = await table('visualeffects');
  const visualId = torchPatrolVisualId(visuals);
  const program = (await table('progfx'))[Number(visuals[visualId].ProgFX_Duration)];
  assert.deepEqual([Number(program.Type), program.Param1, program.Param7.toLowerCase()], [4, 'Blue_10m', visualModel]);
  const model = parseModel(await catalog.getResource(visualModel, RESOURCE_TYPE.MDL));
  const lightNodes = model.nodes.filter(node => node.type === 'light').map(node => node.name);
  assert.equal(lightNodes.length, 2, 'Expected real stock lantern light nodes.');

  const tileset = parseTileset(decodeResourceText(await catalog.getResource(area.Tileset, RESOURCE_TYPE.SET)));
  const walkmesh = await loadAreaWalkmesh({
    resRef:'sh_dust', width:area.Width, tileHeight:tileset.transition,
    tiles:area.Tile_List.map(tile => ({
      model:tileset.tiles[tile.Tile_ID].model, orientation:tile.Tile_Orientation, height:tile.Tile_Height,
    })),
  }, catalog);
  assert.deepEqual(walkmesh.missing, []);
  const intervals = Math.ceil((north.y - south.y) / 0.25);
  for (let index = 0; index <= intervals; index++) {
    const point = [south.x, south.y + (north.y - south.y) * index / intervals];
    assert(walkmesh.triangles.some(face => containsWalkPoint(point, face)), 'Patrol is off the walkmesh at ' + point.join(', '));
    assert(git['Placeable List'].every(row => Math.hypot(row.X - point[0], row.Y - point[1]) >= 1.5),
      'Patrol is too close to a prop at ' + point.join(', '));
    assert(git.TriggerList.every(row => Math.abs(row.XPosition-point[0]) > 1.3 || Math.abs(row.YPosition-point[1]) > 1.3),
      'Patrol is inside a transition at ' + point.join(', '));
  }

  const run = async (name, {action = 65535, distance = 9.5, missing = false, pc = true} = {}) => {
    const events = [];
    const lookup = {[south.tag]:2, [north.tag]:missing ? 0x7f000000 : 3};
    const commands = {
      Vector: values => values,
      EffectVisualEffect: ([id, miss, scale, translate, rotate]) => {
        assert.deepEqual([id, miss, scale, translate, rotate], [visualId, 0, 1, [0,0,0], [0,0,0]]);
        return {id};
      },
      ApplyEffectToObject: ([duration, effect, target, seconds]) => {
        events.push(['light', duration, effect.id, target, seconds]);
      },
      GetCurrentAction: () => action,
      GetWaypointByTag: ([tag]) => lookup[tag],
      GetIsObjectValid: ([object]) => Number(object === 2 || object === 3),
      GetDistanceBetween: () => distance,
      GetLocation: ([object]) => ({object}),
      ActionMoveToLocation: ([location, run], frame) => {
        assert.equal(frame.self, 1);
        events.push(['walk', location.object, run]);
      },
      GetEnteringObject: () => 9,
      GetIsPC: ([object]) => Number(object === 9 && pc),
      SendMessageToPC: ([object, message]) => events.push(['message', object, message]),
    };
    const vm = new NwScriptVm({api, command: name => commands[name], instructionLimit:512});
    const result = await vm.run(parseNcs(resources.get(name + ':2010'), name), 1);
    assert.equal(result.stack.length, 0);
    return events;
  };
  const lightEvent = ['light', 2, visualId, 1, 0];
  assert.deepEqual(await run(spawnScript), [lightEvent, ['walk',3,0]]);
  assert.deepEqual(await run(spawnScript,{missing:true}), [lightEvent]);
  assert.deepEqual(await run(walkScript), [['walk',3,0]]);
  assert.deepEqual(await run(walkScript,{distance:0.1}), [['walk',2,0]]);
  assert.deepEqual(await run(walkScript,{action:0}), []);
  assert.deepEqual(await run(walkScript,{missing:true}), []);
  assert.deepEqual(await run(area.OnEnter), [['message',9,torchPatrolIntro]]);
  assert.deepEqual(await run(area.OnEnter,{pc:false}), []);
  return {actor:actorTag, route:[south,north], checkedLaneSamples:intervals+1, visualId, visualModel, lightNodes, vmScenarios:8};
}

export function cloneTorchPatrolActor(resources) {
  const git = parseGff(resources.get('dense_move_lab:2023')).root;
  return typedGff(git['Creature List'][0]);
}
