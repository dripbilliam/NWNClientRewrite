import assert from 'node:assert/strict';
import test from 'node:test';
import {RawWorldDeltas} from '../raw-world-deltas.cjs';
import {rawWorldFrames, stringify} from '../raw-world-frames.cjs';
import {RawWorldMotion} from '../raw-world-motion.cjs';

const areaId = 91;
const scope = {connection:3, generation:7};
const actor = id => ({id, areaId, objectType:5, clientKnownLifetime:7,
  replicated:{position:[id,1,0], animation:0}, wide:18446744073709551615n});

function session(count = 1) {
  const objects = new Map(Array.from({length:count}, (_,i) => [i+1, actor(i+1)]));
  const header = {
    area:{id:areaId, tiles:[{orientation:1}]}, controlledId:1, time:{hour:7},
    inventory:{inventories:[['R',{entries:[{id:95,x:1,y:2}]}]],
      windows:{primary:{serial:1,receiptSerial:8}}, store:{open:false}},
    ui:{quickbar:[{type:1,itemId:95}], players:[[2,{name:'Łöwe 🐺\n"東京"'}]],
      journal:{entries:[['entry',{description:'\\branch',wide:9007199254740993n}]]}}
  };
  const plain = new RawWorldDeltas(), candidate = new RawWorldDeltas();
  let accepted;

  // The control always sends UI. Reconstruct each candidate begin frame using
  // only the last acknowledged wire value, never the current producer object.
  function send(serial, kind, options = {}) {
    const identity = {...scope, ...options.scope, serial};
    const source = {objects, changed:new Set([...objects.keys()].reverse()),
      project:row => structuredClone(row), acceptedMotion:options.acceptedMotion};
    const args = {...identity, data:header, source, reuseArea:true,
      reuseFullObjectJson:true, reuseDeltaObjectJson:true};
    const before = structuredClone(header);
    const ordinary = plain.plan(args);
    const flags = options.omitFlag ? {} : {reuseUi:options.reuseUi ?? true};
    const update = candidate.plan({...args, ...flags});
    assert.deepEqual(header, before);
    if (kind === 'silent') {
      assert.equal(ordinary, null);
      assert.equal(update, null);
      assert.equal(candidate.pending, null);
      assert.equal(candidate.acknowledge(identity), false);
      return;
    }
    assert.ok(ordinary && update);
    assert.equal(Object.hasOwn(ordinary,'bridgeReuseUi'), false);
    assert.equal(update.bridgeMode, kind === 'full' ? 'full' : 'delta');
    assert.equal(update.bridgeBaseSerial, kind === 'full' ? -1 : accepted.serial);
    const frames = data => [...rawWorldFrames({...identity,data})];
    const control = frames(ordinary), wire = frames(update);
    const expected = JSON.parse(control[0]), begin = JSON.parse(wire[0]);
    if (kind === 'reuse') {
      assert.equal(begin.data.bridgeReuseArea, true);
      assert.equal(begin.data.bridgeReuseUi, true);
      assert.equal(Object.hasOwn(update,'ui'), false);
      assert.equal(Object.hasOwn(begin.data,'ui'), false);
      assert.deepEqual(wire.slice(1), control.slice(1));
      assert.equal(Buffer.byteLength(control[0])-Buffer.byteLength(wire[0]),
        Buffer.byteLength('"ui":'+stringify(header.ui))-Buffer.byteLength('"bridgeReuseUi":true'));
      delete begin.data.bridgeReuseUi;
      begin.data.ui = accepted.data.ui;
      assert.deepEqual(begin, expected);
    } else {
      assert.equal(Object.hasOwn(update,'bridgeReuseUi'), false);
      assert.deepEqual(wire, control);
    }
    for (const planner of [plain,candidate]) {
      for (const wrong of [{serial:serial-1},{generation:identity.generation+1},{connection:identity.connection+1}]) {
        assert.equal(planner.acknowledge({...identity,...wrong}), false);
      }
      assert.throws(() => planner.plan(args), /awaiting acknowledgement/);
      assert.equal(planner.acknowledge(identity), true);
      assert.equal(planner.acknowledge(identity), false);
    }
    accepted = begin;
    return {update,wire,identity};
  }
  return {objects,header,send,reset() {plain.reset(); candidate.reset(); accepted = undefined;}};
}

test('exact acknowledged UI survives repeated sparse deltas, UTF-8 and 64-bit wire values', () => {
  const {objects,header,send} = session(65);
  const first = send(1,'full');
  const ui = JSON.parse(first.wire[0]).data.ui;
  assert.equal(ui.players[0][1].name, header.ui.players[0][1].name);
  assert.deepEqual(ui.journal.entries[0][1].wide, {native64:'9007199254740993'});
  header.ui = structuredClone(header.ui);
  for (const row of objects.values()) row.replicated.position[1]++;
  const {wire,update,identity} = send(2,'reuse');
  assert.deepEqual(wire.slice(1,-1).map(line => JSON.parse(line).objects.length), [64,1]);
  const limit = Buffer.byteLength(wire[0])-1; // LF is outside the frame bound.
  assert.equal(rawWorldFrames({...identity,data:update},limit).next().value, wire[0]);
  assert.throws(() => rawWorldFrames({...identity,data:update},limit-1).next(), /frame bound/);
  send(3,'silent');
  objects.get(1).replicated.position[1]++;
  send(4,'reuse');
  objects.delete(65);
  assert.deepEqual(send(5,'reuse').update.removedObjectIds, [65]);
});

test('header-only updates, receipt-only changes, and different encoded key order send UI', () => {
  const {objects,header,send} = session();
  send(1,'full');
  header.ui.quickbar[0].itemId++;
  assert.deepEqual(send(2,'delta').update.objects, []);
  header.inventory.windows.primary.receiptSerial++;
  assert.deepEqual(send(3,'delta').update.objects, []);
  const move = () => objects.get(1).replicated.position[1]++;
  move(); send(4,'reuse');
  header.time.hour++; move(); send(5,'delta');
  header.inventory.windows.primary.receiptSerial++; move(); send(6,'delta');
  header.ui.quickbar[0].itemId++; move(); send(7,'delta');
  header.ui = Object.fromEntries(Object.entries(header.ui).reverse());
  move(); send(8,'delta');
  header.area.tiles[0].orientation++; move(); send(9,'delta');
  move(); send(10,'reuse');
});

test('unchanged and motion-suppressed plans leave the last accepted base intact', () => {
  const {objects,send} = session();
  const motion = new RawWorldMotion();
  motion.bind(scope.connection,scope.generation,areaId);
  const acceptedMotion = (...args) => motion.annotate(...args,scope.connection,scope.generation,areaId);
  send(1,'full');
  send(2,'silent');
  const row = objects.get(1);
  row.replicated.position[1]++;
  motion.remember({id:1, revision:5, clientKnownLifetime:7, rawMotionMirror:true,
    changes:{position:row.replicated.position}, initial:{animation:0}}, row);
  motion.receive({...scope,areaId,rawWorldMotionReceipts:[[1,7,5]]});
  send(3,'silent',{acceptedMotion});
  row.replicated.field8D6 = 3;
  const {update} = send(4,'reuse',{acceptedMotion});
  assert.equal(update.bridgeBaseSerial, 1);
  assert.equal(update.objects[0].rawMotionRevision, 5);
  assert.equal(update.objects[0].replicated.field8D6, 3);
  send(5,'silent');
});

test('missing or invalid UI cannot become a reusable base', () => {
  for (const value of [undefined,null,false,0,'invalid',[],{}, {absent:undefined}]) {
    const {objects,header,send} = session();
    if (value === undefined) delete header.ui;
    else header.ui = value;
    send(1,'full');
    objects.get(1).replicated.position[1]++;
    send(2,'delta');
  }
});

test('opt-in, reset, connection and generation boundaries fence reuse', () => {
  const {objects,send,reset} = session();
  const move = () => objects.get(1).replicated.position[1]++;
  send(1,'full',{omitFlag:true});
  move(); send(2,'delta',{omitFlag:true});
  move(); send(3,'delta',{reuseUi:false});
  reset();
  send(4,'full');
  move(); send(5,'reuse');
  send(6,'full',{scope:{generation:8}});
  send(7,'full',{scope:{generation:8,connection:4}});
  move(); send(8,'reuse',{scope:{generation:8,connection:4}});
});
