'use strict';

// Isolated GodotJournal2 only. Store identity stays server-side. Match the
// disclosed generation, actual backpack grant and both server 27/2 replies.
const commands = ['-native-store-setup', '-native-store', '-native-identify-setup'];
const positive = n => Number.isSafeInteger(n) && n > 0;
const index = n => Number.isSafeInteger(n) && n >= 0;
const text = s => typeof s === 'string' && s.length > 0;
const gold = world => world.registry.get(world.localObjectId)?.playerState?.combat?.field898;
const scope = (session, connection) => ({connection, generation:session.areaGeneration,
 areaId:session.world.areaId, actorId:session.world.localObjectId});

function itemState(world, id) {
 const item = world.registry.get(id), loc = item?.inventoryLocation;
 if (item?.objectType !== 6 || item.replicationRemoved || item.inventoryLocationStatus !== 'current' ||
     loc?.channel !== 'R' || loc.ownerId !== world.localObjectId || !item.item ||
     !world.inventories.get('R')?.entries.some(r => r.id === id && r.x === loc.x && r.y === loc.y)) return null;
 return {item:id, owner:loc.ownerId, x:loc.x, y:loc.y, baseItem:item.item.baseItem,
  admission:item.inventoryAdmission, identified:!!item.item.identified};
}

function attach(report, session, connection, Reader) {
 if (report.identifyProof) throw Error('Unexpected second connection in Identify trial');
 const p = report.identifyProof = {commands:[], wire:[], grants:[], examinations:[], fees:[]};
 const original = session.peer.sendGameMessage.bind(session.peer);
 session.peer.sendGameMessage = async (bytes, ...options) => {
  const major = bytes[1], minor = bytes[2];
  if (bytes[0] !== 112 || !(major === 6 && minor === 5 || major === 7)) return original(bytes, ...options);
  const n = p.wire.length;
  if (major !== [6,7,6,7][n] || minor !== [5,7,5,6][n] || session.world.players.size !== 1)
   throw Error('Unexpected Examine or store operation in the solo Identify trial');
  const row = {...scope(session,connection), major, minor, sent:false};
  if (minor === 6) {
   if (bytes.length !== 3 || !p.after) throw Error('Unexpected merchant close');
  } else {
   const reader = new Reader(1);
   if (reader.setReadMessage(bytes.subarray(3),bytes.length-3,0xffffffff,1) !== 1)
    throw Error('Invalid Identify trial packet');
   row.item = reader.readObjectIdClient();
   if (reader.messageReadUnderflow() || reader.messageReadOverflow() || row.item !== p.item ||
       (minor === 7 && !p.before)) throw Error('Unexpected paid Identify target');
  }
  p.wire.push(row);
  const result = await original(bytes, ...options);
  row.sent = true;
  return result;
 };
}

// Only the three fixture utterances, one examination and one payment plus
// closing that same shop. The standard command and server guards still run.
function request(report, session, connection, message) {
 const p = report.identifyProof, world = session.world;
 const current = {...scope(session, connection), gold:gold(world)};
 if (world.players.size !== 1 || !index(current.gold)) throw Error('Expected the solo controlled player with disclosed gold');
 if (message.kind === 'chat') {
  const n = p.commands.length;
  if (message.text !== commands[n] || message.playerId !== undefined || message.playerAccount !== undefined)
   throw Error('Unexpected Identify fixture request');
  p.commands.push({...current, command:commands[n]});
  if (n === 2) p.prior = (world.inventories.get('R')?.entries ?? []).map(r => r.id);
  return;
 }
 const store = world.store;
 if (!p.store || !store?.open || store.generation !== p.store.storeGeneration ||
     p.commands.length !== 3 || store.identifyPrice !== 100) throw Error('Identify merchant is not current');
 if (message.kind === 'examine') {
  const id = message.targetId, obj = itemState(world,id);
  if (p.item !== undefined || !obj || obj.identified || p.prior.includes(id) ||
      !p.grants.some(row => row.item === id && row.admission === obj.admission))
   throw Error('Expected the new unidentified backpack grant');
  p.item = id;
  return;
 }
 if (message.kind !== 'native-store' || message.storeGeneration !== store.generation ||
     !['identify','close'].includes(message.operation)) throw Error('Unexpected merchant action in Identify trial');
 const obj = itemState(world,p.item), paying = message.operation === 'identify';
 if (!obj || obj.identified === paying || (paying ? p.before || message.itemId !== p.item : !p.before || p.after))
  throw Error('Stale or duplicate Identify trial operation');
 if (paying) {
  const cell = message.sourceCell;
  p.quote = {price:message.identifyPrice, channel:cell?.channel, owner:cell?.ownerId, x:cell?.x, y:cell?.y,
   admission:cell?.inventoryAdmission};
 }
 p[paying ? 'before' : 'after'] = {...current, ...obj, storeGeneration:store.generation, requestId:message.requestId};
}

function storeSent(report, session, operation, sent) {
 const p = report.identifyProof;
 p[operation === 'identify' ? 'before' : 'after'].sent = sent === true;
 if (operation === 'close') p.closed = session.world.store?.open === false && !session.world.inventories.has('M');
}

function receive(report, session, connection, message) {
 const p = report.identifyProof, world = session.world;
 if (message.kind === 'store-open') {
  if (p.store) p.duplicateStore = true;
  p.store = {...scope(session,connection), storeGeneration:world.store?.generation,
   price:message.identifyPrice, request:p.commands.length};
 } else if (message.kind === 'examine' && message.type === 'item') {
  if (p.examinations.length >= 3) return;
  p.examinations.push({...scope(session,connection), item:message.targetId, identified:!!message.identified,
   wireCount:p.wire.length, closed:!!message.close, properties:message.properties?.length ?? 0});
 } else if (message.kind === 'object-updates' && p.commands.length === 3) {
  for (const r of message.records) {
   if (r.action === 'inventory' && r.channel === 'R' && r.operation === 'A' && !p.prior.includes(r.id) &&
       !p.grants.some(row => row.item === r.id) && p.grants.length < 16) {
    const obj = itemState(world,r.id);
    if (obj) p.grants.push({...scope(session,connection), ...obj});
   }
   if (p.before && r.action === 'player-state' && r.id === world.localObjectId &&
       index(r.state?.combat?.field898) && p.fees.length < 16 && p.fees.at(-1)?.gold !== r.state.combat.field898)
    p.fees.push({...scope(session,connection), gold:r.state.combat.field898, wireCount:p.wire.length});
  }
 }
}

function nativeItem(n, actor, target, identify) {
 const image = n?.image, buttons = n?.buttons, labels = n?.labels;
 return n?.owner === actor && n.target === target && n.item === true && n.identify === identify &&
  positive(n.view) && positive(n.revision) && positive(n.panel) && positive(n.scene) && positive(n.camera) &&
  positive(n.textScene) && positive(n.textCamera) && positive(n.body) && positive(n.list) &&
  positive(n.vertices) && positive(n.visible) && positive(n.viewport) && text(n.title) && text(n.payload) &&
  positive(n.presents) && (n.issued === null || positive(n.issued)) && index(n.recipe) &&
  positive(image?.id) && image.parent === n.panel && index(image.recipe) && text(image.model) &&
  Array.isArray(buttons) && buttons.length === 3 && buttons.every((b,i) => b?.slot === i && b.parent === n.panel &&
   positive(b.button) && text(b.model) && index(b.recipe) && text(b.clip)) &&
  (identify === 2 ? ['up','hilite'].includes(buttons[2].clip) : buttons[2].clip === 'disabled') &&
  Array.isArray(labels) && labels.length === 3 && labels.every((l,i) => l?.slot === i+1 && positive(l.text) &&
   text(l.caption) && positive(l.vertices)) && labels[2].caption === n.title;
}

function verifyIdentify(report, value) {
 const trial = value?.alloy_live_check, check = trial?.identify, last = trial?.final;
 const p = report?.identifyProof, area = report?.areas?.[0];
 if (!p || !check || !positive(area?.connection) || !positive(area.generation) || !index(area.id) ||
     report.areas.length !== 1 || report.endpoint !== '127.0.0.1:5135' || report.publicConnections !== 0 ||
     report.failure || report.identifyRejected || report.alloyRenderer !== true ||
     report.nativeExit !== 0 || report.forcedNativeStop || value.failure || value.success !== true ||
     value.clean_exit !== true || value.protocol_finish_ack !== true || value.workers_remaining !== 0 ||
     trial.kind !== 'identify' || trial.endpoint !== report.endpoint || trial.functional_only !== true ||
     trial.success !== true || trial.failure || trial.step !== 'disconnected' || trial.legacyIdle !== true ||
     trial.fixtureRequests !== 3 || report.fixtureRequests !== 3 || trial.generation !== area.generation ||
     !positive(trial.actor) || !positive(p.item) || check.item !== p.item || check.resref !== 'x2_c3_wswmbs006' ||
     check.slot !== 2 || check.cancelled !== true || check.identified !== true || check.closed !== true || check.stale !== true ||
     last?.generation !== -1 || last.retired !== 1 || last.examine !== null || last.catalog !== null ||
     last.textureReferences !== 0 || last.textures !== 0 || last.actors !== 0 || last.tiles !== 0 || last.faults !== 0)
  return false;
 const current = r => r?.connection === area.connection && r.generation === area.generation &&
  r.areaId === area.id && r.actorId === trial.actor;
 const {store, before, after, wire, examinations} = p;
 if (!current(store) || store.request !== 2 || p.duplicateStore || !positive(store.storeGeneration) ||
     store.price !== 100 || check.price !== store.price || p.closed !== true ||
     !Array.isArray(p.commands) || p.commands.length !== 3 ||
     !p.commands.every((c,i) => current(c) && c.command === commands[i] && index(c.gold)) ||
     p.commands[0].gold + 50000 !== p.commands[1].gold || p.commands[1].gold !== p.commands[2].gold ||
     !Array.isArray(p.prior) || p.prior.includes(p.item) || !Array.isArray(p.grants) ||
     !Array.isArray(wire) || wire.length !== 4 || !wire.every((r,i) => current(r) && r.sent === true &&
      r.major === [6,7,6,7][i] && r.minor === [5,7,5,6][i] && (i === 3 ? r.item === undefined : r.item === p.item)) ||
     !Array.isArray(examinations) || examinations.length !== 2 ||
     !examinations.every((r,i) => current(r) && r.closed === false && r.item === p.item &&
      r.identified === (i === 1) && r.wireCount === 1 + 2*i)) return false;
 const added = p.grants.find(r => r?.item === p.item);
 if (!current(added) || !index(added.baseItem) || !positive(added.admission) || added.identified !== false ||
     !index(added.x) || !index(added.y) || added.owner !== trial.actor ||
     ![before, after].every((r,i) => current(r) && r.item === p.item && r.owner === trial.actor &&
      r.baseItem === added.baseItem && r.x === added.x && r.y === added.y && r.identified === (i === 1) &&
      r.storeGeneration === store.storeGeneration && positive(r.requestId) && r.sent === true && index(r.gold)) ||
     p.quote?.price !== store.price || p.quote.channel !== 'R' || p.quote.owner !== added.owner ||
     p.quote.x !== added.x || p.quote.y !== added.y || p.quote.admission !== added.admission ||
     before.admission !== added.admission || after.requestId <= before.requestId ||
     before.gold !== p.commands[2].gold || after.gold !== before.gold - store.price ||
     check.beforeGold !== before.gold || check.afterGold !== after.gold ||
     !Array.isArray(p.fees) || !p.fees.some(r => current(r) && r.wireCount >= 2 && r.wireCount <= 3 && r.gold === after.gold))
  return false;
 const {native, updated} = check;
 return nativeItem(native,trial.actor,p.item,2) && nativeItem(updated,trial.actor,p.item,1) &&
  check.view === native.view && check.revision === native.revision && updated.view > native.view &&
  updated.revision > native.revision && updated.scene !== native.scene && updated.panel !== native.panel;
}

module.exports = {commands, attach, request, storeSent, receive, verifyIdentify};
