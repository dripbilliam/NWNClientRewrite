// Decoded voice26/1 and quick-chat22/0 identity transport. Godot selects SSF/WAV,
// source priorities and playback; this module performs no audio preparation.
class RawVoiceEvents {
 constructor(identities){this.identities=identities;this.serial=0;}
 frame(world,message,generation,connection,nativeTextEvent=null){
  const quickChat=message.kind==='quick-chat';
  if(!quickChat&&message.kind!=='voice-play')return null;
  const object=world.registry.get(message.objectId);
  if(!object||object.objectType!==5||object.replicationRemoved||object.areaId!==world.areaId)return null;
  const event={objectId:message.objectId,voiceCode:quickChat?message.quickChat&65535:message.voiceCode&255,lifetime:this.identities.identity(object),soundsetId:(object.appearance?.field8A0??65535)&65535};
  if(quickChat){
   event.quickChat=true;
   if(nativeTextEvent!==null)event.nativeTextEvent=nativeTextEvent;
  }
  return {kind:'raw-voice-events',connection,generation,areaId:world.areaId,serial:++this.serial,events:[event]};
 }
}
module.exports={RawVoiceEvents};
