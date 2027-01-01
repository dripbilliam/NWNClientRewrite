import assert from 'node:assert/strict';
import test from 'node:test';
import {RawWorldDeltas} from '../raw-world-deltas.cjs';
import {rawWorldFrames, rawWorldObjectJson} from '../raw-world-frames.cjs';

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

test('pairing measures each owned UTF-8 row and its header once at exact wire boundaries', () => {
  const serial=2, generation=12, connection=9;
  const chunk = objects => JSON.stringify({kind:'raw-world-chunk',serial,generation,objects,connection});
  const envelope = Buffer.byteLength(chunk([]));
  const header = (data,count) => JSON.stringify({kind:'raw-world-begin',serial,generation,count,data,connection});
  const check = (sizes, groups, {pairChunks=true, reuse=true, beginSize=256, maximum=1024*1024, uncached=false}={}) => {
    const objects = sizes.map((size,index) => {
      const row = {id:index+1,name:'☃🐺é"\\'};
      row.name += 'x'.repeat(size-Buffer.byteLength(JSON.stringify(row)));
      return row;
    });
    const data = {bridgeMode:'delta',bridgeBaseSerial:1,bridgeReuseArea:true,description:'é'};
    if (reuse) data.bridgeReuseUi=true;
    data.description += 'x'.repeat(beginSize-Buffer.byteLength(header(data,objects.length)));
    const begin = header(data,objects.length);
    const expected = [begin];
    let first=0;
    for (const n of groups) {
      expected.push(chunk(objects.slice(first,first+n)));
      first+=n;
    }
    assert.equal(first,objects.length);
    expected.push(JSON.stringify({kind:'raw-world-end',serial,generation,connection}));
    const rows = objects.map(row=>JSON.stringify(row));
    // The symbol is private comparison data and must stay out of the header.
    const cached = rows.slice();
    let encodes=0;
    if (uncached) {
      cached[0]=null;
      const firstRow=objects[0];
      objects[0]={toJSON() { encodes++; return firstRow; }};
    }
    Object.defineProperty(data,rawWorldObjectJson,{value:cached});
    data.objects=objects;
    const lengths = [], original=Buffer.byteLength;
    let actual;
    try {
      Buffer.byteLength = (value,encoding) => {
        lengths.push(value);
        return original(value,encoding);
      };
      actual=[...rawWorldFrames({serial,generation,connection,data,pairChunks},maximum)];
    } finally {
      Buffer.byteLength=original;
    }
    assert.deepEqual(actual,expected.map(line=>line+'\n'));
    assert.equal(encodes,uncached?1:0);
    const counts = {
      header:lengths.filter(value=>value===begin || value===begin+'\n').length,
      rows:rows.map(row=>lengths.filter(value=>value===row).length)
    };
    assert.deepEqual(counts,{header:1,rows:rows.map(()=>1)});
  };
  const equal = Array(16).fill(1024);
  check(equal,[16],{pairChunks:false});
  check(equal,[16],{reuse:false});
  check(equal,[8,8]);
  check(equal,[8,8],{uncached:true});
  check(equal,[8,8],{beginSize:4095});
  check(equal,[16],{beginSize:4096});
  check(equal,[4,4,4,4],{maximum:5123});
  check(Array(64).fill(1024),[32,32]);
  check(Array(65).fill(1024),[64,1]);
  check([5000,5000,5000],[1,2]); // Equidistant splits keep the first.
  check([900,4200,7000],[2,1]);
  const minimum=4096-envelope;
  check([minimum,minimum],[1,1]);
  check([minimum-1,minimum+1],[2]);
  check([minimum+1,minimum-1],[2]);
});
