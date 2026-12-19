import test from 'node:test';
import {EventEmitter} from 'node:events';
import {NetworkGameSession} from '../electron/network_game_session.mjs';
import assert from 'node:assert/strict';
import {existsSync,readFileSync} from 'node:fs';
import {NativeMessageReader,NativeMessageWriter} from '../src/native_message.js';
import {readAreaState} from '../src/network_area.js';
import {decodeServerGameMessage} from '../src/network_game_messages.js';
import {NetworkWorld} from '../src/network_world.js';
import {RawWorldDeltas} from '../godot-client/tools/raw-world-deltas.cjs';
import {RawCombatEvents} from '../godot-client/tools/raw-combat-events.cjs';

// Local format-1 inputs only. CHAR is one raw byte in this mode.
function packet(tiles=[],placeables=[]){
 const w=new NativeMessageWriter(1);w.create(5,0xffffffff,1);
 w.writeWord(tiles.length);
 for(const [type,...fields] of tiles){
  w.writeByte(type.charCodeAt(0));
  for(const field of fields)w.writeByte(field);
 }
 w.writeWord(placeables.length);
 for(const [id,on] of placeables){w.writeObjectIdServer(id);w.writeBool(on);}
 w.setPrefix(Uint8Array.of(80,4,5));
 return Uint8Array.from(w.getWriteMessage().data);
}
const lighting=(...args)=>decodeServerGameMessage(packet(...args));
function entry(id=0x80000149){
 const props=[1,2,3].map(i=>({id:id+i,appearance:61,position:[i,1,0]}));
 const area={id,width:5,height:5,tiles:Array.from({length:25},(_,i)=>({
  lightMask:0,fields:{'14':116,'18':i-10,'24':0,'28':0,'29':0,'2a':0,'2b':0}
 })),time:{},mapPins:[],sounds:[],placeableLights:props.slice(0,2),
 staticPlaceables:props.map(p=>({...p,orientation:[0,1,0]}))};
 return {kind:'client-area',area,position:[0,0,0],facing:0};
}
const originalBodies=new URL('../backups/animations/native-live-area-pack-observations.json',import.meta.url);
test('4/5 delivery publishes only accepted cells from the current area generation',async()=>{
 const peer=new EventEmitter(),diagnostics=[];
 const session=new NetworkGameSession({peer,resources:{},build:{build:{number:8193,revision:37,postfix:17}},
  onDiagnostic:value=>diagnostics.push(value)});
 const original=entry();
 session.world.apply(original);
 session.areaGeneration=2;
 const delivered=[];
 session.on('message',({message,areaGeneration})=>{
  const accepted=session.world.acceptedAreaLightTiles(message);
  if(accepted?.length)delivered.push({areaGeneration,areaId:session.world.areaId,accepted});
 });
 const updates=packet([['M',0,0,4,27],['M',7,0,25,17]]);
 peer.emit('message',updates);
 peer.emit('message',packet([['M',7,0,25,17]]));
 await session.delivery;
 assert.deepEqual(diagnostics,[]);
 assert.deepEqual(delivered,[{areaGeneration:2,areaId:original.area.id,accepted:[{x:0,y:0,main1:4,main2:27}]}]);
 peer.emit('message',updates.slice(0,-1));
 await session.delivery;
 assert.equal(diagnostics.at(-1).code,'network.game-message-invalid');
 assert.equal(delivered.length,1);
});
test('4/5 preserves original m0q1c elevation and untargeted lights from real 4/1 area bytes',{skip:!existsSync(originalBodies)},()=>{
 const observed=JSON.parse(readFileSync(originalBodies));
 const row=observed.rows.find(o=>o.format===1&&o.areaId===329);
 const r=new NativeMessageReader(1),bytes=Buffer.from(row.nativeHex,'hex').subarray(3);
 assert.equal(r.setReadMessage(bytes,bytes.length,0xffffffff,1),1);
 const area=readAreaState(r,{number:8193,revision:37,postfix:17});
 assert.equal(area.resRef,'m0q1c');
 const world=new NetworkWorld(),lamp=area.placeableLights[0];
 world.apply({kind:'client-area',area,position:[0,0,0],facing:0});
 assert.equal(world.apply(lighting([['M',0,0,22,31]],[[lamp.id,false]])),true);
 const active=world.registry.get(area.id).state;
 assert.deepEqual(active.tiles[0].fields,{...area.tiles[0].fields,'28':22,'29':31});
 assert.deepEqual(active.tiles.slice(1),area.tiles.slice(1));
 assert.equal(world.registry.get(lamp.id).replicated.lightOn,false);
 assert.equal(world.registry.get(area.placeableLights[1].id).replicated,undefined);
});
test('4/5 preserves ordered changes, byte-valued rows, external IDs and BOOLs across fragment boundaries',()=>{
 const tiles=[['M',0,255,255,0],['S',7,2,0,189],['B',7,2,11,12,13,14]];
 for(const n of [0,1,5,6,13,15]){
  const lights=Array.from({length:n},(_,i)=>[0x80000110+i%3,i%2===0]);
  assert.deepEqual(lighting(tiles,lights),{kind:'area-static-lighting',major:4,minor:5,tiles:[
   {x:0,y:255,main1:255,main2:0},{x:7,y:2,source1:0,source2:189},{x:7,y:2,main1:11,main2:12,source1:13,source2:14}
  ],placeables:lights.map(([objectId,lightIsOn])=>({objectId,lightIsOn}))});
 }
 assert.deepEqual(lighting(),{kind:'area-static-lighting',major:4,minor:5,tiles:[],placeables:[]});
});
test('4/5 rejects ambiguous tags, short records, impossible counts, missing BOOLs and trailing bytes',()=>{
 const p=packet([['B',1,0,0,2,3,4]],[[1,true]]);
 for(let n=3;n<p.length;n++)assert.throws(()=>decodeServerGameMessage(p.subarray(0,n)));
 for(const [index,value] of [[9,88],[7,255],[16,2],[p.length-1,3<<5]]){
  const bad=p.slice();bad[index]=value;
  assert.throws(()=>decodeServerGameMessage(bad),/static lighting/);
 }
 assert.throws(()=>decodeServerGameMessage(Uint8Array.from([...p,0])),/static lighting/);
});
test('4/5 updates only valid current-area cells in order and expires their receipt on replacement and reset',()=>{
 const world=new NetworkWorld(),original=entry(),message=lighting([
  ['M',1,2,2,3],['M',5,0,55,55],['S',1,2,22,24],['M',1,2,0,11],['B',0,5,11,12,13,14]
 ]);
 assert.equal(world.apply(message),false);
 assert.equal(world.acceptedAreaLightTiles(message),null);
 world.apply(original);world.takeRawWorldObjectChanges();
 const state=world.registry.get(world.areaId).state,expected=structuredClone(original.area.tiles);
 Object.assign(expected[11].fields,{'28':0,'29':11,'2a':22,'2b':24});
 assert.equal(world.apply(message),true);
 assert.deepEqual(state.tiles,expected);
 const accepted=world.acceptedAreaLightTiles(message);
 assert.equal(accepted.length,3);
 for(const [index,input] of [0,2,3].entries())assert.equal(accepted[index],message.tiles[input]);
 assert.deepEqual(world.takeRawWorldObjectChanges(),new Set([world.areaId]));
 const empty=lighting();assert.equal(world.apply(empty),true);
 assert.deepEqual(world.acceptedAreaLightTiles(empty),[]);
 assert.deepEqual(world.takeRawWorldObjectChanges(),new Set());
 const bad=lighting([['M',0,0,35,41],['S',0,0,39,42]]);
 delete bad.tiles[1].source2;
 assert.throws(()=>world.apply(bad),/static lighting/);
 assert.deepEqual(state.tiles,expected);
 world.apply(original);
 assert.equal(world.acceptedAreaLightTiles(message),null);
 assert.deepEqual(world.registry.get(world.areaId).state.tiles,original.area.tiles);
 world.apply(message);
 world.reset();assert.equal(world.acceptedAreaLightTiles(message),null);
});
test('4/5 light switches survive full and incremental raw snapshots without an existing replicated pose',()=>{
 const world=new NetworkWorld(),original=entry(),[lit,only]=original.area.placeableLights;
 const dark=original.area.staticPlaceables.find(row=>row.id!==lit.id&&row.id!==only.id);
 // Isolate a light-only 4/1 proxy alongside the original overlapping records.
 original.area.staticPlaceables=original.area.staticPlaceables.filter(row=>row.id!==only.id);
 world.apply(original);
 const lamps=[lit,only,dark],objects=lamps.map(row=>world.registry.get(row.id));
 assert.ok(objects.every(o=>o.replicated===undefined));
 const deltas=new RawWorldDeltas(),combat=new RawCombatEvents();
 function snapshot(serial,generation=1){
  const scope={connection:1,serial,generation},area=world.registry.get(world.areaId).state;
  const update=deltas.plan({...scope,data:{area},reuseArea:true,source:{
   objects:world.registry.objects,changed:world.takeRawWorldObjectChanges(),
   project:o=>world.entityDisclosures.transportRow(o,combat.object(o))
  }});
  assert.equal(deltas.acknowledge(scope),true);
  return JSON.parse(JSON.stringify(update));
 }
 const first=snapshot(1);assert.equal(first.bridgeMode,'full');
 world.apply(lighting([],[[lit.id,true],[only.id,false],[dark.id,true],[lit.id,false]]));
 const delta=snapshot(2);
 assert.equal(delta.bridgeMode,'delta');assert.equal(delta.bridgeReuseArea,true);
 assert.equal(delta.objects.length,3);
 const full=snapshot(3,2);
 for(const received of [delta,full]){
  for(const [index,lamp] of lamps.entries()){
   const row=received.objects.find(o=>o.id===lamp.id);
   assert.deepEqual(row.replicated,{lightOn:index===2});
   assert.equal(row.clientKnownLifetime,first.objects.find(o=>o.id===lamp.id).clientKnownLifetime);
  }
 }
 assert.deepEqual(full.area.placeableLights,original.area.placeableLights);
 world.apply(original);
 for(const object of objects){
  assert.equal(world.registry.get(object.id),object);
  assert.equal(Object.hasOwn(object.replicated,'lightOn'),false);
 }
});
test('4/5 skips missing, wrong-type, departed and deleted placeables, and respects subsequent 5/1 creates',()=>{
 const world=new NetworkWorld(),original=entry(),lamp=original.area.placeableLights[0];
 const toggles=lighting([],[[lamp.id,true],[original.area.id,true],[0x8000ffff,true]]);
 world.apply(original);
 const object=world.registry.get(lamp.id);
 world.apply(entry(0x80000001));
 world.takeRawWorldObjectChanges();assert.equal(world.apply(toggles),true);
 assert.deepEqual(world.takeRawWorldObjectChanges(),new Set());
 assert.equal(object.replicated,undefined);assert.equal(world.registry.get(0x8000ffff),undefined);
 world.apply(original);
 const record={id:lamp.id,objectType:9};
 world.applyObjectUpdates([{...record,action:'create',state:{lightOn:0}}]);
 world.apply(toggles);assert.equal(object.replicated.lightOn,true);
 world.applyObjectUpdates([{...record,action:'delete',remove:1}]);
 world.takeRawWorldObjectChanges();world.apply(lighting([],[[lamp.id,false]]));
 assert.equal(object.replicationRemoved,true);
 assert.equal(object.replicated.lightOn,true);assert.deepEqual(world.takeRawWorldObjectChanges(),new Set());
 world.applyObjectUpdates([{...record,action:'create',state:{lightOn:0}}]);
 assert.equal(object.replicated.lightOn,0);
 const bad=lighting([],[[lamp.id,true],[lamp.id,false]]);bad.placeables[1].lightIsOn=1;
 assert.throws(()=>world.apply(bad),/static lighting/);
 assert.equal(object.replicated.lightOn,0);
 world.registry.get(world.areaId).replicationRemoved=true;
 assert.equal(world.apply(toggles),false);assert.equal(object.replicated.lightOn,0);
});
