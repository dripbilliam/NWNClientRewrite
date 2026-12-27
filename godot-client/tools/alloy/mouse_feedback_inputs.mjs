// Exercise the actual player input writers with installed character records.
// Only the isolated session reads these bytes. Nothing is sent to a peer.
import {feedbackMinors} from './cx_device_link.mjs';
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

function encode(packets) {
  return Object.fromEntries(Object.entries(packets).map(([key,packet])=>[key,Buffer.from(packet).toString('base64')]));
}