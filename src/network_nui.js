import {decodeUbjson,encodeUbjson,ubjsonFloat64} from './ubjson.js';
import {NativeMessageWriter} from './native_message.js';
import {decodeGffText} from './gff_text.js';
import {scriptStringBytes} from './script_string.js';
const string=r=>{const s=r.readCExoString();return s.bytes?decodeGffText(s.bytes):'';};
const numericPatch=Symbol.for('nwnanalog.nuiInboundNumberPatch');
export function readNuiJson(r,numericTypes=null){r.expectType(16);const n=r.readDword();if(n>r.byteSize40-r.byteCursor44)throw Error('Truncated native NUI JSON');const bytes=r.readOpaqueBytes(n);if(!bytes)throw Error('Invalid native NUI JSON');return decodeUbjson(bytes,numericTypes);}
export function writeNuiJson(w,v,options){w.writeType(16);const bytes=encodeUbjson(v,options);w.writeDword(bytes.length);w.writeOpaqueBytes(bytes);}
const count=r=>{const n=r.readInt();if(n<0||n>Math.floor((r.byteSize40-r.byteCursor44)/8))throw Error('Invalid native NUI batch count');return n;};
export function readNetworkNui(r,minor,preserveInboundNumbers=false){
 const capture=preserveInboundNumbers&&minor!==2?{complete:true,count:0,patch:null,stockEcho:minor===4}:null;
 const withPatch=(message,patch)=>{
  if(capture?.complete&&patch!==null)message[numericPatch]=patch;
  return message;
 };
 if(minor===1){const token=r.readInt(),id=string(r),format=r.readInt();if(format===1){const layout=readNuiJson(r,capture);return withPatch({kind:'nui-create',token,id,format,layout},capture?.patch??null);}if(format===0){const raw=r.readCResRef(),end=raw.indexOf(0);return{kind:'nui-create',token,id,format,resref:decodeGffText(end<0?raw:raw.subarray(0,end))};}throw Error('Unsupported native NUI layout format');}
 if(minor===2)return{kind:'nui-destroy',token:r.readInt()};
 if(minor===4){
  const patches=capture?[]:null;
  const updates=Array.from({length:count(r)},(_,index)=>{
   const update={token:r.readInt(),bind:string(r),value:readNuiJson(r,capture)};
   if(capture?.complete&&capture.patch!==null)patches.push([index,capture.patch]);
   return update;
  });
  return withPatch({kind:'nui-binds',updates},patches);
 }
 if(minor===5){const token=r.readInt(),element=string(r),layout=readNuiJson(r,capture);return withPatch({kind:'nui-layout',token,element,layout},capture?.patch??null);}
 throw Error('Unsupported native NUI server subtype');
}
const int=v=>Number.isInteger(v)&&v>=-2147483648&&v<=2147483647;
function typedEchoValue(value,tag,budget,depth=0){
 if(depth>64)throw Error('Invalid stock NUI echo types');
 if(typeof tag==='string'){
  if(--budget[0]<0||typeof value!=='number')throw Error('Invalid stock NUI echo number');
  if(/^f:[0-9a-f]{16}$/.test(tag)){
   const bytes=Uint8Array.from(tag.slice(2).match(/../g),part=>parseInt(part,16));
   return ubjsonFloat64(new DataView(bytes.buffer).getFloat64(0,true));
  }
  if(/^i:-?[1-9]\d{15,18}$/.test(tag)){
   const integer=BigInt(tag.slice(2));
   if(integer===BigInt.asIntN(64,integer)&&!Number.isSafeInteger(Number(integer))&&Number(integer)===value)return integer;
  }
  throw Error('Invalid stock NUI echo number');
 }
 if(!Array.isArray(tag)||tag.length===0||value===null||typeof value!=='object')throw Error('Invalid stock NUI echo types');
 const array=Array.isArray(value),result=array?value.slice():{...value};
 const seen=new Set();
 for(const pair of tag){
  if(!Array.isArray(pair)||pair.length!==2)throw Error('Invalid stock NUI echo types');
  const [key,child]=pair;
  if((array?!Number.isInteger(key)||key<0||key>=value.length:typeof key!=='string'||!Object.hasOwn(value,key))||seen.has(key))throw Error('Invalid stock NUI echo path');
  seen.add(key);
  Object.defineProperty(result,key,{value:typedEchoValue(value[key],child,budget,depth+1),enumerable:true,writable:true,configurable:true});
 }
 return result;
}

function typedEchoPayload(event){
 const {type,element,index,payload,stockNuiEcho:patch}=event;
 if(type!=='unknown-bind'||element!=='_window_'||index!==-1||!payload||Array.isArray(payload)||typeof payload.bind!=='string'||!Object.hasOwn(payload,'value')||Object.keys(payload).length!==2||!Array.isArray(patch)||patch.length!==2||patch[0]!==1)throw Error('Invalid stock NUI echo event');
 return {bind:payload.bind,value:patch[1]===null?payload.value:typedEchoValue(payload.value,patch[1],[8192])};
}

export function nuiInputRequest({events=[],binds=[]},{indexedBinds=true,typedUnknownBindEcho=false}={}){
 if(!Array.isArray(events)||!Array.isArray(binds)||events.length&&binds.length||events.length+binds.length<1||events.length+binds.length>65535)throw Error('Invalid native NUI input batch');
 const w=new NativeMessageWriter(1);
 w.create(64,0xffffffff,1);
 const entries=events.length?events:binds,minor=events.length?3:4;
 w.writeInt(entries.length);
 for(const e of entries){
  if(!int(e.token)||e.token===0||!int(e.index??-1))throw Error('Invalid native NUI input identity');
  w.writeInt(e.token);
  if(minor===3){
   if(typeof e.type!=='string'||typeof e.element!=='string')throw Error('Invalid native NUI event');
   w.writeStringBytes(scriptStringBytes(e.type));
   w.writeStringBytes(scriptStringBytes(e.element));
   w.writeInt(e.index??-1);
   if(typedUnknownBindEcho&&e.stockNuiEcho!==undefined){
    if(events.length!==1)throw Error('Invalid stock NUI echo batch');
    writeNuiJson(w,typedEchoPayload(e),{stockTyped:true});
   }else writeNuiJson(w,e.payload??null);
  }else{
   if(typeof e.bind!=='string'||!e.bind)throw Error('Invalid native NUI bind');
   w.writeStringBytes(scriptStringBytes(e.bind));
   writeNuiJson(w,e.value);
   if(indexedBinds)w.writeInt(e.index??-1);
  }
 }
 w.setPrefix(Uint8Array.of(112,55,minor));return Uint8Array.from(w.getWriteMessage().data);
}
