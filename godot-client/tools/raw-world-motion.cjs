const {isDeepStrictEqual}=require('node:util');

const MAX_RECEIPTS=128;
const MAX_PENDING_ACTORS=1024;
const MOTION_FIELDS=['position','orientation','facingTarget','animation','path','walkRate','runRate','field8F4','field8EC','actionFlag','animationTime','animationSpeed'];
const counters=()=>({accepted:0,rejected:0,suppressed:0,marked:0});
const validId=id=>Number.isSafeInteger(id)&&id>=0&&id<=0xffffffff;
const positive=value=>Number.isSafeInteger(value)&&value>0;

class RawWorldMotion {
 constructor(){this.counts=counters();this.reset();}
 reset(){this.scope=null;this.sent=new Map();}
 bind(connection,generation,areaId){
  if(this.scope?.connection===connection&&this.scope?.generation===generation&&this.scope?.areaId===areaId)return;
  this.scope={connection,generation,areaId};
  this.sent.clear();
 }
 remember(record,object){
  const lifetime=record.clientKnownLifetime,revision=record.revision;
  if(!this.scope||record.rawMotionMirror!==true||!validId(record.id)||!positive(lifetime)||!positive(revision)||
     object.id!==record.id||object.areaId!==this.scope.areaId||object.replicationRemoved)return;
  const fields={};
  for(const key of MOTION_FIELDS){
   // Initial contains the latest canonical value when the ordered event is
   // an earlier update or lacks a field. It deliberately wins a conflict.
   const value=Object.hasOwn(record.initial,key)?record.initial[key]:record.changes[key];
   if(value!==undefined)fields[key]=value;
  }
  this.sent.delete(record.id);
  this.sent.set(record.id,{lifetime,revision,fields:structuredClone(fields),accepted:false});
  if(this.sent.size>MAX_PENDING_ACTORS)this.sent.delete(this.sent.keys().next().value);
 }
 receive({connection,generation,areaId,rawWorldMotionReceipts}){
  if(rawWorldMotionReceipts===undefined)return;
  if(!this.scope||connection!==this.scope.connection||generation!==this.scope.generation||areaId!==this.scope.areaId||
     !Array.isArray(rawWorldMotionReceipts)||rawWorldMotionReceipts.length>MAX_RECEIPTS){
   this.counts.rejected++;return;
  }
  for(const receipt of rawWorldMotionReceipts){
   const [id,lifetime,revision]=Array.isArray(receipt)&&receipt.length===3?receipt:[];
   const entry=validId(id)?this.sent.get(id):null;
   if(!entry||entry.lifetime!==lifetime||entry.revision!==revision){
    this.counts.rejected++;continue;
   }
   if(!entry.accepted){entry.accepted=true;this.counts.accepted++;}
  }
 }
 annotate(object,encoded,previous,connection,generation,areaId){
  if(!this.scope||connection!==this.scope.connection||generation!==this.scope.generation||areaId!==this.scope.areaId)return null;
  const entry=this.sent.get(object.id);
  if(!entry?.accepted||entry.lifetime!==object.clientKnownLifetime||!previous||object.replicationRemoved||object.areaId!==areaId)return null;
  const source=object.replicated;
  for(const key of MOTION_FIELDS)if(!isDeepStrictEqual(source?.[key],entry.fields[key]))return null;
  const prior=JSON.parse(previous);
  if(prior.clientKnownLifetime!==entry.lifetime||prior.replicationRemoved||prior.areaId!==areaId||prior.objectType!==5||!prior.replicated)return null;
  // Ordered movement merges supplied fields. Only the raw replacement can
  // clear a field omitted by the canonical row, including an old facing lock.
  for(const key of MOTION_FIELDS)if(Object.hasOwn(prior.replicated,key)&&!Object.hasOwn(entry.fields,key))return null;
  Object.assign(prior.replicated,entry.fields);
  // The planned row is complete. Exact equivalence after replaying only
  // mirrored fields rules out every unacknowledged metadata/appearance change.
  if(JSON.stringify(prior)===encoded){
   this.counts.suppressed++;return {suppressed:true};
  }
  this.counts.marked++;return {row:{...object,rawMotionRevision:entry.revision}};
 }
}

function creatureReentryFrame(world,generation,connection,message,visualIdentities){
 if(message.kind!=='object-updates'||!Number.isSafeInteger(generation)||generation<0||!Number.isSafeInteger(connection)||connection<0)return null;
 const admitted=world.takeCreatureReentries(message.records);
 if(admitted===null)return null;
 const receipts=[];
 for(const proof of admitted){
  const object=world.registry.get(proof.objectId);
  if(object?.objectType!==5||object.replicationRemoved||object.areaId!==world.areaId||proof.areaId!==world.areaId||
     world.entityDisclosures.existingToken(object)!==proof.knownLifetime)continue;
  const owner=world.nativeClockOwnerTransport(object);
  if(owner?.connection!==connection||!owner.physicalCurrent||owner.epoch!==proof.lifecycleEpoch||owner.physicalToken!==proof.physicalToken)continue;
  const {areaId,...fields}=proof;
  receipts.push({...fields,nativeLifetime:visualIdentities.identity(object)});
 }
 return receipts.length?{kind:'raw-creature-reentry',connection,generation,areaId:world.areaId,serial:receipts[0].transaction,receipts}:null;
}

module.exports={RawWorldMotion,MOTION_FIELDS,creatureReentryFrame};
