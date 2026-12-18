// Raw native chat forwarding. Parsing, mode/name resolution and rendering are
// owned by Godot; this boundary must retain PLAYER_ID and identity metadata.
export async function submitNativeChat(session,scope,message){
 if(message.craftingRequestId!==undefined)validateCraftingTell(session.world,message);
 const input={...scope,actorId:message.actorId,channel:message.channel,text:message.text};
 for(const field of ['recipient','playerId','playerAccount'])if(message[field]!==undefined)input[field]=message[field];
 return session.chat(input);
}

function validateCraftingTell(world,{craftingRequestId,channel,recipient,playerId,playerAccount,actorId,text}){
 if(!Number.isSafeInteger(craftingRequestId)||craftingRequestId<=0||channel!==4||recipient!==undefined||
    typeof text!=='string'||!(/^[1-9][0-9]*$/).test(text)||!Number.isSafeInteger(Number(text)))
  throw Error('Invalid crafting Tell');
 // The current control mapping can change independently of the character roster.
 if(!Number.isInteger(playerId)||playerId<0||playerId>=0xfffffffe||typeof playerAccount!=='string'||!playerAccount||
    world.players.get(playerId)?.name!==playerAccount||actorId!==world.localObjectId||world.controls.get(playerId)!==actorId)
  throw Error('Cannot confirm the current player for the crafting Tell');
 for(const [id,objectId] of world.controls){
  if(objectId===actorId&&id!==playerId)throw Error('Ambiguous crafting Tell recipient');
 }
}

// This is a local send receipt, not confirmation that the server applied a recipe.
export async function nativeChatReceipt(session,scope,message){
 const {craftingRequestId,generation,areaId,actorId}=message;
 const receipt={kind:'native-action-result',action:'native-chat',generation,areaId,actorId};
 if(craftingRequestId!==undefined)receipt.craftingRequestId=craftingRequestId;
 try{
  const result=await submitNativeChat(session,scope,message);
  if(craftingRequestId===undefined)return null;
  if(result?.sent!==true)throw Error('Crafting Tell was not sent');
  return {...receipt,accepted:true};
 }catch(error){
  return {...receipt,accepted:false,text:error.message};
 }
}
