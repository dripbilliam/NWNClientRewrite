import assert from 'node:assert/strict';
import test from 'node:test';
import {NetworkWorld} from '../../../src/network_world.js';
import {RawCombatEvents} from '../raw-combat-events.cjs';
import {RawWorldDeltas} from '../raw-world-deltas.cjs';
import {RawWorldMotion,creatureReentryFrame} from '../raw-world-motion.cjs';

const id=0x80000042,other=id+1,areaId=91,connection=3,generation=7;
const create=(x,actor=id)=>({action:'create',id:actor,objectType:5,state:{position:[x,1,0],orientation:[0,1,0],animation:0}});
const update=x=>({action:'update',id,objectType:5,state:{position:[x,1,0]}});
const remove={action:'delete',id,objectType:5,remove:1};

function session(controlled,receipts){
 const world=new NetworkWorld(),identities=new RawCombatEvents(),deltas=new RawWorldDeltas(),motion=new RawWorldMotion();
 world.areaId=areaId;
 world.apply({kind:'object-control',major:5,minor:2,playerId:0,objectId:controlled?id:other});
 function apply(...records){
  const message={kind:'object-updates',complete:true,records:structuredClone(records)};
  assert.equal(world.apply(message),true);
  return message;
 }
 function deliver(...records){
  const message=apply(...records);
  const reentry=creatureReentryFrame(world,generation,connection,message,identities);
  return motion.records(world,connection,generation,reentry,receipts,deltas.base,identities);
 }
 function snapshot(serial){
  const source={objects:world.registry.objects,changed:world.takeRawWorldObjectChanges(),
   project:o=>world.entityDisclosures.transportRow(o,identities.object(o))};
  const data={area:{id:areaId},controlledId:world.localObjectId};
  const result=deltas.plan({serial,connection,generation,data,source});
  return result.objects.find(o=>o.id===id);
 }
 const ack=serial=>assert.equal(deltas.acknowledge({serial,connection,generation}),true);
 apply(create(1),create(5,other));
 const first=snapshot(1);
 return {first,deliver,snapshot,ack};
}

test('only movements for a returned actor carry its reentry serial',()=>{
 const world=new NetworkWorld(),motion=new RawWorldMotion(),identities=new RawCombatEvents();
 world.areaId=areaId;
 const apply=(...records)=>world.apply({kind:'object-updates',complete:true,records});
 apply(create(1),create(5,other));
 world.entityDisclosures.token(world.registry.get(id));
 apply(update(2),remove,create(3),update(4),{...update(6),id:other});
 const receipt={serial:91,receipts:[{objectId:id}]};
 const records=motion.records(world,connection,generation,receipt,false,null,identities);
 assert.deepEqual(records.map(row=>[row.id,row.revision,row.reentrySerial,row.changes.position[0]]),
  [[id,1,91,3],[id,2,91,4],[other,3,undefined,6]]);
 const life=world.entityDisclosures.existingToken(world.registry.get(id));
 assert.ok(life>0);
 assert.equal(records[0].clientKnownLifetime,life);
 assert.equal(records[1].clientKnownLifetime,life);
 apply(update(7));
 const [later]=motion.records(world,connection,generation,null,false,null,identities);
 assert.equal(Object.hasOwn(later,'reentrySerial'),false);
 assert.equal(later.revision,4);
});

for(const controlled of [false,true])for(const receipts of [false,true]){
 const mode=(controlled?'controlled':'remote')+', receipts '+(receipts?'on':'off');
 test('replacement movement precedes its snapshot and belongs only to the new disclosure, '+mode,()=>{
  const {first,deliver,snapshot,ack}=session(controlled,receipts);
  // Movements still publish while the preceding raw snapshot is awaiting ACK.
  const moved=deliver(update(2),remove,create(3),update(4));
  ack(1);
  const next=snapshot(2);
  assert.equal(first.nativeLifetime,next.nativeLifetime);
  assert.ok(next.clientKnownLifetime>first.clientKnownLifetime);
  assert.deepEqual(moved.map(r=>[r.created,r.changes.position[0]]),[[true,3],[false,4]]);
  for(const row of moved){
   assert.equal(row.clientKnownLifetime,next.clientKnownLifetime);
   assert.notEqual(row.rawMotionMirror,true);
  }
  ack(2);
  assert.deepEqual(deliver(remove),[]);
  const [created]=deliver(create(5));
  const latest=snapshot(3);
  assert.ok(latest.clientKnownLifetime>next.clientKnownLifetime);
  assert.equal(created.clientKnownLifetime,latest.clientKnownLifetime);
  assert.notEqual(created.rawMotionMirror,true);
 });
 test('repeated create and all ordered updates retain the disclosure, '+mode,()=>{
  const {first,deliver,snapshot,ack}=session(controlled,receipts);
  ack(1);
  const rows=[...deliver(create(2)),...deliver(update(3),update(4))];
  const next=snapshot(2);
  assert.equal(next.clientKnownLifetime,first.clientKnownLifetime);
  assert.deepEqual(rows.map(r=>r.changes.position[0]),[2,3,4]);
  for(const row of rows)assert.equal(row.clientKnownLifetime,first.clientKnownLifetime);
  assert.deepEqual(rows.map(r=>r.rawMotionMirror===true),[false,false,receipts]);
 });
}
