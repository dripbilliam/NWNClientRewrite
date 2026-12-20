'use strict';
// Match CX controls to the original player updates at the host boundary.
// The server can withdraw and immediately re-add the same numeric icon.
function owned(updates, visit, actor) {
 return Array.isArray(updates) && updates.every(row =>
  row.connection === visit.connection && row.generation === visit.generation &&
  row.areaId === visit.area_id && row.actorId === actor);
}

function addition(row, index, id, state, serial) {
 const entry = row.added[index];
 return entry?.icon === id && entry.state === state &&
  Number.isSafeInteger(serial) && serial >= 0 && row.serials[id] === serial;
}

function denseExpiry(visit, updates) {
 const effect = visit?.effectBarCheck, proof = effect?.expiry;
 if (!proof?.success || !proof.staleRejected || proof.spell !== 102 || proof.before - proof.after !== 1 ||
     !owned(updates, visit, effect.owner) || updates.length !== 3) return false;
 const [first, pair, end] = updates;
 const [haste, armor] = proof.insert.slots;
 return first.removed.length === 0 && first.added.length === 1 && addition(first, 0, 25, 0, effect.serial) &&
  pair.removed.length === 1 && pair.removed[0] === 25 && pair.added.length === 2 &&
  addition(pair, 0, 35, 0, proof.armorSerial) && addition(pair, 1, 25, 0, haste.serial) &&
  proof.armorSerial > effect.serial && haste.serial > proof.armorSerial &&
  effect.view < proof.both && proof.both < proof.last && !proof.insert.retained &&
  haste.id === 25 && haste.button !== effect.button && armor.id === 35 && armor.parent === haste.button &&
  armor.serial === proof.armorSerial && armor.button === proof.armorButton &&
  end.removed.length === 1 && end.removed[0] === 25 && end.added.length === 0 && !Object.hasOwn(end.serials, 25) &&
  end.serials[35] === armor.serial && proof.remaining.id === 35 && proof.remaining.serial === armor.serial &&
  proof.remaining.button === armor.button && proof.remaining.parent === haste.parent;
}

function fixture(trial, updates) {
 if (!trial?.success || !owned(updates, trial, trial.actor) || updates.length !== 3 ||
     !trial.initial || !trial.flash || !trial.survivor || !trial.serverFlash || !trial.animated ||
     !trial.picks || !trial.withdrawn || !trial.preserved || !trial.staleRejected) return false;
 const [initial, changed, end] = updates;
 const [long, short] = trial.initial.buttons, [flash, held] = trial.flash.buttons;
 const [last] = trial.survivor.buttons, samples = trial.samples;
 return initial.removed.length === 0 && initial.added.length === 2 &&
  addition(initial, 0, 1, 0, short.serial) && addition(initial, 1, 2, 0, long.serial) &&
  short.id === 1 && long.id === 2 && short.parent === long.button &&
  changed.removed.length === 1 && changed.removed[0] === 1 && changed.added.length === 1 &&
  addition(changed, 0, 1, 1, flash.serial) && flash.serial > long.serial && flash.id === 1 &&
  flash.button !== short.button && flash.clip === 'flashing' && flash.runs === 1 &&
  held.id === 2 && held.parent === flash.button && held.button === long.button && held.serial === long.serial &&
  samples.length >= 2 && samples.some(s => s.presents > samples[0].presents && s.time !== samples[0].time && s.alpha !== samples[0].alpha) &&
  end.removed.length === 1 && end.removed[0] === 1 && end.added.length === 0 && !Object.hasOwn(end.serials, 1) &&
  end.serials[2] === long.serial && last.id === 2 && last.serial === long.serial && last.button === long.button &&
  last.parent === long.parent && trial.initial.view < trial.flash.view && trial.flash.view < trial.survivor.view;
}

module.exports = {denseExpiry, fixture};
