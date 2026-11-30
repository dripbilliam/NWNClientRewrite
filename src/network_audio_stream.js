import {decodeGffText} from './gff_text.js';
import {isNativeAudioResourceRef,nativeAudioResRef} from './native_audio.js';

const streamGain=value=>{
 if(!Number.isFinite(value))throw new Error('Invalid native audio stream gain');
 return Math.trunc(Math.fround(Math.max(0,Math.min(1,value))*127));
};
const streamOffset=value=>{
 if(!Number.isFinite(value))throw new Error('Invalid native audio stream offset');
 return value;
};

// NWN:EE 26c6e573 CNWCMessage::HandleServerToPlayerAudioStream 0x14076fb80.
export function readNetworkAudioStream(reader,operation){
 const slot=reader.readDword();
 if(slot>=10)throw new Error('Invalid native audio stream slot');
 const value={kind:'audio-stream',operation,slot};
 switch(operation){
  case 2:{
   const {bytes}=reader.readCExoString();
   value.resref=nativeAudioResRef(bytes?decodeGffText(bytes):'').toLowerCase();
   if(value.resref&&!isNativeAudioResourceRef(value.resref))throw new Error('Invalid native audio stream resref');
   value.loop=Boolean(reader.readBool());
   value.fadeMs=reader.readDword();
   value.offset=streamOffset(reader.readFloat());
   value.gain=streamGain(reader.readFloat());
   break;
  }
  case 3: value.fadeMs=reader.readDword();break;
  case 4: value.paused=Boolean(reader.readBool());value.fadeMs=reader.readDword();break;
  case 5: value.gain=streamGain(reader.readFloat());value.fadeMs=reader.readDword();break;
  case 6: value.offset=streamOffset(reader.readFloat());break;
  default: throw new Error('Unsupported native audio stream operation');
 }
 return value;
}
