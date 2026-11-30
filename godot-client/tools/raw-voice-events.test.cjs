const test=require('node:test'),assert=require('node:assert/strict');
const {RawVoiceEvents}=require('./raw-voice-events.cjs'),{RawCombatEvents}=require('./raw-combat-events.cjs');
const {NativeTextEventScope}=require('./native-text-event-scope.cjs');
test('voice transport preserves canonical identity/generation and masks the original BYTE/WORD without asset work',()=>{
 const identities=new RawCombatEvents(),voices=new RawVoiceEvents(identities),object={id:0xffffffff,objectType:5,areaId:0x80000001,appearance:{field8A0:65537}},world={areaId:object.areaId,registry:new Map([[object.id,object]])},message={kind:'voice-play',objectId:object.id,voiceCode:0x1234};
 const before=structuredClone(object),frame=voices.frame(world,message,9,3);
 assert.deepEqual(frame,{kind:'raw-voice-events',connection:3,generation:9,areaId:0x80000001,serial:1,events:[{objectId:0xffffffff,voiceCode:0x34,lifetime:identities.object(object).nativeLifetime,soundsetId:1}]});assert.deepEqual(object,before);
 object.appearance.field8A0=7;assert.equal(frame.events[0].soundsetId,1);assert.equal(voices.frame(world,message,9,3).events[0].soundsetId,7);
 world.registry.set(object.id,{...object});assert.notEqual(voices.frame(world,message,9,3).events[0].lifetime,frame.events[0].lifetime);
});
test('voice transport rejects absent/removed/foreign-area/non-creature sources and leaves other audio kinds separate',()=>{
 const voices=new RawVoiceEvents(new RawCombatEvents()),object={id:1,objectType:5,areaId:2},world={areaId:2,registry:new Map([[1,object]])},message={kind:'voice-play',objectId:1,voiceCode:255};
 assert.equal(voices.frame(world,{...message,objectId:9},1,1),null);
 for(const patch of [{replicationRemoved:true},{areaId:3},{objectType:9}]){world.registry.set(1,{...object,...patch});assert.equal(voices.frame(world,message,1,1),null);}
 world.registry.set(1,object);for(const kind of ['script-sound','unsupported'])assert.equal(voices.frame(world,{...message,kind},1,1),null);
 assert.equal(voices.frame(world,message,1,1).events[0].soundsetId,65535);
});
test('quick-chat admits the same creature lifetime and preserves the sound WORD',()=>{
 const identities=new RawCombatEvents(),voices=new RawVoiceEvents(identities),actor={id:1,objectType:5,areaId:2,appearance:{field8A0:7}},world={areaId:2,registry:new Map([[1,actor]])};
 const frame=voices.frame(world,{kind:'quick-chat',objectId:1,quickChat:0x1234},9,3);
 assert.deepEqual(frame.events,[{objectId:1,voiceCode:0x1234,lifetime:identities.identity(actor),soundsetId:7,quickChat:true}]);
 actor.replicationRemoved=true;
 assert.equal(voices.frame(world,{kind:'quick-chat',objectId:1,quickChat:0x1234},9,3),null);
});
test('quick-chat captures the received actor and roster link before async SSF lookup',()=>{
 const identities=new RawCombatEvents(),voices=new RawVoiceEvents(identities),scopes=new NativeTextEventScope(identities);
 const actor={id:1,objectType:5,areaId:2,appearance:{field8A0:7}};
 const world={areaId:2,localObjectId:6,registry:new Map([[1,actor]]),players:new Map([[12,{objectId:9,characterId:1}],[13,{objectId:1,name:'Account'}]]),entityDisclosures:{token:()=>17}};
 const message={kind:'quick-chat',objectId:1,quickChat:256};
 const metadata=scopes.capture(world,message,9,3);
 const frame=voices.frame(world,message,9,3,metadata);
 world.players.clear(); world.localObjectId=1;
 assert.deepEqual(frame.events[0].nativeTextEvent,{version:1,serial:1,connection:3,generation:9,areaId:2,source:{id:1,objectType:5,areaId:2,nativeLifetime:frame.events[0].lifetime,knownLifetime:17},nativeByteProjection:'windows-1252',controlledId:6,speakerPeer:{id:13,account:'Account'}});
 assert.equal(scopes.capture(world,{kind:'server-speech',objectId:1,channel:1},9,3).serial,2);
 assert.ok(!('nativeTextEvent' in voices.frame(world,{kind:'voice-play',objectId:1,voiceCode:1},9,3,metadata).events[0]));
});
test('ordinary speech freezes the speaker roster link independently of its display name',()=>{
 const scopes=new NativeTextEventScope(new RawCombatEvents());
 const actor={id:1,objectType:5,areaId:2},player={objectId:1,name:'Roster Account'};
 const world={areaId:2,registry:new Map([[1,actor]]),players:new Map([[12,{objectId:9,characterId:1}],[13,player]]),entityDisclosures:{token:()=>17}};
 const message={kind:'server-speech',objectId:1,channel:14,speakerName:{text:'Display Name'}};
 const event=scopes.capture(world,message,9,3);
 player.name='Changed'; world.players.delete(13);
 assert.deepEqual(event.speakerPeer,{id:13,account:'Roster Account'});
 assert.equal(scopes.capture(world,message,9,3).speakerPeer,undefined);
 assert.equal(scopes.capture(world,{kind:'server-speech',channel:5},9,3).speakerPeer,undefined);
 assert.deepEqual(message.speakerName,{text:'Display Name'});
});
