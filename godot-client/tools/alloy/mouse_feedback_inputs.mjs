// Exercise the actual player input writers with installed character records.
// Only the isolated session reads these bytes. Nothing is sent to a peer.
import {feedbackMinors} from './cx_device_link.mjs';
import {computeAIState} from '../../../src/object_actions.js';
import {actionQueueRecords,updateActionQueueDisplay} from '../../../src/action_queue_display.js';
import assert from 'node:assert/strict';
import {abortDriveRequest, attackRequest, cancelActionRequest, driveOrientationRequest,
  groupWaypointRequest, splitItemRequest, talkToRequest, useObjectRequest} from '../../../src/network_player_requests.js';
import {itemUseRequest} from '../../../src/network_item_input.js';
import {spellCastRequest} from '../../../src/network_spell_input.js';
import {scriptTargetSelectionRequest} from '../../../src/network_script_targeting.js';

export function feedbackInputs(actor, targetId, position, itemId) {
  const item = {itemId, propertyIndex:0, targetId};
  const packets = {
    attack:attackRequest({targetId}), talk:talkToRequest({targetId}),
    item:itemUseRequest(item), variant:itemUseRequest({...item,variant:1}),
    use:useObjectRequest({targetId}), selected:scriptTargetSelectionRequest({targetId,position}),
    drive:driveOrientationRequest({orientation:[1,0]}), split:splitItemRequest({itemId,amount:1}),
    group:groupWaypointRequest({recipients:[actor.id],areaId:actor.areaId,position,sequence:1,run:false}),
    abort:abortDriveRequest(), cancel:cancelActionRequest({actionId:1,groupId:1})
  };
  return {ids:feedbackMinors,packets:encode(packets)};
}

export function castFeedbackInputs(spellId, targetType, targetId, position) {
  return {ids:feedbackMinors,packets:encode({
    cast:spellCastRequest({spellId,targetType,targetId}),
    point:spellCastRequest({spellId,targetType,position})
  })};
}

// Run last on the private Wizard. Read the server's actual queue between
// commands without advancing combat or contacting another client.
export async function feedbackQueue(session) {
  const actor = session.player;
  const target = session.currentArea.objects.map(id=>session.registry.get(id)).find(o=>o?.objectType===9);
  assert.ok(target && target.areaId===actor.areaId);
  const samples = [];
  async function sample() {
    computeAIState(actor);
    await updateActionQueueDisplay(actor);
    const slots = actionQueueRecords(actor).filter(r=>r.action!==65535 || r.special!==65535);
    samples.push({slots,state:actor.creatureAnimation,aiTarget:actor.currentAITargetId});
  }
  await sample();
  try {
    await session.commands.ActionAttack([target.id],{self:actor.id});
    await sample();
    await session.commands.ActionWait([1],{self:actor.id});
    await sample();
  } finally { await session.commands.ClearAllActions([],{self:actor.id}); }
  await sample();
  assert.deepEqual(samples.map(s=>s.slots.length),[0,1,2,0]);
  assert.equal(samples[1].aiTarget,target.id);
  assert.equal(samples[2].aiTarget,target.id);
  return {target:target.id,samples};
}

function encode(packets) {
  return Object.fromEntries(Object.entries(packets).map(([key,packet])=>[key,Buffer.from(packet).toString('base64')]));
}