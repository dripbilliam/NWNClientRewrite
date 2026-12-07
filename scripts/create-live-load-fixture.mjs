import assert from 'node:assert/strict';

import { parse2da } from '../src/area.js';
import { parseGff } from '../src/gff.js';
import { gffField, gffRecord, typedGff } from '../src/gff_writer.js';
import { parseModel } from '../src/model_parser.js';
import { parseNcs, parseScriptApi } from '../src/ncs.js';
import { decodeResourceText } from '../src/resource_archive.js';
import { NwScriptVm } from '../src/nwscript_vm.js';
import { OracleScript } from './native-oracle-data.mjs';

export const liveLoadRoom = {key: 'live_load', name: 'Live Load Test', entry: 'live_load_in'};

export async function buildLiveLoadRoom(authored, catalog) {
  const {key: areaKey, name: title, entry} = liveLoadRoom;
  const width = 8;
  const height = 6;
  const npcCount = 16;
  const clone = key => typedGff(parseGff(authored.get(key)).root);
  const B = value => gffField(0, value);
  const W = value => gffField(2, value);
  const D = value => gffField(4, value);
  const I = value => gffField(5, value);
  const H = value => gffField(3, value);
  const F = value => gffField(8, value);
  const S = value => gffField(10, value);
  const R = value => gffField(11, value);
  const T = value => gffField(12, value);
  const L = value => gffField(15, value);
  const call = (name, ...args) => ({call: name, args});
  const self = {self: true};

  const text = async (name, type) => decodeResourceText(await catalog.getResource(name, type));
  const scriptSource = await text('nwscript', 2009);
  const api = parseScriptApi(scriptSource);
  const visualRows = parse2da(await text('visualeffects', 2017)).orderedRows;
  const effectId = new Map([...scriptSource.matchAll(/^int (VFX_DUR_\w+)\s*=\s*(\d+);/gm)]
    .map(match => [match[1], Number(match[2])]));
  const layers = ['VFX_DUR_BARD_SONG', 'VFX_DUR_PROTECTION_ELEMENTS', 'VFX_DUR_AURA_BLUE', 'VFX_DUR_AURA_COLD'];
  const visuals = layers.map(label => {
    const id = effectId.get(label);
    assert.equal(visualRows[id]?.Label, label);
    return id;
  });

  const entries = [];
  async function addSpawnScript(name, effects, walk) {
    const code = new OracleScript(api);
    const origin = call('Vector', {float: 0}, {float: 0}, {float: 0});
    for (const visual of effects) {
      const effect = call('EffectVisualEffect', visual, 0, {float: 1}, origin, origin);
      code.statement(call('ApplyEffectToObject', 2, effect, self, {float: 0}));
    }
    if (walk) code.statement(call('ActionRandomWalk'));
    const bytes = code.finish();
    const applied = [];
    let walked = false;
    const commands = {
      Vector: values => values,
      EffectVisualEffect: ([visual, miss, scale]) => { assert.deepEqual([miss, scale], [0, 1]); return {visual}; },
      ApplyEffectToObject: ([duration, effect, target, seconds]) => {
        assert.deepEqual([duration, target, seconds], [2, 13, 0]);
        applied.push(effect.visual);
      },
      ActionRandomWalk: () => { walked = true; },
    };
    const vm = new NwScriptVm({api, command: command => commands[command], instructionLimit: 128});
    const result = await vm.run(parseNcs(bytes, name), 13);
    assert.equal(result.stack.length, 0);
    assert.deepEqual(applied, effects);
    assert.equal(walked, walk);
    entries.push([name, 2010, bytes]);
  }

  await addSpawnScript('live_fx', visuals.slice(0, 3), false);
  await addSpawnScript('live_fx_full', visuals, false);
  await addSpawnScript('live_fx_walk', visuals, true);

  const area = clone('dense_move_lab:2012');
  const terrain = parseGff(authored.get('dense_move_lab:2012')).root;
  assert.equal(terrain.Tile_List[0].Tile_ID, 246);
  const flatTile = area.fields.Tile_List.value[0];
  Object.assign(area.fields, {
    Tag: S(areaKey), ResRef: R(areaKey), Name: T(title), OnEnter: R(''),
    Comments: S('Authored benchmark based on aggregate live profiling counts.'),
    Width: I(width), Height: I(height), Tile_List: L(Array.from({length: width * height}, () => flatTile)),
  });

  const git = clone('dense_move_lab:2023');
  const spawn = git.fields.WaypointList.value[0];
  Object.assign(spawn.fields, {Tag: S(entry), LocalizedName: T('Benchmark viewpoint'), XPosition: F(40), YPosition: F(23)});

  const actors = Array.from({length: npcCount}, (_, index) => {
    const actor = clone('dense_move_lab:2023').fields['Creature List'].value[0];
    const script = index < 2 ? 'live_fx_walk' : index < 4 ? 'live_fx_full' : 'live_fx';
    Object.assign(actor.fields, {
      Tag: S(`live_actor_${index}`), FirstName: T(`Test NPC ${index + 1}`),
      Description: T('Local visual effect and rig benchmark NPC.'), Appearance_Head: B(1 + index % 8),
      Color_Hair: B(1 + index % 16), Gender: B(index % 2), WalkRate: I(4),
      XPosition: F(31 + index % 4 * 6), YPosition: F(30 + Math.floor(index / 4) * 5),
      ScriptSpawn: R(script), ScriptHeartbeat: R(''),
    });
    return actor;
  });

  // Scatter small props on either side of a clear center aisle. Keeping a fixed
  // seed gives the same visibility workload every time the module starts.
  const slots = [];
  for (let row = 0; row < 38; row++) {
    for (let column = 0; column < 42; column++) {
      const x = 2 + column * 1.84;
      const y = 2 + row * 1.48;
      if (x <= 27 || x >= 53) slots.push([x, y]);
    }
  }
  let seed = 0x16261;
  for (let index = slots.length - 1; index > 0; index--) {
    seed = (Math.imul(1664525, seed) + 1013904223) >>> 0;
    const swap = seed % (index + 1);
    [slots[index], slots[swap]] = [slots[swap], slots[index]];
  }

  const kinds = [
    [243, 2, 'plc_a03', 'Crate'],
    [360, 51, 'plc_h09', 'Bedroll'],
    [125, 55, 'plc_i03', 'Cloth bolt'],
    [80, 69, 'plc_j07', 'Hay bundle'],
    [40, 159, 'plc_u04', 'Blue glow'],
    [8, 57, 'plc_i05', 'Brazier'],
    [8, 15197, 'dag_smk', 'Smoke plume'],
    [26, 629, 'tnp_benc_a01', 'Bench'],
  ];
  const appearanceRows = parse2da(await text('placeables', 2017)).orderedRows;
  const census = [];
  const props = [];
  for (const [count, appearance, modelName, label] of kinds) {
    assert.equal(appearanceRows[appearance]?.ModelName.toLowerCase(), modelName);
    const model = parseModel(await catalog.getResource(modelName, 2002));
    const emitters = model.nodes.filter(node => node.type === 'emitter');
    census.push({model: modelName, count, emitters: emitters.length * count});
    for (let index = 0; index < count; index++) {
      const slot = props.length;
      const [x, y] = slots[slot];
      props.push(gffRecord({
        Tag: S(`live_prop_${slot}`), LocName: T(label), TemplateResRef: R(''), Appearance: D(appearance),
        X: F(x), Y: F(y), Z: F(0), Bearing: F(slot * 0.7 % (2 * Math.PI)),
        Static: B(0), Useable: B(0), HasInventory: B(0), Plot: B(1),
        HP: H(20), CurrentHP: H(20), Hardness: B(5), Faction: D(2), AnimationState: B(0), InventoryList: L([]),
      }, 9));
    }
  }

  Object.assign(git.fields, {
    'Creature List': L(actors), 'Placeable List': L(props), WaypointList: L([spawn]), TriggerList: L([]),
  });
  const propEmitters = census.reduce((sum, kind) => sum + kind.emitters, 0);
  assert.equal(area.fields.Tile_List.value.length, 48);
  assert.equal(props.length, 890);
  assert.equal(propEmitters, 1460);
  const positions = props.map(({fields: {X, Y}}) => `${X.value}/${Y.value}`);
  assert.equal(new Set(positions).size, props.length);
  return {area, git, scripts: entries, census, propEmitters, actors: npcCount, attachedEffectRequests: 52};
}
