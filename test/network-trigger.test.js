import test from 'node:test';
import assert from 'node:assert/strict';
import {EventEmitter} from 'node:events';
import {BoxGeometry,Group,Mesh,MeshBasicMaterial,Raycaster,Scene,Vector3} from 'three';
import {NetworkScene} from '../src/network_scene.js';
import {NetworkWorld} from '../src/network_world.js';
import {networkTriggerSurface,networkTransitionTrigger} from '../src/network_trigger.js';
import {worldCursorId} from '../src/game_cursor.js';
import {networkDefaultInteraction,networkRadialActions} from '../src/network_action_menu.js';
import {highlightEligible} from '../src/world_highlight.js';
import {WorldHighlightRenderer} from '../src/world_highlight_renderer.js';
import {NetworkGameSession} from '../electron/network_game_session.mjs';
import {NetworkFrontend} from '../src/network_frontend.js';
import {walkToWaypointRequest} from '../src/network_player_requests.js';
import {NativeMessageWriter} from '../src/native_message.js';
import {decodeServerGameMessage} from '../src/network_game_messages.js';

const region=()=>({id:0x80000010,objectType:7,areaId:0x80000001,replicated:{name:{text:'Portal'},hasTransition:1,isTrap:0,position:[100,100,100],vertices:[[0,0,0],[3,0,0],[3,1,0],[1,1,0],[1,3,0],[0,3,0]]}});
const ray=(x,y)=>new Raycaster(new Vector3(x,10,-y),new Vector3(0,-1,0));

test('replicated transition geometry is selectable without a model or position update; concave cutouts remain empty',async()=>{
 const world=new NetworkWorld(),o=region();world.areaId=o.areaId;world.registry.addObjectAtPos(o.id,o);const scene=new NetworkScene({world,resolver:{},report:()=>{}});scene.area={id:o.areaId};
 try{await scene.sync();assert.equal(scene.objects.size,1);assert.equal(scene.objects.get(o.id).models.length,0);const inside=scene.pick(ray(.5,2));assert.equal(inside.object,o);assert.ok(Math.abs(inside.point.y-.05)<1e-6);assert.equal(scene.pick(ray(2,2)),null);assert.equal(scene.pick(ray(-1,0)),null);assert.equal(scene.pick(ray(.5,2),{objectsOnly:true}).object,o);
  const old=scene.objects.get(o.id),before=structuredClone(o);assert.equal(old.wrapper.children[0].material.opacity,0);assert.deepEqual(o,before);
  // Nearest opaque scenery remains an occluder.
  const wall=new Mesh(new BoxGeometry(1,1,1),new MeshBasicMaterial());wall.position.set(.5,2,-2);scene.root.add(wall);assert.equal(scene.pick(ray(.5,2),{objectsOnly:true}),null);wall.removeFromParent();wall.geometry.dispose();wall.material.dispose();
  o.replicated.vertices=o.replicated.vertices.map(v=>[v[0]+10,v[1],v[2]]);await scene.sync();assert.notEqual(scene.objects.get(o.id),old);assert.equal(old.wrapper.parent,null);assert.equal(scene.pick(ray(.5,2)),null);assert.equal(scene.pick(ray(10.5,2)).object,o);
  o.replicationRemoved=true;await scene.sync();assert.equal(scene.objects.size,0);assert.equal(scene.pick(ray(10.5,2)),null);
 }finally{await scene.dispose();}
});

test('transition cursor, Enter radial and highlights are limited to live non-trap transitions',()=>{
 const o=region(),context={areaId:o.areaId};assert.equal(networkTransitionTrigger(o),true);assert.equal(worldCursorId(o),21);assert.equal(worldCursorId(o,{pressed:true}),22);assert.equal(networkDefaultInteraction(o),'trigger.transition');assert.equal(networkRadialActions(o,{id:4,objectType:5}).entries[0].action,'trigger.transition');assert.equal(highlightEligible(o,context),true);
 for(const bad of [{...o,replicationRemoved:true},{...o,replicated:{...o.replicated,hasTransition:0}},{...o,replicated:{...o.replicated,isTrap:1}}]){assert.equal(networkTransitionTrigger(bad),false);assert.equal(networkTriggerSurface(bad),null);assert.equal(highlightEligible(bad,context),false);}
 for(const vertices of [[],[[0,0,0],[1,1,0]],[[0,0,0],[1,1,0],[NaN,0,0]],[[0,0,0],[1,0,0],[2,0,0]]])assert.equal(networkTriggerSurface({...o,replicated:{...o.replicated,vertices}}),null);
});

test('invisible transition surface supplies geometry to hover/Tab highlighting and releases it on removal',async()=>{
 const world=new NetworkWorld(),o=region();world.areaId=o.areaId;world.registry.addObjectAtPos(o.id,o);const scene=new NetworkScene({world,resolver:{}});scene.area={id:o.areaId};const outer=new Scene(),renderer=new WorldHighlightRenderer(outer);outer.add(scene.root);
 try{await scene.sync();const b=scene.objects.get(o.id),mesh=b.wrapper.children[0],entries=[{object:o,root:b.wrapper,meshes:[mesh],color:'#00ffff'}];renderer.update(entries,0);assert.equal(renderer.parts,1);assert.equal(entries[0].bounds.isEmpty(),false);let disposals=0;mesh.geometry.addEventListener('dispose',()=>disposals++);mesh.material.addEventListener('dispose',()=>disposals++);scene.remove(o.id);assert.equal(disposals,2);assert.equal(b.wrapper.parent,null);}finally{renderer.dispose();await scene.dispose();}
});

test('Enter retains native selected-trigger ID through owning frontend and movement request, without local teleport',async()=>{
 const world=new NetworkWorld(),o=region(),actor={id:0xffffffff,areaId:o.areaId,objectType:5,replicated:{position:[5,5,0]}};world.areaId=o.areaId;world.localObjectId=actor.id;world.registry.addObjectAtPos(o.id,o);world.registry.addObjectAtPos(actor.id,actor);
 const peer=new EventEmitter(),sent=[];peer.sendGameMessage=async p=>sent.push(p);peer.disconnect=async()=>{};
 const session=new NetworkGameSession({peer,identity:{dispose(){}},build:{build:{},dispose(){}},resources:{},openModule:async()=>null});session.world=world;session.phase='playing';session.areaReadySent=true;session.areaGeneration=2;
 const frontend=Object.assign(Object.create(NetworkFrontend.prototype),{id:'owner',world,areaGeneration:2,bridge:{interact:async(id,request)=>{assert.equal(id,'owner');return session.interact(request);}}}),before=structuredClone(actor);
 await frontend.interact(o.id,networkDefaultInteraction(o),false);assert.deepEqual(sent,[walkToWaypointRequest({areaId:o.areaId,position:networkTriggerSurface(o).destination,targetId:o.id,sequence:1,run:false,clientPath:false,fractional:0})]);assert.deepEqual(actor,before);
 await assert.rejects(session.interact({areaId:o.areaId,areaGeneration:1,targetId:o.id,action:'trigger.transition'}));o.replicated.hasTransition=0;await assert.rejects(frontend.interact(o.id,'trigger.transition'));assert.equal(sent.length,1);await session.disconnect();
});
test('Godot-selected trigger approach retains its ID without importing legacy geometry',async()=>{
 const {registerHooks}=await import('node:module');
 const hook=registerHooks({resolve(specifier,context,next){if(specifier.endsWith('/network_trigger.js')||specifier==='three')throw Error('Legacy geometry forbidden');return next(specifier,context);}});
 const world=new NetworkWorld(),o=region(),actor={id:0xffffffff,areaId:o.areaId,objectType:5,replicated:{position:[5,5,0]}};world.areaId=o.areaId;world.localObjectId=actor.id;world.registry.addObjectAtPos(o.id,o);world.registry.addObjectAtPos(actor.id,actor);
 const peer=new EventEmitter(),sent=[];peer.sendGameMessage=async packet=>sent.push(packet);peer.disconnect=async()=>{};
 const session=new NetworkGameSession({peer,identity:{dispose(){}},build:{build:{},dispose(){}},resources:{},openModule:async()=>null});session.world=world;session.phase='playing';session.areaReadySent=true;session.areaGeneration=2;
 try{
  const position=[2,3,0];await session.interact({areaId:o.areaId,areaGeneration:2,targetId:o.id,action:'trigger.transition',position,run:true});
  assert.deepEqual(sent,[walkToWaypointRequest({areaId:o.areaId,position,targetId:o.id,sequence:1,run:true,clientPath:false,fractional:0})]);
  actor.playerState={playerFlags:0x80};
  await session.interact({areaId:o.areaId,areaGeneration:2,targetId:o.id,action:'trigger.transition',position,run:true});
  assert.deepEqual(sent[1],walkToWaypointRequest({areaId:o.areaId,position,targetId:o.id,sequence:2,run:false,clientPath:false,fractional:0}));
  o.replicated.isTrap=true;await assert.rejects(session.interact({areaId:o.areaId,areaGeneration:2,targetId:o.id,action:'trigger.transition',position}));assert.equal(sent.length,2);
 }finally{hook.deregister();await session.disconnect();}
});

test('a received doorless transition flag update controls targeted waypoint dispatch',async()=>{
 const world=new NetworkWorld(),portal=region();
 const actor={id:0xffffffff,areaId:portal.areaId,objectType:5,replicated:{position:[5,5,0]}};
 const trap={...region(),id:portal.id+1};
 trap.replicated.isTrap=1;
 world.areaId=portal.areaId;
 world.localObjectId=actor.id;
 for(const object of [actor,portal,trap])world.registry.addObjectAtPos(object.id,object);

 const peer=new EventEmitter(),sent=[];
 peer.sendGameMessage=async packet=>sent.push(packet);
 peer.disconnect=async()=>{};
 const build={number:8193,revision:37,postfix:17};
 const session=new NetworkGameSession({peer,identity:{dispose(){}},build:{build,dispose(){}},resources:{}});
 session.world=world;
 session.phase='playing';
 session.areaReadySent=true;
 session.areaGeneration=2;
 const position=[0.5,2,0];
 const request={areaId:portal.areaId,areaGeneration:2,targetId:portal.id,action:'trigger.transition',position};

 function updateTrigger(id,flags){
  const writer=new NativeMessageWriter(1);
  writer.create(16,0xffffffff,1);
  writer.setPrefix(Uint8Array.of(80,5,1));
  writer.writeByte('U'.charCodeAt(0));
  writer.writeByte(7);
  writer.writeObjectIdClient(id);
  writer.writeDword(flags.length>0?16:0);
  for(const flag of flags)writer.writeBool(flag);
  const message=decodeServerGameMessage(writer.getWriteMessage().data,{clientBuild:build,objectRules:{objectState:id=>world.registry.get(id)?.replicated}});
  assert.equal(message.complete,true);
  assert.equal(world.apply(message),true);
  return message.records[0].state;
 }

 try{
  await session.interact(request);
  updateTrigger(portal.id,[0]);
  await assert.rejects(session.interact(request),/transition trigger is unavailable/);
  assert.equal(portal.replicated.hasTransition,0);
  assert.equal(networkTriggerSurface(portal),null);
  updateTrigger(portal.id,[]);
  await assert.rejects(session.interact(request),/transition trigger is unavailable/);
  assert.equal(sent.length,1);

  updateTrigger(portal.id,[1]);
  assert.equal(portal.replicated.hasTransition,1);
  assert.ok(networkTriggerSurface(portal));
  await session.interact(request);
  assert.deepEqual(sent,[1,2].map(sequence=>walkToWaypointRequest({areaId:portal.areaId,position,targetId:portal.id,sequence,run:true,clientPath:false,fractional:0})));

  assert.deepEqual(updateTrigger(trap.id,[0,1]),{interactionFlags:[0,1]});
  assert.equal(trap.replicated.hasTransition,1);
  await assert.rejects(session.interact({...request,targetId:trap.id}),/transition trigger is unavailable/);
  assert.equal(sent.length,2);
 }finally{await session.disconnect();}
});
