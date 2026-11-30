const {createWriteStream}=require('node:fs');
const {finished}=require('node:stream/promises');

const boundedInteger=(value,min,max)=>Number.isInteger(value)&&value>=min&&value<=max;
const hexByte=value=>value.toString(16).padStart(2,'0');

function journalRow(event){
 const {kind,direction,major,minor,id,length}=event;
 if(kind==='window-assigned')return{kind};
 if(kind==='application'){
  if((direction!=='in'&&direction!=='out')||!boundedInteger(major,0,255)||!boundedInteger(minor,0,255)||!boundedInteger(length,3,0xffffffff))return null;
  // Stock 26c6e573: complete initializer arrays at 0x1402d5fb0 and
  // 0x1402d6520, exact predicate 0x1402d5760, lookup/fallback 0x1402d5e60.
  const names=require('./native-network-message-names.json');
  const exact=names.combined[(major<<8)|minor],prefix=names.major[major];
  const name=exact??(prefix?`${prefix}_0x${hexByte(minor)}`:`0x${hexByte(major)}${hexByte(minor)}`);
  return{kind,direction,major,minor,length,name,stockRegistered:exact!==undefined};
 }
 if(kind!=='direct-send'&&kind!=='direct-receive'&&kind!=='direct-unhandled'&&kind!=='direct-disconnected')return null;
 if(!boundedInteger(id,0,0xffffffff)||!boundedInteger(length,4,0xffffffff))return null;
 return{kind,direction:kind==='direct-send'?'out':'in',id,length};
}

// Track the attached peer and the current browser scope. The journal never
// sees full packets, addresses, server names, identities, or message bodies.
function createNetworkApplicationJournal({output,report,isCurrent,isPreferenceScope}){
 const closing=new Set();
 const browser={stream:null,done:null};
 let active=null,sealed=false,enabled=false;

 function retire(owner){
  if(active?.owner!==owner)return;
  const lease=active;
  active=null;
  owner.off('closed',lease.onClose);
  owner.peer.setDebugNetworkObserver(null);
  closeStream(lease);
 }

 function closeStream(sink){
  if(!sink.stream||sink.stream.writableEnded)return;
  closing.add(sink.done);
  void sink.done.then(()=>closing.delete(sink.done));
  sink.stream.end();
 }

 function write(sink,suffix,row){
  const stats=report.debugNetwork??={queued:0,dropped:0,errors:0};
  if(!sink.stream){
   sink.stream=createWriteStream(output.replace(/\.json$/,`.debug-network-${suffix}.jsonl`),{flags:'wx',mode:0o600});
   sink.done=finished(sink.stream).catch(()=>{stats.errors++;});
  }
  if(sink.stream.destroyed||sink.stream.writableNeedDrain){stats.dropped++;return;}
  sink.stream.write(JSON.stringify(row)+'\n');
  stats.queued++;
 }

 function record(lease,event){
  if(active!==lease||!lease.enabled||!isCurrent(lease.owner,lease.connection))return;
  const row=journalRow(event);
  if(row)write(lease,lease.connection,row);
 }

 function attach(owner,connection){
  if(sealed||!isCurrent(owner,connection)||owner.peer.closed)return false;
  if(active&&(active.owner!==owner||active.connection!==connection))retire(active.owner);
  if(!active){
   if(!enabled)return true;
   active={owner,connection,onClose:()=>retire(owner),stream:null,done:null,enabled};
   owner.once('closed',active.onClose);
  }
  const lease=active;
  lease.enabled=enabled;
  owner.peer.setDebugNetworkObserver(enabled?row=>record(lease,row):null);
  return true;
 }

 return{
  setPreference(owner,connection,value){
   if(sealed||!isPreferenceScope(connection)||(owner&&!isCurrent(owner,connection)))return false;
   if(typeof value!=='boolean')throw new TypeError('Invalid native Debug Network property');
   enabled=value;
   if(owner)attach(owner,connection);
   return true;
  },
  observeServerQuery(connection,owned=()=>true){
   if(sealed||!isPreferenceScope(connection)||!owned())return undefined;
   return event=>{
    if(sealed||!enabled||!isPreferenceScope(connection)||!owned())return;
    if(event.kind!=='direct-send'&&event.kind!=='direct-receive')return;
    const row=journalRow(event);
    if(row)write(browser,'browser',{...row,connection});
   };
  },
  attach,
  retire,
  async close(){
   sealed=true;
   if(active)retire(active.owner);
   closeStream(browser);
   await Promise.all(closing);
  }
 };
}

module.exports={createNetworkApplicationJournal};
