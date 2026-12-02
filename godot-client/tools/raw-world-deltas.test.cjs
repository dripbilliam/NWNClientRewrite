const test=require('node:test'),assert=require('node:assert/strict'),{RawWorldDeltas}=require('./raw-world-deltas.cjs'),{rawWorldFrames}=require('./raw-world-frames.cjs');
const scope={connection:3,generation:7},object=id=>({id,objectType:5,replicated:{position:[id,2,3],wide:42n}});
function input(serial,objects,header={}){return{...scope,serial,data:{area:{id:12},controlledId:1,objects,...header}};}
test('first snapshot and acknowledged object deltas reconstruct exact raw state',()=>{
 const planner=new RawWorldDeltas(),objects=Array.from({length:643},(_,i)=>object(i));let full=planner.plan(input(1,objects));
 assert.equal(full.bridgeMode,'full');assert.equal(full.objects.length,643);assert.equal(planner.acknowledge({...scope,serial:1}),true);
 assert.equal(planner.plan(input(2,objects)),null);
 objects[100].replicated.position[0]=456;objects.splice(4,1);objects.push(object(999));
 const delta=planner.plan(input(3,objects));assert.equal(delta.bridgeMode,'delta');assert.equal(delta.bridgeBaseSerial,1);assert.deepEqual(delta.removedObjectIds,[4]);assert.deepEqual(delta.objects.map(o=>o.id),[100,999]);
 const mirror=new Map(full.objects.map(o=>[o.id,structuredClone(o)]));for(const id of delta.removedObjectIds)mirror.delete(id);for(const o of delta.objects)mirror.set(o.id,o);
 assert.deepEqual([...mirror].sort((a,b)=>a[0]-b[0]),objects.map(o=>[o.id,o]).sort((a,b)=>a[0]-b[0]));
 const frames=[...rawWorldFrames({...scope,serial:3,data:delta})].map(JSON.parse);assert.equal(frames[0].count,2);assert.equal(frames[0].data.bridgeBaseSerial,1);assert.equal(frames.find(f=>f.objects).objects[0].replicated.wide.native64,'42');
});
test('only exact acknowledgement commits; reconnect/area/reset require full state',()=>{
 const p=new RawWorldDeltas();p.plan(input(1,[object(1)]));
 for(const bad of [{connection:2,generation:7,serial:1},{connection:3,generation:8,serial:1},{connection:3,generation:7,serial:2}])assert.equal(p.acknowledge(bad),false);
 assert.throws(()=>p.plan(input(2,[])),/acknowledgement/);assert.equal(p.acknowledge({...scope,serial:1}),true);
 const next=p.plan({...input(2,[object(1)]),generation:8});assert.equal(next.bridgeMode,'full');assert.equal(next.bridgeBaseSerial,-1);p.reset();
 assert.equal(p.acknowledge({connection:3,generation:8,serial:2}),false);assert.equal(p.plan({...input(3,[object(1)]),connection:4}).bridgeMode,'full');
});
test('metadata-only changes are delivered; source objects remain unmodified',()=>{
 const p=new RawWorldDeltas(),objects=[object(1)],before=structuredClone(objects);p.plan(input(1,objects));p.acknowledge({...scope,serial:1});
 const delta=p.plan(input(2,objects,{inventory:{inventories:[['I',{entries:[{id:5}]}]]}}));assert.equal(delta.objects.length,0);assert.equal(delta.inventory.inventories[0][1].entries[0].id,5);assert.deepEqual(objects,before);
 assert.deepEqual(delta.area,{id:12});
 assert.equal(Object.hasOwn(delta,'bridgeReuseArea'),false);
});
test('only the exact acknowledged area is shared, with changes and travel sent in full',()=>{
 const planner=new RawWorldDeltas(),objects=[object(1)],area={id:12,tiles:[{orientation:1}],weather:{rain:0}};
 const begin=(serial,changes={})=>planner.plan({...input(serial,objects,{area,...changes}),reuseArea:true});
 const ack=(serial,generation=scope.generation)=>planner.acknowledge({...scope,serial,generation});
 assert.deepEqual(begin(1).area,area);assert.equal(ack(1),true);
 const delta=begin(2,{time:{hour:3}});
 assert.equal(delta.bridgeReuseArea,true);assert.equal(Object.hasOwn(delta,'area'),false);assert.equal(delta.bridgeBaseSerial,1);
 assert.equal(ack(2),true);
 area.weather.rain=1;
 const changed=begin(3,{time:{hour:3}});
 assert.deepEqual(changed.area,area);assert.equal(Object.hasOwn(changed,'bridgeReuseArea'),false);
 assert.equal(ack(3),true);
 assert.equal(begin(4,{time:{hour:4}}).bridgeBaseSerial,3);assert.equal(ack(4),true);
 const travel=planner.plan({...input(5,objects,{area}),generation:8,reuseArea:true});
 assert.equal(travel.bridgeMode,'full');assert.deepEqual(travel.area,area);
 assert.equal(Object.hasOwn(travel,'bridgeReuseArea'),false);
});
test('invalid identity/count and duplicates are rejected without a pending transaction',()=>{
 const p=new RawWorldDeltas();for(const objects of [[object(1),object(1)],[{id:NaN}],Array(65537).fill(object(1))])assert.throws(()=>p.plan(input(1,objects)),/Invalid/);
 assert.equal(p.pending,null);assert.equal(p.plan(input(1,[])).bridgeMode,'full');
});

test('tracked bridge encodes one changed row and keeps its ACK and wire order',()=>{
 const planner=new RawWorldDeltas(),objects=new Map(Array.from({length:643},(_,i)=>[i,object(i)]));
 const seen=[];
 const plan=(serial,changed)=>planner.plan({...scope,serial,data:{area:{id:12},controlledId:1},reuseArea:true,
  source:{objects,changed,project:row=>{seen.push(row.id);return row;}}});
 assert.equal(plan(1,null).objects.length,643);
 assert.equal(planner.acknowledge({...scope,serial:1}),true);
 seen.length=0;
 objects.get(100).replicated.position[0]=700;
 const delta=plan(2,new Set([100]));
 assert.equal(delta.bridgeBaseSerial,1);
 assert.deepEqual(seen,[100]);
 assert.deepEqual(planner.lastPlan,{sparse:true,scannedRows:1,reconciledRows:0,projectedRows:1,encodedRows:1,upserts:1,removed:0});
 assert.equal(planner.base.records.get(100).includes('700'),false);
 // Receive more work while the preceding version is in flight.
 objects.get(100).replicated.position[0]=702;
 objects.get(10).replicated.position[0]=710;
 assert.equal(planner.acknowledge({...scope,serial:1}),false);
 assert.throws(()=>plan(3,new Set([100,10])),/acknowledgement/);
 assert.equal(planner.acknowledge({...scope,serial:2}),true);
 assert.equal(planner.base.records.get(100).includes('700'),true);
 seen.length=0;
 const next=plan(3,new Set([100,10]));
 assert.equal(next.bridgeBaseSerial,2);
 assert.deepEqual(seen,[10,100]);
 assert.deepEqual(next.objects.map(row=>row.id),[10,100]);
 assert.equal(planner.acknowledge({...scope,serial:3}),true);
 seen.length=0;
 assert.equal(plan(4,new Set()),null);
 assert.deepEqual(seen,[]);
});

test('raw bridge counts real row work and separates optional timing phases',()=>{
 const planner=new RawWorldDeltas(),a=object(1),b=object(2);
 const objects=new Map([[a.id,a],[b.id,b]]);
 let ticks=0;
 const clock=()=>++ticks;
 const plan=(serial,changed,recordTiming)=>planner.plan({
  ...input(serial,undefined),clock:recordTiming?clock:null,source:{objects,changed,project:row=>row,acceptedMotion:()=>null}
 });
 plan(1,null,false);
 assert.deepEqual(planner.lastPlan,{sparse:false,scannedRows:2,reconciledRows:0,projectedRows:2,encodedRows:2,upserts:2,removed:0});
 assert.equal(planner.acknowledge({...scope,serial:1}),true);
 a.replicated.position[0]=10;
 plan(2,new Set([a.id]),true);
 assert.deepEqual(planner.lastPlan,{sparse:true,scannedRows:1,reconciledRows:0,projectedRows:1,encodedRows:1,upserts:1,removed:0,
  timing:{projectMs:1,encodeRowsMs:1,motionCompareMs:1,encodeHeaderMs:1}});
 assert.equal(planner.acknowledge({...scope,serial:2}),true);
 objects.delete(b.id);
 plan(3,new Set([b.id]),false);
 assert.deepEqual(planner.lastPlan,{sparse:false,scannedRows:1,reconciledRows:2,projectedRows:1,encodedRows:1,upserts:0,removed:1});
 assert.equal(ticks,8);
});

test('tracked bridge reconciles insertion and removal in registry order',()=>{
 const planner=new RawWorldDeltas(),objects=new Map([[2,object(2)],[3,object(3)]]);
 const plan=(serial,changed,generation=scope.generation)=>planner.plan({...scope,generation,serial,data:{area:{id:12}},reuseArea:true,
  source:{objects,changed,project:row=>row}});
 plan(1,null);
 assert.equal(planner.acknowledge({...scope,serial:1}),true);
 objects.delete(2);
 objects.get(3).replicated.position[0]=700;
 objects.set(1,object(1));
 const delta=plan(2,new Set([1,2,3]));
 assert.equal(planner.lastPlan.sparse,false);
 assert.deepEqual(delta.removedObjectIds,[2]);
 assert.deepEqual(delta.objects.map(row=>row.id),[3,1]);
 assert.equal(planner.acknowledge({...scope,serial:2}),true);
 assert.equal(plan(3,new Set(),scope.generation+1).bridgeMode,'full');
});

test('world stages ordered movement, mixed state, and lifetime dirt before snapshot planning',async()=>{
 const {NetworkWorld}=await import('../../src/network_world.js');
 const {RawCombatEvents}=require('./raw-combat-events.cjs');
 const areaId=0x80000001,actorId=0x80000002,peerId=0x80000003;
 const world=new NetworkWorld({onDiagnostic:()=>{}});
 world.areaId=areaId;
 const apply=(records)=>world.apply({kind:'object-updates',complete:true,records});
 const row=(id,action,state={})=>({id,action,objectType:5,state});
 apply([row(actorId,'create',{position:[4,0,0]}),row(peerId,'create',{position:[2,0,0]})]);
 const rawCombat=new RawCombatEvents(),changed=new RawWorldDeltas(),reference=new RawWorldDeltas();
 let serial=0;
 const project=(object)=>world.entityDisclosures.transportRow(object,{...rawCombat.object(object),nativeActorNameState:world.nativeActorNameTransport(object)});
 function round(expectedDirty,expectedWork){
  serial++;
  const data={area:{id:areaId},controlledId:world.localObjectId};
  const objects=world.registry.objects;
  const dirty=world.takeRawWorldObjectChanges();
  assert.deepEqual(dirty,expectedDirty);
  const next=changed.plan({...scope,serial,data,reuseArea:true,source:{objects,changed:dirty,project}});
  const all=reference.plan({...scope,serial,data:{...data,objects:[...objects.values()].map(project)},reuseArea:true});
  assert.deepEqual(next,all);
  assert.equal(changed.lastPlan.encodedRows,expectedWork);
  if(next){assert.equal(changed.acknowledge({...scope,serial}),true);assert.equal(reference.acknowledge({...scope,serial}),true);}
  return next;
 }
 round(null,2);
 apply([row(actorId,'update',{position:[5,0,0],path:[[0,0],[10,0]],animation:2,actionFlag:255})]);
 assert.equal(world.presentationChanges[0].changes.actionFlag,255);
 round(new Set([actorId]),1);
 apply([row(peerId,'update',{position:[3,0,0],hitPoints:{current:19}}),row(actorId,'update',{position:[6,0,0]})]);
 assert.equal(round(new Set([peerId,actorId]),2).objects[1].replicated.hitPoints.current,19);
 const lifetime=world.entityDisclosures.token(world.registry.get(peerId));
 apply([{action:'delete',id:peerId,objectType:5,remove:1},row(peerId,'create',{position:[7,0,0]})]);
 const alive=round(new Set([peerId]),1).objects[0];
 assert.notEqual(alive.clientKnownLifetime,lifetime);
 assert.equal(alive.replicationRemoved,false);
 world.apply({kind:'module-time',changes:{hour:7}});
 assert.equal(round(new Set(),0),null);
});

test('only the acknowledged mirror can satisfy movement-only raw dirt',()=>{
 const {RawWorldMotion}=require('./raw-world-motion.cjs');
 const motion=new RawWorldMotion(),areaId=12;
 const a={id:3,objectType:5,clientKnownLifetime:7,areaId,replicated:{position:[0,1,2],animation:0},name:'same actor'};
 const objects=new Map([[a.id,a]]),planner=new RawWorldDeltas();
 motion.bind(scope.connection,scope.generation,areaId);
 const plan=(serial,changed)=>planner.plan({...scope,serial,reuseArea:true,data:{area:{id:areaId}},source:{
  objects,changed,project:row=>structuredClone(row),
  acceptedMotion:(row,encoded,prior)=>motion.annotate(row,encoded,prior,scope.connection,scope.generation,areaId)
 }});
 const remember=(revision)=>motion.remember({id:a.id,revision,clientKnownLifetime:a.clientKnownLifetime,rawMotionMirror:true,
  changes:{position:a.replicated.position},initial:{animation:a.replicated.animation}},a);
 const receipt=(revision,lifetime=a.clientKnownLifetime,generation=scope.generation)=>motion.receive({...scope,generation,areaId,
  rawWorldMotionReceipts:[[a.id,lifetime,revision]]});
 const ack=serial=>assert.equal(planner.acknowledge({...scope,serial}),true);

 plan(1,null);ack(1);
 a.replicated.position=[1,1,2];remember(1);
 assert.equal(plan(2,new Set([a.id])).objects[0].rawMotionRevision,undefined);ack(2);
 a.replicated.position=[2,1,2];remember(2);
 receipt(1);receipt(2,8);receipt(2,7,scope.generation+1);
 assert.equal(motion.counts.rejected,3);
 receipt(2);
 assert.equal(plan(3,new Set([a.id])),null);
 assert.deepEqual(JSON.parse(planner.base.records.get(a.id)),a);
 assert.equal(planner.base.serial,2);
 assert.equal(motion.counts.suppressed,1);

 a.replicated.position=[3,1,2];remember(3);receipt(3);
 a.replicated.hitPoints={current:11};
 const mixed=plan(4,new Set([a.id])).objects[0];
 assert.equal(mixed.rawMotionRevision,3);
 assert.deepEqual(mixed.replicated.hitPoints,{current:11});
 assert.deepEqual(mixed.replicated.position,[3,1,2]);
 ack(4);
 assert.equal(Object.hasOwn(JSON.parse(planner.base.records.get(a.id)),'rawMotionRevision'),false);

 a.clientKnownLifetime=8;
 a.replicated.position=[4,1,2];remember(4);receipt(4);
 const fresh=plan(5,new Set([a.id])).objects[0];
 assert.equal(fresh.rawMotionRevision,undefined);
 assert.equal(fresh.clientKnownLifetime,8);
 ack(5);
 motion.bind(scope.connection,scope.generation+1,areaId);
 receipt(4);
 assert.equal(motion.counts.accepted,3);
 assert.equal(motion.counts.rejected,4);
});

test('a mirrored receipt cannot replace the raw removal of an omitted facing target',()=>{
 const {RawWorldMotion}=require('./raw-world-motion.cjs');
 const motion=new RawWorldMotion(),areaId=12;
 const object={id:3,objectType:5,clientKnownLifetime:7,areaId,replicated:{position:[0,1,2],facingTarget:45}};
 const objects=new Map([[object.id,object]]),planner=new RawWorldDeltas();
 const plan=(serial,changed)=>planner.plan({
  ...input(serial,undefined),source:{
   objects,changed,project:row=>row,
   acceptedMotion:(row,encoded,prior)=>motion.annotate(row,encoded,prior,scope.connection,scope.generation,areaId)
  }
 });
 motion.bind(scope.connection,scope.generation,areaId);
 plan(1,null);assert.equal(planner.acknowledge({...scope,serial:1}),true);
 object.replicated={position:[1,1,2]};
 motion.remember({id:object.id,revision:1,clientKnownLifetime:7,rawMotionMirror:true,
  changes:{position:[1,1,2]},initial:{}},object);
 motion.receive({kind:'raw-world-motion-accepted',...scope,areaId,rawWorldMotionReceipts:[[object.id,7,1]]});
 const [changed]=plan(2,new Set([object.id])).objects;
 assert.equal(Object.hasOwn(changed.replicated,'facingTarget'),false);
 assert.equal(Object.hasOwn(changed,'rawMotionRevision'),false);
 assert.deepEqual(motion.counts,{accepted:1,rejected:0,suppressed:0,marked:0});
});

test('mirror uses canonical initial overrides and stable values from the ordered send',()=>{
 const {RawWorldMotion}=require('./raw-world-motion.cjs');
 const motion=new RawWorldMotion(),areaId=12;
 const a={id:3,objectType:5,clientKnownLifetime:7,areaId,replicated:{position:[2,1,2],animation:0}};
 const before=JSON.stringify(a);
 motion.bind(scope.connection,scope.generation,areaId);
 const seed={position:[3,1,2]};
 motion.remember({id:a.id,revision:10,clientKnownLifetime:7,rawMotionMirror:true,
  changes:{position:[4,1,2],animation:0},initial:seed},a);
 seed.position[0]=23;
 motion.receive({...scope,areaId,rawWorldMotionReceipts:[[a.id,7,10]]});
 const compare=()=>motion.annotate(a,JSON.stringify(a),before,scope.connection,scope.generation,areaId);
 assert.equal(compare(),null);
 a.replicated.position=[3,1,2];
 assert.deepEqual(compare(),{suppressed:true});
 motion.receive({...scope,areaId,rawWorldMotionReceipts:Array(129).fill([a.id,7,10])});
 assert.equal(motion.counts.accepted,1);
 assert.equal(motion.counts.rejected,1);
});
