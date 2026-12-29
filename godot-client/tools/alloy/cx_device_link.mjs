import {cxDeviceProperty} from '../../../src/network_runtime_messages.js';
import {CANCEL_ACTION_MINOR,TALK_TO_MINOR,USE_OBJECT_MINOR} from '../../../src/network_player_requests.js';
import {ITEM_USE_MINOR} from '../../../src/network_item_input.js';
import {SPELL_CAST_MINOR} from '../../../src/network_spell_input.js';
import {SCRIPT_TARGET_SELECTION_MINOR} from '../../../src/network_script_targeting.js';

export const feedbackMinors=Object.freeze([CANCEL_ACTION_MINOR,TALK_TO_MINOR,ITEM_USE_MINOR,USE_OBJECT_MINOR,
 SPELL_CAST_MINOR,SCRIPT_TARGET_SELECTION_MINOR]);

export const isCxCommand=kind=>kind==='cx-property'||kind==='cx-contact'||kind==='cx-login-complete'||kind==='cx-ui-event';

// ClientApi.SendAscii reserves exactly three bytes for p, major and minor.
function asciiPacket({minor,ascii},contact){
 // ServerPolicy.Emit owns the UI event contents. The action and separator
 // can extend a full policy value beyond 64 KiB. The peer fragments the frame.
 if(minor!==(contact?70:72)||typeof ascii!=='string'||!ascii.length||
    (contact?ascii.length>254||/[^\x20-\x7e]/.test(ascii)||!/^[^\s@;]+@[^\s@;]+$/.test(ascii)
            :/[\0\r\n]|[^\x00-\x7f]/.test(ascii)))throw Error('Invalid CX device message');
 const bytes=Buffer.alloc(3+ascii.length);
 bytes.set([112,54,minor]);
 bytes.write(ascii,3,'ascii');
 return bytes;
}

export function createCxDeviceLink({current,send,timeoutMs=15000,receipts,propertySent}){
 // Commands can wait behind peer sends. A fresh login on the same peer
 // must not inherit queued work from a previous character admission.
 const queued=new WeakMap();
 let active=null;
 function live(owner,connection){
  return active!==null&&active.owner===owner&&active.connection===connection&&
   current(owner,connection)&&owner.characterConfirmed&&owner.nativeCxDevice===active.receive;
 }
 function retire(owner,status='retired',reason=status){
  if(!active||active.owner!==owner)return;
  const admission=active;
  active=null;
  owner.nativeCxDevice=null;
  admission.settle?.(status,reason);
 }
 function attach(owner,connection){
  function receiveAdmission({message}){
   if(!current(owner,connection))return;
   if(message.kind==='character-rejected'&&!owner.characterConfirmed&&active?.owner===owner){
    retire(owner);
    send(connection,{kind:'cx-device-close'});
   }
   if(message.kind!=='character-confirmed'||!owner.characterConfirmed||active||owner.peer!==peer)return;
   // The accepted peer has already resolved the requested server. CX parses
   // its endpoint and owns the probe for this character admission.
   const {host,port}=peer;
   if(typeof host!=='string'||!host.trim()||host.includes('\0')||!Number.isInteger(port)||port<=0)
    throw Error('Missing CX server endpoint');
   send(connection,{kind:'cx-device-open',feedbackMinors,endpoint:`${host}:${port}`});
   const admission=active={owner,connection,enabled:false,version:false,contact:false,
    queued:0,stage:'waiting-for-client'};
   owner.nativeCxDevice=admission.receive=bytes=>{
    if(active!==admission||!live(owner,connection))return false;
    send(connection,{kind:'cx-device',data:Buffer.from(bytes).toString('base64')});
    return true;
   };
   owner.nativeCxLogin=new Promise(resolve=>{
    const timer=setTimeout(()=>retire(owner,'failed','timeout'),timeoutMs);
    timer.unref();
    admission.settle=(status,reason=status)=>{
     clearTimeout(timer);
     admission.settle=null;
     owner.nativeCxLogin=null;
     resolve(status);
     // Record only lifecycle states. Device fields, contact data, addresses
     // and peer error text must stay off the session report.
     if(receipts){
      if(receipts.length>=16)receipts.shift();
      receipts.push({connection,result:reason,stage:admission.stage});
     }
    };
   });
  }
  const peer=owner.peer;
  function playerInput(bytes){
   if(!live(owner,connection)||owner.peer!==peer||owner.phase!=='playing'||!owner.areaReadySent)return;
   const {world,areaGeneration:generation}=owner,actorId=world.localObjectId,areaId=world.areaId;
   const actor=world.registry.get(actorId);
   if(actor?.objectType!==5||actor.areaId!==areaId||actor.replicationRemoved||actor.destroyed)return;
   const lifetime=world.entityDisclosures.existingToken(actor);
   if(!Number.isSafeInteger(lifetime)||lifetime<1)return;
   send(connection,{kind:'cx-player-input',generation,areaId,actorId,lifetime,data:Buffer.from(bytes).toString('base64')});
  }
  peer.on('playerInput',playerInput);
  owner.on('message',receiveAdmission);
  owner.once('closed',()=>{
   peer.off('playerInput',playerInput);
   owner.off('message',receiveAdmission);
   retire(owner);
  });
 }
 function admit(owner,message){
  if(!isCxCommand(message.kind)||!live(owner,message.connection))return false;
  queued.set(message,active);
  if(active.settle){
   active.queued++;
   if(active.stage!=='peer-send')active.stage='command-queue';
  }
  return true;
 }
 function owns(owner,message){
  return live(owner,message.connection)&&queued.get(message)===active;
 }
 async function dispatch(owner,message){
  if(!owns(owner,message))return;
  const admission=active;
  if(admission.settle){
   admission.queued--;
   admission.stage='validation';
  }
  const invalid=()=>{throw Error('Invalid CX device announcement');};
  if(message.kind==='cx-login-complete'){
   if(Object.keys(message).length!==2||!admission.settle||!admission.version)invalid();
   admission.stage='complete';
   admission.settle('sent');
   return;
  }
  if(Object.keys(message).length!==4)invalid();
  let packet;
  if(message.kind==='cx-property'){
   const {name,value}=message;
   if(name==='CX_ENABLED'?(admission.enabled||!admission.settle):
      !admission.enabled||(name!=='cx_version'&&!admission.version))invalid();
   packet=cxDeviceProperty(name,value);
  }else if(message.kind==='cx-contact'){
   if(!admission.settle||!admission.version||admission.contact)invalid();
   packet=asciiPacket(message,true);
  }else if(message.kind==='cx-ui-event'&&!admission.settle){
   packet=asciiPacket(message,false);
  }else invalid();
  if(admission.settle)admission.stage='peer-send';
  await owner.peer.sendGameMessage(packet);
  if(active!==admission)return;
  if(admission.settle)admission.stage=admission.queued?'command-queue':'waiting-for-completion';
  if(message.name==='CX_ENABLED')admission.enabled=true;
  if(message.name==='cx_version')admission.version=true;
  if(message.kind==='cx-contact')admission.contact=true;
  if(propertySent&&message.kind==='cx-property'&&live(owner,message.connection))
   propertySent(message.connection,!!admission.settle,message.name,message.value);
 }
 return {attach,retire,admit,owns,dispatch};
}
