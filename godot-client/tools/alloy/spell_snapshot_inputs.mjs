// Test-only local module sessions. Keep all BIC and rule data inside .cache.
// These are server class lists and physical slots, before any UI grouping.
import assert from 'node:assert/strict';
import fs from 'node:fs/promises';
import path from 'node:path';
import {fileURLToPath} from 'node:url';
import {openLocalModule} from '../../../scripts/local-module.mjs';
import {RawCombatEvents} from '../raw-combat-events.cjs';
import {EntityDisclosureLifetimes} from '../../../src/network_entity_lifetimes.js';
import {feedbackInputs,castFeedbackInputs,feedbackQueue} from './mouse_feedback_inputs.mjs';
import {ModuleSession} from '../../../src/module_session.js';
import {parseGff} from '../../../src/gff.js';
import {NetworkWorld} from '../../../src/network_world.js';
import {NativeMessageReader, NativeMessageWriter} from '../../../src/native_message.js';
import {readNetworkParty} from '../../../src/network_party.js';
import {readPlayerState} from '../../../src/network_player_state.js';
import {applyPlayerState} from '../../../src/network_player_state_store.js';
import {cancelActionRequest} from '../../../src/network_player_requests.js';
import {computeAIState} from '../../../src/object_actions.js';
import {actionQueueRecords, updateActionQueueDisplay} from '../../../src/action_queue_display.js';
import {getItemPartColor} from '../../../src/item_part_colors.js';
import {EXTERNAL_OBJECT, GAME_OBJECT_TYPE, OBJECT_INVALID} from '../../../src/game_object_array.js';
import {canUseItem} from '../../../src/item_use.js';
import {creatureRoot} from '../../../src/creature_rules.js';
import {bonusFeats} from '../../../src/bonus_feat_effect.js';
import {intEntry, rulesetInt} from '../../../src/combat_stats.js';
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

// Use the actual extension and player-window receipts with the installed
// NetworkWorld. Only the transport is isolated. No socket or account is used.
async function verifyUnequip(world,position) {
  const {EventEmitter} = await import('node:events');
  const {NetworkGameSession} = await import('../../../electron/network_game_session.mjs');
  const {unequipItemRequest} = await import('../../../src/network_player_requests.js');
  const lines = (await fs.readFile(path.join(path.dirname(output),'menu-pins.txt'),'utf8')).split(/\r?\n/);
  const values = prefix => lines.filter(line => line.startsWith(prefix)).map(line => JSON.parse(line.slice(prefix.length)));
  const expected = values('CX inventory unequip request=');
  const commands = values('CX inventory command=');
  assert.equal(expected.length,6);
  assert.equal(expected.filter(row => row.x > 0 && row.y > 0).length >= 3,true);
  assert.equal(commands.length,expected.length);
  const packets = [];
  const peer = new EventEmitter();
  peer.sendGameMessage = async bytes => packets.push([...bytes]);
  peer.disconnect = async () => {};
  const client = new NetworkGameSession({peer,identity:{dispose(){}},build:{dispose(){}},resources:{}});
  const scope = {areaId:world.areaId,areaGeneration:1};
  Object.assign(client,{world,phase:'playing',areaReadySent:true,areaGeneration:scope.areaGeneration});
  try {
    for (const [i,command] of commands.entries()) {
      const {itemId,destinationId,x,y,sourceCell} = command;
      assert.equal(command.kind,'item-action');
      assert.equal(command.operation,'unequip');
      assert.equal(command.requestId,i+8+7*Math.floor(i/2));
      assert.deepEqual({itemId,destinationId,x,y},expected[i]);
      const item = world.registry.get(itemId);
      assert.equal(destinationId,world.localObjectId);
      assert.equal(sourceCell.channel,'I');
      assert.equal(sourceCell.ownerId,world.localObjectId);
      assert.equal(sourceCell.slot,item.inventoryLocation.slot);
      assert.equal(sourceCell.inventoryAdmission,item.inventoryAdmission);
      const send = cell => client.itemAction({...command,...scope,sourceCell:cell});
      for (const key of ['ownerId','slot','inventoryAdmission'])
        await assert.rejects(send({...sourceCell,[key]:sourceCell[key]+1}),/Inventory selection changed/);
      assert.equal(packets.length,i);
      assert.deepEqual(await send(sourceCell),{sent:true});
      assert.deepEqual(packets[i],[...unequipItemRequest(expected[i])]);
      assert.equal(packets.length,i+1);
      assert.equal(item.equipmentOwnerId,world.localObjectId);
    }
    const {NativeCommandPump} = await import('../native-command-pump.mjs');
    const {inventoryWindowRequest,dropItemRequest} = await import('../../../src/network_player_requests.js');
    const ownerId = world.localObjectId;
    const actorLifetime = world.entityDisclosures.token(world.registry.get(ownerId));
    const drops = values('CX inventory world request=');
    assert.equal(drops.length,3);
    for (const [i,command] of drops.entries()) {
      const {itemId,sourceCell,worldDrop} = command;
      assert.equal(command.requestId,7+9*i);
      assert.equal(command.operation,'drop');
      assert.equal(command.kind,'item-action');
      assert.deepEqual(command.position,position);
      assert.deepEqual(worldDrop,{actorId:ownerId,actorLifetime});
      assert.equal(sourceCell.channel,'R');
      const at = packets.length;
      const send = changes => client.itemAction({...scope,...command,...changes});
      await assert.rejects(send({worldDrop:{...worldDrop,actorLifetime:actorLifetime+1}}),/world target changed/);
      await assert.rejects(send({sourceCell:{...sourceCell,inventoryAdmission:sourceCell.inventoryAdmission+1}}),/selection changed/);
      assert.equal(packets.length,at);
      await send({});
      assert.deepEqual(packets.slice(at),[[...dropItemRequest({itemId,position})]]);
      assert.equal(world.registry.get(itemId).inventoryLocation.channel,'R');
    }
    console.log('CX world drop packets=3 stale=6 item=authoritative');
    const offers = values('CX inventory offer request=');
    assert.equal(offers.length,process.env.NWNANALOG_BARTER_RECEIPT ? 6 : 0);
    if (offers.length) {
      const {barterRequest} = await import('../../../src/network_barter.js');
      for (const [i,command] of offers.entries()) {
        const {itemId,sourceCell} = command;
        assert.equal(command.kind,'native-barter');
        assert.equal(command.operation,'add');
        assert.equal(command.actorId,ownerId);
        assert.equal(command.targetId,world.barter.partnerId);
        assert.equal(command.serial,world.barter.serial);
        const [x,y] = i%2 ? [255,255] : [2,7];
        assert.deepEqual([command.x,command.y],[x,y]);
        const at = packets.length;
        const send = cell => client.barterInput({...command,...scope,sourceCell:cell});
        await assert.rejects(send({...sourceCell,inventoryAdmission:sourceCell.inventoryAdmission+1}),/selection changed/);
        await send(sourceCell);
        assert.deepEqual(packets.slice(at),[[...barterRequest({operation:'add',targetId:world.barter.partnerId,itemId,x,y})]]);
        assert.equal(world.registry.get(itemId).inventoryLocation.channel,'R');
      }
      console.log('CX trade offer packets=6 placed=3 auto=3 stale=6 membership=unchanged');
    }
    const warmup = values('CX inventory warmup status=');
    assert.equal(warmup.length,6);
    const start = packets.length;
    for (const [i,status] of warmup.entries()) {
      const open = i%2===0;
      const requestId = 1+Math.floor(i/2)*9+i%2;
      assert.deepEqual(status,open
        ? {kind:'inventory-open',ownerId,actorLifetime,requestId,windowOnly:true}
        : {kind:'inventory-close',ownerId,actorLifetime,requestId});
      await assert.rejects(client.inventoryWindow({...scope,...status,open,actorLifetime:actorLifetime+1}),/retired/);
      assert.equal(packets.length,start+i);
      await client.inventoryWindow({...scope,...status,open});
      assert.equal(client.primaryInventoryOpen,open);
      assert.deepEqual(packets.slice(start+i),[[...inventoryWindowRequest({ownerId,open})]]);
    }
    const {containerRequest} = await import('../../../src/network_container.js');
    const turns = values('CX inventory container request=');
    const targetId = world.containers.get('C');
    const containerReceipt = world.inventories.get('C').receipt;
    assert.equal(turns.length,9);
    const before = packets.length;
    for (const [i,command] of turns.entries()) {
      const operation = ['next','previous','close'][i%3];
      assert.deepEqual(command,{kind:'inventory-container',operation,targetId,containerReceipt,
        requestId:3+Math.floor(i/3)*9+i%3});
      const send = () => client.containerInput({...scope,actorId:ownerId,...command});
      if (i < 3) {
        await send();
        assert.deepEqual(packets.slice(before+i),[[...containerRequest({operation})]]);
        if (operation === 'close') world.apply({kind:'container-status',primary:1,targetId});
      } else {
        await assert.rejects(send(),/Loot container changed/);
      }
    }
    assert.equal(packets.length,before+3);
    console.log('CX container packets=3 stale=6');
    const statuses = values('CX inventory possession status=');
    assert.equal(statuses.length,3);
    const request = {kind:'native-possess',actorId:ownerId,actorLifetime};
    const errors = [];
    const pump = new NativeCommandPump(message => message.kind === 'inventory-close'
      ? client.inventoryWindow({...scope,...message,open:false})
      : client.possessFamiliar({...scope,...message}),error => errors.push(error));
    for (const [i,status] of statuses.entries()) {
      assert.deepEqual(status,{kind:'inventory-close',ownerId,actorLifetime,requestId:6+i*9});
      await client.inventoryWindow({...scope,ownerId,open:true});
      const at = packets.length;
      await Promise.all([pump.push(status),pump.push(request)]);
      assert.deepEqual(errors,[]);
      assert.equal(client.primaryInventoryOpen,false);
      assert.deepEqual(packets.slice(at),[[...inventoryWindowRequest({ownerId,open:false})],[112,6,19]]);
      // Already closed, CX issued no second status.
      await pump.push(request);
      assert.deepEqual(packets.slice(at+2),[[112,6,19]]);
    }
    pump.close();
    const end = packets.length;
    await assert.rejects(client.possessFamiliar({...scope,...request,actorId:ownerId-1}),/retired/);
    await assert.rejects(client.possessFamiliar({...scope,...request,actorLifetime:actorLifetime+1}),/retired/);
    await assert.rejects(client.inventoryWindow({...scope,ownerId,open:false,actorLifetime:actorLifetime+1}),/retired/);
    const previous = world.quickbar[0];
    try {
      world.quickbar[0] = {type:38};
      await assert.rejects(client.activateQuickbar({...scope,index:0}),/changed to possession/);
    } finally { world.quickbar[0] = previous; }
    assert.equal(packets.length,end);
    console.log('CX possession close-first=3 closed=3 stale=blocked changed-slot=blocked');
    // The same proxy and numeric ID can appear again before the write completes.
    const writing = client.inventoryWindow({...scope,...warmup[0],open:true});
    world.entityDisclosures.observeAccepted([{action:'delete',id:ownerId}],world.registry);
    assert.notEqual(world.entityDisclosures.token(world.registry.get(ownerId)),actorLifetime);
    await assert.rejects(writing,/controlled actor changed/);
    assert.equal(client.primaryInventoryOpen,false);
    assert.deepEqual(packets.slice(end),[[...inventoryWindowRequest({ownerId,open:true})]]);
    console.log('CX warmup status=6 pages=0 stale=6 reused-owner=blocked');
  } finally { await client.disconnect(); }
  console.log('CX unequip packets=6 selection-rejections=18 equipment=authoritative');
}

// The original player's bag and equipment, independent of the merchant.
function inventoryAppearance(o,base) {
  return {
    parts:base.modelType === 3 ? o.armorParts : o.modelParts,
    partColors:base.modelType === 3 ? o.armorParts.map((_,part) =>
      Array.from({length:6},(_,channel) => getItemPartColor(o,channel,part))) : undefined,
    colors:o.colors,name:o.authored.LocalizedName,
  };
}

async function inventoryRecords(session) {
  const actor = session.player;
  const external = id => (id | EXTERNAL_OBJECT) >>> 0;
  const player = external(actor.id);
  const world = new NetworkWorld();
  world.cxInventory = true;
  world.localObjectId = player;
  world.areaId = external(actor.areaId);
  world.registry.addObjectAtPos(player,{id:player,objectType:5,areaId:world.areaId,replicated:{}});
  if (process.argv[4] === '--verify-chat') {
    const {verifyChat} = await import('./chat_packet_check.mjs');
    return verifyChat(world, output);
  }
  const records = [];
  const inputs = [];
  const inventoryItem = async (o,base) => ({baseItem:o.baseItem,field454:o.stackSize,identified:o.identified,
      ...inventoryAppearance(o,base),
      canUse:await canUseItem(actor,o,0,session.itemUseProviders()),
      properties:o.activeProperties.map(({type,subtype}) => ({type,subtype}))});
  const add = async (id,channel,owner=actor) => {
    const o = session.registry.get(id);
    const base = session.items.baseInfo(o);
    assert.equal(o.possessorId,owner.id);
    const item = await inventoryItem(o,base);
    records.push({action:'inventory',operation:'A',id:external(id),channel,item,
      ...(channel === 'I' || channel === 'i' ? {slot:owner.nativeEquipment.slot(o)} : {x:o.repositoryX,y:o.repositoryY})});
    inputs.push({id:external(id),width:base.width,height:base.height,mask:base.equipableSlots>>>0,
      stacking:base.stacking,container:base.container !== 0});
  };
  for (const id of actor.nativeRepository.ids()) await add(id,'R');
  for (const id of actor.nativeEquipment.ids) if (id !== OBJECT_INVALID) await add(id,'I');
  const playerRecords = records.slice();
  const items = inputs.length;
  const container = Array.from(session.areas.values()).flatMap(area => area.objects)
    .map(id => session.registry.get(id)).find(o => o?.objectType === 9 && o.nativeHasInventory4f8 === 1 &&
      o.nativeRepository?.length === 2 && o.nativeRepository.height === 5 && o.authored?.LocName?.strRef > 0);
  assert.ok(container,'Missing installed two-item placeable');
  const repo = container.nativeRepository;
  const targetId = external(container.id);
  const title = await session.talkTable.getString(container.authored.LocName.strRef);
  assert.ok(title.length);
  world.apply({kind:'container-status',primary:1,targetId});
  records.push({action:'inventory',channel:'C',operation:'P',pageCount:repo.width*repo.height/repo.boundary});
  for (const id of repo.ids()) await add(id,'C',container);
  world.apply({kind:'object-updates',complete:true,records});
  const {receipt,panel,pageSerial,pageCount} = world.inventories.get('C');
  for (const row of inputs) {
    const obj = world.registry.get(row.id), where = obj.inventoryLocation;
    assert.equal(where.ownerId,where.channel === 'C' ? targetId : player);
    assert.ok(obj.inventoryAdmission > 0);
    Object.assign(row,{owner:where.ownerId,channel:where.channel,x:where.x,y:where.y,
      item:obj.item,inventoryLocation:where,inventoryAdmission:obj.inventoryAdmission,
      inventoryLocationStatus:obj.inventoryLocationStatus,clientKnownLifetime:world.entityDisclosures.token(obj)});
  }
  const slots = world.registry.get(player).clientEquipmentSlots;
  // Only the disclosed partner and initial trade serial are used from the local receipt.
  if (process.env.NWNANALOG_BARTER_RECEIPT) {
    const report = JSON.parse(await fs.readFile(process.env.NWNANALOG_BARTER_RECEIPT,'utf8'));
    assert.equal(report.barterVerified,true);
    const {partner,trades} = report.alloyPlayersCheck.barter;
    world.apply({kind:'barter-start',firstId:player,secondId:partner});
    assert.equal(world.barter.serial,trades[0].serial);
  }
  if (process.argv[4] === '--verify-unequip') return verifyUnequip(world,[...actor.position]);
  // An installed second creature supplies independent inventory contents.
  // Controlled 13/1 and lowercase receipts exercise the disclosure path here.
  const second = session.currentArea.objects.map(id=>session.registry.get(id)).find(o=>
    o?.objectType===5 && o.id!==actor.id && o.nativeRepository?.length>0 &&
    o.nativeEquipment?.ids.some(id=>id!==OBJECT_INVALID));
  assert.ok(second,'Missing second installed inventory owner');
  const ownerId = external(second.id),start = inputs.length;
  world.registry.addObjectAtPos(ownerId,{id:ownerId,objectType:second.objectType,areaId:world.areaId,replicated:{}});
  world.apply({kind:'inventory-window-status',ownerId,open:true});
  const opening = world.inventoryWindows.alternate;
  assert.ok(opening.open && opening.ownerId===ownerId && opening.serial>0 && opening.receiptSerial>0);
  records.length = 0;
  for (const id of second.nativeRepository.ids()) await add(id,'r',second);
  for (const id of second.nativeEquipment.ids) if (id !== OBJECT_INVALID) await add(id,'i',second);
  world.apply({kind:'object-updates',complete:true,records});
  const alternate = inputs.slice(start);
  for (const row of alternate) {
    const obj = world.registry.get(row.id), where = obj.inventoryLocation;
    assert.equal(where.ownerId,ownerId);
    assert.ok(obj.inventoryAdmission>0 && ['r','i'].includes(where.channel));
    Object.assign(row,{owner:ownerId,channel:where.channel,x:where.x,y:where.y,item:obj.item,
      inventoryLocation:where,inventoryAdmission:obj.inventoryAdmission});
  }
  assert.ok(Number.isInteger(second.authored.Gender));
  const associate = {ownerId,gender:second.authored.Gender,serial:opening.serial,receipt:opening.receiptSerial,items:alternate,
    boxes:world.inventories.get('i').entries.flatMap(({slot,id}) => [slot,id|0]),
    worn:second.nativeEquipment.ids.slice(0,18).map(id=>id===OBJECT_INVALID?id:external(id)),
    gold:second.nativeGold898,weight:second.nativeTotalWeight978};
  world.apply({kind:'inventory-window-status',ownerId,open:false});
  assert.equal(world.inventoryWindows.alternate.open,false);
  assert.ok(inputs.slice(0,items).every(row=>world.registry.get(row.id).inventoryAdmission===row.inventoryAdmission));
  const snapshot = {player,areaId:world.areaId,associate,...(world.barter?.open ? {barter:world.barter} : {}),items:inputs.slice(0,items),container:targetId,gold:actor.nativeGold898,weight:actor.nativeTotalWeight978,
    position:[...actor.position],type:actor.objectType,
    loot:{receipt,panel,pageSerial,pageCount,title,items:inputs.slice(items,start)},
    actorLifetime:world.entityDisclosures.token(world.registry.get(player)),
    associateType:actor.associateType ?? 0,
    allInteract:rulesetInt(session.characterRules,'ALL_ASSOCIATES_CAN_INTERACT',0),
    boxes:world.inventories.get('I').entries.flatMap(({slot,id}) => [slot,id|0]),
    worn:Array.from({length:18},(_,i) => slots[1<<i] ?? OBJECT_INVALID)};
  // Keep the original two-item backpack snapshot intact. Open a real owned
  // container in the isolated session after recording the original player.
  const source = session.registry.get(actor.nativeQuickbar4e0[5].itemId);
  assert.equal(source.possessorId,actor.id);
  let template;
  for (const resource of session.resolver.key.resources.values()) {
    if (resource.resourceType !== 2025) continue;
    const row = await session.instance('item',{InventoryRes:resource.resref});
    if (session.items.baseInfo({baseItem:row.BaseItem})?.container && !row.ItemList?.length) {
      template = resource.resref;
      break;
    }
  }
  assert.ok(template,'Missing installed container template');
  const bagId = await session.commands.CreateItemOnObject([template,actor.id,1,'shortcut_fixture']);
  const bag = session.registry.get(bagId);
  assert.ok(bag.nativeRepository && [...actor.nativeRepository.ids()].includes(bagId));
  const copyId = await session.commands.CopyItem([source.id,bag.id,0]);
  const child = session.registry.get(copyId);
  assert.ok([...bag.nativeRepository.ids()].includes(copyId));
  assert.deepEqual(child.activeProperties,source.activeProperties);
  // The installed Magic Circle item has two children. Let the server create
  // and identify it, retaining the original restriction for a refusal check.
  const circleId = await session.commands.CreateItemOnObject(['x0_it_mthnmisc09',bag.id,1,'shortcut_circle']);
  const circle = session.registry.get(circleId);
  assert.ok(circle && [...bag.nativeRepository.ids()].includes(circleId));
  const unidentified = await inventoryItem(circle,session.items.baseInfo(circle));
  assert.equal(unidentified.identified,0);
  await session.commands.SetIdentified([circleId,1]);
  assert.equal(circle.identified,1);
  assert.equal(circle.activeProperties[0].subtype,286);
  const gui = session.combat.broadcastProviders().client(actor.id).inventoryGUI;
  await session.lifecycle.openItemInventory(bag,actor.id);
  try {
    assert.equal(gui.openInventory.id,bagId);
    assert.equal(bag.nativeInventoryObservers364,1);
    const first = inputs.length;
    records.length = 0;
    await add(bagId,'R');
    await add(copyId,'C',bag);
    await add(circleId,'C',bag);
    const owned = new NetworkWorld();
    owned.cxInventory = true;
    owned.areaId = world.areaId;
    owned.localObjectId = player;
    owned.registry.addObjectAtPos(player,{id:player,objectType:5,areaId:owned.areaId,replicated:{}});
    owned.apply({kind:'object-updates',complete:true,records:[...playerRecords,records[0]]});
    owned.apply({kind:'container-status',primary:1,targetId:external(gui.openInventory.id)});
    const grid = bag.nativeRepository;
    owned.apply({kind:'object-updates',complete:true,records:[
      {action:'inventory',channel:'C',operation:'P',pageCount:grid.width*grid.height/grid.boundary},records[1],records[2]]});
    const view = owned.inventories.get('C');
    const rows = inputs.slice(first);
    for (const row of rows) {
      const obj = owned.registry.get(row.id), where = obj.inventoryLocation;
      Object.assign(row,{objectType:obj.objectType,owner:where.ownerId,channel:where.channel,x:where.x,y:where.y,
        item:obj.item,inventoryLocation:where,inventoryAdmission:obj.inventoryAdmission,
        inventoryLocationStatus:obj.inventoryLocationStatus,clientKnownLifetime:owned.entityDisclosures.token(obj)});
    }
    assert.equal(view.ownerAdmission,rows[0].inventoryAdmission);
    assert.equal(rows[1].owner,rows[0].id);
    const {loadNetworkObjectRules} = await import('../../../src/network_object_rules.js');
    const rules = await loadNetworkObjectRules(session.resolver);
    const bagRule = rules.quickbarItemInfo(bag.baseItem);
    assert.ok(bagRule.container);
    assert.equal(rows[2].owner,rows[0].id);
    assert.equal(rows[2].item.canUse,1);
    snapshot.owned = {items:rows,bagRule,ownerAdmission:view.ownerAdmission,original:external(source.id),unidentified,receipt:view.receipt,
      panel:view.panel,pageCount:view.pageCount,arrival:view.arrivalPanel};
  } finally {
    await session.lifecycle.closeItemInventory(bag,actor.id,1);
  }
  assert.equal(bag.nativeInventoryObservers364,0);
  assert.equal(gui.openInventory.id,OBJECT_INVALID);
  return snapshot;
}

async function verifyStoreOutput(world,stockId,bagId,reopen) {
  const {EventEmitter} = await import('node:events');
  const {NetworkGameSession} = await import('../../../electron/network_game_session.mjs');
  const {storeRequest} = await import('../../../src/network_store.js');
  const lines = (await fs.readFile(path.join(path.dirname(output),'menu-pins.txt'),'utf8')).split(/\r?\n/);
  const prefix = 'CX inventory merchant output=';
  const rows = lines.filter(line => line.startsWith(prefix)).map(line => JSON.parse(line.slice(prefix.length)));
  assert.equal(rows.length,12);
  const packets = [];
  const peer = new EventEmitter();
  peer.sendGameMessage = async bytes => packets.push([...bytes]);
  peer.disconnect = async () => {};
  const client = new NetworkGameSession({peer,identity:{dispose(){}},build:{dispose(){}},resources:{}});
  Object.assign(client,{world,phase:'playing',areaReadySent:true,areaGeneration:1});
  let lastSale;
  const item = world.registry.get(stockId);
  const sourceCell = {channel:'M',x:item.inventoryLocation.x,y:item.inventoryLocation.y,
    inventoryAdmission:item.inventoryAdmission,cost:item.item.cost,stack:item.item.stackSize ?? item.item.field454 ?? 1};
  try {
    for (const [i,row] of rows.entries()) {
      if (i % 4 === 3) {
        assert.equal(row.kind,'sell');
        assert.equal(row.itemId,bagId);
        assert.equal(row.view,world.store.generation);
        const bag = world.registry.get(bagId);
        const {channel,ownerId,x,y} = bag.inventoryLocation;
        assert.equal(channel,'R');
        const cell = {channel,ownerId,x,y,inventoryAdmission:bag.inventoryAdmission,
          stack:bag.item.stackSize ?? bag.item.field454 ?? 1};
        const sell = {operation:'sell',itemId:bagId};
        const request = {...sell,areaId:world.areaId,areaGeneration:1,actorId:world.localObjectId,
          storeGeneration:world.store.generation,sourceCell:cell};
        const before = packets.length;
        await assert.rejects(client.storeInput({...request,sourceCell:{...cell,
          inventoryAdmission:cell.inventoryAdmission+1}}),/Inventory selection changed/);
        await assert.rejects(client.storeInput({...request,storeGeneration:request.storeGeneration+1}),/Native store request is stale/);
        assert.equal(packets.length,before);
        await client.storeInput(request);
        assert.equal(packets.length,before+1);
        assert.deepEqual(packets[before],[...storeRequest(sell)]);
        client.requireInventoryCell(bagId,cell,world.localObjectId);
        lastSale = request;
        continue;
      }
      if (i % 4 === 2) {
        assert.equal(row.kind,'Target');
        continue;
      }
      assert.equal(row.kind,'Buy');
      assert.equal(row.itemId,stockId);
      assert.equal(row.view,world.store.generation);
      assert.equal(row.x === 255,i % 4 === 1);
      const buy = {operation:'buy',itemId:stockId,...(row.x === 255 ? {} : {x:row.x,y:row.y})};
      const send = cell => client.storeInput({...buy,areaId:world.areaId,areaGeneration:1,
        actorId:world.localObjectId,storeGeneration:world.store.generation,sourceCell:cell});
      const before = packets.length;
      await assert.rejects(send({...sourceCell,inventoryAdmission:sourceCell.inventoryAdmission+1}),/Merchant stock selection changed/);
      assert.equal(packets.length,before);
      await send(sourceCell);
      assert.equal(packets.length,before+1);
      assert.deepEqual(packets[before],[...storeRequest(buy)]);
    }
    assert.equal(packets.length,9);
    assert.equal(item.inventoryLocation.channel,'M');
    world.apply({kind:'store-close'});
    assert.equal(world.store.open,false);
    await assert.rejects(client.storeInput(lastSale),/Native store request is stale/);
    reopen();
    assert.ok(world.store.open && world.store.generation !== lastSale.storeGeneration);
    client.requireInventoryCell(bagId,lastSale.sourceCell,world.localObjectId);
    await assert.rejects(client.storeInput(lastSale),/Native store request is stale/);
    assert.equal(packets.length,9);
    console.log('CX merchant placed=3 automatic=3 sold=3 stale=12 closed=quiet reopened=quiet packets=matched');
  } finally {
    await client.disconnect();
  }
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
  const opening = {kind:'store-open',panel,sellRate:shop.nativeStoreFields[0x384],
    buyRate:shop.nativeStoreFields[0x380],gold:shop.nativeStoreFields[0x38c]};
  const open = () => world.apply(opening);
  const add = (channel,item) => ({action:'inventory',channel,operation:'A',id:external(item.id),
    ...(channel === 'I' ? {slot:actor.nativeEquipment.slot(item)} :
      {x:item.repositoryX,y:item.repositoryY}),
    item:{baseItem:item.baseItem,field454:item.authored.StackSize ?? 1,cost:item.authored.Cost}});
  const receive = (...records) => world.apply({kind:'object-updates',complete:true,records});
  open();
  receive(add('M',stock),add('R',bag),add('I',worn));
  if (process.argv[4] === '--verify-unequip') {
    await verifyStoreOutput(world,external(stock.id),external(bag.id),() => {
      open();
      receive(add('M',stock));
    });
    await session.lifecycle.destroy(shop);
    return inventoryRecords(session);
  }
  const read = o => {
    const entry = world.registry.get(external(o.id));
    assert.ok(entry.inventoryAdmission > 0);
    const slots = world.registry.get(player).clientEquipmentSlots;
    const head = world.registry.get(slots[1]);
    const base = session.items.baseInfo(o);
    return {id:entry.id,baseItem:entry.item.baseItem,channel:entry.inventoryLocation.channel,
      width:base.width,height:base.height,storeGeneration:world.store.generation,
      ...inventoryAppearance(o,base),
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
  return {items,opening,inventory:await inventoryRecords(session)};
}

async function displayedQueue(actor) {
  computeAIState(actor);
  await updateActionQueueDisplay(actor);
  return actionQueueRecords(actor).filter(row=>row.action!==65535 || row.special!==65535);
}

// Initial player-state update for the two ordinary target-bearing rows.
// The same client widgets survive both roster removal and area withdrawal.
function queueWidgets(actor,rows) {
  const writer = new NativeMessageWriter(1);
  writer.create(1024,0xffffffff,1);
  writer.writeObjectIdClient(actor.id);
  writer.writeWord(0x100);
  writer.writeByte(rows.length);
  for (const row of rows) {
    writer.writeByte('A'.charCodeAt(0));
    writer.writeWord(row.action);
    writer.writeWord(row.group);
    writer.writeObjectIdClient(row.targetId);
  }
  const body = writer.getWriteMessage().data.subarray(3);
  const reader = new NativeMessageReader(1);
  assert.equal(reader.setReadMessage(body,body.length,0xffffffff,1),1);
  const record = readPlayerState(reader,{number:8193,revision:37,postfix:17});
  assert.equal(record.id,actor.id);
  assert.equal(reader.messageReadOverflow(),0);
  assert.equal(reader.byteCursor44,reader.byteSize40);
  const widgets = applyPlayerState({},record.state).actionQueue;
  assert.deepEqual(widgets.map(w=>[w.type,w.group,w.target]),rows.map(r=>[r.action,r.group,r.targetId]));
  return widgets;
}

// Recreate the same installed admission, then send only the pair CX emitted
// through the ordinary cancel writer and the local server's player input queue.
async function verifyTabCancel(session,out) {
  const records = JSON.parse(await fs.readFile(output,'utf8'));
  const wizards = records.filter(row=>row.targetMember);
  assert.equal(wizards.length,1);
  assert.deepEqual(wizards[0].targetObjects[0],out.targetObjects[0]);
  assert.deepEqual(wizards[0].targetMember,out.targetMember);
  const actor = session.player;
  const [current,following] = out.targetMember.queue.samples[2];
  const callback = JSON.parse(await fs.readFile(output+'.tab-cancel','utf8'));
  assert.deepEqual(callback,{action:current.action,group:current.group,targetId:current.targetId,
    widgetSerial:current.widgetSerial,player:actor.id});
  const packet = cancelActionRequest({actionId:callback.action,groupId:callback.group});
  assert.deepEqual([...packet.subarray(0,3)],[112,6,20]);
  const reader = new NativeMessageReader(1);
  assert.equal(reader.setReadMessage(packet.subarray(3),packet.length-3,0xffffffff,1),1);
  const action = reader.readWord(), group = reader.readWord();
  assert.equal(reader.messageReadOverflow(),0);
  assert.equal(reader.byteCursor44,reader.byteSize40);
  assert.deepEqual([action,group],[callback.action,callback.group]);
  const done = session.queuePlayerCancelAction(action,group);
  await session.drainPlayerInputs();
  assert.equal(await done,1);
  const {widgetSerial,...wait} = following;
  assert.notEqual(widgetSerial,current.widgetSerial);
  assert.deepEqual(await displayedQueue(actor),[wait]);
  console.log('CX target queue packet=6/20 accepted=1 cancelled=CounterSpell retained=Wait');
}

// Use the Wizard's own admitted creature and the actual faction notifications.
// Keep the party receipt independent of the other character's inventory.
async function portraitMember(session,disclose,targetFields,disclosures) {
  const actor = session.player;
  const member = session.currentArea.objects.map(id=>session.registry.get(id)).find(o=>
    o?.objectType===GAME_OBJECT_TYPE.creature && o.id!==actor.id && o.nativeRepository?.length>0 &&
    o.nativeEquipment?.ids.some(id=>id!==OBJECT_INVALID));
  assert.ok(member && member.masterId===OBJECT_INVALID && member.associateType===0);
  const receipts = [], receive = session.onCombatMessage;
  const world = new NetworkWorld();
  const party = minor => {
    const data = receipts.shift();
    assert.equal(data?.updateType,minor);
    assert.deepEqual(data.memberIds,[member.id]);
    const writer = new NativeMessageWriter(1);
    writer.create(1024,0xffffffff,1);
    writer.writeInt(data.memberIds.length);
    for (const id of data.memberIds) writer.writeObjectIdClient(id);
    const body = writer.getWriteMessage().data.subarray(3);
    const reader = new NativeMessageReader(1);
    assert.equal(reader.setReadMessage(body,body.length,0xffffffff,1),1);
    assert.ok(world.apply(readNetworkParty(reader,data.updateType)));
    return {party:structuredClone(world.party)};
  };
  session.onCombatMessage = message => {
    if (message.type==='partyList' && message.recipientId===actor.id) receipts.push(message.data);
    else receive(message);
  };
  try {
    await session.commands.AddHenchman([actor.id,member.id]);
    assert.ok(actor.associateIds.includes(member.id) && member.masterId===actor.id &&
      member.associateType===1 && member.factionId===actor.factionId);
    const identity = disclose(member), joined = party(3);
    const [x,y,z] = member.position;
    assert.ok([x,y,z].every(Number.isFinite));
    const reaction = session.aiReaction(actor,member.id);
    assert.ok([member.nativeField8d4,member.nativeField700,reaction].every(Number.isInteger));
    const replicated = {...targetFields(member).replicated, field8D4:member.nativeField8d4,
      field700:member.nativeField700,reaction};
    const actions = await session.items.table('actions');
    const labels = actions.orderedRows.map(row=>row.LABEL);
    assert.ok(labels.every(label=>typeof label==='string'));
    await session.commands.ActionCounterSpell([member.id],{self:actor.id});
    await session.commands.ActionWait([1],{self:actor.id});
    const samples = [await displayedQueue(actor)];
    assert.deepEqual(samples[0].map(row=>labels[row.action]),['CounterSpell','Wait']);
    assert.equal(samples[0][0].targetId,member.id);
    assert.notEqual(samples[0][0].group,samples[0][1].group);
    const widgets = queueWidgets(actor,samples[0]);
    await session.commands.RemoveHenchman([actor.id,member.id]);
    const removed = party(4);
    assert.ok(!receipts.length && !actor.associateIds.includes(member.id) &&
      member.masterId===OBJECT_INVALID && member.associateType===0 && member.factionId===member.originalFactionId);
    assert.deepEqual(disclose(member),identity);
    const retiredReaction = session.aiReaction(actor,member.id);
    assert.ok(Number.isInteger(retiredReaction));
    samples.push(await displayedQueue(actor));
    assert.deepEqual(samples[1],samples[0]);

    // Dismissal changes the roster but leaves this creature in sight.
    // Withdraw the actual area object while the Wizard and queue stay put.
    const area = session.currentArea;
    await session.lifecycle.removeCreatureArea(member);
    assert.equal(session.currentArea,area);
    assert.equal(actor.areaId,area.id);
    assert.equal(member.areaId,OBJECT_INVALID);
    assert.ok(!area.objects.includes(member.id));
    disclosures.observeAccepted([{action:'delete',id:member.id}],session.registry);
    const withdrawn = {id:member.id,areaId:member.areaId,playerAreaId:actor.areaId,
      clientKnownLifetime:disclosures.existingToken(member)};
    assert.equal(withdrawn.clientKnownLifetime,null);
    samples.push(await displayedQueue(actor));
    assert.deepEqual(samples[2],samples[0]);
    for (const rows of samples)
      rows.forEach((row,i)=>{ row.widgetSerial = widgets[i].widgetSerial; });
    return {...identity,kind:member.objectType,position:{x,y:-z,z:y},replicated,joined,removed,retiredReaction,
      queue:{labels,samples,withdrawn}};
  } finally { session.onCombatMessage = receive; }
}

// Reputation changes are independent of area entry, dismissal and withdrawal.
// Observe all three reactions on a single remaining Chapter 1 disclosure.
async function guardReputation(session,disclose,targetFields) {
  const actor = session.player, self = {self:actor.id};
  const guard = session.currentArea.objects.map(id=>session.registry.get(id)).find(o=>
    o?.objectType===GAME_OBJECT_TYPE.creature && o.id!==actor.id && !session.isDead(o) &&
    session.aiReaction(actor,o.id)===0);
  assert.ok(guard);
  const identity = disclose(guard), [x,y,z] = guard.position;
  const read = () => {
    assert.deepEqual(disclose(guard),identity);
    const reaction = session.aiReaction(actor,guard.id);
    assert.ok([guard.nativeField8d4,guard.nativeField700,reaction].every(Number.isInteger));
    return {...targetFields(guard).replicated,field8D4:guard.nativeField8d4,
      field700:guard.nativeField700,reaction};
  };
  const prior = read();
  await session.commands.SetIsTemporaryEnemy([actor.id,guard.id],self);
  const enemy = read();
  assert.equal(await session.commands.GetIsReactionTypeHostile([guard.id,actor.id],self),1);
  await session.commands.ClearPersonalReputation([actor.id,guard.id],self);
  const cleared = read();
  assert.deepEqual(cleared,prior);
  assert.equal(await session.commands.GetIsReactionTypeHostile([guard.id,actor.id],self),0);
  return {...identity,kind:guard.objectType,position:{x,y:-z,z:y},prior,enemy,cleared};
}

// Disclose the installed player's pools through the same state owner that
// receives known-list deltas, physical slot indices and remaining uses.
function spellSource(actor, source, providers) {
  const names = ['Str','Dex','Con','Int','Wis','Cha'];
  const base = names.map(name => source[name]);
  const current = names.map((_,i) => providers.abilityScore(actor,i));
  const bonuses = names.map((_,i) => providers.abilityBonus(actor,i));
  assert.ok([...base,...current,...bonuses,source.Race].every(Number.isInteger));
  const classes = [];
  let playerState = {};
  for (const [position,cls] of source.ClassList.entries()) {
    const pool = spellClassInfo(actor,position);
    classes.push({id:cls.Class,level:cls.ClassLevel,school:cls.School ?? 255,
      domains:[cls.Domain1 ?? 255,cls.Domain2 ?? 255]});
    const added = [];
    for (const [level,slots] of pool.memorized.entries()) {
      for (let index=0;index<slots.length;index++) {
        const row = memorizedSlotDetails(pool,level,index);
        if (row) added.push({level,index,spell:row.id,metamagic:row.metamagic,domain:row.domain,ready:row.ready});
      }
    }
    playerState = applyPlayerState(playerState,{
      knownSpellChanges:[{position,added:pool.known.flat(),removed:[]}],
      memorizedSlotCounts:[{position,levels:levels(level=>({level,count:pool.memorized[level].length}))}],
      memorizedSpellChanges:[{position,added,removed:[]}],
      spontaneousUses:[{position,levels:levels(level=>({level,count:pool.perDay[level]}))}]
    });
  }
  return {replicated:{stats:{classes,racialType:source.Race}},clientAbilityCache:{base,current,bonuses},playerState};
}

async function snapshot(bic) {
  const resolver = await openLocalModule(install,path.join(install,'data/nwm/Chapter1.nwm'));
  const session = await new ModuleSession(resolver,{
    runStartupScripts:false,runNativeAI:false,serverPvpSetting:0,talkFiles:[talk]
  }).initialize([],{character:await fs.readFile(path.join(install,'data/lcv',bic))});
  await session.enterArea('map_m1q3p001',[5,0,-5]);
  const actor = session.player, source = creatureRoot(actor), rules = session.characterRules;
  assert.equal(session.registry.get(actor.id),actor);
  if (process.argv[4] === '--verify-chat') return inventoryRecords(session);
  if (process.argv[4] === '--verify-preparation') return verifyPreparation(session);
  if (process.argv[4] === '--verify-unequip') return menuTrade(session);
  if (bic === 'wizard.bic' && !process.argv[4]) {
    const root = parseGff(await resolver.getResource('quickchat',2037)).root.CategoryList;
    const branch = root.find(row => row.Hotkey === 87).CategoryList;
    const children = rows => Promise.all(rows.map(async ({Hotkey,Text}) =>
      ({Hotkey,Text:await session.talkTable.getString(Text)})));
    await fs.writeFile(output+'.voice',JSON.stringify([await children(root),await children(branch)]));
  }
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
  const out = {facts,spellSource:spellSource(actor,source,providers),name:actor.name,doorId:door.id,
    door:{type:door.objectType,overrideName:door.name,position:{x:dx,y:-dz,z:dy}}};
  // The two installed actors have separate registries and disclosures.
  async function nameFields(id, data = source) {
    const field = async loc => loc?.entries?.[0]?.text ??
      (!loc || loc.strRef === 0xffffffff ? '' : await session.talkTable.getString(loc.strRef));
    const fields = {first:await field(data.FirstName),last:await field(data.LastName)};
    assert.ok(fields.first || fields.last);
    const {stageNativeActorName} = await import('../../../src/network_actor_name_state.js');
    const actorRecord = {id,objectType:5};
    const created = stageNativeActorName(null,{...actorRecord,action:'create'},
      {sequence:1,typedOwner:'absent',historyComplete:true});
    const name = {firstName:{text:fields.first}, lastName:{text:fields.last}};
    const published = stageNativeActorName(created,{...actorRecord,action:'appearance',mask:0x400,state:{name}},
      {sequence:2,typedOwner:'present',historyComplete:true});
    return {...fields,records:[created,published]};
  }
  if (bic === 'cleric.bic') {
    // Use the actor's restored buttons, which hold this session's object IDs.
    const buttons = actor.nativeQuickbar4e0;
    out.appearance = source.Appearance_Type;
    assert.ok(Number.isInteger(out.appearance));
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
    out.mouseFeedback = feedbackInputs(actor,door.id,[dx,-dz,dy],out.items[0].id);
    out.trade = await menuTrade(session);
    out.targetNames = await nameFields(out.trade.inventory.player);
    const {chatAreaInputs, chatClockInputs, chatSpeechInputs} = await import('./chat_area_inputs.mjs');
    const {chatRosterInputs} = await import('./chat_roster_inputs.mjs');
    const roster = await chatRosterInputs(session.player.areaId);
    out.chatRoster = roster.snapshots;
    out.targetParty = roster.targetParty;
    out.chatChannelLabels = await Promise.all(Array.from({length:6},(_,i)=>session.talkTable.getString(66751+i)));
    out.chatAreas = await chatAreaInputs(session);
    out.chatSpeech = await chatSpeechInputs(session, out.chatAreas[1]);
    out.chatSpeech.delayed = roster.line;
    out.chatClock = chatClockInputs(session);
  }
  if (bic === 'wizard.bic') {
    // Withdraw only one of the installed wizard's two Light slots.
    const light = 100, lv = 0, slot = 1;
    assert.equal(classes[0].memorized[lv][slot].spellId,light);
    const targets = intEntry(rules.spells,light,'TargetType');
    assert.ok(targets.found);
    out.mouseFeedback = castFeedbackInputs(light,targets.value,door.id,[dx,-dz,dy]);
    out.before = session.spellBook.uses(actor,light,0);
    session.spellBook.clear(actor,0,lv,slot);
    out.after = session.spellBook.uses(actor,light,0);
    assert.equal(memorizedSlotDetails(spellClassInfo(actor,0),lv,slot),null);
    assert.deepEqual([out.before,out.after],[2,1]);
    out.withdrawn = {lv,slot,spell:light};
    out.mouseFeedback.queue = await feedbackQueue(session);

    // Keep the installed objects in their own registry. Export only transport
    // identities and the fields read by the native target check.
    const raw = new RawCombatEvents(), disclosures = new EntityDisclosureLifetimes();
    const disclose = object => {
      assert.equal(session.registry.get(object.id),object);
      assert.equal(object.areaId,session.currentArea.id);
      assert.ok(session.currentArea.objects.includes(object.id));
      const {id,nativeLifetime,clientKnownLifetime} = disclosures.transportRow(object,raw.object(object));
      assert.ok(nativeLifetime > 0 && clientKnownLifetime > 0);
      return {id,nativeLifetime,clientKnownLifetime};
    };
    const targetFields = object => {
      const replicated = {};
      if (object === actor) {
        assert.ok(Number.isInteger(actor.nativeField700));
        replicated.field700 = actor.nativeField700;
        if (actor.nativeField8d4 != null) {
          assert.ok(Number.isInteger(actor.nativeField8d4));
          replicated.field8D4 = actor.nativeField8d4;
        }
      }
      const position = object.replicated?.light?.position;
      if (position != null) {
        assert.ok(position.length === 3 && position.every(Number.isFinite));
        replicated.light = {position:[...position]};
      }
      return Object.keys(replicated).length ? {replicated} : {};
    };
    const playerIdentity = disclose(actor);
    out.plateNames = await nameFields(playerIdentity.id);
    assert.ok(actor.appearance?.model && actor.orientation.length === 3 &&
      actor.orientation.every(Number.isFinite) && Number.isInteger(actor.creatureAnimation));
    out.cameraActor = {...playerIdentity,model:actor.appearance.model,kind:actor.objectType,
      orientation:[...actor.orientation],animation:actor.creatureAnimation,position:facts.playerPos};
    out.targetObjects = [{...playerIdentity,...targetFields(actor)},{...disclose(door),...targetFields(door)}];
    const placeable = session.registry.get(out.mouseFeedback.queue.target);
    assert.equal(placeable?.objectType,GAME_OBJECT_TYPE.placeable);
    assert.equal(placeable.areaId,actor.areaId);
    const [px,py,pz] = placeable.position;
    assert.ok([px,py,pz].every(Number.isFinite));
    const observed = {kind:placeable.objectType,position:{x:px,y:-pz,z:py},...targetFields(placeable)};

    // Withdraw the local disclosure only after the Wizard has left this
    // door's area. The server retains the same door across the return trip.
    const area = session.currentArea, origin = [...actor.position];
    await session.enterArea('map_m1s4f',[...origin]);
    assert.equal(actor.areaId,session.currentArea.id);
    assert.notEqual(actor.areaId,door.areaId);
    assert.ok(!session.currentArea.objects.includes(door.id));
    disclosures.observeAccepted([{action:'delete',id:door.id}],session.registry);
    assert.equal(disclosures.existingToken(door),null);
    await session.enterArea(area.resRef,origin);
    assert.equal(session.currentArea,area);
    assert.deepEqual(disclose(actor),playerIdentity);
    out.targetRenewed = disclose(door);
    assert.equal(out.targetRenewed.nativeLifetime,out.targetObjects[1].nativeLifetime);
    assert.notEqual(out.targetRenewed.clientKnownLifetime,out.targetObjects[1].clientKnownLifetime);
    // Keep the existing player, door and renewed-door token sequence intact.
    out.targetPlaceable = {...disclose(placeable),...observed};
    out.targetMember = await portraitMember(session,disclose,targetFields,disclosures);
    out.targetGuard = await guardReputation(session,disclose,targetFields);
    const guard = creatureRoot(session.registry.get(out.targetGuard.id));
    assert.ok(Number.isInteger(guard.PortraitId) && guard.PortraitId < 0xfffe);
    out.targetGuard.portrait = guard.PortraitId;
    out.targetGuard.names = await nameFields(out.targetGuard.id, guard);
    if (process.argv[4] === '--verify-tab-cancel') return verifyTabCancel(session,out);
  }
  console.log('Installed CX player',bic,classes.map(c => [c.name,c.memorized.flat().length,c.known.flat().length]));
  return out;
}

if (process.argv[4] === '--verify-preparation' || process.argv[4] === '--verify-tab-cancel') {
  await snapshot('wizard.bic');
} else if (process.argv[4] === '--verify-unequip' || process.argv[4] === '--verify-chat') {
  await snapshot('cleric.bic');
} else {
  const players = [];
  for (const bic of ['wizard.bic','cleric.bic','sorcerer.bic','palemaster.bic']) players.push(await snapshot(bic));
  await fs.writeFile(output,JSON.stringify(players)+'\n');
}
