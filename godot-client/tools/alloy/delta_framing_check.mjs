import assert from 'node:assert/strict';
import test from 'node:test';
import {RawWorldDeltas} from '../raw-world-deltas.cjs';
import {rawWorldFrames, rawWorldObjectJson, stringify} from '../raw-world-frames.cjs';
import {RawWorldMotion} from '../raw-world-motion.cjs';

const scope = {connection:3, generation:7}, areaId = 91;
const creature = id => ({id, areaId, objectType:5, clientKnownLifetime:7, replicated:{position:[id,1,2], animation:0},
  name:'Éто 🐺 ' + id, wide:42n});

function pair(objects, acceptedMotion) {
  const original = new RawWorldDeltas(), owned = new RawWorldDeltas();
  return (serial, changed, maximum = 4096, header = {}) => {
    const identity = {...scope,serial};
    const source = {objects, changed, project:row => structuredClone(row), acceptedMotion};
    const args = {...identity,source,data:{area:{id:areaId},...header},reuseArea:true,reuseFullObjectJson:true};
    const before = original.plan(args);
    const after = owned.plan({...args,reuseDeltaObjectJson:true});
    assert.deepEqual(after,before);
    assert.deepEqual(owned.lastPlan,original.lastPlan);
    if (after) {
      assert.equal(after[rawWorldObjectJson].length, after.objects.length);
      if (after.bridgeMode === 'delta') assert.equal(before[rawWorldObjectJson],undefined);
      for (const connection of [undefined,scope.connection]) {
        const frames = data => [...rawWorldFrames({...identity,connection,data},maximum)];
        assert.deepEqual(frames(after),frames(before));
      }
      assert.equal(owned.acknowledge({...identity,serial:serial + 1}),false);
      assert.throws(() => owned.plan(args),/awaiting acknowledgement/);
      assert.deepEqual(owned.pending.patch,original.pending.patch);
      for (const planner of [original,owned]) assert.equal(planner.acknowledge(identity),true);
    }
    assert.deepEqual(owned.base,original.base);
    return after;
  };
}

test('owned changes preserve byte counts, chunk order, census, removals and a header-only update', () => {
  const objects = new Map(Array.from({length:147},(_,i) => [i,creature(i)]));
  const round = pair(objects);
  round(1,null);
  const changed = new Set([...objects.keys()].reverse());
  for (const row of objects.values()) row.replicated.hitPoints = {current:19};
  const update = round(2,changed);
  assert.deepEqual(update.objects.map(row => row.id), [...objects.keys()]);
  assert.deepEqual(update[rawWorldObjectJson],update.objects.map(stringify));
  assert.equal(round(3,changed),null);
  assert.deepEqual(round(4,new Set(),4096,{controlledId:9}).objects,[]);
  objects.delete(90);
  objects.set(401,creature(401));
  assert.deepEqual(round(5,new Set([90,401])).removedObjectIds,[90]);
  for (const row of objects.values()) row.name += '\n"';
  round(6,null,1024*1024);
  objects.get(4).name = 'é'.repeat(4000);
  const large = round(7,new Set([4]),16384);
  assert.throws(() => [...rawWorldFrames({...scope,serial:7,data:large},4096)],/frame bound/);
});

test('emitted, motion-only and mixed rows preserve exact wire and acknowledgement state', () => {
  const motion = new RawWorldMotion();
  motion.bind(scope.connection,scope.generation,areaId);
  const objects = new Map([1,2,3,4].map(id => [id,creature(id)]));
  const round = pair(objects,(...args) => motion.annotate(...args,scope.connection,scope.generation,areaId));
  round(1,null);
  for (const id of [2,3]) {
    const actor = objects.get(id);
    actor.replicated.position[0] += 1;
    motion.remember({id,revision:id,clientKnownLifetime:7,rawMotionMirror:true,
      changes:{position:actor.replicated.position},initial:{animation:0}},actor);
    motion.receive({...scope,areaId,rawWorldMotionReceipts:[[id,7,id]]});
  }
  for (const id of [1,3,4]) objects.get(id).name += '!';
  const update = round(2,new Set([4,3,2,1]));
  assert.deepEqual(update.objects.map(row => row.id),[1,3,4]);
  assert.equal(update.objects[1].rawMotionRevision,3);
  assert.deepEqual(update[rawWorldObjectJson],update.objects.map(stringify));
  // The first two rows fit together until the receipt adds its revision.
  const limit = 1024 + Buffer.byteLength(stringify(objects.get(1))) + 1 + Buffer.byteLength(stringify(objects.get(3)));
  const chunks = data => [...rawWorldFrames({...scope,serial:2,data},limit)]
    .slice(1,-1).map(bytes => JSON.parse(bytes).objects.map(row => row.id));
  assert.deepEqual(chunks({...update,objects:[objects.get(1),objects.get(3),objects.get(4)]})[0],[1,3]);
  assert.deepEqual(chunks(update)[0],[1]);
  assert.deepEqual(chunks(update),chunks({...update}));
  assert.equal(round(3,new Set([2,3])),null);
  assert.equal(motion.counts.suppressed,2);
  assert.equal(motion.counts.marked,2);
});

test('callers who opt in only for full rows can still edit a planned delta', () => {
  const row = creature(7), planner = new RawWorldDeltas();
  const source = {objects:new Map([[7,row]]),changed:null,project:value => structuredClone(value)};
  const plan = serial => planner.plan({...scope,serial,data:{},source,reuseFullObjectJson:true});
  plan(1);
  assert.ok(planner.acknowledge({...scope,serial:1}));
  row.name = 'before';
  source.changed = new Set([7]);
  const update = plan(2);
  update.objects[0].name = 'after';
  const frames = [...rawWorldFrames({...scope,serial:2,data:update})];
  assert.equal(JSON.parse(frames[1]).objects[0].name,'after');
});

test('all sixteen mixed updates reuse their projected bytes without changing receipts or split chunks', () => {
  for (const mode of ['unchanged','metadata','unconfirmed','motion','mixed']) {
    const rows = new Map();
    for (let id=1; id<=48; id++) {
      const row = creature(id);
      row.name += '\n"\\' + 'é'.repeat(250);
      row.appearance = {omitted:undefined, parts:[1,2,3], id64:9007199254740993n};
      rows.set(id,row);
    }
    const motion = new RawWorldMotion(), planner = new RawWorldDeltas();
    motion.bind(scope.connection,scope.generation,areaId);
    const source = {objects:rows, changed:null, project:row => structuredClone(row),
      acceptedMotion:(...args) => motion.annotate(...args,scope.connection,scope.generation,areaId)};
    const plan = serial => planner.plan({...scope,serial,source,reuseArea:true,reuseUi:true,
      reuseDeltaObjectJson:true,data:{area:{id:areaId},ui:{count:0}}});
    assert.equal(plan(1).objects.length,48);
    assert.ok(planner.acknowledge({...scope,serial:1}));
    source.changed = new Set();
    for (let id=1; id<=16; id++) {
      source.changed.add(id);
      const row = rows.get(id);
      if (!['unchanged','metadata'].includes(mode)) row.replicated.position[1]++;
      if (['mixed','metadata'].includes(mode)) row.name += '!';
      if (['motion','mixed'].includes(mode)) {
        motion.remember({id,revision:id,clientKnownLifetime:7,rawMotionMirror:true,
          changes:{position:row.replicated.position},initial:{animation:0}},row);
        motion.receive({...scope,areaId,rawWorldMotionReceipts:[[id,7,id]]});
      }
    }
    const change = plan(2);
    assert.equal(planner.lastPlan.scannedRows,16);
    assert.equal(motion.counts.suppressed,mode==='motion'?16:0);
    assert.equal(motion.counts.marked,mode==='mixed'?16:0);
    if (mode==='motion'||mode==='unchanged') assert.equal(change,null);
    else {
      assert.equal(change.objects.length,16);
      assert.equal(change.bridgeReuseUi,true);
      // A null entry forces a second full object serialization in the framer.
      assert.deepEqual(change[rawWorldObjectJson],change.objects.map(stringify));
      const reference = {...change,[rawWorldObjectJson]:change.objects.map(stringify)};
      for (const limit of [6144,32768]) {
        const encode = data => [...rawWorldFrames({...scope,serial:2,data,pairChunks:true},limit)];
        assert.deepEqual(encode(change),encode(reference));
        if (limit===32768) assert.equal(encode(change).length,4);
      }
      assert.ok(planner.acknowledge({...scope,serial:2}));
    }
    for (const [id,row] of rows) assert.equal(planner.base.records.get(id),stringify(row));
  }
});

test('an existing revision key or custom serialization requires ordinary wire encoding', () => {
  const motion = new RawWorldMotion();
  motion.bind(scope.connection,scope.generation,areaId);
  const objects = new Map([[1,{rawMotionRevision:0,...creature(1)}],[2,creature(2)]]);
  const planner = new RawWorldDeltas();
  const source = {objects,changed:null,project:row => row,acceptedMotion:(...args) =>
    motion.annotate(...args,scope.connection,scope.generation,areaId)};
  const plan = serial => planner.plan({...scope,serial,source,data:{},reuseDeltaObjectJson:true});
  plan(1);
  assert.ok(planner.acknowledge({...scope,serial:1}));
  source.changed = new Set(objects.keys());
  objects.get(2).toJSON = function () { return {...this,toJSON:undefined, custom:true}; };
  for (const [id,row] of objects) {
    row.name += '!';
    motion.remember({id,revision:id,clientKnownLifetime:7,rawMotionMirror:true,
      changes:{position:row.replicated.position},initial:{animation:0}},row);
    motion.receive({...scope,areaId,rawWorldMotionReceipts:[[id,7,id]]});
  }
  const update = plan(2);
  assert.equal(motion.counts.marked,2);
  assert.deepEqual(update[rawWorldObjectJson],[null,null]);
  const encode = data => [...rawWorldFrames({...scope,serial:2,data})];
  assert.deepEqual(encode(update),encode({...update}));
});
