// Only the accepted creation and mask-0x10 interaction updates own the stock
// trap display. Authored trap flags, Examine replies and local skill are not
// evidence that the original server revealed a world trap to this player.
const isWireBit = value => value === 0 || value === 1 || typeof value === 'boolean';

export function nextNetworkTrapPresentation(object, action, state, areaId) {
 const {objectType, replicated} = object;
 if (object.areaId !== areaId || object.replicationRemoved || object.destroyed ||
     state.areaId !== undefined && state.areaId !== areaId || ![7, 9, 10].includes(objectType)) return;

 const previous = replicated.trapPresentation;
 if (action === 'create') {
  // Mark an authorized native object lifetime. Door/placeable create fields
  // do not admit their trap tint. A floor trap is only sent once disclosed.
  if (objectType !== 7 || !isWireBit(state.isTrap) || !state.isTrap || !isWireBit(state.reaction)) return null;
  return {revealed:true, hostile:Boolean(state.reaction), revision:(previous?.revision ?? 0) + 1};
 }
 if (action !== 'update' || !Object.hasOwn(replicated, 'trapPresentation')) return;

 const flags = state.interactionFlags;
 const count = {7:2, 9:5, 10:6}[objectType];
 if (!Array.isArray(flags) || flags.length !== count || !flags.every(isWireBit)) return;
 if (objectType === 7) {
  if (!replicated.isTrap || !previous?.revealed) return;
  // Even a repeated received U samples the current trap palette in stock.
  return {revealed:true, hostile:Boolean(flags[0]), revision:previous.revision + 1};
 }
 if (!flags[1]) {
  if (previous?.revealed) return {revealed:false, revision:previous.revision + 1};
  return;
 }
 if (previous?.revealed) return;
 return {revealed:true, hostile:Boolean(flags[0]), revision:(previous?.revision ?? 0) + 1};
}
