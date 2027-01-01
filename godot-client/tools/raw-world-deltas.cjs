// Private bridge transport state only. Server fields remain opaque.
const {rawWorldObjectJson,stringify}=require('./raw-world-frames.cjs');
class RawWorldDeltas{
 constructor(){this.reset();}
 reset(){this.base=null;this.pending=null;this.lastPlan=null;}
 plan({connection,generation,serial,data,reuseArea=false,reuseUi=false,source=null,clock=null,reuseFullObjectJson=false,reuseDeltaObjectJson=false}){
  if(this.pending)throw Error('Raw world update is awaiting acknowledgement');
  const {objects,...header}=data??{};
  const registry=source?.objects??null;
  const count=source?registry?.size:objects?.length;
  if(!Number.isSafeInteger(connection)||connection<0||!Number.isSafeInteger(generation)||generation<0||!Number.isSafeInteger(serial)||serial<1||
     !Number.isSafeInteger(count)||count<0||count>65536||
     (source?!(registry instanceof Map)||typeof source.project!=='function'||(source.changed!==null&&!(source.changed instanceof Set)):!Array.isArray(objects))){
   throw Error('Invalid raw delta scope');
  }
  const full=!this.base||this.base.connection!==connection||this.base.generation!==generation;
  // A replacement registry, addition or hard removal needs insertion order
  // and cardinality reconciliation. Existing mixed updates are tracked by ID.
  const sparse=source&&!full&&registry===this.base.registry&&source.changed!==null&&count===this.base.records.size&&
   [...source.changed].every(id=>registry.has(id)&&this.base.records.has(id));
  const records=sparse?this.base.records:new Map();
  const order=sparse?this.base.order:new Map();
  const patch=sparse?new Map():null;
  const upserts=[];
  // Only a producer that owns its projected rows through synchronous
  // framing may reuse their comparison bytes. Other consumers can edit
  // a row between planning and delivery.
  const frameJson=source&&(full?reuseFullObjectJson:reuseDeltaObjectJson)?[]:null;
  const rows=sparse?[...source.changed].sort((a,b)=>order.get(a)-order.get(b)).map(id=>registry.get(id)):source?registry.values():objects;
  const timing=clock?{projectMs:0,encodeRowsMs:0,motionCompareMs:0,encodeHeaderMs:0}:null;
  let encodedRows=0;
  for(const row of rows){
   let object=row;
   if(source){
    const start=clock?clock():0;
    object=source.project(row);
    if(clock)timing.projectMs+=clock()-start;
   }
   const id=object?.id;
   if(!Number.isSafeInteger(id)||id<0||(source&&row.id!==id)||(!sparse&&records.has(id)))throw Error('Invalid or duplicate raw object identity');
   const encodeStart=clock?clock():0;
   const encoded=stringify(object);
   if(clock)timing.encodeRowsMs+=clock()-encodeStart;
   encodedRows++;
   if(sparse){
    const previous=records.get(id);
    if(previous!==encoded){
     patch.set(id,encoded);
     let projection;
     if(source.acceptedMotion){
      const compareStart=clock?clock():0;
      projection=source.acceptedMotion(object,encoded,previous);
      if(clock)timing.motionCompareMs+=clock()-compareStart;
     }
     if(!projection?.suppressed){
      const replacement=projection?.row;
      upserts.push(replacement??object);
      // Keep the ACK base unmarked. Only the owned wire copy gets the
      // receipt, before byte limits and paired chunk boundaries are set.
      if(frameJson){
       if(replacement==null)frameJson.push(encoded);
       else if(projection.appendRevision===true&&Number.isSafeInteger(replacement.rawMotionRevision))
        frameJson.push(encoded.slice(0,-1)+',"rawMotionRevision":'+replacement.rawMotionRevision+'}');
       else frameJson.push(null);
      }
     }
    }
   }else{
    order.set(id,records.size);
    records.set(id,encoded);
    if(full||this.base.records.get(id)!==encoded){
     upserts.push(object);
     frameJson?.push(encoded);
    }
   }
  }
  const removed=full||sparse?[]:[...this.base.records.keys()].filter(id=>!records.has(id));
  const headerStart=clock?clock():0;
  const encodedHeader=stringify(reuseArea?{...header,area:undefined}:header);
  const encodedArea=reuseArea?stringify(header.area):null;
  if(clock)timing.encodeHeaderMs=clock()-headerStart;
  const sameArea=!full&&encodedArea===this.base.area;
  const reconciledRows=full||sparse?0:this.base.records.size;
  // Every visited row reaches comparison encoding on a successful plan.
  this.lastPlan={sparse:Boolean(sparse),scannedRows:encodedRows,reconciledRows,projectedRows:source?encodedRows:0,encodedRows,upserts:upserts.length,removed:removed.length};
  if(timing)this.lastPlan.timing=timing;
  if(sameArea&&!upserts.length&&!removed.length&&encodedHeader===this.base.header){
   // A reconciled census may have changed only registry identity or row order.
   // No wire acknowledgement is needed because the encoded state is identical.
   if(sparse){
    // Motion receipts already confirm these rows on the receiver.
    for(const [id,encoded] of patch)records.set(id,encoded);
   }else{
    this.base.records=records;this.base.order=order;this.base.registry=registry;
   }
   return null;
  }
  this.pending={base:{connection,generation,serial,records,order,registry,header:encodedHeader,area:encodedArea},patch};
  // The receiver restores the exact area from the acknowledged delta base.
  const update={...header,objects:upserts,bridgeMode:full?'full':'delta',bridgeBaseSerial:full?-1:this.base.serial,removedObjectIds:removed};
  if(reuseArea&&sameArea&&header.area&&typeof header.area==='object'&&!Array.isArray(header.area)&&encodedArea!=='{}'){
   delete update.area;
   update.bridgeReuseArea=true;
  }
  // The comparison already includes all UI bytes. Reuse only across the
  // exact acknowledged header, never on a control, area or receipt change.
  if(reuseUi&&reuseArea&&sameArea&&update.bridgeReuseArea&&encodedHeader===this.base.header&&
     header.ui&&typeof header.ui==='object'&&!Array.isArray(header.ui)&&Object.values(header.ui).some(value=>value!==undefined)){
   delete update.ui;
   update.bridgeReuseUi=true;
  }
  if(frameJson)Object.defineProperty(update,rawWorldObjectJson,{value:frameJson});
  return update;
 }
 acknowledge({connection,generation,serial}){
  const pending=this.pending;
  if(!pending||pending.base.connection!==connection||pending.base.generation!==generation||pending.base.serial!==serial)return false;
  if(pending.patch)for(const [id,encoded] of pending.patch)pending.base.records.set(id,encoded);
  this.base=pending.base;this.pending=null;return true;
 }
}
module.exports={RawWorldDeltas};
