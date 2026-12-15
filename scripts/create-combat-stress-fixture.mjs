import assert from 'node:assert/strict';

import { parse2da } from '../src/area.js';
import { parseGff } from '../src/gff.js';
import { gffField as field, typedGff } from '../src/gff_writer.js';
import { decodeResourceText, RESOURCE_TYPE } from '../src/resource_archive.js';

const creatureTemplateType = 2027;

export const combatStressRoom = {
  key: 'sh_combat',
  name: 'Combat Stress Room',
  entry: 'sh_combat_in',
  returnTo: 'sh_hub_in',
  returnLabel: 'Return to Settings Test Hub',
  start: [25, 9, 0],
  facing: [0, 1],
  intro: 'Start Fights runs six independent NPC duels. Stop Fights restores the idle comparison. Enable Auras adds twelve persistent stock effects. The fighters cannot die and leave spectators alone.',
};

const stations = {
  start: 'sh_cb_start',
  stop: 'sh_cb_stop',
  auras: 'sh_cb_auras',
};

const fighters = [
  ['x3_emgolem001', 'Emerald Golem'],
  ['nw_balorboss', 'Balor'],
  ['x3_wereboar001', 'Wereboar'],
  ['nw_beetleboss', 'Stag Beetle'],
  ['nw_ac_bear01', 'Brown Bear'],
  ['nw_ac_boar01', 'Dire Boar'],
  ['nw_ac_wolf01', 'Wolf'],
  ['nw_ac_badger01', 'Badger'],
  ['nw_ettercap', 'Ettercap'],
  ['nw_bugbeara', 'Bugbear'],
  ['nw_ac_spid01', 'Giant Spider'],
  ['nw_gobchiefa', 'Goblin Chief'],
];

const auras = [
  'VFX_DUR_AURA_COLD', 'VFX_DUR_AURA_FIRE', 'VFX_DUR_AURA_POISON',
  'VFX_DUR_AURA_DISEASE', 'VFX_DUR_AURA_ODD', 'VFX_DUR_AURA_SILENCE',
  'VFX_DUR_AURA_PULSE_RED_WHITE', 'VFX_DUR_AURA_PULSE_BLUE_WHITE',
  'VFX_DUR_AURA_PULSE_GREEN_WHITE', 'VFX_DUR_AURA_PULSE_YELLOW_WHITE',
  'VFX_DUR_AURA_PULSE_MAGENTA_WHITE', 'VFX_DUR_AURA_PULSE_CYAN_WHITE',
];

const inheritedFields = [
  'Appearance_Type', 'Race', 'Subrace', 'Gender', 'Phenotype', 'PortraitId',
  'Color_Hair', 'Color_Skin', 'Color_Tattoo1', 'Color_Tattoo2', 'BodyBag',
  'Str', 'Dex', 'Con', 'Int', 'Wis', 'Cha', 'ClassList', 'SkillList', 'FeatList',
  'NaturalAC', 'Equip_ItemList', 'ItemList',
];

const auraMarker = 'sh_cb_vfx';
const foeMarker = 'sh_cb_foe';
const attackScript = 'sh_cb_attack';
const hitPoints = 180;
// The module's implicit faction table gives both sides the same spectator
// reputation. Native personal reputation ignores targets in the same faction.
const sideFactions = [2, 3];
const zero = {float: 0};
const self = {self: true};
const call = (name, ...args) => ({call: name, args});
const object = tag => call('GetObjectByTag', tag, 0);
const origin = call('Vector', zero, zero, zero);

function integer(header, name) {
  const match = header.match(new RegExp(`\\b${name}\\s*=\\s*(0x[0-9a-fA-F]+|[0-9]+)\\s*;`));
  assert(match, 'Installed NWScript constant absent: ' + name);
  return Number(match[1]);
}

function position(index) {
  const pair = Math.floor(index / 2);
  const side = index % 2 === 0 ? -1 : 1;
  return [14 + pair % 3 * 11 + side * 1.6, 20 + Math.floor(pair / 3) * 10, 0];
}

export async function populateCombatStressRoom({layout, place, creature, onUse, onCreature, catalog, nwscript}) {
  assert.equal(fighters.length, 12);
  assert.equal(auras.length, fighters.length);

  const header = decodeResourceText(nwscript);
  const permanent = integer(header, 'DURATION_TYPE_PERMANENT');
  const highAi = integer(header, 'AI_LEVEL_VERY_HIGH');
  const appearances = parse2da(decodeResourceText(await catalog.getResource('appearance', RESOURCE_TYPE.TWO_DA))).orderedRows;
  const visualRows = parse2da(decodeResourceText(await catalog.getResource('visualeffects', RESOURCE_TYPE.TWO_DA))).orderedRows;
  const modelRoots = new Set();
  const combatants = [];
  const rows = layout.git.fields['Creature List'].value;

  for (const [index, [resref, name]] of fighters.entries()) {
    const bytes = await catalog.getResource(resref, creatureTemplateType);
    assert(bytes, 'Installed creature template absent: ' + resref);
    const template = typedGff(parseGff(bytes).root).fields;
    const appearance = template.Appearance_Type.value;
    const root = appearances[appearance]?.RACE?.toLowerCase();
    assert(root && root !== '****' && catalog.hasResource(root, RESOURCE_TYPE.MDL), 'Missing installed creature model: ' + resref);
    assert(!modelRoots.has(root), 'Repeated combat rig model: ' + root);
    modelRoots.add(root);

    const tag = 'sh_cb_n' + String(index + 1).padStart(2, '0');
    const [x, y, z] = position(index);
    creature(layout, tag, name, x, y);
    const fields = rows.at(-1).fields;
    for (const key of inheritedFields) {
      if (Object.hasOwn(template, key)) fields[key] = template[key];
      else delete fields[key];
    }
    for (const key of Object.keys(fields)) {
      if (key.startsWith('Script')) fields[key] = field(11, '');
    }
    const faction = sideFactions[index % sideFactions.length];
    Object.assign(fields, {
      Description: field(12, 'Immortal practice combatant. Engages only the assigned arena opponent.'),
      FactionID: field(2, faction),
      Plot: field(0, 0),
      IsImmortal: field(0, 1),
      HitPoints: field(3, hitPoints),
      CurrentHitPoints: field(3, hitPoints),
      MaxHitPoints: field(3, hitPoints),
      XOrientation: field(8, index % 2 === 0 ? 1 : -1),
      YOrientation: field(8, 0),
    });

    const visual = integer(header, auras[index]);
    assert(visualRows[visual], 'Missing installed aura row: ' + auras[index]);
    const equippedSlots = fields.Equip_ItemList?.value.map(item => item.type) ?? [];
    combatants.push({tag, name, resref, appearance, model: root, position: [x, y, z], equippedSlots, visual, faction});
  }

  const pairs = Array.from({length: 6}, (_, index) => combatants.slice(index * 2, index * 2 + 2));
  const foe = () => call('GetLocalObject', self, foeMarker);
  onCreature(attackScript, code => {
    code.ifThen(call('GetIsObjectValid', foe()), () => {
      code.statement(call('SetCommandable', 1, self));
      code.statement(call('SetAILevel', self, highAi));
      code.statement(call('ActionAttack', foe(), 0));
    });
  });
  onUse(stations.start, code => {
    for (const [first, second] of pairs) {
      for (const [fighter, opponent] of [[first, second], [second, first]]) {
        const actor = object(fighter.tag);
        code.statement(call('SetImmortal', actor, 1));
        code.statement(call('ClearAllActions', 1, actor));
        code.statement(call('SetLocalObject', actor, foeMarker, object(opponent.tag)));
        code.statement(call('SetIsTemporaryEnemy', object(opponent.tag), actor, 0, {float: 180}));
      }
      code.statement(call('ExecuteScript', attackScript, object(first.tag)));
      code.statement(call('ExecuteScript', attackScript, object(second.tag)));
    }
    code.statement(call('SendMessageToPC', call('GetLastUsedBy'), 'Combat Stress Room: fights started.'));
  });
  onUse(stations.stop, code => {
    for (const [first, second] of pairs) {
      for (const [fighter, opponent] of [[first, second], [second, first]]) {
        const actor = object(fighter.tag);
        code.statement(call('DeleteLocalObject', actor, foeMarker));
        code.statement(call('ClearAllActions', 1, actor));
        code.statement(call('ClearPersonalReputation', object(opponent.tag), actor));
      }
    }
    code.statement(call('SendMessageToPC', call('GetLastUsedBy'), 'Combat Stress Room: fights stopped.'));
  });
  onUse(stations.auras, code => {
    for (const {tag, visual} of combatants) {
      const actor = object(tag);
      code.ifThen(call('GetLocalInt', actor, auraMarker), () => {}, () => {
        code.statement(call('ApplyEffectToObject', permanent,
          call('EffectVisualEffect', visual, 0, {float: 1}, origin, origin), actor, zero));
        code.statement(call('SetLocalInt', actor, auraMarker, 1));
      });
    }
    code.statement(call('SendMessageToPC', call('GetLastUsedBy'), 'Combat Stress Room: auras enabled.'));
  });

  place(layout, 'push', stations.start, 'Start Fights', 20, 13, {use: stations.start});
  place(layout, 'push', stations.stop, 'Stop Fights', 25, 13, {use: stations.stop});
  place(layout, 'push', stations.auras, 'Enable Auras', 30, 13, {use: stations.auras});

  return {
    combatants,
    pairs: pairs.map(pair => pair.map(actor => actor.tag)),
    stations,
    auraMarker,
    permanent,
    hitPoints,
    sideFactions,
    attackScript,
    expected: {
      immortality: combatants.map(actor => [actor.tag, 1]),
      directedDuels: pairs.flatMap(([a,b]) => [[a.tag,b.tag],[b.tag,a.tag]]),
      attackAction: integer(header, 'ACTION_ATTACKOBJECT'),
      auras: combatants.map(actor => [actor.tag,actor.visual]),
    },
  };
}
