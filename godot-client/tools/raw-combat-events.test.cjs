const {test}=require('node:test'),assert=require('node:assert/strict');
const {RawCombatEvents}=require('./raw-combat-events.cjs');
test('casting scalars precede the world snapshot with the same actor lifetime and private cloned data',()=>{
 const raw=new RawCombatEvents(),object={id:1,objectType:5,areaId:12,replicated:{animation:15,cast:{spell:107,silent:1}}},world={areaId:12,registry:new Map([[1,object]]),presentationChanges:[{id:1,action:'movement',changes:{animation:15}}]};
 const result=raw.frame(world,2,3);assert.deepEqual(result.events,[{id:1,action:'cast-state',animation:15,cast:{spell:107,silent:1},lifetime:raw.identity(object),ageMs:0}]);
 result.events[0].cast.spell=58;assert.equal(object.replicated.cast.spell,107);
 object.replicationRemoved=true;assert.equal(raw.frame(world,2,3),null);
 delete object.replicationRemoved;world.presentationChanges[0].changes={position:[1,2,3]};assert.equal(raw.frame(world,2,3),null);
 world.presentationChanges[0].changes={animation:0};delete object.replicated.cast;assert.equal(raw.frame(world,2,3),null);
});
test('raw combat delivery retains records and distinct identical rounds without preparing assets',()=>{
 const raw=new RawCombatEvents(),object={id:1,areaId:12,objectType:5},world={areaId:12,registry:new Map([[1,object]]),presentationChanges:[{id:1,action:'attack-animation',records:[{type:1,result:1,damage:7}]}]};
 const first=raw.frame(world,2,3),next=raw.frame(world,2,3);
 assert.equal(first.connection,3);assert.equal(first.areaId,12);assert.equal(first.generation,2);assert.equal(first.events[0].lifetime,raw.object(object).nativeLifetime);assert.equal(next.serial,first.serial+1);
 assert.deepEqual(first.events[0].records,world.presentationChanges[0].records);first.events[0].records[0].damage=0;assert.equal(world.presentationChanges[0].records[0].damage,7);
 assert.equal(Object.hasOwn(object,'nativeLifetime'),false);
});
test('removed/out-of-area actors are excluded; recycled IDs get a new lifetime',()=>{
 const raw=new RawCombatEvents(),old={id:1,areaId:12},registry=new Map([[1,old]]),world={areaId:12,registry,presentationChanges:[{id:1,action:'cast-animation',animation:17,record:{type:4}}]};
 const lifetime=raw.frame(world,1,1).events[0].lifetime;old.replicationRemoved=true;assert.equal(raw.frame(world,1,1),null);
 registry.set(1,{id:1,areaId:13});assert.equal(raw.frame(world,1,1),null);registry.set(1,{id:1,areaId:12});assert.ok(raw.frame(world,1,1).events[0].lifetime>lifetime);
});

test('stock Whirlwind packet delivers ordered victim and source cues with independent lifetimes', async () => {
 const {decodeServerGameMessage}=await import('../../src/network_game_messages.js');
 // NWN:EE 26c6e573 writer 0x1404e2680, with a present, an omitted and another present record.
 const packet=Buffer.from('5022021e0000002a000080032b0000800e00fa00022c0000800b00940306e1c3','hex');
 const message=decodeServerGameMessage(packet);
 const sourceId=0x8000002a, firstId=0x8000002b, lastId=0x8000002c;
 assert.deepEqual(message,{kind:'whirlwind-attack',major:34,minor:2,sourceId,improved:false,records:[
  {targetId:firstId,reaction:14,reactionDuration:250,result:3,weaponAttackType:2},
  {targetId:lastId,reaction:11,reactionDuration:916,result:1,weaponAttackType:6},
 ]});
 for(let length=3;length<packet.length;length++) assert.throws(()=>decodeServerGameMessage(packet.subarray(0,length)));
 assert.throws(()=>decodeServerGameMessage(Buffer.concat([packet,Buffer.from([0,0])])));
 const raw=new RawCombatEvents(), registry=new Map(), world={areaId:12,registry};
 for(const id of [sourceId,firstId,lastId]) registry.set(id,{id,areaId:12,objectType:5});
 const frame=raw.whirlwind(world,2,3,message);
 assert.deepEqual(frame.events.map(({action,id})=>[action,id]),[
  ['whirlwind-reaction',firstId],['whirlwind-reaction',lastId],['whirlwind-cue',sourceId],
 ]);
 assert.equal(frame.events[0].sourceLifetime,raw.identity(registry.get(sourceId)));
 assert.equal(frame.events[0].lifetime,raw.identity(registry.get(firstId)));
 assert.equal(frame.events[1].lifetime,raw.identity(registry.get(lastId)));
 frame.events[0].record.reaction=0;
 assert.equal(message.records[0].reaction,14);
 registry.get(sourceId).replicationRemoved=true;
 registry.get(lastId).areaId=13;
 const victimOnly=raw.whirlwind(world,2,3,message);
 assert.equal(victimOnly.serial,frame.serial+1);
 assert.equal(victimOnly.events.length,1);
 assert.equal(victimOnly.events[0].id,firstId);
 assert.equal(victimOnly.events[0].sourceLifetime,null);
});
