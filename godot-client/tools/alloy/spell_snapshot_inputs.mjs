// Test-only local module sessions. Keep all BIC and rule data inside .cache.
// These are server class lists and physical slots, before any UI grouping.
import assert from 'node:assert/strict';
import fs from 'node:fs/promises';
import path from 'node:path';
import {fileURLToPath} from 'node:url';
import {openLocalModule} from '../../../scripts/local-module.mjs';
import {ModuleSession} from '../../../src/module_session.js';
import {creatureRoot} from '../../../src/creature_rules.js';
import {bonusFeats} from '../../../src/bonus_feat_effect.js';
import {intEntry} from '../../../src/combat_stats.js';
import {spellClassInfo, spellLevelByClass, spellMinAbilityMet, spellGainWithBonus,
  memorizedSlotDetails, metamagicLevelCost} from '../../../src/spell_book.js';

const root = fileURLToPath(new URL('../../../',import.meta.url));
const install = path.resolve(process.argv[2]);
const output = path.resolve(process.argv[3]);
const relative = path.relative(path.join(root,'.cache'),output);
assert.ok(!path.isAbsolute(relative) && !relative.startsWith('..') && relative.endsWith('.json'));
const levels = fn => Array.from({length:10},(_,lv) => fn(lv));
const talk = new File([await fs.readFile(path.join(install,'lang/en/data/dialog.tlk'))], 'dialog.tlk');
const bytes = values => Buffer.from(values).toString('base64');

async function snapshot(bic) {
  const resolver = await openLocalModule(install,path.join(install,'data/nwm/Chapter1.nwm'));
  const session = await new ModuleSession(resolver,{
    runStartupScripts:false,runNativeAI:false,serverPvpSetting:0,talkFiles:[talk]
  }).initialize([],{character:await fs.readFile(path.join(install,'data/lcv',bic))});
  await session.enterArea('map_m1q3p001',[5,0,-5]);
  const actor = session.player, source = creatureRoot(actor), rules = session.characterRules;
  assert.equal(session.registry.get(actor.id),actor);
  const providers = session.spellBook.providers(actor);
  const classes = [];
  for (const [index,cls] of source.ClassList.entries()) {
    const pool = spellClassInfo(actor,index), classId = cls.Class;
    const field = key => intEntry(rules.classes,classId,key).value;
    const isSpellCaster = field('SpellCaster');
    const name = await session.talkTable.getString(field('Name'));
    assert.ok(name.length);
    classes.push({
      classId,level:cls.ClassLevel,name,school:cls.School ?? 255,
      domain1:cls.Domain1 ?? 255,domain2:cls.Domain2 ?? 255,
      isSpellCaster, memorizesSpells:field('MemorizesSpells'),
      spellbookRestricted:field('SpellbookRestricted'),pickDomains:field('PickDomains'),
      spellsPerDayLeft:bytes(pool.perDay),
      minAbilityMet:levels(lv => !!spellMinAbilityMet(actor,index,lv,rules,providers)),
      gainWithBonus:bytes(levels(lv => spellGainWithBonus(actor,index,lv,rules,providers))),
      spellLevels:bytes(rules.spells.orderedRows.map((_,sid) => spellLevelByClass(rules,sid,classId))),
      known:pool.known,
      memorized:pool.memorized.map((slots,lv) => slots.map((_,slot) => {
        const row = memorizedSlotDetails(pool,lv,slot);
        return row && {spellId:row.id,metaType:row.metamagic,isDomain:row.domain,readied:row.ready};
      }))
    });
  }
  const domains = {};
  for (let i=0;i<rules.domains.orderedRows.length;i++) domains[i] = levels(lv => {
    const entry = intEntry(rules.domains,i,'Level_'+lv);
    return entry.found ? entry.value>>>0 : 0xffffffff;
  });
  const [x,y,z] = actor.position;
  const facts = {playerOid:actor.id,characterKey:bic,playerPos:{x,y:-z,z:y},
    feats:source.FeatList.map(f => f.Feat),bonusFeats:bonusFeats(actor),
    metaCosts:bytes([0,1,2,4,8,16,32].map(bit=>metamagicLevelCost(rules,bit))),
    numClasses:rules.classes.orderedRows.length,classes,domains};
  const door = session.currentArea.objects.map(id => session.registry.get(id)).find(o => o?.objectType === 10);
  assert.ok(door && door.areaId === actor.areaId);
  const [dx,dy,dz] = door.position;
  const out = {facts,name:actor.name,doorId:door.id,
    door:{type:door.objectType,overrideName:door.name,position:{x:dx,y:-dz,z:dy}}};
  if (bic === 'wizard.bic') {
    // Withdraw only one of the installed wizard's two Light slots.
    const light = 100, lv = 0, slot = 1;
    assert.equal(classes[0].memorized[lv][slot].spellId,light);
    out.before = session.spellBook.uses(actor,light,0);
    session.spellBook.clear(actor,0,lv,slot);
    out.after = session.spellBook.uses(actor,light,0);
    assert.equal(memorizedSlotDetails(spellClassInfo(actor,0),lv,slot),null);
    assert.deepEqual([out.before,out.after],[2,1]);
    out.withdrawn = {lv,slot,spell:light};
  }
  console.log('Installed CX player',bic,classes.map(c => [c.name,c.memorized.flat().length,c.known.flat().length]));
  return out;
}

const players = [];
for (const bic of ['wizard.bic','cleric.bic','sorcerer.bic','palemaster.bic']) players.push(await snapshot(bic));
await fs.writeFile(output,JSON.stringify(players)+'\n');