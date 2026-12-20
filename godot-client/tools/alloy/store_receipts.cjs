'use strict';

// Solo GodotJournal2. Never authorize a sale from the original backpack.
// The fixed module contains eighteen finite nw_cloth001 and a potion.
const commands = ['-native-store-setup', '-native-store'];
const operations = ['page', 'page', 'panel', 'panel', 'buy', 'sell', 'close'];
const minors = [5, 5, 4, 4, 1, 2, 6];
const valid = n => Number.isSafeInteger(n) && n >= 0;
const positive = n => valid(n) && n > 0;
const text = s => typeof s === 'string' && s.length > 0;
const balance = world => world.registry.get(world.localObjectId)?.playerState?.combat?.field898;
const scope = (session, connection) => ({connection, generation:session.areaGeneration,
 areaId:session.world.areaId, actorId:session.world.localObjectId});
const saleCell = (item, cell) => item && cell?.channel === 'R' && cell.ownerId === item.owner &&
 cell.x === item.x && cell.y === item.y && cell.inventoryAdmission === item.admission;
function location(world, id, channel) {
 const obj = world.registry.get(id), loc = obj?.inventoryLocation;
 if (obj?.objectType !== 6 || obj.replicationRemoved || obj.inventoryLocationStatus !== 'current' ||
     loc?.channel !== channel || channel === 'R' && loc.ownerId !== world.localObjectId ||
     !world.inventories.get(channel)?.entries.some(r => r.id === id && r.x === loc.x && r.y === loc.y) ||
     !obj.item) return null;
 return {item:id, channel, owner:loc.ownerId, x:loc.x, y:loc.y, baseItem:obj.item.baseItem,
  admission:obj.inventoryAdmission, cost:obj.item.cost};
}

function sameStock(a, b) {
 return a?.channel === 'M' && b?.channel === 'M' && a.owner === null && b.owner === null &&
  positive(a.admission) && a.admission === b.admission && a.item === b.item && a.baseItem === 16 &&
  b.baseItem === 16 && a.x === b.x && a.y === b.y && a.cost === b.cost;
}

function attach(report, session, connection, Reader) {
 if (report.storeProof) throw Error('Unexpected second Store trial connection');
 const dragPurchase = process.env.NWNANALOG_ALLOY_STORE_DRAG === '1';
 const menuPurchase = process.env.NWNANALOG_ALLOY_STORE_MENU === '1';
 if (dragPurchase && menuPurchase) throw Error('Choose only one merchant trial');
 const p = report.storeProof = {dragPurchase, menuPurchase, commands:[], requests:[], wire:[], grants:[], transactions:[], gold:[]};
 const original = session.peer.sendGameMessage.bind(session.peer);
 session.peer.sendGameMessage = async (bytes, ...options) => {
  // Keep the store history indexed by its seven 7/* requests. The one
  // 6/5 + 27/2 exchange must complete after navigation and before the buy.
  if (bytes[0] === 112 && bytes[1] === 6 && bytes[2] === 5) {
   const e = p.examine, r = new Reader(1);
   if (!menuPurchase || !e || e.wire || p.wire.length !== 4 || p.requests.length !== 4 ||
       session.world.players.size !== 1 || e.generation !== session.areaGeneration ||
       r.setReadMessage(bytes.subarray(3),bytes.length-3,0xffffffff,1) !== 1)
    throw Error('Unexpected merchant examination');
   const item = r.readObjectIdClient();
   if (r.messageReadOverflow() || r.messageReadUnderflow() || item !== e.source.item ||
       !sameStock(e.source, location(session.world,item,'M'))) throw Error('Merchant Examine target changed');
   e.wire = {...scope(session,connection), major:6, minor:5, item, wireCount:p.wire.length, sent:false};
   const result = await original(bytes, ...options);
   e.wire.sent = true;
   return result;
  }
  if (bytes[0] !== 112 || bytes[1] !== 7) return original(bytes, ...options);
  const i = p.wire.length, op = p.requests[i], minor = bytes[2];
  if (minor !== minors[i] || !op || session.world.players.size !== 1 || op.generation !== session.areaGeneration)
   throw Error('Unexpected Store trial operation');
  const row = {...scope(session,connection), major:7, minor, sent:false};
  if (minor === 6) {
   if (bytes.length !== 3) throw Error('Invalid merchant close');
  } else {
   const r = new Reader(1);
   if (r.setReadMessage(bytes.subarray(3),bytes.length-3,0xffffffff,1) !== 1)
    throw Error('Invalid merchant packet');
   if (minor === 5 || minor === 4) {
    row.value = r.readByte();
    if (op.value !== row.value) throw Error('Unexpected merchant page or panel');
   } else {
    row.item = r.readObjectIdClient();
    if (row.item !== p.item) throw Error('Wrong Store trial item');
    if (minor === 1) {
     row.x = r.readByte(); row.y = r.readByte(); row.destination = r.readObjectIdClient();
     if (row.x !== op.x || row.y !== op.y || row.destination !== 0x7f000000)
      throw Error('Unexpected merchant purchase position');
    }
   }
   if (r.messageReadOverflow() || r.messageReadUnderflow()) throw Error('Invalid merchant packet length');
  }
  p.wire.push(row);
  const result = await original(bytes, ...options);
  row.sent = true;
  return result;
 };
}

function request(report, session, connection, message) {
 const p = report.storeProof, world = session.world, gold = balance(world);
 const current = {...scope(session,connection), gold};
 if (world.players.size !== 1 || !valid(gold)) throw Error('Expected a solo player with disclosed gold');
 if (message.kind === 'chat') {
  const n = p.commands.length;
  if (n >= commands.length || message.text !== commands[n] || message.channel !== 1 ||
      message.playerId !== undefined || message.playerAccount !== undefined)
   throw Error('Unexpected Store fixture request');
  p.commands.push({...current, command:commands[n]});
  return;
 }
 const store = world.store, i = p.requests.length;
 if (!p.store || !store?.open || store.generation !== p.store.storeGeneration ||
     p.commands.length !== 2 || p.duplicateStore || p.wire.length !== i)
  throw Error('Unexpected Store trial merchant lifetime');
 if (message.kind === 'examine' && p.menuPurchase) {
  const source = location(world,message.targetId,'M');
  if (p.examine || i !== 4 || !positive(message.merchantAdmission) || message.merchantAdmission !== source?.admission ||
      store.panel !== p.store.tab || store.page !== 0 || gold !== p.commands[1].gold ||
      !source || !p.first.includes(source.item) || p.prior.includes(source.item) ||
      !p.grants.some(g => g.wireCount === 4 && sameStock(source,g)))
   throw Error('Expected one examination of the live merchant cloth before buying');
  p.examine = {...current, merchantAdmission:message.merchantAdmission, requestId:message.requestId, storeGeneration:store.generation, source};
  return;
 }
 if (message.kind !== 'native-store' || message.storeGeneration !== store.generation ||
     i >= operations.length || message.operation !== operations[i]) throw Error('Unexpected Store trial command');
 const op = {...current, operation:message.operation, requestId:message.requestId,
  storeGeneration:store.generation, sent:false};
 if (i < 4) {
  op.value = message[op.operation];
  if (i < 2 ? op.value !== 1-i : !valid(op.value) || op.value >= 5 || (op.value === p.store.tab) !== (i === 3))
   throw Error('Unexpected tab or page');
  if (i === 0) {
   p.first = world.inventories.get('M').entries.map(row => row.id);
   p.prior = ['R','I'].flatMap(k => (world.inventories.get(k)?.entries ?? []).map(r => r.id));
  }
 } else if (i === 4) {
  const obj = location(world,message.itemId,'M');
  if (!obj || obj.baseItem !== 16 || !p.first.includes(obj.item) || p.prior.includes(obj.item) ||
      !p.grants.some(r => r.item === obj.item && r.channel === 'M' && r.wireCount === 4) ||
      store.panel !== p.store.tab || store.page !== 0 || gold !== p.commands[1].gold)
   throw Error('Expected one newly disclosed finite cloth');
  if (p.menuPurchase && (!p.examine?.wire?.sent || !p.examine.reply || p.unexpectedExamine ||
      !sameStock(obj,p.examine.source) || !sameStock(obj,p.examine.reply.source) ||
      message.sourceCell?.channel !== 'M' || message.sourceCell.inventoryAdmission !== obj.admission ||
      message.sourceCell.x !== obj.x || message.sourceCell.y !== obj.y || message.sourceCell.cost !== obj.cost))
   throw Error('The menu must buy the same examined stock membership');
  if (p.dragPurchase ? !valid(message.x) || !valid(message.y) || message.x >= 10 || message.y >= 36 :
      message.x !== undefined || message.y !== undefined)
   throw Error('Expected the CX purchase destination for the selected trial');
  op.x = message.x ?? 255;
  op.y = message.y ?? 255;
  p.item = obj.item;
  op.source = obj;
 } else if (i === 5) {
  const obj = location(world,p.item,'R');
  if (message.itemId !== p.item || !saleCell(obj,message.sourceCell) || p.prior.includes(p.item) ||
      obj.baseItem !== 16 || gold >= p.requests[4].gold || !p.grants.some(r => r.item === p.item &&
      r.channel === 'R' && r.wireCount === 5 && r.admission === obj.admission) ||
      p.transactions.length !== 1 || p.transactions[0].item !== p.item)
   throw Error('The sale must be the actual purchase in the current backpack cell');
  op.source = obj;
 } else {
  op.source = location(world,p.item,'M');
  if (!op.source || p.transactions.length !== 2 || p.transactions[1].item !== p.item || gold <= p.requests[5].gold)
   throw Error('Missing server credit or returned stock');
 }
 p.requests.push(op);
}

function storeSent(report, session, operation, sent) {
 const p = report.storeProof, op = p.requests.find(r => !r.sent && r.operation === operation);
 if (!op || sent !== true) throw Error('Missing Store send');
 op.sent = true;
 if (operation === 'close') p.closed = session.world.store?.open === false && !session.world.inventories.has('M');
}

function receive(report, session, connection, message) {
 const p = report.storeProof, world = session.world;
 const current = {...scope(session,connection), wireCount:p.wire.length};
 if (p.menuPurchase && message.kind === 'examine') {
  const e = p.examine, source = location(world,message.targetId,'M');
  if (!e?.wire || e.reply || message.type !== 'item' || message.major !== 27 || message.minor !== 2 ||
      message.close || !message.identified || message.targetId !== e.source.item || p.wire.length !== 4 ||
      p.requests.length !== 4 || world.players.size !== 1 || !world.store?.open ||
      world.store.generation !== e.storeGeneration || message.merchantAdmission !== e.merchantAdmission ||
      !sameStock(source,e.source)) {
   p.unexpectedExamine = true;
   return;
  }
  e.reply = {...current, major:message.major, minor:message.minor, item:message.targetId, source,
   merchantAdmission:message.merchantAdmission, identified:!!message.identified, actor:message.actorId, storeGeneration:world.store.generation, gold:balance(world)};
 } else if (message.kind === 'store-open') {
  if (p.store) p.duplicateStore = true;
  p.store = {...current, storeGeneration:world.store?.generation, tab:message.panel, gold:message.gold,
   price:message.identifyPrice, request:p.commands.length};
 } else if (message.kind === 'store-transaction') {
  p.transactions.push({...current, item:message.itemId, gold:message.gold});
 } else if (message.kind === 'object-updates' && p.commands.length === 2) {
  for (const r of message.records) {
   if (r.action === 'inventory' && r.operation === 'A' && (r.channel === 'M' || r.channel === 'R' && r.id === p.item)) {
    const obj = location(world,r.id,r.channel);
    if (obj) p.grants.push({...current, ...obj});
   }
   if (r.action === 'player-state' && r.id === world.localObjectId && valid(r.state?.combat?.field898) &&
       p.gold.at(-1)?.gold !== r.state.combat.field898) p.gold.push({...current, gold:r.state.combat.field898});
  }
 }
}

// Check native owners and individual objects, including the modal's separate
// scene, the chained stock tabs and the real contents of its text document.
function nativeWindow(n, actor, modal = false) {
 if (!n || n.owner !== actor || !positive(n.view) || !positive(n.scene) || !positive(n.camera) ||
     !positive(n.panel) || n.model !== 'pnl_store' || !valid(n.recipe) || !positive(n.grid) ||
     !positive(n.pager) || !positive(n.presents) || n.presents < 2 ||
     n.issued != null && !positive(n.issued) || !valid(n.tab) || n.tab > 4 || !valid(n.page) ||
     !Array.isArray(n.buttons) || n.buttons.length !== (modal ? 11 : 9) ||
     !n.buttons.every((b,i) => b?.slot === (i < 9 ? i : i+5) && positive(b.button) &&
       valid(b.recipe) && text(b.model) && text(b.clip)) ||
     !Array.isArray(n.labels) || n.labels.length !== (modal ? 6 : 3) ||
     !n.labels.every((l,i) => l?.slot === (i < 3 ? i+10 : i+11) && positive(l.text) &&
       (l.slot === 12 || text(l.caption) && positive(l.vertices))) ||
     !Array.isArray(n.items) || !n.items.every((s,i) => s?.slot === 32+i && positive(s.item) &&
       s.parent === n.grid && positive(s.image) && valid(s.recipe) && text(s.model) &&
       positive(s.width) && positive(s.height) && valid(s.x) && valid(s.y) &&
       Array.isArray(s.names) && s.names.some(text))) return false;
 for (let i=4; i<=8; ++i) {
  const b = n.buttons[i];
  if (b.model !== 'ctl_inv_sto_tab'+(i-3) || b.parent !== (i===4 ? n.panel : n.buttons[i-1].button) ||
      b.clip !== (i===n.tab+4 ? 'checkedup' : 'uncheckedup')) return false;
 }
 const c = n.confirmation;
 return !modal ? c === null : c?.model === 'pnl_st_ok' && positive(c.scene) && c.scene !== n.scene &&
  positive(c.camera) && positive(c.panel) && valid(c.recipe) && positive(c.body) && positive(c.vertices) &&
  positive(c.textScene) && positive(c.textCamera) && n.labels[5].text === c.body &&
  n.buttons.slice(9).every(b => b.parent === c.panel && b.model === 'ctl_btn_pre_116');
}

function itemMenu(menu, item, slot) {
 if (menu?.kind !== 'Item' || menu.target !== item || menu.item !== item || menu.depth !== 1 ||
     !positive(menu.vertices) || !positive(menu.actionIcons) || menu.headerIcon !== true || menu.context !== null ||
     !Array.isArray(menu.labels) || !Array.isArray(menu.points) || !positive(menu.rows) ||
     menu.labels.length !== menu.rows || menu.points.length !== menu.rows) return false;
 const index = menu.points.findIndex(p => p?.slot === slot);
 if (index < 0 || !text(menu.labels[index])) return false;
 const hit = menu.points[index];
 return valid(hit.x) && valid(hit.y) && hit.disabled === false && hit.child === false;
}

function menuProof(p, check, actor, current) {
 const e = p.examine, n = check.examine, buy = p.requests[4], wire = e?.wire, reply = e?.reply;
 if (!current(e) || !current(wire) || !current(reply) || !sameStock(e.source,buy.source) ||
     e.merchantAdmission !== buy.source.admission || reply.merchantAdmission !== e.merchantAdmission ||
     !sameStock(reply.source,buy.source) || e.storeGeneration !== p.store.storeGeneration ||
     reply.storeGeneration !== e.storeGeneration || e.gold !== buy.gold || reply.gold !== buy.gold ||
     !positive(e.requestId) || e.requestId <= p.requests[3].requestId || e.requestId >= buy.requestId ||
     wire.major !== 6 || wire.minor !== 5 || wire.item !== p.item || wire.sent !== true || wire.wireCount !== 4 ||
     reply.major !== 27 || reply.minor !== 2 || reply.item !== p.item || reply.wireCount !== 4 ||
     reply.identified !== true || reply.actor !== actor ||
     !itemMenu(check.menuExamine,p.item,0) || !itemMenu(check.menuBuy,p.item,2) || !itemMenu(check.menuSell,p.item,2) ||
     check.stockIconObserved !== true || check.stockIconReleased !== true ||
     check.examinedClosed !== true || check.staleExamine !== true) return false;
 // The two merchant menus offer the same item and actions. The third
 // opens from its new player cell, where slot 2 is Sell instead of Buy.
 const actionLabel = (menu,slot) => menu.labels[menu.points.findIndex(p => p?.slot === slot)];
 if (actionLabel(check.menuExamine,0) !== actionLabel(check.menuBuy,0) ||
     actionLabel(check.menuExamine,2) !== actionLabel(check.menuBuy,2) ||
     actionLabel(check.menuBuy,2) === actionLabel(check.menuSell,2)) return false;
 const image = n?.image, labels = n?.labels, buttons = n?.buttons;
 return n?.owner === actor && n.target === p.item && n.item === true && n.identify === 1 && n.information === false &&
  positive(n.view) && positive(n.revision) && positive(n.panel) && positive(n.scene) && positive(n.camera) &&
  positive(n.textScene) && positive(n.textCamera) && positive(n.body) && positive(n.list) && positive(n.vertices) &&
  positive(n.visible) && positive(n.viewport) && text(n.title) && text(n.payload) && positive(n.presents) &&
  (n.issued === null || positive(n.issued)) && valid(n.recipe) && positive(image?.id) && image.parent === n.panel &&
  valid(image.recipe) && text(image.model) && Array.isArray(buttons) && buttons.length === 3 &&
  buttons.every((b,i) => b?.slot === i && b.parent === n.panel && positive(b.button) && text(b.model) &&
    valid(b.recipe) && text(b.clip)) && buttons[2].clip === 'disabled' && Array.isArray(labels) &&
  labels.length === 3 && labels.every((l,i) => l?.slot === i+1 && positive(l.text) &&
    text(l.caption) && positive(l.vertices)) && labels[2].caption === n.title;
}

function verifyStore(report, value) {
 const trial = value?.alloy_live_check, check = trial?.store, last = trial?.final;
 const p = report?.storeProof, area = report?.areas?.[0];
 if (!p || !check || !positive(area?.connection) || !positive(area.generation) || !valid(area.id) ||
     report.areas.length !== 1 || report.endpoint !== '127.0.0.1:5135' || report.publicConnections !== 0 ||
     report.failure || report.storeRejected || report.alloyRenderer !== true || report.nativeExit !== 0 ||
     report.forcedNativeStop || value.failure || value.success !== true || value.clean_exit !== true ||
     value.protocol_finish_ack !== true || value.workers_remaining !== 0 || trial.kind !== 'store' ||
     trial.endpoint !== report.endpoint || trial.functional_only !== true || trial.success !== true ||
     trial.failure || trial.step !== 'disconnected' || trial.legacyIdle !== true ||
     trial.fixtureRequests !== 2 || report.fixtureRequests !== 2 || trial.generation !== area.generation ||
     !positive(trial.actor) || !positive(p.item) || check.item !== p.item || !positive(check.slot) ||
     check.cancelled !== true || check.closed !== true || check.stale !== true || check.dragRetired !== true ||
     check.focused !== true || typeof p.dragPurchase !== 'boolean' || check.dragPurchase !== p.dragPurchase ||
     typeof p.menuPurchase !== 'boolean' || check.menuPurchase !== p.menuPurchase || p.unexpectedExamine ||
     (p.menuPurchase ? p.dragPurchase || check.confirm || check.destination !== undefined ||
       check.coveredDrop !== undefined || last?.examine !== null : check.coveredDrop !== false ||
       p.examine || check.menuExamine || check.menuBuy || check.menuSell || check.examine ||
       check.examinedClosed || check.staleExamine || check.stockIconObserved || check.stockIconReleased) ||
     last?.generation !== -1 || last.retired !== 1 || last.store !== null || last.inventory !== null ||
     last.catalog !== null || last.textureReferences !== 0 || last.textures !== 0 || last.actors !== 0 ||
     last.tiles !== 0 || last.faults !== 0) return false;
 const current = r => r?.connection === area.connection && r.generation === area.generation &&
  r.areaId === area.id && r.actorId === trial.actor;
 const {store, requests, wire, transactions, grants} = p;
 if (!current(store) || store.request !== 2 || p.duplicateStore || !positive(store.storeGeneration) ||
     store.price !== 100 || store.gold !== 100000 || check.generation !== store.storeGeneration || p.closed !== true ||
     !Array.isArray(p.commands) || p.commands.length !== commands.length ||
     !p.commands.every((c,i) => current(c) && c.command === commands[i] && valid(c.gold)) ||
     p.commands[0].gold !== trial.startGold || trial.startGold + 50000 !== p.commands[1].gold ||
     !Array.isArray(p.prior) || p.prior.length === 0 || p.prior.includes(p.item) ||
     !Array.isArray(p.first) || !p.first.includes(p.item) ||
     !Array.isArray(requests) || requests.length !== operations.length ||
     !requests.every((r,i) => current(r) && r.sent === true && r.operation === operations[i] &&
       r.storeGeneration === store.storeGeneration && positive(r.requestId) &&
       (i === 0 || r.requestId > requests[i-1].requestId) && valid(r.gold)) ||
     !Array.isArray(wire) || wire.length !== minors.length ||
     !wire.every((r,i) => current(r) && r.sent === true && r.major === 7 && r.minor === minors[i] &&
       (i<4 ? r.value === requests[i].value : i===6 ? r.item === undefined : r.item === p.item)) ||
     wire[4].x !== requests[4].x || wire[4].y !== requests[4].y || wire[4].destination !== 0x7f000000 ||
     wire[0].value !== 1 || wire[1].value !== 0 || wire[2].value === store.tab || wire[3].value !== store.tab ||
     !Array.isArray(transactions) || transactions.length !== 2 ||
     !transactions.every((r,i) => current(r) && r.wireCount === i+5 && r.item === p.item) ||
     !Array.isArray(grants) || !Array.isArray(p.gold)) return false;
 const [buy, sell, close] = requests.slice(4);
 if (p.dragPurchase ? !valid(buy.x) || buy.x >= 10 || !valid(buy.y) || buy.y >= 36 ||
     sell.source?.x !== buy.x || sell.source?.y !== buy.y : buy.x !== 255 || buy.y !== 255) return false;
 if (!positive(check.price) || !positive(check.credit) || !positive(sell.source?.admission) ||
     sell.source.owner !== trial.actor || check.beforeGold !== p.commands[1].gold ||
     requests.slice(0,5).some(r => r.gold !== check.beforeGold) ||
     sell.gold !== check.boughtGold || sell.gold !== buy.gold-check.price ||
     close.gold !== check.soldGold || close.gold !== sell.gold+check.credit ||
     transactions[0].gold !== store.gold+check.price || transactions[1].gold !== transactions[0].gold-check.credit ||
     ![sell,close].every((op,i) => p.gold.some(g => current(g) && g.wireCount === i+5 && g.gold === op.gold)) ||
     ![buy,sell,close].every(({source:s},i) => s?.item === p.item && s.baseItem === 16 &&
       s.channel === ['M','R','M'][i] && (i === 1 || s.owner == null) && valid(s.x) && valid(s.y) &&
       grants.some(g => current(g) && g.item === s.item && g.channel === s.channel &&
         g.wireCount === i+4 && g.x === s.x && g.y === s.y && g.baseItem === 16 &&
         positive(s.admission) && g.admission === s.admission && g.owner === s.owner))) return false;
 if (new Set([buy.source.admission, sell.source.admission, close.source.admission]).size !== 3) return false;
 const {windows, hits, slot, hover, cancel, confirm, source, resold} = check;
 const sequence = [2,1,4+wire[2].value,4+store.tab,slot,15];
 if (p.menuPurchase && !menuProof(p,check,trial.actor,current)) return false;
 if (!p.dragPurchase && !p.menuPurchase) sequence.push(slot,14);
 sequence.push(0);
 const active = n => nativeWindow(n,trial.actor) && n.serial === store.storeGeneration;
 const hasCloth = n => n.items.some(s => s.item === p.item);
 const {held,bagDrag,emptyCell} = check;
 if (p.dragPurchase) {
  const image = held?.drag, sourceRow = held?.items?.find(r => r.slot === slot);
  if (check.cancelledDragCleared !== true || check.captureReleased !== true || check.cancelledDrag?.item !== p.item ||
      check.cancelledDrag.slot !== slot || !positive(check.cancelledDrag.image) ||
      check.cancelledDrag.image === image?.image || !positive(check.cancelledDrag.scene) ||
      confirm || !active(held) || emptyCell?.item !== 0x7f000000 || !valid(emptyCell.x) || !valid(emptyCell.y) ||
      image?.item !== p.item || image.slot !== slot || !positive(image.scene) || image.scene === held.scene ||
      !positive(image.camera) || !positive(image.image) || !valid(image.recipe) || sourceRow?.item !== p.item ||
      image.model !== sourceRow.model || image.camera === held.camera || image.image === sourceRow.image ||
      held.view !== cancel?.view || held.tab !== store.tab || held.page !== 0 ||
      sourceRow.x !== buy.source.x || sourceRow.y !== buy.source.y ||
      !positive(check.bagView) || check.bagView !== check.targetView || check.bagPage !== check.targetPage ||
      check.bagPage !== Math.floor(buy.y/6) || !valid(emptyCell.repoX) || !valid(emptyCell.repoY) ||
      emptyCell.repoX < buy.x || emptyCell.repoX >= buy.x + sourceRow.width ||
      emptyCell.repoY < buy.y || emptyCell.repoY >= buy.y + sourceRow.height || bagDrag?.itemId !== p.item ||
      bagDrag.w !== sourceRow.width || bagDrag.h !== sourceRow.height) return false;
 } else if (held || bagDrag || emptyCell || check.cancelledDrag || check.cancelledDragCleared) return false;
 const prompts = p.dragPurchase || p.menuPurchase ? [cancel] : [cancel,confirm];
 return Array.isArray(hits) && hits.length === sequence.length && hits.every((v,i) => v === sequence[i]) &&
  Array.isArray(windows) && windows.length === 5 && windows.every((n,i) => active(n) &&
    n.tab === (i===3 ? wire[2].value : store.tab) && n.page === (i===1 ? 1 : 0) &&
    (i===0 || n.view > windows[i-1].view) && (i===3 || n.pages > 1 && n.items.length > 0)) &&
  windows[1].items.every(s => !p.first.includes(s.item) &&
    grants.some(g => current(g) && g.wireCount === 1 && g.item === s.item && g.channel === 'M')) &&
  hasCloth(windows[0]) && hasCloth(windows[2]) && hasCloth(windows[4]) && active(hover) &&
  text(hover.labels[2].caption) && positive(hover.labels[2].vertices) &&
  prompts.every(n => nativeWindow(n,trial.actor,true) && n.serial === store.storeGeneration && n.labels[5].caption.includes(String(check.price))) &&
  [hover,...prompts].every(n => n.items.some(s => s.slot === slot && s.item === p.item)) &&
  source?.kind === 'Cell' && source.item === p.item && positive(source.texture) && valid(source.x) && valid(source.y) &&
  (p.menuPurchase || check.destination === 9 || valid(check.destination) && check.destination >= 32) &&
  active(resold) && hasCloth(resold);
}

module.exports = {commands, attach, request, storeSent, receive, verifyStore};
