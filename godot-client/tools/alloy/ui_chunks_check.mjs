import assert from 'node:assert/strict';
import test from 'node:test';
import {RawWorldDeltas} from '../raw-world-deltas.cjs';
import {rawWorldFrames} from '../raw-world-frames.cjs';

test('same ordered rows and unchanged scope across two balanced JSON chunks', () => {
  const scope = {connection:9,generation:12};
  for (const count of [0,1,2,3,4,5,6,8,10,21,63,64,65,128]) {
    const objects = new Map(Array.from({length:Math.max(1,count)}, (_,id) =>
      [id,{id,replicated:{name:'\u2603'.repeat(300),position:[id,id,1],field8D6:0}}]));
    const header = {area:{id:11},ui:{quickbar:['A']},controlledId:0};
    const source = {objects,changed:new Set(objects.keys()),project:obj=>obj};
    const planner = new RawWorldDeltas();
    const plan = serial => planner.plan({...scope,serial,source,data:header,reuseArea:true,reuseUi:true,reuseDeltaObjectJson:true,reuseFullObjectJson:true});
    const lines = (data,serial,flag,limit=1024*1024) => [...rawWorldFrames({...scope,serial,data,pairChunks:flag},limit)];
    const first=plan(1);
    assert.deepEqual(lines(first,1,true),lines(first,1,false));
    assert.ok(planner.acknowledge({...scope,serial:1}));
    if (count===0) objects.delete(0);
    else for (const row of objects.values()) row.replicated.field8D6 = 3;
    const delta=plan(2);
    assert.equal(delta.bridgeReuseUi,true);
    for (const limit of [1024*1024,6144]) {
      const original=lines(delta,2,false,limit), split=lines(delta,2,true,limit);
      assert.equal(split.at(0),original.at(0));
      assert.equal(split.at(-1),original.at(-1));
      if (count<8 || count>64) assert.deepEqual(split,original);
      if (limit===1024*1024 && count>=10 && count<=64) assert.equal(split.length,4);
      assert.ok(split.every(s=>Buffer.byteLength(s)<=limit+1));
      const rows = frames => frames.slice(1,-1).flatMap(s=>{
        const line=JSON.parse(s);
        assert.equal(line.serial,2); assert.equal(line.generation,12); assert.equal(line.connection,9);
        assert.equal(line.kind,'raw-world-chunk');
        assert.ok(line.objects.length>=1 && line.objects.length<=64);
        return line.objects;
      });
      assert.deepEqual(rows(split),rows(original));
      assert.deepEqual(rows(split),[...objects.values()]);
    }
    assert.ok(planner.acknowledge({...scope,serial:2}));
    assert.equal(plan(3),null);
  }
});
