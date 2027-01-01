const {isDeepStrictEqual}=require('node:util');

const MAX_RECEIPTS=128;
const MAX_PENDING_ACTORS=1024;
const movementKeys=['position','orientation','facingTarget','animation','path','walkRate','runRate','field8F4','field8EC','actionFlag'];
const MOTION_FIELDS=[...movementKeys,'animationTime','animationSpeed'];
const counters=()=>({accepted:0,rejected:0,suppressed:0,marked:0});
const validId=id=>Number.isSafeInteger(id)&&id>=0&&id<=0xffffffff;
const positive=value=>Number.isSafeInteger(value)&&value>0;

class RawWorldMotion {
 constructor(){this.revision=0;this.counts=counters();this.reset();}
 reset(){this.scope=null;this.sent=new Map();}
 bind(connection,generation,areaId){
  if(this.scope?.connection===connection&&this.scope?.generation===generation&&this.scope?.areaId===areaId)return;
  this.scope={connection,generation,areaId};
  this.sent.clear();
 }
 records(world,connection,areaGeneration,creatureReentry,receipts,base,rawCombat){
  const records=[];
  const reentering=creatureReentry?new Set(creatureReentry.receipts.map(row=>row.objectId)):null;
  const mirrored=receipts?new Map():null;
  const createdActors=mirrored?new Set():null;
  if(mirrored)this.bind(connection,areaGeneration,world.areaId);
  // The registry now contains the final disclosure of this transaction.
  // Motion preceding its last delete belongs to an earlier occupant.
  const events=world.presentationChanges;
  let lastDelete;
  for(let i=0;i<events.length;i++){
   if(events[i].action==='delete')(lastDelete??=new Map()).set(events[i].id,i);
  }
  for(let i=0;i<events.length;i++){
   const event=events[i];
   if(event.action!=='movement'||i<(lastDelete?.get(event.id)??-1))continue;
   const object=world.registry.get(event.id);
   if(!object||object.objectType!==5||object.areaId!==world.areaId||object.replicationRemoved)continue;
   // send encodes this DTO synchronously. Borrow already-owned values for
   // the wire instead of cloning the same movement fields a second time.
   const initial={};
   let changes=event.changes;
   const retainedPosition=world.retainedPositionMark(event);
   if(mirrored&&event.created){createdActors.add(event.id);mirrored.delete(event.id);}
   const eventSource=mirrored?world.rawMovementSource(event):null;
   if(eventSource){
    changes={...changes};
    for(const key of ['animationTime','animationSpeed'])if(eventSource[key]!==undefined)changes[key]=eventSource[key];
   }
   const keys=event.retainedPositionOnly?[]:eventSource?MOTION_FIELDS:movementKeys;
   for(const key of keys){
    const value=object.replicated[key];
    if(value!==undefined&&(!eventSource||!Object.hasOwn(changes,key)||!Object.is(eventSource[key],value)))initial[key]=value;
   }
   // A movement can precede its snapshot even with receipts disabled.
   const record={id:event.id,revision:++this.revision,clientKnownLifetime:world.entityDisclosures.token(object),
    created:Boolean(event.created),changes,initial};
   if(reentering?.has(event.id))record.reentrySerial=creatureReentry.serial;
   if(retainedPosition)record.retainedPosition={...retainedPosition,nativeLifetime:rawCombat.identity(object)};
   if(eventSource){
    record.sparseInitial=true;
    mirrored.set(event.id,{record,object});
   }
   records.push(record);
  }
  if(mirrored)for(const {record,object} of mirrored.values()){
   // A row cannot attest an unknown or still-initializing canonical actor.
   // The receiver additionally validates installed identity before receipt.
   if(createdActors.has(record.id)||base?.generation!==areaGeneration||!base.records.has(record.id))continue;
   if(record.clientKnownLifetime===null)continue;
   record.rawMotionMirror=true;
   this.remember(record,object);
  }
  return records;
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
  this.counts.marked++;
  // The live producer owns plain projected rows through framing. Only a
  // new, final numeric property can reuse those bytes. A preexisting key
  // must retain its original order, and a custom serializer owns its output.
  const appendRevision=!Object.hasOwn(object,'rawMotionRevision')&&!('toJSON' in object)&&
   Object.getPrototypeOf(object)===Object.prototype&&encoded.startsWith('{')&&encoded.endsWith('}')&&encoded!=='{}';
  return {row:{...object,rawMotionRevision:entry.revision},appendRevision};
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
