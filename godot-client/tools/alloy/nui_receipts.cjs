'use strict';

// GodotNui6 only. Keep successful sends and server responses distinct. Never
// put the game packets, window contents or player details in the trial report.
const {isDeepStrictEqual} = require('node:util');
const positive = n => Number.isSafeInteger(n) && n > 0;
const endpoint = '127.0.0.1:5135';
const command = '-native-nui';
const loginProperties = [['CX_ENABLED',1],['cx_cap_itemicon',1],['cx_cap_lookicon',1],['cx_cap_nuirender',1],['cx_cap_modelview',9],
 ['cx_cap_heldpick',2],['cx_cap_heldimage',3],['cx_cap_drag',1],['cx_cap_menu',1],['cx_cap_policy',1]];
const card = 'cx_cap_card';
const installed = [['cx_cap_sky',2],['cx_cap_lut',1]];
const optional = [['cx_cap_palette',1],['cx_cap_nameplate',1],['cx_cap_map',1]];
const mirrorEvents = ['A147','A408','D147','D408','A153','D153','A247','D247'];
const menuIds = ['inspect','away','escape','enter','keypad','withdraw'];
const menuSends = ['menu;inspect','menu;','menu;','menu;enter','menu;keypad'];
const mirrorClearStep = 16 + mirrorEvents.length;
const missingSword = 'item:@look:000100000001000100010000000000000000000000000000000000000000000000000000000000000000010101010101';

const helmLook = '@look:001100000001' + '0000'.repeat(18) + '010203040506';
const shieldLook = '@look:00390000000b' + '0000'.repeat(18) + '010101010101';

// The first pair arrives on open. Later writes follow the numbered check events.
const poseWrites = [[0,'hound_speed',1],[0,'hound_loop',1],[6,'hound_speed',1.5],
 [7,'hound_loop',0],[8,'hound_speed',1],[8,'hound_loop',1]];
const poseForms = [[1,true],[1.5,true],[1.5,false],[1,true]];

function verifyPoseForms(p, trial) {
 const runs = trial.poseForms;
 if (!isDeepStrictEqual(p.poseWrites, poseWrites) || !Array.isArray(runs) || runs.length !== poseForms.length ||
     !positive(runs[0]?.shell) || !positive(runs[0].retired) || runs[0].retired !== trial.beforeMove.retiredHounds) return false;
 return poseForms.every(([rate, loop], i) => {
  const run = runs[i];
  return run?.shell === runs[0].shell && run.retired === runs[0].retired && run.clip === 'ctaunt' &&
     run.rate === rate && run.loop === loop && Number.isFinite(run.start) && Number.isFinite(run.end) && run.start !== run.end;
 });
}

const auraWrites = [[11,'549,352'], [12,''], [13,'548'], [14,'']];

function verifyAura(p, trial) {
 const views = trial.auraForms;
 if (!isDeepStrictEqual(p.auraWrites, auraWrites) || !Array.isArray(views) || views.length !== 4) return false;
 return views.every((v, i) => {
  const rgb = [[0,1,0],null,[1,0,0],null][i];
  return v?.shell === trial.poseForms[0].shell && v.retired === trial.poseForms[0].retired &&
   v.clip === 'ctaunt' && v.rate === 1 && v.loop === true && v.pieces === 4 && v.shellEnabled === v.enabled && v.enabled === (i === 0 ? 0 : 4) &&
   positive(v.firstUse) && positive(v.uses) && v.uses >= v.firstUse + 3 && (!i || v.firstUse > views[i - 1].uses) &&
   Number.isFinite(v.start) && Number.isFinite(v.time) && (v.time === v.start) === (i === 0) &&
   isDeepStrictEqual(v.rows, [[549,352],null,[548],null][i]) && isDeepStrictEqual(v.highlight, rgb) &&
   isDeepStrictEqual(v.tint, rgb ? [...rgb,1] : [1,1,1,1]) && isDeepStrictEqual(v.emission, rgb ?? [0,0,0]);
 });
}

const materialWrites = [[11,'set'],[12,'changed'],[13,'reset']];
function materialInput(step, helmet, wire, stored) {
 if (![11,12,13].includes(step)) return false;
 const value = [step === 11 ? 0.25 : 0.75, 0.5, 0.125, 1];
 const expected = step === 13 ? [] : helmet ?
  [{type:2, name:'helm_003', selector:'metallicness', value}] :
  [{type:1, name:'pmh0_chest001', selector:'specularity', value:step - 10},
   {type:2, name:'pmh0_chest001', selector:'roughness', value}];
 return isDeepStrictEqual(wire, expected) && isDeepStrictEqual(stored, expected);
}

function verifyMaterials(p, trial) {
 if (!isDeepStrictEqual(p?.materialWrites, materialWrites) || !Array.isArray(p.previewInputs) ||
     ![0,3].includes(p.helmetUniforms) || p.previewInputs.length !== 3 + p.helmetUniforms) return false;
 // Equipment disclosure alone does not imply a separate helmet update.
 for (const helmet of [false,true]) {
  const rows = p.previewInputs.filter(row => row.helmet === helmet);
  if (rows.length !== (helmet ? p.helmetUniforms : 3) || !rows.every(({step,wire,stored},i) =>
      step === 11 + i && materialInput(step, helmet, wire, stored))) return false;
 }
 const unchanged = {specular:0, rough:0, metal:0, seededSpecular:0.625, seededRough:0.875, seededMetal:0.375};
 const expected = (specular, rough) => [
  {...unchanged, specular, seededSpecular:specular, rough, seededRough:rough},
  p.helmetUniforms === 3 ? {...unchanged, metal:rough, seededMetal:rough} : unchanged
 ];
 return isDeepStrictEqual(trial?.firstParams, expected(1,0.25)) &&
        isDeepStrictEqual(trial.nextParams, expected(2,0.75)) &&
        isDeepStrictEqual(trial.resetParams, [unchanged, unchanged]);
}

function attach(report, session, connection, Reader, readNuiJson, current) {
 const first = report.serverNuiProof;
 // Rejoin must start with a new connection after the first one closed.
 if (report.endpoint !== endpoint || (first && (!report.serverNuiTravel || !report.serverNuiModelFixture ||
     !first.crossing || first.rejected || !first.released || first.rejoin || connection <= first.connection ||
     session.closed || session.world.nui.windows.size))) throw Error('Unexpected server NUI trial connection');
 const p = {connection, writes:0, sent:0, rangeEvents:0};
 if (first) first.rejoin = p;
 else report.serverNuiProof = p;
 if (report.serverNuiTravel) session.once('closed', () => {
  p.released = session.closed && session.world.nui.windows.size === 0;
 });
 const {world} = session;
 let cardItem, actor, itemImage, backpack, dagger, speaker, sword, swordIcon, swordLook, ground, chest, cloak;
 const groundCreates = new Set();
 const cloakCreates = new Set();
 let mirrorOwner, helmetOwner;
 if (report.serverNuiModelFixture) {
  p.checkValues = [];
  p.poseWrites = [];
  p.auraWrites = [];
 }
 const armorState = () => {
  if (!itemImage) return null;
  const id = (Number.parseInt(itemImage.slice(6), 16) | 0x80000000) >>> 0;
  const item = world.registry.get(id);
  const worn = world.registry.get(actor)?.clientEquipmentSlots?.[2] === id;
  const attached = item?.equipmentOwnerId === actor;
  const stored = item?.inventoryLocationStatus === 'current' && item.inventoryLocation?.channel === 'R' &&
   item.inventoryLocation.ownerId === actor;
  const identity = [item?.nativeLifetime, item?.clientKnownLifetime, item?.inventoryAdmission];
  const sameAdmission = !!backpack && positive(identity[2]) &&
   identity.every((field,i) => field === backpack[i]);
  if (!worn && stored) backpack = identity;
  return {worn, attached, stored, sameAdmission};
 };
 const scoped = () => current() && !session.closed && world === session.world && world.players.size === 1 &&
  report.fixtureRequests === 1 && p.generation === session.areaGeneration && p.areaId === world.areaId &&
  actor === world.localObjectId;
 const owns = (id, token) => {
  const live = world.nui.windows.get(token);
  return live?.id === id && positive(live.serial) && live.serial === p[id];
 };
 const reject = () => {
  p.rejected = true;
  throw Error('Unexpected server NUI trial action or scope');
 };
 const requireStep = (name, allowed) => {
  if (p[name] || !allowed) reject();
  p[name] = true;
 };

 // Check the actual private right-hand slot and its attachment separately.
 // With the inventory closed an unequipped item need not remain disclosed.
 const daggerHeld = () => {
  const item = world.registry.get(dagger);
  return positive(dagger) && world.registry.get(actor)?.clientEquipmentSlots?.[16] === dagger &&
   item?.item?.baseItem === 22 && !item.replicationRemoved && item.equipmentOwnerId === actor;
 };
 // Only observe existing canonical lifetimes. The trial must never admit an item.
 const known = item => world.entityDisclosures.existingToken(item) ?? item?.clientKnownLifetime;
 const witness = item => ({item, known:known(item), native:item?.nativeLifetime, admission:item?.inventoryAdmission});
 const currentSource = source => source?.item && world.registry.get(source.item.id) === source.item &&
  !source.item.replicationRemoved && (source.known == null || known(source.item) === source.known) &&
  source.item.nativeLifetime === source.native && source.item.inventoryAdmission === source.admission;
 // Preserve the chest admission from the first borrow through the NPC reset.
 const chestHeld = () => {
  if (!currentSource(chest) || !positive(chest.admission) || !daggerHeld()) return false;
  const {item} = chest, slot = item.inventoryLocation;
  const matches = world.inventories.get('I')?.entries.filter(row => row.id === item.id || row.slot === 2);
  return item.objectType === 6 && item.item?.baseItem === 16 && item.item.parts?.length === 19 &&
   item.id === ((Number.parseInt(itemImage.slice(6), 16) | 0x80000000) >>> 0) &&
   world.registry.get(actor)?.clientEquipmentSlots?.[2] === item.id && item.equipmentOwnerId === actor &&
   item.inventoryLocationStatus === 'current' && slot?.channel === 'I' && slot.ownerId === actor && slot.slot === 2 &&
   matches?.length === 1 && matches[0].id === item.id && matches[0].slot === 2;
 };
 const swordHeld = () => currentSource(speaker) && currentSource(sword) &&
  speaker.item.areaId === world.areaId && speaker.item.clientEquipmentSlots?.[16] === sword.item.id &&
  sword.item.equipmentOwnerId === speaker.item.id && sword.item.item?.baseItem === 1;
 const observeSword = value => {
  if (!p.npcTarget || !p.daggerHeld || p.swordSource || typeof value !== 'string' || !/^[0-9a-f]{1,8}$/i.test(value)) reject();
  const id = (Number.parseInt(value, 16) | 0x80000000) >>> 0;
  const item = world.registry.get(id);
  if (!p.swordDisclosed || sword.item !== item || !swordHeld()) reject();
  const parts = item.item?.parts;
  const validParts = Array.isArray(parts) && parts.every(n => Number.isInteger(n) && n >= 0 && n <= 0xffff);
  p.swordSource = {
   present:!!item && !item.replicationRemoved, slotMatched:speaker.item.clientEquipmentSlots?.[16] === id,
   ownerBound:item?.equipmentOwnerId === speaker.item.id, baseItem:item?.item?.baseItem ?? -1,
   partCount:validParts ? parts.length : 0, parts:validParts ? parts.slice() : [],
   clientKnownLifetime:positive(sword.known), inventoryAdmission:positive(sword.admission)
  };
  requireStep('actorWearSword', id !== dagger && item.objectType === 6 && validParts && parts.length === 3);
  swordIcon = '@item:' + value;
 };
 // Join each root 55/4 update with both live bindings before the next action.
 // The sixth watch leaves the jar held and releases only the portrait slot.
 const heldIndex = count => count <= 5 ? count : count === 6 ? 5 : count === 7 ? 6 :
  count <= 9 ? 7 : count < mirrorClearStep ? 8 : 9;
 const heldSteps = ['heldInitial','heldConfirmed','heldReleased','heldItem','heldLook','heldModel','heldCleared',
  'heldCloak','heldCloakClear','heldCover'];
 const heldImage = step => ['', 'is_light', '', itemImage, swordLook.slice(5), '@model:jar', '',
  '@item:' + p.cloakId, '', 'is_light'][step];
 const materialOwners = () => currentSource(speaker) && currentSource(helmetOwner) &&
  speaker.item.areaId === world.areaId && speaker.item.clientEquipmentSlots?.[1] === helmetOwner.item.id &&
  helmetOwner.item.equipmentOwnerId === speaker.item.id && helmetOwner.item.item?.baseItem === 17 &&
  helmetOwner.item.item.parts?.[0] === 3;
 const modelCheck = (live, value) => {
  const step = p.checkValues.length + 1;
  if (step >= 11 && step <= 14 && !materialOwners()) reject();
  const checks = live.layout.root.children[0].children.filter(e => e.id === 'check');
  if (p.row || step > mirrorClearStep || value !== (step % 2 === 1) || checks.length !== 1 || checks[0].type !== 'check' ||
      checks[0].value?.bind !== 'check' || live.bindings.get('check') !== value) reject();
  if (step >= 12 && step <= 15 &&
      (p.auraWrites.length !== step - 11 || live.bindings.get('hound_fx') !== auraWrites[step - 12][1])) reject();
  if (step === 1 && p.poseWrites.length !== 2) reject();
  if (step >= 6 && step <= 9) {
   // Each click acknowledges the pose observed after the previous bind.
   const [speed, loop] = poseForms[step - 6];
   if (!p.sampleRestored || live.bindings.get('sample_target') !== 'app:179' ||
       live.bindings.get('hound_pose') !== 'ctaunt' || live.bindings.get('hound_speed') !== speed ||
       live.bindings.get('hound_loop') !== Number(loop)) reject();
  }
  const hold = heldIndex(step - 1);
  const portraitOff = step === 7 || step === 8;
  if (!p.portraitInitial || (portraitOff && !p.portraitOff) || (step > 8 && !p.portraitRestored) ||
      live.bindings.get('portrait_image') !== (portraitOff ? 'is_light' : '@model:portrait') ||
      !p[heldSteps[hold]] || live.bindings.get('heldimg') !== heldImage(hold) ||
      !(step === 1 ? p.heldPick : p.heldPickCleared) ||
      live.bindings.get('heldpick') !== (step === 1 ? 'is_light' : '')) reject();
  if (step === 1) {
   requireStep('check', p.actorWearEmpty && p.dollWearEmpty && p.initialBadSword && p.initialAbsent &&
    p.sampleInitial && p.houndNamed && p.swordInitial && live.bindings.get('sword_target') === swordLook);
  } else if (step === 2) {
   // NUI updates and area replication can arrive in either order. Join them
   // only at the next client action, using the actual current disclosure.
   if (!p.groundTarget || p.groundIcon !== '@' + p.groundTarget ||
       live.bindings.get('sword_target') !== p.groundTarget || live.bindings.get('ground_icon') !== p.groundIcon) reject();
   const id = (Number.parseInt(p.groundTarget.slice(5), 16) | 0x80000000) >>> 0;
   const item = world.registry.get(id);
   ground = witness(item);
   requireStep('groundDisclosed', groundCreates.has(id) && currentSource(ground) && positive(ground.known) &&
    item.id === id && item.objectType === 6 && item.areaId === world.areaId && !item.destroyed &&
    item.item?.baseItem === 1 && item.item.parts?.join() === '61,11,11' &&
    item.equipmentOwnerId == null && item.inventoryLocation == null && ground.admission == null);
   groundCreates.clear();
   dagger = world.registry.get(actor)?.clientEquipmentSlots?.[16];
   if (!p.echoCheck || !p.actorWearShield || !p.playerTarget || !p.npcTarget || !daggerHeld()) reject();
   const equipped = world.registry.get(dagger);
   requireStep('daggerEquipped', equipped?.inventoryLocationStatus === 'current' &&
    equipped.inventoryLocation?.channel === 'I' && equipped.inventoryLocation.ownerId === actor &&
    equipped.inventoryLocation.slot === 16 && positive(equipped.inventoryAdmission) &&
    world.inventories.get('I')?.entries.some(row => row.id === dagger && row.slot === 16) &&
    !world.inventories.get('R')?.entries.some(row => row.id === dagger));
   const helmet = world.registry.get(speaker.item.clientEquipmentSlots?.[1]);
   requireStep('npcHelmet', p.dollWearHelmet && currentSource(speaker) && helmet?.objectType === 6 &&
    helmet.equipmentOwnerId === speaker.item.id && !helmet.replicationRemoved && helmet.item?.baseItem === 17 &&
    helmet.item.parts?.[0] === 3 && positive(known(helmet)) && helmet.inventoryAdmission == null);
   helmetOwner = witness(helmet);
   p.previewInputs = [];
   p.helmetUniforms = 0;
   p.materialWrites = [];
  } else if (step === 3) {
   const previous = world.registry.get(ground.item.id);
   requireStep('groundWithdrawn', p.groundDisclosed && p.groundDeleted &&
    live.bindings.get('sword_target') === p.groundTarget && live.bindings.get('ground_icon') === p.groundIcon &&
    (!previous || (previous === ground.item && previous.replicationRemoved)) &&
    world.entityDisclosures.existingToken(ground.item) == null);
   requireStep('daggerHeld', p.sampleOgre && p.dollWearDagger && daggerHeld());
   const right = speaker?.item?.clientEquipmentSlots?.[16];
   const item = world.registry.get(right);
   sword = witness(item);
   requireStep('swordDisclosed', swordHeld() && item.objectType === 6 && item.item.parts?.length === 3 &&
    positive(sword.known) && sword.admission == null);
  } else if (step === 4) {
   const item = world.registry.get(dagger);
   requireStep('daggerWithdrawn', p.swordRestored && live.bindings.get('sword_target') === swordLook &&
    p.daggerHeld && p.actorWearSword && p.wornIconBound && swordHeld() &&
    world.registry.get(actor)?.clientEquipmentSlots?.[16] === 0x7f000000 &&
    (!item || item.replicationRemoved || (item.item?.baseItem === 22 && item.equipmentOwnerId == null)));
  } else if (step === 5) {
   requireStep('daggerRestored', p.daggerWithdrawn && daggerHeld() && p.actorWearSword && swordHeld());
  } else if (step === 6) {
   chest = witness(world.registry.get(world.registry.get(actor)?.clientEquipmentSlots?.[2]));
   requireStep('chestHeld', p.equippedBound && p.actorWearRestored && p.dollWearCleared &&
    live.bindings.get('doll_wear') === '' && chestHeld());
  } else if (step === 7) {
   requireStep('heldSpare', p.portraitOff && p.heldModel && !p.heldCleared);
   requireStep('chestRetained', p.dollWearChest && live.bindings.get('doll_wear') === itemImage.slice(6) && chestHeld());
  } else if (step === 8) {
   requireStep('heldAfterClear', p.heldSpare && p.heldCleared && !p.portraitRestored);
   requireStep('cloakRequested', p.dollWearRestored && live.bindings.get('doll_wear') === '' && chestHeld() && swordHeld());
  } else if (step === 9) {
   // Join the real area create and the independent server bind before destruction.
   if (!p.cloakId || live.bindings.get('doll_wear') !== p.cloakId) reject();
   const id = (Number.parseInt(p.cloakId, 16) | 0x80000000) >>> 0;
   const item = world.registry.get(id);
   if (!item || !cloakCreates.has(id)) reject();
   cloak = witness(item);
   requireStep('cloakDisclosed', currentSource(cloak) && positive(cloak.known) &&
    item.id === id && item.objectType === 6 && item.areaId === world.areaId && !item.destroyed &&
    item.item?.baseItem === 80 && Array.isArray(item.item.parts) && item.item.parts[0] === 3 &&
    item.equipmentOwnerId == null && item.inventoryLocation == null && cloak.admission == null && chestHeld() && swordHeld());
   cloakCreates.clear();
  } else if (step === 10) {
   const previous = world.registry.get(cloak.item.id);
   requireStep('cloakWithdrawn', p.cloakDisclosed && p.cloakDeleted && live.bindings.get('doll_wear') === p.cloakId &&
    (!previous || (previous === cloak.item && previous.replicationRemoved)) &&
    world.entityDisclosures.existingToken(cloak.item) == null && chestHeld() && swordHeld());
  } else if (step === 11) {
   requireStep('fxRequested', p.cloakCleared && p.fxEmpty && live.bindings.get('actor_fx') === '' &&
    live.bindings.get('actor_target') === 'player' && chestHeld() && swordHeld());
  } else if (step === 12) {
   requireStep('fxRetained', p.fxApplied && p.muted && live.bindings.get('actor_mute') === 1 && live.bindings.get('actor_fx') === '147,408,351,175,243,153,512' &&
    live.bindings.get('actor_target') === 'player' && chestHeld() && swordHeld());
  } else if (step === 13) {
   requireStep('badFxRequested', p.fxCleared && live.bindings.get('actor_fx') === '' && chestHeld() && swordHeld());
  } else if (step === 14) {
   requireStep('badFxRetained', p.badFxReceived && p.unmuted && live.bindings.get('actor_mute') === 0 && p.badFxRefused && live.bindings.get('actor_fx') === '147,295,465,175,513,65000' &&
    live.bindings.get('actor_target') === 'player' && chestHeld() && swordHeld());
  } else if (step === 15) {
   mirrorOwner = witness(world.registry.get(actor));
   requireStep('mirrorRequested', p.badFxCleared && live.bindings.get('actor_fx') === '' &&
    live.bindings.get('actor_target') === 'player' && currentSource(mirrorOwner) && chestHeld() && swordHeld());
   p.mirrorEvents = [];
  } else if (!p.mirrorBound || live.bindings.get('actor_mute') !== 0 || !currentSource(mirrorOwner) || live.bindings.get('actor_target') !== 'player' ||
             live.bindings.get('actor_fx') !== 'all' || p.mirrorEvents.length !== step - 16 ||
             !chestHeld() || !swordHeld()) reject();
  p.checkValues.push(value);
 };

 // The device announces before the area and the first fixture request. Keep
 // only successful sends from this admission, including zero withdrawals.
 const properties = [...loginProperties, ...installed, ...optional].map(([name]) => name);
 properties.push(card, 'cx_version', 'cx_sky_state', 'cx_sky_refused', 'cx_sky_held', 'cx_sky_report');
 p.announcements = [];
 p.updatedProperties = 0;
 const send = session.peer.sendGameMessage.bind(session.peer);
 session.peer.sendGameMessage = async (bytes, ...options) => {
  const major = bytes[1], minor = bytes[2];
  if (bytes[0] === 112 && major === 54 && minor === 72 && report.serverNuiModelFixture) {
   const event = Buffer.from(bytes.buffer, bytes.byteOffset, bytes.byteLength).subarray(3);
   if (event.subarray(0,5).toString('latin1') === 'menu;') {
    const index = p.menuSends?.length;
    if (!scoped() || !p.dragReleased || !owns('drag56',p.dragToken) || index >= menuSends.length ||
        p.menuBinds?.length !== index + 1 || p.checkValues.length !== 12 + index ||
        !event.equals(Buffer.from(menuSends[index]))) reject();
    const result = await send(bytes, ...options);
    if (!scoped() || p.menuSends.length !== index) reject();
    p.menuSends.push(event.toString('latin1'));
    return result;
   }
   if (event.subarray(0,5).toString('latin1') === 'drop;') {
    if (!scoped() || !p.dragBound || p.dragReleased || p.checkValues.length !== 10 ||
        !owns('drag56',p.dragToken) || event.length > 64 || p.drops.length >= 3) reject();
    const body = event.toString('latin1');
    if (!['drop;item_pic;look_pic','drop;item_pic;','drop;look_pic;'].includes(body)) reject();
    const result = await send(bytes, ...options);
    if (!scoped()) reject();
    p.drops.push(body);
    return result;
   }
  }
  if (bytes[0] === 112 && major === 54 && minor === 1 && session.nativeCxDevice && current() && !session.closed) {
   const packet = Buffer.from(bytes.buffer, bytes.byteOffset, bytes.byteLength);
   const name = properties.find(key => packet.length === 20 + key.length &&
    packet.readUInt32LE(3) === packet.length - 1 && packet.readUInt32LE(7) === key.length &&
    packet.subarray(11, 11 + key.length).equals(Buffer.from(key)) &&
    packet.readInt32LE(11 + key.length) === 1 && packet.at(-1) >>> 5 === 3);
   if (name) {
    const owner = session.nativeCxDevice;
    const entry = {name, value:packet.readInt32LE(15 + name.length), login:!!session.nativeCxLogin};
    const result = await send(bytes, ...options);
    if (current() && !session.closed && session.nativeCxDevice === owner) {
     // Capabilities.Refresh repeats the version and includes zero withdrawals.
     // Only the accepted login establishes the set for this connection.
     if (!entry.login) {
      if (!p.versionMessage || name === 'CX_ENABLED' ||
          (name === 'cx_version' && entry.value !== p.versionMessage.value)) reject();
      p.updatedProperties++;
     } else if (name === 'cx_version') {
      if (p.versionMessage || p.announcements.length !== 1 || p.announcements[0].name !== 'CX_ENABLED') reject();
      p.versionMessage = entry;
     } else if (p.announcements.length < 32) p.announcements.push(entry);
     else p.announcementsOverflow = true;
    }
    return result;
   }
  }
  if ((first || p.crossing) && bytes[0] === 112 && (major === 9 || major === 55 || (major === 54 && minor === 72))) reject();
  if (bytes[0] !== 112 || (major !== 9 && major !== 55)) return send(bytes, ...options);
  const r = new Reader(1);
  if (!r.setReadMessage(bytes.subarray(3), bytes.length - 3, 0xffffffff, 1)) reject();
  const text = () => new TextDecoder().decode(r.readCExoString().bytes);
  if (major === 9) {
   p.generation = session.areaGeneration;
   p.areaId = world.areaId;
   actor = world.localObjectId;
   requireStep('chat', minor === 1 && text() === command && positive(actor) && scoped());
  } else {
   if (!p.chat || !scoped() || ![3,4].includes(minor) || r.readInt() !== 1) reject();
   const token = r.readInt(), live = world.nui.windows.get(token);
   if (!live || !owns(live.id, token)) reject();
   if (minor === 4) {
    const bind = text(), value = readNuiJson(r), index = r.readInt();
    if (bind === 'name' && report.serverNuiFocusTrial) {
     if (live.id !== 'root' || index !== -1 || p.editorWrite || p.checkValues.length || typeof value !== 'string' ||
         value.length !== 13 || value.replace('w','') !== 'Native draft') reject();
     p.editorWrite = value;
    }
    if (bind === 'check') {
     if (live.id !== 'root' || !p.initialCheck || !p.caption || p.count !== 2000 || index !== -1) reject();
     if (report.serverNuiModelFixture) modelCheck(live, value);
     else requireStep('check', value === true);
    }
   } else {
    const type = text(), element = text(), index = r.readInt();
    const payload = readNuiJson(r);
    if (type === 'refused' && report.serverNuiModelFixture && Array.isArray(payload) &&
        payload[1] === 'model.missing_sword.vfx') {
     requireStep('badFxRefused', live.id === 'root' && element === 'cx' && index === -1 && payload.length === 4 &&
      payload[0] === 'model' && payload[2] === '147,295,465,175,513,65000' && p.checkValues.length === 13 && p.badFxReceived &&
      payload[3] === "65000: past the 10100 rows of the client's visualeffects.2da");
    }
    if (type === 'refused' && report.serverNuiModelFixture && Array.isArray(payload) &&
        payload[1] === 'model.missing_sword.wear') {
     const route = live.id === 'root' && element === 'cx' && index === -1 && payload.length === 4 && payload[0] === 'model';
     if (payload[2] === 'zz') requireStep('badWearRefused', route && p.actorWearRemoved &&
       p.checkValues.length === 2 && payload[3] === 'neither an @look: string nor a hex object id');
     else requireStep('helmetRefused', route && p.actorWearHelm && p.row && !p.next &&
       helmLook.startsWith(payload[2]) && payload[2].length >= 64 && payload[3] === 'no standalone hand model');
    }
    // Keep the exact CX refusal as evidence and reject it in verify(), so the
    // controlled client can still restore the NPC and retire the session.
    if (type === 'refused' && report.serverNuiModelFixture && p.dollWearChest && live.id === 'root' &&
        element === 'cx' && index === -1 && Array.isArray(payload) && payload.length === 4 &&
        payload[0] === 'model' && payload[1] === 'model.absent.wear') {
     if (payload[2] === itemImage.slice(6) && payload[3] === 'no standalone hand model') p.chestRefused = true;
     else if (p.cloakId && payload[2] === p.cloakId) p.cloakRefused = true;
     else if (p.blankWear && shieldLook.startsWith(payload[2]) && payload[2].length >= 64) p.blankRefused = payload[3];
     else reject();
    }
    if (report.serverNuiFocusTrial && element === 'edit' && ['focus','blur'].includes(type)) {
     if (live.id !== 'root' || index !== -1 || p.checkValues.length) reject();
     (p.editEvents ??= []).push(type);
    }
    if (type === 'open' && live.id === 'root') requireStep('open', element === '_window_' && index === -1);
    if (type === 'range' && live.id === 'root' && element === 'rows') p.rangeEvents++;
    if (type === 'click') {
     if (element === 'row') {
      if (report.serverNuiModelFixture && (!p.actorWearRestored || !p.sampleRestored || !p.dollWearRestored ||
          p.checkValues.length !== mirrorClearStep || !p.mirrorCleared || !currentSource(mirrorOwner) || !p.badFxCleared || !p.fxCleared || live.bindings.get('actor_fx') !== '' ||
          !p.cloakCleared || live.bindings.get('doll_wear') !== '' || !chestHeld() || !swordHeld())) reject();
      requireStep('row', live.id === 'root' && p.echoCheck && index >= 0 && index < p.count);
      p.rowIndex = index;
      if (report.serverNuiModelFixture) p.beforeMove = armorState();
     } else if (element === 'next') {
      requireStep('next', live.id === 'root' && p.replaced && index === -1);
      if (report.serverNuiModelFixture) p.afterRemoval = armorState();
     } else if (element === 'third') {
      requireStep('third', live.id === 'child' && p.toolbar && index === -1);
      if (report.serverNuiModelFixture) p.afterReturn = armorState();
     }
    }
   }
  }
  if (r.messageReadUnderflow() || r.messageReadOverflow()) reject();
  p.writes++;
  const result = await send(bytes, ...options);
  p.sent++;
  return result;
 };

 session.on('message', ({message:m, areaGeneration}) => {
  if (!current()) return;
  if (world.players.size > 1) reject();
  if (report.serverNuiTravel && m.kind === 'client-area') {
   const documents = [...world.nui.windows].map(([token,w]) => ({token, id:w.id, serial:w.serial}))
    .sort((a,b) => a.token - b.token);
   const visit = {areaId:world.areaId, generation:areaGeneration, documents};
   if (first) {
    if (p.entry || documents.length) reject();
    p.entry = visit;
   } else if (p.chat) {
    if (p.crossing || !p.grandchild || areaGeneration !== p.generation + 1 || p.areaId === world.areaId ||
        world.localObjectId !== actor || documents.length !== 4 || p.writes !== p.sent ||
        !documents.every(w => ['root','toolbar','child','grandchild'].includes(w.id) && owns(w.id,w.token))) reject();
    p.crossing = {...visit, actor, sent:p.sent};
   } else if (areaGeneration !== 1 || documents.length) reject();
  }
  if (report.serverNuiModelFixture && m.kind === 'object-updates' && areaGeneration === p.generation && scoped()) {
   for (const row of m.records ?? []) {
    if (helmetOwner && Array.isArray(row.state?.uniforms) && [speaker.item.id, helmetOwner.item.id].includes(row.id)) {
     const helmet = row.id === helmetOwner.item.id, step = p.checkValues.length;
     const wire = row.state.uniforms, stored = (helmet ? helmetOwner : speaker).item.replicated?.uniforms;
     if (!materialOwners() || row.action !== 'update' || row.objectType !== (helmet ? 6 : 5) ||
         !(row.mask & 0x200000) || !materialInput(step, helmet, wire, stored)) reject();
     if (helmet) ++p.helmetUniforms;
     p.previewInputs.push(structuredClone({step, helmet, wire, stored}));
    }
    if (row.id === actor && mirrorOwner) {
     for (const change of row.state?.visualEffects ?? []) {
      if (![147,408,153,247].includes(change.visualId)) continue;
      const event = change.action + change.visualId;
      if (!currentSource(mirrorOwner) || !p.mirrorBound || p.checkValues.length !== 16 + p.mirrorEvents.length ||
          event !== mirrorEvents[p.mirrorEvents.length] || row.objectType !== 5) reject();
      p.mirrorEvents.push(event);
     }
    }
    if (row.objectType !== 6) continue;
    if (p.checkValues.length === 1) {
     if (row.action === 'create' && row.state?.item?.baseItem === 1) groundCreates.add(row.id);
     if (row.action === 'delete') groundCreates.delete(row.id);
     p.groundCreateIds = [...groundCreates];
    } else if (p.checkValues.length === 2 && row.id === ground.item.id && row.action === 'delete') {
     p.groundDeleted = true;
    } else if (p.checkValues.length === 8) {
     if (row.action === 'create' && row.state?.item?.baseItem === 80 && row.state.item.parts?.[0] === 3) cloakCreates.add(row.id);
     if (row.action === 'delete') cloakCreates.delete(row.id);
    } else if (p.checkValues.length === 9 && row.id === cloak.item.id && row.action === 'delete') {
     requireStep('cloakDeleted', p.cloakDisclosed);
    }
   }
  }
  if (m.major !== 55) return;
  if (!p.chat || !scoped() || areaGeneration !== p.generation) reject();
  if (m.minor === 1 && m.kind === 'nui-create') {
   const live = world.nui.windows.get(m.token);
   const allowed = m.id === 'root' ? m.format === 1 && m.layout?.root?.type === 'col' :
    m.id === 'drag56' ? report.serverNuiModelFixture && p.checkValues.length === 10 && m.format === 1 &&
     !m.layout?.root && m.layout?.cx_policy?.bind === 'drag_policy' :
    m.id === 'child' || m.id === 'toolbar' ? p.next && m.format === 1 :
    m.id === 'grandchild' && p.third && m.format === 0 && m.resref === 'godot_nui_jui';
   if (!allowed || p[m.id] || live?.id !== m.id || !positive(live.serial)) reject();
   if (report.serverNuiLookFixture && m.id === 'root') {
    const pictures = m.layout.root.children[0]?.children?.filter(child => child.id === 'look_pic');
    requireStep('lookImage', pictures?.length === 1 && pictures[0].type === 'image' &&
     /^@look:[0-9a-f]{96}$/.test(pictures[0].value));
   }
   if (report.serverNuiModelFixture && m.id === 'root') {
    const pictures = m.layout.root.children[0]?.children?.filter(child => child.id === 'model_pic');
    const pic = pictures?.[0];
    requireStep('modelImage', pictures?.length === 1 && pic.type === 'image' && pic.value === '@model:jar' &&
     pic.width === 64 && pic.height === 64 && pic.cx?.model?.target === 'model:plc_x0_jar' && pic.cx.model.size === '64x64' &&
     pic.cx.model.drag === 1 && pic.cx.model.dragrange === '-45,45' && pic.cx.model.dist === 3 &&
     pic.cx.model.zoom === '1,5' && pic.cx.model.zoomstep === 0.25);
    const missing = m.layout.root.children[0]?.children?.find(child => child.id === 'model_missing');
    requireStep('modelWindowBind', m.layout.cx?.background?.bind === 'echo_check');
    requireStep('missingImage', missing?.value === '@model:absent' &&
     missing.cx?.model?.target?.bind === 'doll_target' && missing.cx.model.size === '32x32' &&
     !Object.hasOwn(missing.cx.model, 'standin'));
    requireStep('dollWearBound', missing.cx.model.wear?.bind === 'doll_wear');
    const portraits = m.layout.root.children[0]?.children?.filter(child => child.id === 'model_portrait');
    const portrait = portraits?.[0], policy = portrait?.cx?.model;
    requireStep('portraitImage', portraits?.length === 1 && portrait.type === 'image' && portrait.cx?.pick === 'is_light' &&
     portrait.value?.bind === 'portrait_image' && portrait.value.default === '@model:portrait' &&
     policy?.target === 'model:nwn_absent_56' &&
     policy.standin === 'po_crimprpht_h' && policy.standinrect === '0,0,256,400' && !Object.hasOwn(policy, 'size'));
    const row = m.layout.root.children[0].children;
    const held = m.layout.cx?.held, picks = row.filter(child => child.id === 'check');
    requireStep('heldPolicy', held?.image?.bind === 'heldimg' && held.confirm === 5000 && held.cursor === 25 &&
     picks.length === 1 && picks[0].type === 'check' && picks[0].cx?.pick?.bind === 'heldpick');
    const itemModel = (key, target) => {
     const images = row.filter(child => child.id === 'model_' + key);
     const image = images[0], model = image?.cx?.model;
     return images.length === 1 && image.type === 'image' && image.value === '@model:' + key &&
      image.width === 24 && image.height === 32 &&
      model?.target?.bind === target && model.size === '48x96' &&
      !Object.hasOwn(model, 'standin');
    };
    const worn = row.filter(child => child.id === 'worn_pic');
    requireStep('wornImage', worn.length === 1 && worn[0].type === 'image' && worn[0].value?.bind === 'worn_icon');
    const hounds = row.filter(child => child.id === 'model_hound');
    const pet = hounds[0]?.cx?.model;
    requireStep('houndImage', hounds.length === 1 && hounds[0].value === '@model:hound' &&
     pet?.target?.bind === 'sample_target' && pet.size === '280x300' && pet.anim?.bind === 'hound_pose' &&
     pet.animspeed?.bind === 'hound_speed' && pet.animloop?.bind === 'hound_loop' && pet.vfx?.bind === 'hound_fx' &&
     pet.yaw === 290 && pet.pitch === 8 && Math.abs(pet.fit - 1.3) < 0.000001 && !Object.hasOwn(pet, 'standin'));
    const helm = row.filter(child => child.id === 'model_helm');
    const equipped = row.filter(child => child.id === 'model_equipped');
    requireStep('helmImage', helm.length === 1 && helm[0].value === '@model:helm' &&
     helm[0].cx?.model?.target === 'item:@look:001100000001' + '0000'.repeat(18) + '010203040506' &&
     helm[0].cx.model.size === '60x60' && !Object.hasOwn(helm[0].cx.model, 'standin'));
    requireStep('equippedImage', equipped.length === 1 && equipped[0].value === '@model:equipped' &&
     equipped[0].cx?.model?.target?.bind === 'equipped_model' && equipped[0].cx.model.size === '72x88' &&
     !Object.hasOwn(equipped[0].cx.model, 'standin'));
    requireStep('swordImage', p.lookImage && itemModel('sword', 'sword_target'));
    const look = row.find(child => child.id === 'look_pic');
    swordLook = 'item:' + look.value;
    requireStep('sampleWear', pet.wear === look.value);
    const checkCard = row.find(child => child.id === 'check')?.cx?.card;
    const itemCard = row.find(child => child.id === 'item_pic')?.cx?.card;
    cardItem = itemCard?.blocks?.[0]?.icon;
    requireStep('cardDeclarations', checkCard?.images?.[0]?.src === 'po_crimprpht_h' &&
     checkCard?.images?.[0]?.crop?.join(',') === '0,0,1,0.78125' && checkCard?.blocks?.[0]?.icon === 'is_light' &&
     look.cx?.card?.blocks?.[0]?.icon === look.value && /^@item:[0-9a-f]{1,8}$/i.test(cardItem) &&
     itemCard.blocks[0].text === '{item.name}' && itemCard.blocks[1]?.text === 'Stack: {item.stack}');
    const placed = row.filter(child => child.id === 'ground_pic');
    requireStep('groundImage', placed.length === 1 && placed[0].type === 'image' && placed[0].value?.bind === 'ground_icon');
    requireStep('missingSwordImage', itemModel('missing_sword', 'actor_target'));
    const preview = row.find(child => child.id === 'model_missing_sword').cx.model;
    requireStep('fxBound', preview.vfx?.bind === 'actor_fx' && preview.vfxmute?.bind === 'actor_mute');
    requireStep('actorWearBound', row.find(child => child.id === 'model_missing_sword').cx.model.wear?.bind === 'actor_wear');
   }
   if (m.id === 'drag56') { p.dragToken = m.token; p.drops = []; p.menuSends = []; p.menuBinds = []; }
   p[m.id] = live.serial;
  } else if (m.minor === 4 && m.kind === 'nui-binds') {
   for (const {token, bind, value} of m.updates) {
    if (bind === 'drag_policy') {
     if (!report.serverNuiModelFixture || !owns('drag56', token) || token !== p.dragToken) reject();
     if (typeof value === 'string') {
      const n = p.menuBinds.length;
      if (!p.dragReleased || p.menuWithdrawn) reject();
      if (value === 'menu.row.1=changed;Changed;is_light;1') {
       requireStep('menuChanged', p.checkValues.length === 17 && n === menuIds.length && p.menuSends.length === menuSends.length);
      } else if (value === 'menu.*=') {
       requireStep('menuWithdrawn', p.menuChanged && p.checkValues.length === 17 && n === menuIds.length && p.menuSends.length === menuSends.length);
      } else {
       const id = menuIds[n];
       if (!id || p.checkValues.length !== n + 12 || p.menuSends.length !== n ||
           value !== `menu.row.1=${id};Inspect;is_light;1\nmenu.row.2=disabled;Unavailable;;0;1\nmenu.open=pointer`) reject();
       p.menuBinds.push(id);
      }
      continue;
     }
     if (!value || Object.keys(value).length !== 3) reject();
     const on = p.checkValues.length === 10;
     requireStep(on ? 'dragBound' : 'dragReleased',
      (on || (p.checkValues.length === 11 && p.dragBound && p.drops.length === 3)) &&
      value['drag.item_pic'] === (on ? 1 : '') && value['drag.look_pic'] === (on ? 1 : '') &&
      value['held.pick.look_pic'] === (on ? p.heldLookName : ''));
     continue;
    }
    if (!p.open || !owns('root', token)) {
     if (report.serverNuiModelFixture &&
         ['actor_mute','actor_fx','actor_wear','doll_wear','actor_target','doll_target','sample_target','worn_icon','hound_pose','hound_speed','hound_loop','hound_fx',
          'sword_target','ground_icon','heldimg','heldpick','portrait_image','material_write'].includes(bind)) reject();
     continue;
    }
    // The next root binding after the NPC weapon must name the same item.
    if (swordIcon && !p.wornIconBound && bind !== 'worn_icon') reject();
    if (report.serverNuiFocusTrial && bind === 'echo_name' && p.editorWrite && value === p.editorWrite)
     p.editorEcho = value;
    if (bind === 'material_write') {
     if (!report.serverNuiModelFixture || !materialOwners()) reject();
     const ack = [p.checkValues.length,value];
     if (!isDeepStrictEqual(ack, materialWrites[p.materialWrites.length])) reject();
     p.materialWrites.push(ack);
    }
    if (bind === 'caption' && value === 'Native open event accepted') p.caption = true;
    if (bind === 'count' && value === 2000) p.count = value;
    if (bind === 'real_icon') requireStep('itemBound', report.serverNuiItemFixture === true &&
     typeof value === 'string' && /^@item:[0-9a-f]{1,8}$/i.test(value));
    if (bind === 'real_icon') {
     itemImage = value;
     if (report.serverNuiModelFixture) requireStep('cardItem', p.cardDeclarations && cardItem === value);
    }
    if (bind === 'portrait_image') {
     if (!report.serverNuiModelFixture || !p.portraitImage || p.row) reject();
     const step = p.checkValues.length;
     if (step === 0) requireStep('portraitInitial', value === '@model:portrait');
     else if (step === 6) requireStep('portraitOff', p.portraitInitial && p.heldModel && value === 'is_light');
     else requireStep('portraitRestored', step === 8 && p.heldAfterClear && value === '@model:portrait');
    }
    if (bind === 'heldpick' || bind === 'heldimg') {
     if (!report.serverNuiModelFixture || !p.heldPolicy || p.row) reject();
     const step = p.checkValues.length;
     if (bind === 'heldpick') {
      if (step === 0) requireStep('heldPick', value === 'is_light');
      else requireStep('heldPickCleared', step === 1 && p.heldPick && value === '');
     } else {
      const hold = heldIndex(step);
      if (![0,1,2,3,4,5,7,8,10,mirrorClearStep].includes(step) || (step === 7 && !p.heldSpare) ||
          (step === 8 && !p.cloakId) || (step === 10 && !p.cloakWithdrawn) ||
          (hold > 0 && !p[heldSteps[hold - 1]])) reject();
      const armor = step === 3 ? armorState() : null;
      if (step === 4) p.heldLookName = value;
      requireStep(heldSteps[hold], value === heldImage(hold) &&
       (step !== 3 || (p.itemBound && p.equippedBound && armor?.worn && armor.attached)));
     }
    }
    if (bind === 'sword_target' && report.serverNuiModelFixture) {
     if (!p.swordImage || p.row) reject();
     if (!p.check) requireStep('swordInitial', value === swordLook);
     else if (p.checkValues.length === 1) {
      if (p.groundTarget || typeof value !== 'string' || !/^item:[0-9a-f]{1,8}$/i.test(value)) reject();
      p.groundTarget = value;
     } else requireStep('swordRestored', p.checkValues.length === 3 && p.groundWithdrawn && value === swordLook);
    }
    if (bind === 'ground_icon' && report.serverNuiModelFixture) {
     if (!p.groundImage || p.groundIcon || p.checkValues.length !== 1 ||
         typeof value !== 'string' || !/^@item:[0-9a-f]{1,8}$/i.test(value)) reject();
     p.groundIcon = value;
    }
    if (bind === 'sample_target' && report.serverNuiModelFixture) {
     if (!p.houndImage || p.row) reject();
     if (!p.check) requireStep('sampleInitial', value === 'app:179');
     else if (p.checkValues.length === 2) requireStep('sampleOgre', p.sampleInitial && value === 'app:127');
     else requireStep('sampleRestored', p.checkValues.length === 5 && p.sampleOgre && value === 'app:179');
    }
    if (bind === 'worn_icon' && report.serverNuiModelFixture) {
     requireStep('wornIconBound', p.wornImage && p.checkValues.length === 3 && p.actorWearSword &&
      value === swordIcon && swordHeld());
    }
    if (bind === 'speaker_seen') {
     requireStep('perceptionReported', p.swordDisclosed && p.checkValues.length === 3 && [0,1].includes(value));
     p.speakerSeen = value;
    }
    if (bind === 'actor_mute') {
     if (!report.serverNuiModelFixture || !p.fxBound || p.row) reject();
     if (!p.check) requireStep('muted', value === 1);
     else requireStep('unmuted', value === 0 && p.muted && p.badFxRequested && p.checkValues.length === 13);
    }
    if (bind === 'actor_fx') {
     if (!report.serverNuiModelFixture || !p.fxBound || p.row) reject();
     if (!p.check) requireStep('fxEmpty', value === '');
     else if (p.checkValues.length === 11) requireStep('fxApplied', p.fxRequested && value === '147,408,351,175,243,153,512');
     else if (p.checkValues.length === 12) requireStep('fxCleared', p.fxRetained && value === '');
     else if (p.checkValues.length === 13) requireStep('badFxReceived', p.badFxRequested && value === '147,295,465,175,513,65000');
     else if (p.checkValues.length === 14) requireStep('badFxCleared', p.badFxRetained && value === '');
     else if (p.checkValues.length === 15) requireStep('mirrorBound', p.mirrorRequested && value === 'all');
     else requireStep('mirrorCleared', p.checkValues.length === mirrorClearStep && p.mirrorBound && p.mirrorEvents.length === mirrorEvents.length && value === '');
    }
    if (bind === 'actor_wear') {
     if (!report.serverNuiModelFixture || !p.actorWearBound) reject();
     if (!p.check) requireStep('actorWearEmpty', value === '');
     else if (p.row && !p.next) requireStep('actorWearHelm', p.actorWearRestored && value === helmLook);
     else if (p.next) requireStep('actorWearCleared', p.actorWearHelm && value === '');
     else if (p.checkValues.length === 1) requireStep('actorWearShield', p.actorWearEmpty && value === shieldLook);
     else if (p.checkValues.length === 2) requireStep('actorWearRemoved', p.actorWearShield && value === 'zz');
     else if (p.checkValues.length === 3) observeSword(value);
     else requireStep('actorWearRestored', p.checkValues.length === 5 && p.actorWearSword && p.dollWearCleared && value === shieldLook);
    }
    if (bind === 'doll_wear' && report.serverNuiModelFixture) {
     if (!p.dollWearBound) reject();
     if (p.row && !p.next) requireStep('blankWear', p.blankRow && value === shieldLook);
     else if (p.next) requireStep('blankUndressed', !p.restoredAbsent && p.blankWear && value === '');
     else if (!p.check) requireStep('dollWearEmpty', value === '');
     else if (p.checkValues.length === 1) requireStep('dollWearHelmet', p.npcTarget && value === helmLook);
     else if (p.checkValues.length === 2) requireStep('dollWearDagger', p.npcHelmet && p.actorWearRemoved &&
      typeof value === 'string' && /^[0-9a-f]{1,8}$/i.test(value) &&
      ((Number.parseInt(value, 16) | 0x80000000) >>> 0) === dagger && daggerHeld());
     else if (p.checkValues.length === 5) requireStep('dollWearCleared', p.daggerRestored && value === '');
     else if (p.checkValues.length === 6) requireStep('dollWearChest', p.chestHeld && value === itemImage.slice(6) && chestHeld());
     else if (p.checkValues.length === 7) requireStep('dollWearRestored', p.chestRetained && value === '' && chestHeld());
     else if (p.checkValues.length === 8) {
      if (!p.cloakRequested || p.cloakId || typeof value !== 'string' || !/^[0-9a-f]{1,8}$/i.test(value)) reject();
      p.cloakId = value;
     } else requireStep('cloakCleared', p.checkValues.length === 10 && p.cloakWithdrawn && value === '' && chestHeld() && swordHeld());
    }
    if (bind === 'actor_target') {
     if (!report.serverNuiModelFixture || !p.missingSwordImage) reject();
     if (!p.check) requireStep('initialBadSword', value === missingSword);
     else if (!p.row) requireStep('playerTarget', p.checkValues.length === 1 && p.initialBadSword && value === 'player');
     else if (p.next && !p.third) requireStep('creatureTarget', p.playerTarget && typeof value === 'string' &&
      /^[0-9a-f]{1,8}$/i.test(value) && ((Number.parseInt(value, 16) | 0x80000000) >>> 0) === actor);
     else requireStep('equipmentTarget', p.third && p.creatureTarget && p.afterReturn?.worn &&
      typeof value === 'string' && /^[0-9a-f]{1,8}$/i.test(value) && value === itemImage.slice(6) &&
      ((Number.parseInt(value, 16) | 0x80000000) >>> 0) !== actor);
    }
    if (bind === 'doll_target') {
     if (!report.serverNuiModelFixture || !p.missingImage) reject();
     if (!p.check) requireStep('initialAbsent', value === 'model:nwn_absent_56');
     else if (!p.row) {
      const id = (Number.parseInt(value, 16) | 0x80000000) >>> 0;
      speaker = witness(world.registry.get(id));
      requireStep('npcTarget', p.checkValues.length === 1 && p.initialAbsent && typeof value === 'string' && /^[0-9a-f]{1,8}$/i.test(value) &&
       id !== actor && currentSource(speaker) && speaker.item.objectType === 5 && speaker.item.areaId === world.areaId);
     }
     else if (!p.next) requireStep('blankRow', p.npcTarget && value === 'app:6');
     else requireStep('restoredAbsent', p.blankRow && p.blankUndressed && value === 'model:nwn_absent_56');
    }
    if (bind === 'hound_fx') {
     const write = [p.checkValues.length, value];
     if (!report.serverNuiModelFixture || !p.houndImage || p.row ||
         !isDeepStrictEqual(write, auraWrites[p.auraWrites.length])) reject();
     p.auraWrites.push(write);
    }
    if (bind === 'hound_speed' || bind === 'hound_loop') {
     if (!report.serverNuiModelFixture || !p.houndImage || p.row) reject();
     const write = [p.checkValues.length, bind, value];
     if (!isDeepStrictEqual(write, poseWrites[p.poseWrites.length])) reject();
     p.poseWrites.push(write);
    }
    if (bind === 'hound_pose') {
     if (!report.serverNuiModelFixture || !p.houndImage) reject();
     if (!p.row) requireStep('houndNamed', value === 'ctaunt');
     else if (!p.next) requireStep('houndIdle', p.houndNamed && value === '1');
     else requireStep('houndRestored', p.houndIdle && value === 'ctaunt');
    }
    if (bind === 'equipped_model') requireStep('equippedBound', report.serverNuiModelFixture && p.itemBound &&
     itemImage === '@' + value);
    if (bind === 'check' && value === false && !p.check) p.initialCheck = true;
    if (bind === 'echo_check' && value === true && p.check) p.echoCheck = true;
   }
  } else if (m.minor === 2 && m.kind === 'nui-destroy' && p.dragToken && m.token === p.dragToken) {
   requireStep('dragDestroyed', p.dragReleased && p.menuWithdrawn && p.checkValues.length === 18 && !world.nui.windows.has(m.token));
  } else if (m.minor === 5 && m.kind === 'nui-layout' && m.element === 'replace') {
   requireStep('replaced', p.row && owns('root', m.token) && m.layout?.id === 'replaced' &&
    m.layout.type === 'label' && m.layout.value === 'Native group replacement accepted');
  }
 });
}

const lightClips = new Map([[175,'white_15m'], [243,'low_light_vision'], [153,'blue_5m']]);

function verifyColorPulse(pulse, primary) {
 if (!positive(pulse?.samples) || pulse.samples < 2 ||
     !isDeepStrictEqual(pulse.first, primary === 0 ? [1,0,0] : [0,0,1])) return false;
 const rgb = pulse.last;
 return Array.isArray(rgb) && rgb.length === 3 && rgb.every(Number.isFinite) &&
    Math.abs(rgb[primary] - 1) <= 1e-6 && Math.abs(rgb[1] - rgb[2 - primary]) <= 1e-6 &&
    rgb[1] > 0.001 && rgb[2 - primary] > 0.001 && Math.max(rgb[1], rgb[2 - primary]) <= 1.000001;
}

// A never-attached world light may lack a shell. All existing world shells must survive.
function verifyListedLights(base, fx, reset, bad, done) {
 const world = base?.worldLightShells;
 if (!Array.isArray(world) || world.length === 0 || !world.every(positive) || new Set(world).size !== world.length) return false;
 const shells = new Set(world);
 for (const [actor, rows, retired] of [[base,[],0], [fx,[175,243,153],0], [reset,[],3], [bad,[175],3], [done,[],4]]) {
  if (actor?.retiredListedLights !== retired || !isDeepStrictEqual(actor.worldLightShells, world) ||
      !Array.isArray(actor.listedLights) || actor.listedLights.length !== rows.length) return false;
  for (const [i,row] of rows.entries()) {
   const light = actor.listedLights[i], attached = i === rows.length - 1;
   if (light?.row !== row || light.model !== 'fx_light_clr' || light.clip !== lightClips.get(row) ||
       light.attached !== attached || light.detached !== !attached || !positive(light.lightParts) ||
       !positive(light.shell) || shells.has(light.shell)) return false;
   shells.add(light.shell);
  }
 }
 return true;
}

// Check the private wizard's actual physical effects against CX's ordered
// preview writes, scene objects and releases across each server change.
function verifyShieldClips(actor, retired, shield) {
 const runs = actor?.modelClips;
 if (!Array.isArray(runs) || actor.retiredClipRiders !== retired) return false;
 if (!shield) return runs.length === 0;
 return runs.length === 2 && positive(runs[0]?.shell) && runs[1]?.shell === runs[0].shell &&
    ['impact', 'duration'].every((name,i) => runs[i].authored === name && runs[i].played === true &&
      runs[i].clip === name && Number.isFinite(runs[i].length) &&
      Math.abs(runs[i].length - [0.966667,1][i]) < 1e-5);
}

function verifyMirror(stages, initial) {
 const order = [[175,243], [175,243,147], [175,243,147,408], [175,243,408],
                [175,243], [175,243,153], [175,243], [175,243,247], [175,243], [175,243]];
 const lights = new Map([...lightClips, [247, null]]);
 if (!Array.isArray(stages) || stages.length !== order.length || initial.mirrored !== null ||
     initial.retiredMirrorObjects !== 0) return false;
 const owners = new Map(), shells = new Set();
 let prior = initial;
 for (const [step, expected] of order.entries()) {
  const {rows, actor} = stages[step] ?? {};
  const clear = step === order.length - 1, shield = expected.includes(147), glow = expected.includes(408);
  const blue = expected.includes(153), append = step === 1 || step === 2 || blue || expected.includes(247);
  if (actor?.colorPulse !== null || !verifyShieldClips(actor, step < 3 ? 2 : 3, shield)) return false;
  if (!Array.isArray(rows) || rows.length !== expected.length || actor?.kind !== 'Player' ||
      actor.rendered !== true || actor.originalCreature !== false || actor.effects !== (clear ? '' : 'all') ||
      actor.texture !== initial.texture || actor.viewIndex !== initial.viewIndex || actor.retired !== initial.retired ||
      actor.pieces !== initial.pieces || actor.live !== initial.live || actor.effectRows !== initial.effectRows ||
      !positive(actor.uses) || actor.uses <= prior.uses + 3 || actor.mounted !== shield || actor.releasedEffect !== !shield ||
      !Array.isArray(actor.extras) || actor.extras.length !== Number(shield) || (shield && actor.extras[0] !== 'vdr_eleshield') ||
      actor.retiredMirrorObjects !== [0,0,0,3,5,5,8,8,11,13][step] ||
      !Array.isArray(actor.lightStates) || actor.lightStates.length !== (clear ? 0 : expected.filter(row => lights.has(row)).length) ||
      (glow ? !Array.isArray(actor.shiftWrite) || actor.shiftWrite.join() !== '0.25,0.25,1,0.5' : actor.shiftWrite !== null) ||
      (clear ? actor.mirrored !== null || actor.listedRows !== null :
       !Array.isArray(actor.mirrored) || actor.mirrored.length !== expected.length ||
       !Array.isArray(actor.listedRows) || actor.listedRows.length !== expected.length)) return false;
  // CX composed the scaled, raised and rotated object in its own GUI scene.
  // The original placement still has unit scale and zero height.
  if (shield) {
   const pose = actor.effectPose;
   if (!Array.isArray(pose) || pose.length !== 6 || !pose.every(Number.isFinite) ||
       ![2.2,1.5,1,0,0,2.2].every((v,i) => Math.abs(pose[i]-v) < 1e-5)) return false;
  } else if (actor.effectPose !== null) return false;
  for (const [i, row] of expected.entries()) {
   const source = rows[i], light = lights.has(row);
   const attached = row === (blue ? 153 : 175);
   if (source?.row !== row || !positive(source.id) || source.shown !== 1 || source.lasting !== 1 ||
       source.source !== 0x7f000000 || source.node !== 'handconjure' || source.count !== 1 ||
       !Array.isArray(source.keys) || source.keys.length !== 1 || source.keys[0] !== 0 ||
       source.scope !== 0 || source.declaredBytes !== 640 || source.hasMap !== true ||
       source.light !== light || source.attached !== (light ? Number(attached) : null)) return false;
   if (!owners.has(row)) owners.set(row,source.id);
   if (owners.get(row) !== source.id || new Set(owners.values()).size !== owners.size) return false;
   if (clear) continue;
   const item = actor.mirrored[i];
   if (actor.listedRows[i] !== row || item?.row !== row || item.id !== source.id ||
       item.shifted !== (row === 408) || item.declared !== (row !== 408) ||
       item.model !== (light ? 'fx_light_clr' : row === 147 ? 'vdr_eleshield' : null) ||
       item.clip !== (light ? lights.get(row) : row === 147 ? 'impact' : null) ||
       (row === 147 && (item.shell !== actor.modelClips[0].shell ||
         (step === 2 && !isDeepStrictEqual(actor.modelClips,prior.modelClips)))) ||
       item.attached !== (row === 175 || row === 147 || row === 153) || item.detached !== (row === 243 || row === 247)) return false;
   if (row === 247 && (item.requested !== 'darkness' || item.runs !== 0 || item.missing !== true)) return false;
   if (light) {
    // mirrored records admission. The new equal-priority blue light detaches
    // white in place, and removing blue must restore white when CX rebuilds the effect set.
    const current = actor.lightStates[i];
    if (current?.id !== source.id || current.shell !== item.shell ||
        current.attached !== attached || current.detached !== !attached) return false;
   }
   if (row === 408) {
    if (item.transform !== null) return false;
   } else {
    const t = item.transform;
    const sourcePose = light ? [1,0,0] : [2.2,1.5,90];
    if (!Array.isArray(t) || t.length !== 7 || !t.every(Number.isFinite) ||
        t[0] !== sourcePose[0] || t[1] !== sourcePose[1] || t[4] !== sourcePose[2] ||
        t[2] !== t[0] || t[3] !== t[1] ||
        Math.abs(t[5] - (light ? 0 : Math.SQRT1_2)) > 1e-6 ||
        Math.abs(t[6] - (light ? 1 : Math.SQRT1_2)) > 1e-6) return false;
   }
   if (row === 408) {
    if (item.shell !== 0) return false;
   } else if (!positive(item.shell)) return false;
   else if (append && i < prior.mirrored.length) {
    // An append keeps previous objects. Removing a row releases the whole set.
    if (item.shell !== prior.mirrored[i].shell) return false;
   } else {
    if (shells.has(item.shell)) return false;
    shells.add(item.shell);
   }
  }
  prior = actor;
 }
 return true;
}

// The listed shield and the mirrored one must each own a duration voice.
// The physical shield on the player has its own lifetime and sound ID.
function verifyAudio(audio, mirror) {
 const names = ['sdr_eleshield','sdr_eleshieldlp'];
 const steps = ['effects','bad effect','release shield','mirror','add shield','add glow',
  'drop shield','drop glow','add blue light','drop blue light','add darkness','drop darkness','clear mirror'];
 const seen = [];
 let world;
 for (const [i,key] of steps.entries()) {
  const sample = audio?.[key], active = i === 1 || i === 4 || i === 5;
  const count = i === 0 ? 0 : i < 4 ? 1 : 2;
  if (sample?.driver !== 'Dummy' || !Array.isArray(sample.history) || sample.history.length !== count ||
      !Array.isArray(sample.loops) || !Array.isArray(sample.clips) || sample.clips.length !== (active ? 2 : 0)) return false;
  for (const [j,r] of sample.history.entries()) {
   if (r?.row !== 147 || r.impactName !== names[0] || r.loopName !== names[1] ||
       !positive(r.impact) || !positive(r.loop) || r.impact >= r.loop ||
       r.released !== (!active || j !== count - 1)) return false;
   if (!seen[j]) seen.push(r);
   if (r.impact !== seen[j].impact || r.loop !== seen[j].loop || (j && r.impact <= seen[j-1].loop)) return false;
  }
  if (!active) {
   if (sample.loops.length) return false;
   continue;
  }
  if (!sample.clips.every((c,j) => c?.name === names[j] && positive(c.resource) && c.channels === 1 &&
      Number.isFinite(c.seconds) && c.seconds > 0) || sample.clips[0].resource === sample.clips[1].resource) return false;
  const preview = sample.loops.find(v => v?.id === seen[count-1].loop);
  if (preview?.effectId !== 0 || preview.name !== names[1] || preview.resourceId !== sample.clips[1].resource ||
      preview.duration !== sample.clips[1].seconds || preview.profile?.loop !== true ||
      preview.profile.positional !== true || preview.profile.priority !== 11 ||
      !['playing','parked'].includes(preview.stage) || preview.playing !== (preview.stage === 'playing') ||
      !Array.isArray(preview.position) || preview.position.length !== 3 || !preview.position.every(n => n === 0)) return false;
  if (sample.loops.length !== count) return false;
  if (count === 2) {
   const source = sample.loops.find(v => v?.effectId === mirror[i-3].rows[2].id);
   if (!positive(source?.id) || source.name !== names[1] || source.resourceId !== preview.resourceId ||
       source.stage !== 'playing' || source.playing !== true || source.profile?.loop !== true ||
       seen.some(r => source.id === r.impact || source.id === r.loop) || (world && world !== source.id)) return false;
   world = source.id;
  }
 }
 return true;
}

// Original CX draws the pickup before a server confirmation. Both model
// cases use the same held key. Only the portrait's window binding changes.
function followsPointer(trial, phase, image, hit) {
 if (!Number.isSafeInteger(image.x) || !Number.isSafeInteger(image.y) || !positive(image.reads) ||
     image.inputX !== image.x || image.inputY !== image.y || typeof image.window !== 'boolean') return false;
 if (trial.editor || image.window)
  return image.window && isDeepStrictEqual(trial.windowPixels?.[phase], [image.x,image.y]);
 return image.x === Math.trunc(hit.x) && image.y === Math.trunc(hit.y);
}

function verifyDrag(p,trial) {
 const drag = trial?.drag, carried = trial?.dragCarry, points = trial?.receipt?.probe?.points;
 if (!positive(p.drag56) || !positive(p.dragToken) || p.drag56 === p.root ||
     p.dragBound !== true || p.dragReleased !== true || p.dragDestroyed !== true ||
     !Array.isArray(p.drops) || p.drops.length !== 3 || p.drops[0] !== 'drop;item_pic;look_pic' ||
     p.drops[1] !== 'drop;look_pic;' || p.drops[2] !== 'drop;item_pic;' ||
     !Array.isArray(drag) || drag.length !== 4 || drag.join(',') !== 'click,drop,escape,focus' ||
     trial.dragClosed !== true || trial.dragReleased?.active !== false || trial.dragReleased.declarations !== 2 ||
     trial.dragReleased.picks !== 2 || trial.dragCleared?.active !== false ||
     trial.dragCleared.declarations !== 0 || trial.dragCleared.picks !== 1) return false;
 for (const action of ['drop','escape','focus']) {
  const look = action === 'escape';
  const from = look ? 'look_pic' : 'item_pic', to = look ? 'item_pic' : 'look_pic';
  const rec = carried?.[action], image = rec?.image, dest = points?.[to];
  if (!dest || rec?.from !== from || rec.to !== to || image?.active !== true || image.pending !== false ||
      image.kind !== (look ? 'Look' : 'Item') || image.name !== (look ? p.heldLookName : '@item:' + trial.armorNpc.wear) ||
      image.cursor !== 25 || !followsPointer(trial,'drag ' + action,image,dest) ||
      !positive(image.vertices)) return false;
 }
 return true;
}

function verifyCards(p, trial) {
 const hidden = trial.cardsHidden;
 if (p.cardItem !== true || p.cardDeclarations !== true || !hidden || hidden.attached !== false ||
     hidden.count !== 3 || hidden.icons !== 0 || hidden.looks !== 0 || hidden.floats !== 0 || hidden.images !== 0 ||
     ![trial.receipt?.probe?.cards,trial.resumed?.probe?.cards].every(c =>
      c?.attached === true && c.count === 3 && c.looks === 1)) return false;
 for (const id of ['check','look_pic','item_pic']) {
  const card = trial.cards?.[id];
  if (!card || card.attached !== true || card.key !== id || card.count !== 3 || card.looks !== 1 ||
      !positive(card.floats) || !positive(card.text) || !positive(card.images) || card.floats <= card.images ||
      card.slots !== (id === 'check' ? 2 : 1) || card.images < 48 * card.slots ||
      card.icons !== (id === 'check' ? 2 : 0)) return false;
  if (id === 'item_pic' && (card.named !== true || card.stacked !== true)) return false;
 }
 return true;
}

function verifyMenus(p, trial) {
 const menus = trial.menus;
 if (!trial.menuKeys || Object.keys(trial.menuKeys).length !== 3 ||
     !['escape','enter','keypad'].every((id,i) => positive(trial.menuKeys[id]) &&
      trial.menuKeys[id] === menus?.[id]?.keys?.[i] && trial.menuKeys[id] === menus?.inspect?.keys?.[i])) return false;
 if (p.menuChanged !== true || trial.menuHeld !== true || trial.menuReplacement !== true ||
     trial.menuStaleRelease !== false || p.menuWithdrawn !== true || !Array.isArray(p.menuBinds) || !Array.isArray(p.menuSends) ||
     p.menuBinds.length !== menuIds.length || p.menuSends.length !== menuSends.length ||
     !p.menuBinds.every((id,i) => id === menuIds[i]) || !p.menuSends.every((v,i) => v === menuSends[i]) ||
     !Array.isArray(trial.menuReleases) || trial.menuReleases.length !== menuIds.length ||
     !trial.menuReleases.every((id,i) => id === menuIds[i]) ||
     trial.menuFocusReleased !== true || trial.menuDisabled !== true || trial.menuWithdrawn !== true || trial.menuHidden !== true ||
     !menus || Object.keys(menus).length !== menuIds.length) return false;
 for (const id of menuIds) {
  const m = menus[id];
  if (!m || m.open !== true || m.modal !== true || m.attached !== true || m.first !== id || m.count !== 2 || m.grabbed !== false ||
      m.icon !== 'is_light' || m.disabled !== true || m.pointer !== true || !positive(m.popupFloats) ||
      !positive(m.x) || !Number.isSafeInteger(m.top) || m.top < 0 || !positive(m.bottom) || m.bottom <= m.top ||
      !Array.isArray(m.keys) || m.keys.length !== 3 || !m.keys.every(positive) || new Set(m.keys).size !== 3) return false;
 }
 return [trial.receipt?.probe?.menu,trial.resumed?.probe?.menu].every(m =>
  m?.open === false && m.attached === true && m.modal === false && m.count === 0);
}

function verifyLogin(p) {
 const caps = p?.announcements;
 const version = p?.versionMessage;
 if (!Array.isArray(caps) || p.announcementsOverflow || version?.name !== 'cx_version' ||
     // The v16 project used the SDK's default assembly version. CX packs an
     // unrecognised build suffix as zero. The v18 project pins v0.18.6.
     version.login !== true || ![0, 1000000, 16005, 16006, 18006].includes(version.value) ||
     new Set(caps.map(entry => entry?.name)).size !== caps.length) return false;
 const expected = [...loginProperties, [card, version.value === 18006 ? 10 : 9]];
 if (version.value === 18006) expected.push(...installed);
 const allowed = [...expected, ...optional];
 return expected.every(([name]) => caps.some(entry => entry?.name === name)) &&
  caps.every(entry => entry?.login === true &&
   allowed.some(([name,value]) => entry.name === name && entry.value === value));
}

function verifyVisits(report, trial, p) {
 if (!report.serverNuiTravel)
  return report.areas?.length === 1 && !p.crossing && !p.rejoin && !trial?.firstRelease && !trial?.visits?.length;
 const back = p.rejoin, crossing = p.crossing, visits = trial?.visits;
 if (!report.serverNuiModelFixture || !verifyLogin(p) || !p.released || !back?.released || back.rejected || back.chat ||
     back.sent !== 0 || back.writes !== 0 || !verifyLogin(back) ||
     !isDeepStrictEqual(p.versionMessage,back.versionMessage) || !crossing || crossing.sent !== p.sent ||
     !positive(back.connection) || back.connection <= p.connection || report.areas?.length !== 3 ||
     !Array.isArray(visits) || visits.length !== 3 || !visits.every((v,i) => {
      const area = report.areas[i];
      const owner = i === 2 ? back : p;
      const initial = owner.announcements.length + 1;
      return positive(v?.connection) && v.connection === area?.connection && positive(v.generation) &&
       v.generation === area.generation && positive(v.area_id) && v.area_id === area.id &&
       positive(v.actor) && v.device?.connection === v.connection && positive(v.device.session) &&
       Number.isSafeInteger(v.device.properties) && v.device.properties >= initial &&
       v.device.properties <= initial + owner.updatedProperties && v.retired === i && v.pending === 0 &&
       v.transport?.connection === v.connection && v.transport.native_only === true &&
       v.transport.closed === false && v.transport.pending === 0;
     })) return false;
 if (report.serverNuiReadoutTrial) {
  // Keep only CX's draw, live reply and ownership facts. No timing samples.
  if (!visits.every(v => v.device.pingRetired === false &&
      isDeepStrictEqual(v.device.readout,{bound:true,drawn:true,worker:true,reply:true})) ||
      !isDeepStrictEqual(trial.readoutReleases,[
       {retired:true,readout:null,connection:-1},{retired:true,readout:null,connection:-1}])) return false;
 }
 const [a,b,c] = visits, docs = crossing.documents;
 if (!Array.isArray(docs) || docs.length !== 4 || new Set(docs.map(doc => doc.token)).size !== 4 ||
     new Set(docs.map(doc => doc.id)).size !== 4 || !docs.every(doc => positive(doc.token) &&
       ['root','child','toolbar','grandchild'].includes(doc.id) && doc.serial === p[doc.id])) return false;
 if (![a,b].every(v => v.connection === p.connection && v.actor === crossing.actor &&
     v.windows === 4 && v.jui === 1 && isDeepStrictEqual(v.documents,docs) && v.messages === trial.resumed.messages &&
     positive(v.uses) && positive(v.jar) && positive(v.creature) && positive(v.run?.shell) &&
     v.run.clip === 'ctaunt' && v.run.retired === v.retiredModels && v.run.rows === null)) return false;
 const before = trial.resumed.probe;
 return positive(a.trigger) && a.trigger_pick?.id === a.trigger && Array.isArray(a.trigger_pick.destination) &&
  a.trigger_pick.destination.length === 3 && a.trigger_pick.destination.every(Number.isFinite) &&
  a.uses === before.houndUses && a.retiredModels === before.houndRetired && a.run.shell === before.sampleRun?.shell &&
  a.jar === before.jarTexture && a.creature === before.houndTexture && a.submitted === trial.resumed.submitted &&
  a.slots === 8 && b.slots === a.slots && a.transport.sent === p.sent - 1 && positive(a.transport.received) &&
  isDeepStrictEqual(a.transport,b.transport) && a.device.session === b.device.session &&
  b.device.properties >= a.device.properties &&
  a.area_id !== b.area_id && b.area_id === crossing.areaId &&
  b.generation === a.generation + 1 && b.generation === crossing.generation &&
  b.submitted > a.submitted && b.uses > a.uses + 1 && b.retiredModels === a.retiredModels + 1 &&
  b.creature !== a.creature && b.jar !== a.jar && b.run.shell !== a.run.shell &&
  isDeepStrictEqual(trial.firstRelease,{retired:2, faults:0, nui:null, connection:-1}) &&
  trial.choosers?.length === 2 && trial.choosers.every((chooser,i) => chooser?.play === true &&
   chooser.stale === true && chooser.retired === true && chooser.connection === (i ? c : a).connection) &&
  c.connection === back.connection && c.device.session !== a.device.session && c.windows === 0 &&
  c.jar === 0 && c.creature === 0 && c.submitted === 0 && c.device.held === 0 &&
  c.messages === 0 && c.slots === 0 && c.jui === 0 && c.run === null && c.uses === 0 &&
  c.retiredModels === 0 && c.transport.sent === 0 && c.transport.received === 0 &&
  isDeepStrictEqual(c.documents,[]) && isDeepStrictEqual(back.entry,{generation:c.generation,areaId:c.area_id,documents:[]}) &&
  trial.retirement?.retired === 3 && trial.retirement.faults === 0;
}

function verifyHeld(p, trial) {
 if (!verifyLogin(p)) return false;
 const flags = ['heldPolicy','heldInitial','heldPick','heldConfirmed','heldPickCleared','heldReleased',
  'heldItem','heldLook','heldModel','heldCleared','heldSpare','heldAfterClear','heldCloak','heldCloakClear','heldCover',
  'portraitInitial','portraitOff','portraitRestored'];
 if (!flags.every(k => p?.[k] === true) || !/^@look:[0-9a-f]{96}$/.test(p.heldLookName) ||
     !/^[0-9a-f]{1,8}$/.test(trial?.armorNpc?.wear)) return false;
 const points = trial.receipt?.probe?.points;
 if (!points || trial.hits?.[0]?.id !== 'check') return false;
 const steps = [
  ['unanswered','Resref','is_light'], ['expired','None',''],
  ['pending','Resref','is_light'], ['watch','Resref','is_light'],
  ['borrow','None',''], ['withdraw','Item','@item:' + trial.armorNpc.wear],
  ['return dagger','Look',p.heldLookName], ['clear dagger','Model','@model:jar'],
  ['borrow armor','Model','@model:jar'], ['clear armor','None',''], ['borrow cloak','Item','@item:' + p.cloakId],
  ['withdraw cloak','Item','@item:' + p.cloakId], ['clear cloak','None',''],
  ['clear mirror','Resref','is_light'], ['before cover','Resref','is_light'], ['after cover','Resref','is_light']
 ];
 for (const [phase,kind,name] of steps) {
  const point = phase === 'unanswered' || phase === 'expired' ? points.model_portrait :
   phase.endsWith(' cover') ? points.third : points.check;
  if (!point || !Number.isFinite(point.x) || !Number.isFinite(point.y) || point.x <= 0 || point.y <= 0) return false;
  const sample = trial.held?.[phase], active = kind !== 'None';
  if (!sample || !Number.isSafeInteger(sample.sincePress) || sample.sincePress < 0 ||
      sample.kind !== kind || sample.name !== name || sample.active !== active ||
      sample.pending !== (phase === 'pending' || phase === 'unanswered') || sample.cursor !== (active ? 25 : -1) ||
      !followsPointer(trial,phase,sample,point) || !Number.isSafeInteger(sample.requested) ||
      !Number.isSafeInteger(sample.selected) || sample.selected < 0 ||
      (active ? sample.selected !== 25 : sample.selected === 25) || sample.slots !== (phase === 'clear armor' ? 7 : 8)) return false;
  if (active && phase !== 'clear dagger' && phase !== 'withdraw cloak' ? !positive(sample.vertices) : sample.vertices !== 0) return false;
  if ((phase === 'clear dagger' || phase === 'borrow cloak') && !positive(sample.portraitTexture)) return false;
  if ((phase === 'borrow armor' || phase === 'clear armor') && sample.portraitTexture !== 0) return false;
 }
 const {unanswered, expired, covered} = trial.held;
 return positive(unanswered.submitted) && positive(expired.submitted) && expired.submitted > unanswered.submitted &&
  unanswered.sincePress < 5000 && expired.elapsed === expired.sincePress && expired.elapsed >= 5000 &&
  Number.isSafeInteger(covered?.sincePress) && covered.sincePress >= trial.held['before cover'].sincePress &&
  covered.sincePress <= trial.held['after cover'].sincePress &&
  covered?.active === false && covered.pending === false && covered.kind === 'None' && covered.name === '' &&
  covered.cursor === -1 && covered.vertices === 0 && covered.x === trial.held['before cover'].x && covered.y === trial.held['before cover'].y;
}

function verify(report, value) {
 const p = report.serverNuiProof, trial = value?.alloy_live_check, last = trial?.final, area = report.areas?.[0];
 if (report.serverNuiModelFixture) {
  if (report.serverNuiFocusTrial) {
   if ((p?.versionMessage?.value === 18006 && (trial?.editorHudPresses !== 2 || trial?.modelInput?.hudCancelled !== true)) ||
       !isDeepStrictEqual(p?.editEvents,['focus','blur']) || typeof p.editorWrite !== 'string' ||
       p.editorWrite.length !== 13 || p.editorWrite.replace('w','') !== 'Native draft' || p.editorEcho !== p.editorWrite ||
       !isDeepStrictEqual(trial?.editor,{focused:true, binding:90, down:false, blocked:true, captured:true,
        moved:false, released:true, restored:true, escape:true, enter:true, keypad:true})) return false;
   let previous = 0;
   for (const [key,field,serverWindows] of [['pregame','show_pregenerated',0],['playing','client/block_gameplay_input_in_options',4]]) {
    const local = trial.config?.[key];
    if (!Number.isSafeInteger(local?.view) || local.view <= previous || typeof local.before !== 'boolean' ||
        !isDeepStrictEqual(local,{field, view:local.view, before:local.before, preview:!local.before,
         restored:local.before, stale:true, serverWindows})) return false;
    previous = local.view;
   }
   if (!isDeepStrictEqual(trial.utility,{edited:true,cancelled:true,parent:trial.config.pregame.view,licences:true})) return false;
   const water = trial.settingWater;
   if (typeof water?.before !== 'boolean' || !positive(water.id) || water.id !== water.restoredId ||
       water.preview !== !water.before || water.restored !== water.before) return false;
  } else if (trial?.editor || trial?.config || trial?.utility || trial?.settingWater) return false;
  const model = trial?.model, seen = trial?.receipt?.probe;
  const resumed = trial?.resumed?.probe;
  const input = trial?.modelInput;
  if (!verifyMaterials(p, trial) || !verifyHeld(p, trial) || !verifyDrag(p,trial) || !verifyMenus(p,trial) || !verifyCards(p,trial)) return false;
  const skin = trial.skin;
  if (!skin || !positive(skin.bytes) || !Number.isFinite(skin.size) || skin.size <= 0 ||
      typeof skin.source !== 'string' || !skin.source.includes('.ttf') ||
      ![seen?.skin,resumed?.skin].every(s => s?.size === skin.size && s.bytes === skin.bytes && s.source === skin.source)) return false;
  if (input?.hit !== 'model_pic' || input.spot !== true || input.wheels !== 1 ||
      input.neighbor !== 'model_portrait' || input.drag !== '1' || input.zoom !== '1,5' ||
      seen?.modelWheels !== 1 || resumed?.modelWheels !== 1) return false;
  // The fixed jar starts at 3 m. One notch is 0.25 m, a pixel is one degree,
  // and the server limits the drag to 45 degrees. Observe CX's actual camera.
  const eye = (xyz, x, y) => Array.isArray(xyz) && xyz.length === 3 && xyz.every(Number.isFinite) &&
   Math.abs(xyz[0] - x) < 0.001 && Math.abs(xyz[1] - y) < 0.001 && Math.abs(xyz[2] - input.start[2]) < 0.001;
  if (!eye(input.start, 3, 0) || !eye(input.zoomed, 2.75, 0) || !eye(input.turned, 2.64347, -0.75800) ||
      !eye(input.beyond, 1.94454, -1.94454) || !eye(input.released, 1.94454, -1.94454) ||
      !eye(input.beforeCancel, 2.38157, -1.375) || !eye(input.afterCancel, 2.38157, -1.375) ||
      !eye(resumed.jarEye, 3, 0)) return false;
  const portrait = image => positive(image?.portraitUses) && positive(image.portraitTexture) &&
   image.portraitWidth === 256 && image.portraitHeight === 400 && image.portraitTexture !== image.jarTexture;
  if (!p?.portraitImage || !portrait(model) || !portrait(seen) || !portrait(resumed) ||
      seen.portraitUses < model.portraitUses || resumed.portraitUses <= seen.portraitUses ||
      resumed.portraitTexture === seen.portraitTexture) return false;
  const parts = ['wswls_b_061', 'wswls_m_011', 'wswls_t_011'];
  const ground = trial.ground, withdrawn = trial.groundRemoved;
  const groundBinds = image => image?.target === p.groundTarget && image.icon === p.groundIcon;
  if (trial.inventoryRefresh !== 'closed' || trial.cover?.modal !== true || trial.cover.slots !== 0 ||
      trial.cover.windows !== 4 || !p.groundImage || !p.swordInitial || !p.groundTarget ||
      !/^item:[0-9a-f]{1,8}$/i.test(p.groundTarget) || p.groundIcon !== '@' + p.groundTarget ||
      !p.groundDisclosed || !p.groundDeleted || !p.groundWithdrawn || !p.swordRestored ||
      !groundBinds(ground) || !groundBinds(withdrawn) || ground.bound !== true || ground.iconBound !== true ||
      ground.registered !== true || ground.empty !== false || withdrawn.registered !== false || withdrawn.empty !== true ||
      ground.baseItem !== 1 || ground.modelWords !== 3 || ground.colorBytes !== 0 || ground.refused != null ||
      ground.nativeWords !== 19 || ground.nativeColors !== 6 ||
      withdrawn.nativeWords != null || withdrawn.nativeColors != null ||
      !positive(ground.uses) || !positive(ground.iconUses) || ground.width !== 32 || ground.height !== 128 ||
      !Array.isArray(ground.parts) || ground.parts.length !== parts.length || !parts.every((part,i) => ground.parts[i] === part) ||
      !positive(ground.texture) || ground.retired !== 3 ||
      withdrawn.bound !== false || withdrawn.iconBound !== false || !Array.isArray(withdrawn.parts) ||
      withdrawn.parts.length !== 0 || withdrawn.texture !== 0 || withdrawn.retired !== 6) return false;
  const sword = image => positive(image?.swordUses) && positive(image.swordTexture) && positive(image.missingSwordVisits) &&
   image.swordTexture !== image.jarTexture && image.swordTexture !== image.portraitTexture &&
   Array.isArray(image.swordParts) && image.swordParts.length === parts.length &&
   parts.every((part, i) => image.swordParts[i] === part);
  if (!p.swordImage || !p.missingSwordImage || !sword(model) || !sword(seen) || !sword(resumed) ||
      seen.swordUses < model.swordUses || seen.missingSwordVisits < model.missingSwordVisits ||
      resumed.swordUses <= seen.swordUses || resumed.missingSwordVisits <= seen.missingSwordVisits ||
      trial.hiddenSwordTexture !== 0 || resumed.swordTexture === seen.swordTexture) return false;
  const items = image => positive(image?.helmTexture) && positive(image.helmUses) && image.helmPlt === true &&
   image.helmRows?.join(',') === '0,256,517,774,1027,1028,1281,1282,1536,1536' &&
   positive(image.equippedTexture) && positive(image.equippedUses) && image.equippedBound === true &&
   image.suppliedBase === 16 && image.suppliedModels === 19 && image.suppliedColors === 6 &&
   image.equippedParts?.length === 1 && image.equippedParts[0] === 'gi_armor01' && image.equippedTexture !== image.helmTexture;
  const before = trial.beforeMove, removed = trial.afterRemoval, back = trial.afterReturn;
  if (!p.beforeMove?.worn || !p.beforeMove.attached || p.afterRemoval?.worn !== false || p.afterRemoval.attached ||
      !p.afterReturn?.worn || !p.afterReturn.attached || !before?.worn || !before.bound || !before.disclosed ||
      removed?.worn !== false || !removed.bound || !(removed.retired > before.retired) ||
      (removed.disclosed ? !positive(removed.texture) || removed.uses < 2 || !p.afterRemoval.stored : removed.texture !== 0) ||
      !back?.worn || !back.disclosed || !back.bound || back.admissions < removed.admissions ||
      back.uses < 2 || !positive(back.texture) || back.created <= before.created ||
      before.created !== before.retired + 1 || removed.created !== removed.retired + Number(removed.disclosed) ||
      back.created !== back.retired + 1 || seen.createdEquippedPieces !== seen.retiredEquippedPieces + 1 ||
      resumed.createdEquippedPieces !== resumed.retiredEquippedPieces + 1) return false;
  // A closed inventory can keep the same disclosed backpack record across
  // the equipment acknowledgement. Require the exact server identity.
  if (back.admissions === removed.admissions && (!removed.disclosed || !p.afterReturn.sameAdmission ||
      back.texture !== removed.texture || back.retired !== removed.retired || back.uses <= removed.uses)) return false;
  if (!p.helmImage || !p.equippedImage || !p.equippedBound || !items(model) || !items(seen) || !items(resumed) ||
      seen.retiredSwordPieces !== 6 || resumed.retiredSwordPieces !== 9 ||
      resumed.retiredEquippedPieces !== seen.retiredEquippedPieces + seen.equippedParts.length ||
      resumed.helmTexture === seen.helmTexture || resumed.equippedTexture === seen.equippedTexture ||
      resumed.helmUses <= seen.helmUses || resumed.equippedUses <= seen.equippedUses) return false;
  const actor = (v, kind, prior, shield = false, weapon = false, expected = '') => v?.kind === kind && v.live > 1 && v.matches &&
   (weapon ? v.requested && v.bound && v.disclosed && !v.waiting && !v.held && !v.handEmpty && v.baseItem === 1 :
    v.wear === (shield ? shieldLook : expected)) &&
   v.pieces === v.live + Number(shield) + (weapon ? 3 - v.liveRight.length : 0) &&
   v.forearmParts === Number(shield) && (shield ? !!v.forearmModel : v.forearmModel === null) &&
   v.moving && v.idle && v.clip === v.idle && v.rendered && positive(v.texture) &&
   v.retired > (prior?.retired ?? -1) && v.uses > (prior?.uses ?? 0);
  if (!p.actorWearCleared || !p.equipmentTarget || !actor(trial?.actorWorn, 'Player', null, true) || !actor(trial.actorRemoved, 'Player', trial.actorWorn, false, false, helmLook) ||
      !p.badWearRefused || p.helmetRefused || !p.actorWearHelm || !trial.actorRemoved.headBound || trial.actorRemoved.headModel !== 'helm_001' ||
      trial.actorRemoved.liveHead === 'helm_001' || !trial.actorRemoved.separateHead || trial.actorRemoved.rejectedWear ||
      trial.actorRemoved.headRows?.join() !== seen.helmRows?.join() || trial.actorBack.headModel !== trial.actorWorn.headModel ||
      !actor(trial.actorBack, 'Creature', trial.actorRemoved) || !trial.actorWorn.originalOutfit ||
      trial.actorRemoved.originalOutfit !== false || trial.actorRemoved.withdrawnSource !== true || !trial.actorBack.originalOutfit ||
      ![seen,resumed].every(v => v?.actor?.kind === 'Creature' && v.actor.equipmentTarget === true && !v.actor.rendered && v.actor.texture === 0 &&
       v.actor.pieces === 0 && v.actor.retired > trial.actorBack.retired) || resumed.actor.uses !== seen.actor.uses) return false;
  if (!p.daggerEquipped || !trial.daggerEquipped || !p.npcHelmet || !p.dollWearHelmet || !actor(trial.actorNpc, 'Creature', null, false, false, helmLook) ||
      !trial.actorNpc.headBound || !trial.actorNpc.separateHead || trial.actorNpc.liveHead !== 'helm_003' ||
      trial.actorNpc.headModel !== 'helm_001' || trial.actorNpc.headRows?.join() !== seen.helmRows?.join() ||
      trial.actorNpc.rightHandParts !== 3 ||
      trial.actorNpc.texture === trial.actorWorn.texture ||
      trial.actorNpc.appearance === trial.actorWorn.appearance || ![seen,resumed].every(v => v.npc?.pieces === 0 &&
       v.npc.retired > trial.actorNpc.retired && v.npc.texture === 0) || seen.npc.uses !== resumed.npc.uses) return false;
  const worn = trial.wornIcon;
  if (!p.wornImage || !p.wornIconBound || p.swordSource?.clientKnownLifetime !== true ||
      p.swordSource.inventoryAdmission !== false || worn?.bound !== true || worn.matchingSource !== true ||
      !positive(worn.uses) || worn.uses < 2 || !positive(worn.width) || worn.width <= 1 ||
      !positive(worn.height) || worn.height <= 1) return false;
  const {borrowPlayer,borrowNpc,withdrawPlayer,withdrawNpc,returnPlayer,returnNpc,clearPlayer,clearNpc} = trial;
  const dagger = 'wswdg_b_012,wswdg_m_032,wswdg_t_042', npcSword = 'wswls_b_061,wswls_m_011,wswls_t_011';
  const npc = (image, before, right, hasItem) =>
   image?.kind === 'Creature' && image.viewIndex === before.viewIndex && image.texture === before.texture &&
   image.usesSinceBuild >= 2 && image.uses > before.uses && image.retired > before.retired &&
   image.pieces === image.live && image.live === trial.actorNpc.live && image.sameBody && image.headBound &&
   image.liveHead === 'helm_003' && image.headModel === image.liveHead && image.separateHead &&
   image.matches && image.moving && image.clip && image.clip === image.idle && image.rendered &&
   image.liveRight?.join() === npcSword && image.rightModels?.join() === right &&
   image.bound === hasItem && image.handEmpty === !hasItem && image.held === hasItem && image.disclosed === hasItem;
  if (!Array.isArray(p.checkValues) || p.checkValues.length !== mirrorClearStep || !p.checkValues.every((v,i) => v === (i % 2 === 0)) ||
      !p.muted || !p.unmuted || !p.mirrorRequested || !p.mirrorBound || !p.mirrorCleared || p.mirrorEvents?.join() !== mirrorEvents.join() ||
      !p.badFxRequested || !p.badFxReceived || !p.badFxRefused || !p.badFxRetained || !p.badFxCleared ||
      !p.fxBound || !p.fxEmpty || !p.fxRequested || !p.fxApplied || !p.fxRetained || !p.fxCleared || !p.dollWearBound || !p.dollWearEmpty ||
      !p.chestHeld || !p.dollWearChest || !p.chestRetained || !p.dollWearRestored || p.chestRefused ||
      !p.actorWearRemoved || !p.dollWearDagger || !p.daggerHeld || !p.daggerWithdrawn || !p.daggerRestored ||
      !p.dollWearCleared || !p.actorWearRestored || !actor(borrowPlayer,'Player',trial.actorWorn,false,false,'zz') ||
      !borrowPlayer.rejectedWear || borrowPlayer.waiting || !borrowPlayer.handEmpty || withdrawPlayer.rejectedWear ||
      !borrowPlayer.sameBody || borrowPlayer.texture !== trial.actorWorn.texture ||
      borrowPlayer.viewIndex !== trial.actorWorn.viewIndex || borrowPlayer.usesSinceBuild < 2 ||
      trial.actorWorn.forearmModel !== 'ashto_011' || borrowPlayer.liveRight?.join() !== dagger ||
      !p.actorWearSword || !p.swordDisclosed || !p.perceptionReported || p.swordSource?.parts?.join() !== '61,11,11' ||
      !actor(withdrawPlayer,'Player',borrowPlayer,false,true) || withdrawPlayer.liveRight?.length !== 0 ||
      withdrawPlayer.rightModels?.join() !== npcSword || withdrawPlayer.freshOwner ||
      !actor(returnPlayer,'Player',withdrawPlayer,false,true) || returnPlayer.liveRight?.join() !== dagger ||
      returnPlayer.rightModels?.join() !== npcSword || returnPlayer.freshOwner ||
      returnPlayer.wear !== withdrawPlayer.wear || returnPlayer.wear === borrowNpc.wear ||
      !actor(clearPlayer,'Player',returnPlayer,true) || clearPlayer.forearmModel !== trial.actorWorn.forearmModel ||
      !npc(borrowNpc,trial.actorNpc,dagger,true) || !borrowNpc.requested || borrowNpc.freshOwner ||
      !npc(withdrawNpc,borrowNpc,npcSword,false) || !withdrawNpc.waiting || withdrawNpc.wear !== borrowNpc.wear ||
      !npc(returnNpc,withdrawNpc,dagger,true) || !returnNpc.freshOwner || returnNpc.wear !== borrowNpc.wear ||
      !npc(clearNpc,returnNpc,npcSword,false) || clearNpc.waiting || clearNpc.wear !== '' ||
      trial.actorRemoved.retired <= clearPlayer.retired || seen.npc.retired <= clearNpc.retired) return false;
  const armor = trial.armorNpc, cleared = trial.clearArmor;
  if (armor?.kind !== 'Creature' || !armor.requested || !armor.held || !armor.disclosed || !armor.dressed ||
      armor.rejectedWear || armor.waiting || !armor.armorBound || armor.baseItem !== 16 ||
      !armor.sameBody || !armor.originalOutfit || armor.live !== clearNpc.live || armor.retired <= clearNpc.retired ||
      armor.texture !== clearNpc.texture || armor.viewIndex !== clearNpc.viewIndex || armor.usesSinceBuild < 2 ||
      !armor.rendered || !armor.moving || !armor.clip || armor.clip !== armor.idle ||
      !armor.headBound || armor.headModel !== clearNpc.liveHead || armor.rightModels?.join() !== npcSword ||
      !Array.isArray(armor.armorModels) || !Array.isArray(armor.wearerModels) ||
      armor.armorModels.length !== armor.pieces || armor.wearerModels.length !== armor.live || armor.pieces < 2 ||
      armor.armorModels[0] !== armor.wearerModels[0] || armor.armorModels.join() === armor.wearerModels.join() ||
      !npc(cleared,armor,npcSword,false) || cleared.wear !== '' || cleared.dressed || cleared.armorBound ||
      seen.npc.retired <= cleared.retired) return false;
  const {cloakNpc, withdrawCloak, clearCloak} = trial;
  if (!p.cloakRequested || typeof p.cloakId !== 'string' || !/^[0-9a-f]{1,8}$/i.test(p.cloakId) ||
      !p.cloakDisclosed || !p.cloakDeleted || !p.cloakWithdrawn || !p.cloakCleared || p.cloakRefused ||
      cloakNpc?.kind !== 'Creature' || cloakNpc.wear !== p.cloakId || cloakNpc.requested !== true ||
      cloakNpc.baseItem !== 80 || cloakNpc.disclosed !== true || cloakNpc.held !== false ||
      cloakNpc.dressed !== true || cloakNpc.cloakBound !== true || cloakNpc.cloakSlot !== 3 ||
      cloakNpc.armorBound !== false || cloakNpc.pieces !== cloakNpc.live + 1 ||
      !Array.isArray(cloakNpc.armorModels) || cloakNpc.armorModels.length !== cloakNpc.pieces ||
      cloakNpc.armorModels.filter(name => name === cloakNpc.cloakModel).length !== 1 ||
      !Array.isArray(cloakNpc.wearerModels) || cloakNpc.wearerModels.includes(cloakNpc.cloakModel) ||
      typeof cloakNpc.cloakModel !== 'string' || !cloakNpc.cloakModel.endsWith('_cloak_002') ||
      cloakNpc.waiting !== false || cloakNpc.rejectedWear !== false || cloakNpc.sameBody !== true ||
      !cloakNpc.originalOutfit || cloakNpc.live !== cleared.live || cloakNpc.viewIndex !== cleared.viewIndex ||
      cloakNpc.texture !== cleared.texture || !(cloakNpc.retired > cleared.retired) ||
      !(cloakNpc.uses > cleared.uses) || !(cloakNpc.usesSinceBuild >= 2) || !cloakNpc.rendered ||
      !cloakNpc.moving || !cloakNpc.clip || cloakNpc.clip !== cloakNpc.idle ||
      !cloakNpc.headBound || !cloakNpc.separateHead || cloakNpc.headModel !== cleared.liveHead ||
      cloakNpc.liveHead !== cleared.liveHead || cloakNpc.liveRight?.join() !== npcSword ||
      cloakNpc.rightModels?.join() !== npcSword) return false;
  // Clearing an unresolved selection can leave the already restored body in place.
  if (![withdrawCloak,clearCloak].every(v => npc(v,cloakNpc,npcSword,false) &&
      v.originalOutfit === true && v.dressed === false && v.cloakBound === false && v.cloakModel === null &&
      v.cloakSlot === -1 && v.rejectedWear === false) ||
      withdrawCloak.wear !== p.cloakId || withdrawCloak.requested !== true || withdrawCloak.waiting !== true ||
      clearCloak.wear !== '' || clearCloak.requested !== false || clearCloak.waiting !== false ||
      !(clearCloak.uses > withdrawCloak.uses) || !(seen.npc.retired > clearCloak.retired)) return false;
  const {beforeEffects:base, effects:fx, clearEffects:reset, badEffect:bad, releaseShield:done} = trial;
  const diffuse = names => Array.isArray(names) && names.every(n => typeof n === 'string') && names.some(n => n.length > 0);
  if (!diffuse(base?.previewDiffuse) || !diffuse(base?.worldDiffuse) ||
      ![fx,reset,bad,done].every(v => diffuse(v?.previewDiffuse) && v.previewDiffuse.length === base.previewDiffuse.length &&
       isDeepStrictEqual(v.worldDiffuse,base.worldDiffuse)) ||
      !isDeepStrictEqual(reset.previewDiffuse,base.previewDiffuse) ||
      !isDeepStrictEqual(done.previewDiffuse,base.previewDiffuse)) return false;
  for (const [view,name] of [[fx,'vdu_tex_stone'],[bad,'vdu_tex_ice']]) {
   if (base.previewDiffuse.includes(name) || base.worldDiffuse.includes(name) ||
       !view.previewDiffuse.every(n => n === name)) return false;
  }
  const highlight = base.worldHighlight;
  if (highlight !== null && !(Array.isArray(highlight) && highlight.length === 3 && highlight.every(Number.isFinite))) return false;
  const rgba = value => Array.isArray(value) && value.length === 4 && value.every(Number.isFinite);
  if (![base,fx,reset,bad,done].every(v => v?.kind === 'Player' && v.rendered === true && v.originalCreature === false &&
       v.viewIndex === base.viewIndex && positive(v.texture) && v.texture === base.texture &&
       v.pieces === base.pieces && v.live === base.live && v.retired === base.retired &&
       v.effectRows === 10100 && Array.isArray(v.extras) && rgba(v.dollTint) && rgba(v.worldTint) &&
       isDeepStrictEqual(v.worldHighlight, highlight) && v.worldTint.join() === base.worldTint.join()) ||
      base.effects !== '' || base.extras.length || base.releasedEffect !== false || base.mounted !== false ||
      fx.effects !== '147,408,351,175,243,153,512' || fx.mounted !== true || fx.extras.length !== 1 || fx.extras[0] !== 'vdr_eleshield' ||
      !rgba(fx.shiftWrite) || fx.shiftWrite.join() !== '0.25,0.25,1,0.5' || fx.listedRows?.join() !== '147,408,351,175,243,153,512' ||
      fx.dollTint.join() !== '1,1,1,1' || base.shiftWrite !== null || base.listedRows !== null ||
      reset.shiftWrite !== null || reset.listedRows !== null ||
      fx.releasedEffect !== false || !(fx.uses > base.uses + 3) ||
      reset.effects !== '' || reset.extras.length || reset.mounted !== false || reset.releasedEffect !== true ||
      reset.dollTint.join() !== base.dollTint.join() || !(reset.uses > fx.uses + 2)) return false;
  if (bad.effects !== '147,295,465,175,513,65000' || bad.mounted !== true || bad.extras.length !== 1 || bad.extras[0] !== 'vdr_eleshield' ||
      bad.listedRows?.join() !== '147,295,465,175,513' || bad.shiftWrite !== null || done.listedRows !== null || done.shiftWrite !== null ||
      bad.dollTint.join() !== base.dollTint.join() || bad.releasedEffect !== false || !(bad.uses > reset.uses + 3) ||
      done.effects !== '' || done.extras.length || done.mounted !== false || done.releasedEffect !== true ||
      done.dollTint.join() !== base.dollTint.join() || !(done.uses > bad.uses + 2)) return false;
  if (![base,reset,done].every(v => v.colorPulse === null) ||
      !verifyColorPulse(fx.colorPulse, 0) || !verifyColorPulse(bad.colorPulse, 2) ||
      fx.colorPulse.opacity !== 0.5 || bad.colorPulse.opacity !== bad.pulse?.last) return false;
  const pulse = bad.pulse;
  if (![base,fx,reset,done].every(v => v.pulse === null) || !pulse ||
      ![pulse.first, pulse.lowest, pulse.last].every(Number.isFinite) ||
      Math.abs(pulse.first - 0.8) > 1e-6 || Math.abs(pulse.lowest - 0.3) > 1e-6 ||
      pulse.last <= 0.4 || pulse.last > 0.800001) return false;
  if (!verifyShieldClips(base,0,false) || !verifyShieldClips(fx,0,true) || !verifyShieldClips(reset,1,false) ||
      !verifyShieldClips(bad,1,true) || !verifyShieldClips(done,2,false) ||
      bad.modelClips[0].shell === fx.modelClips[0].shell) return false;
  if (!verifyListedLights(base, fx, reset, bad, done) ||
      !verifyMirror(trial.mirror, done) || !verifyAudio(trial.audio, trial.mirror) ||
      !trial.mirror.every(s => s.actor.pulse === null)) return false;
  const blank = trial?.blank, released = trial?.blankReturn;
  if (!p.blankRow || !p.restoredAbsent || !p.blankWear || !p.blankUndressed || Object.hasOwn(p, 'blankRefused') ||
      blank?.target !== 'app:6' || blank.type !== 'P' || blank.wear !== shieldLook || blank.refused !== null ||
      blank.body !== 'pmh0' || blank.mesh !== blank.body || blank.expected !== 'pause1' || blank.clip !== blank.expected ||
      blank.nodes !== 56 || blank.meshes !== 0 || blank.rendered !== true || blank.pieces !== 2 ||
      blank.equipped !== true || blank.attached !== true || blank.shield !== 'ashto_011' ||
      !Array.isArray(blank.rows) || blank.rows.length !== 10 || !Array.isArray(blank.rootRows) ||
      blank.rootRows.length !== 10 || !blank.rows.every((v,i) => Number.isSafeInteger(v) && v === blank.rootRows[i]) ||
      !blank.rows.some(v => v > 0) ||
      blank.moved !== true || !positive(blank.texture) || blank.texture === trial.actorRemoved.texture ||
      !positive(blank.uses) || blank.uses < 2 || blank.retired !== 0 || blank.retiredParts !== 0 ||
      !positive(blank.npcUses) || !positive(released?.uses) || released.uses < blank.uses ||
      ![released, trial.blankCovered].every(v => v?.target === 'model:nwn_absent_56' && v.wear === '' &&
       v.pieces === 0 && v.texture === 0 && v.rendered === false && v.refused === null &&
       v.retired === 1 && v.retiredParts === 2 && v.uses === released.uses && v.npcUses === blank.npcUses) ||
      ![seen, resumed].every(v => v?.blankTarget === 'model:nwn_absent_56' && v.blankWear === '' &&
       v.blankTexture === 0 && v.blankParts === 0 && v.blankRendered === false && v.blankRefused === null &&
       v.blankEquipped === false && v.blankAttached === false && v.blankShield === null && v.blankRows === null && v.blankRootRows === null &&
       v.blankRetired === 1 && v.blankRetiredParts === 2 && v.blankUses === released.uses && v.npc.uses === blank.npcUses)) return false;
  const ogre = trial.ogre;
  const weapon = named => ({equipped:true, named, root:true, attached:3, pieces:4,
   models:['wswls_b_061','wswls_m_011','wswls_t_011']});
  if (p.sampleWear !== true || !isDeepStrictEqual(ogre?.hand,weapon(true)) ||
      ![trial.appearance?.hand,trial.idle?.hand,seen?.sampleHand,resumed?.sampleHand]
       .every(hand => isDeepStrictEqual(hand,weapon(false)))) return false;
  if (!p.sampleInitial || !p.sampleOgre || !p.sampleRestored || ogre?.target !== 'app:127' ||
      ogre.mesh !== 'c_ogrea' || typeof ogre.race !== 'string' || ogre.race.toLowerCase() !== 'c_ogrea' ||
      ogre.clip !== 'ctaunt' || ogre.moved !== true || !positive(ogre.texture) || !positive(ogre.uses) ||
      !positive(ogre.rows) || ogre.rows !== seen.houndRows || !positive(ogre.retired) ||
      !positive(before.retiredHounds) || before.retiredHounds <= ogre.retired) return false;
  const hound = v => v?.houndTarget === 'app:179' && v.houndAnim === 'ctaunt' && v.houndRows > 179 &&
   v.houndRace === 'c_hellhound' && v.houndMesh === v.houndRace && v.houndClip === 'ctaunt' &&
   v.houndMoved === true && positive(v.houndTexture) && positive(v.houndUses);
  if (!verifyPoseForms(p, trial) || !verifyAura(p, trial) || !p.houndNamed || !p.houndIdle || !p.houndRestored || trial.idle?.pose !== '1' ||
      trial.idle.target !== 'app:179' || trial.idle.mesh !== 'c_hellhound' ||
      trial.idle.expected !== 'cpause1' || trial.idle.clip !== trial.idle.expected || !trial.idle.moved ||
      !positive(trial.idle.texture) || !positive(trial.idle.retired) || !(seen.houndRetired > trial.idle.retired)) return false;
  if (!p.houndImage || !hound(seen) || !hound(resumed) || resumed.houndRetired !== seen.houndRetired + 1 ||
      resumed.houndTexture === seen.houndTexture || resumed.houndUses <= seen.houndUses) return false;
  if (trial?.hiddenSlots !== 0 || seen?.modelSlots !== 8 || !positive(seen.jarTexture) ||
      resumed?.modelSlots !== 8 || !positive(resumed.jarTexture) || resumed.jarTexture === seen.jarTexture ||
      resumed.modelWidth !== 64 || resumed.modelHeight !== 64 ||
      trial.resumed.windows !== 4 || !(resumed.modelUses > seen.modelUses)) return false;
  if (!report.serverNuiLookFixture || !p?.modelImage || !p.missingImage || !p.modelWindowBind ||
      seen?.modelOnPolicyChange !== true || !positive(seen?.missingVisits) || !positive(model?.uses) ||
      model.width !== 64 || model.height !== 64 || !positive(seen?.modelUses) ||
      seen.modelUses < model.uses || seen.modelWidth !== 64 || seen.modelHeight !== 64) return false;
 }
 if (report.serverNuiLookFixture) {
  const look = trial?.look, seen = trial?.receipt?.probe;
  if (!report.serverNuiItemFixture || !p?.lookImage || !positive(look?.uses) || look.uses < 2 ||
      !positive(look.width) || !positive(look.height) || look.width <= 1 || look.height <= 1 ||
      !positive(seen?.lookUses) || seen.lookUses < look.uses || seen.lookWidth !== look.width ||
      seen.lookHeight !== look.height) return false;
 }
 if (report.serverNuiItemFixture) {
  const item = trial?.item, seen = trial?.receipt?.probe;
  if (!p?.itemBound || item?.bound !== true || !positive(item.uses) || item.uses < 2 ||
      !positive(item.width) || !positive(item.height) || item.width <= 1 || item.height <= 1 ||
      !seen?.itemBound || !positive(seen.itemUses) || seen.itemUses < item.uses || seen.itemWidth !== item.width || seen.itemHeight !== item.height)
   return false;
 }
 return !!(p && !p.rejected && positive(p.connection) && positive(p.generation) && verifyVisits(report, trial, p) &&
  area.connection === p.connection && area.id === p.areaId && area.generation === p.generation &&
  report.alloyRenderer === true && report.endpoint === endpoint && report.publicConnections === 0 &&
  !report.failure && !report.forcedNativeStop && report.nativeExit === 0 && value.success === true &&
  value.clean_exit === true && value.protocol_finish_ack === true && value.workers_remaining === 0 && !value.failure &&
  trial?.success === true && !trial.failure && trial.kind === 'server-nui' && trial.functional_only === true &&
  trial.step === 'disconnected' && trial.endpoint === endpoint && trial.generation === p.generation &&
  trial.fixtureRequests === 1 && report.fixtureRequests === 1 && p.chat && p.open && p.caption && p.initialCheck &&
  p.count === 2000 && p.check && p.echoCheck && p.row && p.rowIndex === trial.rowIndex && p.replaced &&
  p.next && p.third && [p.root,p.child,p.toolbar,p.grandchild].every(positive) &&
  new Set([p.root,p.child,p.toolbar,p.grandchild]).size === 4 && p.writes > 0 && p.sent === p.writes &&
  last?.generation === -1 && last.nui === null && last.faults === 0);
}

module.exports = {attach, verify, verifyLogin, command};
