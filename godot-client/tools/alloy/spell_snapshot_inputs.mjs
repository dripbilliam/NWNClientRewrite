// Test-only local module sessions. Keep all BIC and rule data inside .cache.
// These are server class lists and physical slots, before any UI grouping.
import assert from 'node:assert/strict';
import fs from 'node:fs/promises';
import path from 'node:path';
import {fileURLToPath} from 'node:url';
import {openLocalModule} from '../../../scripts/local-module.mjs';
import {ModuleSession} from '../../../src/module_session.js';
import {NetworkWorld} from '../../../src/network_world.js';
import {getItemPartColor} from '../../../src/item_part_colors.js';
import {EXTERNAL_OBJECT, OBJECT_INVALID} from '../../../src/game_object_array.js';
import {canUseItem} from '../../../src/item_use.js';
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

// Feed each callback directly to the normal local server queue. The menu click
// and the saved loadout each began from the same single-slot withdrawal.
async function verifyPreparation(session) {
  const actor = session.player;
  const pool = spellClassInfo(actor,0);
  const initial = structuredClone(pool.memorized);
  const selected = initial[0][1];
  const send = async request => {
    const done = session.queuePlayerSpellPreparation(request);
    await session.drainPlayerInputs();
    await done;
  };
  const prefix = 'CX spell prepare requests=';
  for (const log of ['session.txt','storm-model.txt']) {
    const lines = (await fs.readFile(path.join(path.dirname(output),log),'utf8')).split(/\r?\n/)
      .filter(line => line.startsWith(prefix));
    assert.equal(lines.length,2);
    for (const line of lines) {
      const events = JSON.parse(line.slice(prefix.length));
      assert.equal(events.length,3);
      const [clear,click,load] = events;
      assert.equal(clear.clear,true);
      assert.equal(click.clear,false);
      assert.deepEqual(click,load);
      for (const prepare of [click,load]) {
        await send(clear);
        const expected = structuredClone(initial);
        expected[0][1] = null;
        assert.deepEqual(pool.memorized,expected);
        await send({...prepare,areaId:actor.areaId + 1});
        assert.deepEqual(pool.memorized,expected);
        await send(prepare);
        expected[0][1] = {...selected,ready:0};
        assert.deepEqual(pool.memorized,expected);
        assert.equal(session.spellBook.uses(actor,selected.id,0),1);
      }
    }
  }
  console.log('CX spell preparation server visits=4 clear=8 prepare=8 pending-rest=8 stale-area=8 other-slots=unchanged');
}

// These inputs come from an installed store and the same actor's real bag
// and equipment. Exercise the normal network owner without sending a purchase.
// The original owner's actual repository and all nonempty equipment slots.
// These are independent of the merchant and the later test unequip.
async function inventoryRecords(session) {
  const actor = session.player;
  const external = id => (id | EXTERNAL_OBJECT) >>> 0;
  const player = external(actor.id);
  const world = new NetworkWorld();
  world.cxInventory = true;
  world.localObjectId = player;
  world.areaId = external(actor.areaId);
  world.registry.addObjectAtPos(player,{id:player,objectType:5,areaId:world.areaId,replicated:{}});
  const records = [];
  const inputs = [];
  const add = async (id,channel) => {
    const o = session.registry.get(id);
    const base = session.items.baseInfo(o);
    assert.equal(o.possessorId,actor.id);
    const item = {baseItem:o.baseItem,field454:o.stackSize,identified:o.identified,
      canUse:await canUseItem(actor,o,0,session.itemUseProviders()),
      properties:o.activeProperties.map(p => ({type:p.type}))};
    records.push({action:'inventory',operation:'A',id:external(id),channel,item,
      ...(channel === 'I' ? {slot:actor.nativeEquipment.slot(o)} : {x:o.repositoryX,y:o.repositoryY})});
    inputs.push({id:external(id),width:base.width,height:base.height,mask:base.equipableSlots>>>0,
      stacking:base.stacking,container:base.container !== 0});
  };
  for (const id of actor.nativeRepository.ids()) await add(id,'R');
  for (const id of actor.nativeEquipment.ids) if (id !== OBJECT_INVALID) await add(id,'I');
  world.apply({kind:'object-updates',complete:true,records});
  for (const row of inputs) {
    const obj = world.registry.get(row.id), where = obj.inventoryLocation;
    assert.equal(where.ownerId,player);
    assert.ok(obj.inventoryAdmission > 0);
    Object.assign(row,{owner:where.ownerId,channel:where.channel,x:where.x,y:where.y,
      item:obj.item});
  }
  const slots = world.registry.get(player).clientEquipmentSlots;
  return {player,items:inputs,gold:actor.nativeGold898,weight:actor.nativeTotalWeight978,
    boxes:world.inventories.get('I').entries.flatMap(({slot,id}) => [slot,id|0]),
    worn:Array.from({length:18},(_,i) => slots[1<<i] ?? OBJECT_INVALID)};
}

async function menuTrade(session) {
  const actor = session.player;
  const merchant = Array.from(session.areas.values()).flatMap(area => area.objects)
    .map(id => session.registry.get(id)).find(o => o?.nativeStoreRepositories && o.authored.StoreList?.some(r => r.ItemList?.length));
  const shop = session.register('store', 'runtime:utm:'+session.registry.nextObjectId[0],
    {tag:'', authored:{}, deferTagLookup:true});
  assert.equal(await session.worldTemplates.load('store', shop, merchant.authored.ResRef, 'InstalledUTM_'+shop.id),1);
  const goods = shop.nativeStoreRepositories.flatMap(repo => [...repo.ids()]);
  const first = ids => [...ids].map(id => session.registry.get(id)).find(o => o?.objectType === 6 && !session.items.baseInfo(o).container);
  const stock = first(goods), bag = first(actor.nativeRepository.ids()), worn = first(actor.nativeEquipment.ids);
  assert.equal(stock.possessorId,shop.id);
  assert.equal(bag.possessorId,actor.id);
  const external = id => (id | EXTERNAL_OBJECT) >>> 0;
  const player = external(actor.id);
  const world = new NetworkWorld();
  world.cxInventory = true;
  world.localObjectId = player;
  world.areaId = external(actor.areaId);
  world.registry.addObjectAtPos(player,{id:player,objectType:5,areaId:world.areaId,replicated:{}});
  const panel = shop.nativeStoreRepositories.findIndex(repo => [...repo.ids()].includes(stock.id));
  const open = () => world.apply({kind:'store-open',panel,sellRate:shop.nativeStoreFields[0x384],
    buyRate:shop.nativeStoreFields[0x380],gold:shop.nativeStoreFields[0x38c]});
  const add = (channel,item) => ({action:'inventory',channel,operation:'A',id:external(item.id),
    ...(channel === 'I' ? {slot:actor.nativeEquipment.slot(item)} : {x:0,y:0}),
    item:{baseItem:item.baseItem,field454:item.authored.StackSize ?? 1}});
  const receive = (...records) => world.apply({kind:'object-updates',complete:true,records});
  open();
  receive(add('M',stock),add('R',bag),add('I',worn));
  const read = o => {
    const entry = world.registry.get(external(o.id));
    assert.ok(entry.inventoryAdmission > 0);
    const slots = world.registry.get(player).clientEquipmentSlots;
    const head = world.registry.get(slots[1]);
    return {id:entry.id,baseItem:entry.item.baseItem,channel:entry.inventoryLocation.channel,
      parts:session.items.baseInfo(o).modelType === 3 ? o.armorParts : o.modelParts,
      partColors:session.items.baseInfo(o).modelType === 3 ? o.armorParts.map((_,part) =>
        Array.from({length:6},(_,channel) => getItemPartColor(o,channel,part))) : undefined,
      colors:o.colors,name:o.authored.LocalizedName,
      boxes:(world.inventories.get('I')?.entries ?? []).flatMap(({slot,id}) => [slot,id|0]),
      worn:{...slots},headSlot:head?.inventoryEquipmentSlot,
      slots:session.items.baseInfo(o).equipableSlots,store:world.store.open,owned:entry.inventoryLocation.ownerId === player};
  };
  const items = [read(stock),read(bag),read(worn)];
  const slots = world.registry.get(player).clientEquipmentSlots;
  assert.equal(slots[actor.nativeEquipment.slot(worn)],external(worn.id));
  const before = world.merchantAdmission(external(stock.id));
  assert.ok(before > 0);
  world.apply({kind:'store-close'});
  assert.ok(!world.store.open && world.merchantAdmission(external(stock.id)) === null);
  const closed = read(bag);
  open();
  receive(add('M',stock));
  assert.notEqual(world.merchantAdmission(external(stock.id)),before);
  items.push({...read(stock),pending:true},{...read(bag),pending:true},closed,read(stock));
  // An unequip acknowledgement for a hidden helmet clears its item slot
  // even when no new creature appearance arrives. Ask CX about both states.
  const helm = goods.map(id => session.registry.get(id)).find(o => session.items.baseInfo(o).equipableSlots === 1);
  const helmet = external(helm.id);
  receive({...add('I',helm),slot:1});
  items.push(read(helm));
  assert.ok(items.at(-1).boxes.includes(helmet|0));
  world.apply({kind:'inventory-result',operation:'unequip',success:true,itemId:helmet});
  assert.equal(world.registry.get(helmet).inventoryEquipmentSlot,-1);
  receive({...add('R',helm),x:3});
  assert.equal(world.registry.get(player).clientEquipmentSlots[1],helmet);
  items.push(read(helm));
  assert.ok(!items.at(-1).boxes.includes(helmet|0));
  world.apply({kind:'store-close'});
  await session.lifecycle.destroy(shop);
  assert.ok(goods.every(id => !session.registry.get(id)));
  return {items,inventory:await inventoryRecords(session)};
}

async function snapshot(bic) {
  const resolver = await openLocalModule(install,path.join(install,'data/nwm/Chapter1.nwm'));
  const session = await new ModuleSession(resolver,{
    runStartupScripts:false,runNativeAI:false,serverPvpSetting:0,talkFiles:[talk]
  }).initialize([],{character:await fs.readFile(path.join(install,'data/lcv',bic))});
  await session.enterArea('map_m1q3p001',[5,0,-5]);
  const actor = session.player, source = creatureRoot(actor), rules = session.characterRules;
  assert.equal(session.registry.get(actor.id),actor);
  if (process.argv[4] === '--verify-preparation') return verifyPreparation(session);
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
  if (bic === 'cleric.bic') {
    // Use the actor's restored buttons, which hold this session's object IDs.
    const buttons = actor.nativeQuickbar4e0;
    out.gender = source.Gender;
    assert.ok(Number.isInteger(out.gender));
    const items = new Map();
    out.itemButtons = [4,5,6].map(index => {
      const {type,itemId,secondaryItemId,intParam} = buttons[index];
      assert.equal(type,1);
      for (const id of [itemId,secondaryItemId]) {
        if (!id) continue;
        const item = session.registry.get(id);
        assert.equal(item?.objectType,6);
        items.set(id,{id,baseItem:item.baseItem,parts:item.modelParts,colors:item.colors,
          properties:item.activeProperties.map(({type,subtype}) => ({type,subtype})),
          types:item.activeProperties.map(p => p.type),
          subTypes:item.activeProperties.map(p => p.subtype)});
      }
      return {index,itemId,secondaryItemId,intParam};
    });
    assert.equal(items.size,4);
    out.items = [...items.values()];
    out.trade = await menuTrade(session);
  }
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

if (process.argv[4] === '--verify-preparation') {
  await snapshot('wizard.bic');
} else {
  const players = [];
  for (const bic of ['wizard.bic','cleric.bic','sorcerer.bic','palemaster.bic']) players.push(await snapshot(bic));
  await fs.writeFile(output,JSON.stringify(players)+'\n');
}