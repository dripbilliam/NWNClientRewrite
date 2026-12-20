import test from 'node:test';
import assert from 'node:assert/strict';
import {EventEmitter} from 'node:events';
import {partyRequest} from '../../../src/network_party_input.js';
import {NetworkGameSession} from '../../../electron/network_game_session.mjs';

function fixture(){
 const peer=new EventEmitter(),sent=[];
 peer.sendGameMessage=async packet=>sent.push(packet);
 const session=new NetworkGameSession({peer,identity:{dispose(){}},build:{build:{number:8193,revision:37,postfix:17},dispose(){}},resources:{},language:0});
 Object.assign(session,{phase:'playing',areaReadySent:true,areaGeneration:1});
 const world=session.world;
 world.areaId=7;
 world.localObjectId=0xffffffff;
 world.applyObjectUpdates([{action:'create',objectType:5,id:world.localObjectId,state:{areaId:7}}]);
 world.players.set(20,{playerId:20,objectId:0xfffffffe,character:{id:0xfffffffe}});
 return {session,sent,input:{actorId:world.localObjectId,areaId:7,areaGeneration:1}};
}
function pending(world,inviter){
 const party=inviter===null?{field7DC:0}:{field7DC:1,field7D8:inviter};
 world.applyObjectUpdates([{action:'update',id:world.localObjectId,objectType:5,mask:0x4000,state:{party}}]);
}
test('a popup reply belongs to the current notice and disclosed character through dispatch',async()=>{
 for(const operation of ['accept','reject','ignore']){
  const {session,input,sent}=fixture(),world=session.world;
  pending(world,0xfffffffe);
  const click={...input,operation,targetId:0xfffffffe,noticeSerial:1,inviterPlayerId:20};
  await assert.rejects(session.partyInput(click),/replaced/);
  world.apply({kind:'party-invite-notice',name:'Inviter'});
  await session.partyInput(click);
  world.apply({kind:'party-invite-notice',name:'Inviter'});
  await assert.rejects(session.partyInput(click),/replaced/);
  pending(world,null);
  pending(world,0xfffffffe);
  click.noticeSerial=2;
  world.players.get(20).character.id=11;
  await assert.rejects(session.partyInput(click),/no longer present/);
  world.players.delete(20);
  await assert.rejects(session.partyInput(click),/no longer present/);
  assert.deepEqual(sent,[partyRequest({operation,targetId:click.targetId})]);
 }
});
test('flags and names can arrive in either order without reassigning a previous notice',()=>{
 const {session:{world}}=fixture();
 const notice={kind:'party-invite-notice',name:'Same name'};
 world.apply(notice);
 assert.equal(world.activePartyInvitation,null);
 pending(world,0xfffffffe);
 assert.deepEqual(world.activePartyInvitation,{serial:1,name:notice.name,inviter:0xfffffffe,inviterPlayerId:20});
 world.apply(notice);
 assert.equal(world.activePartyInvitation,null);
 pending(world,0xfffffffd);
 assert.equal(world.activePartyInvitation.serial,2);
 assert.equal(world.activePartyInvitation.inviter,0xfffffffd);
 pending(world,0xfffffffe);
 assert.equal(world.activePartyInvitation,null);
 world.apply(notice);
 assert.equal(world.activePartyInvitation.serial,3);
 world.apply({kind:'player-list-delete',playerId:20});
 assert.equal(world.activePartyInvitation,null);
 world.players.set(20,{character:{id:0xfffffffe}});
 pending(world,0xfffffffe);
 assert.equal(world.activePartyInvitation,null);
 world.reset();
 assert.equal(world.activePartyInvitation,null);
});
test('controlled actor changes and roster deletion retire reply authority before a hidden HUD can send',async()=>{
 const {session,input,sent}=fixture(),world=session.world;
 const notice={kind:'party-invite-notice',name:'Inviter'};
 const click={...input,operation:'accept',targetId:0xfffffffe,noticeSerial:1,inviterPlayerId:20};
 world.apply(notice);
 pending(world,click.targetId);
 assert.equal(world.activePartyInvitation.inviterPlayerId,20);
 world.apply({kind:'player-list-delete',playerId:20});
 world.players.set(20,{character:{id:click.targetId}});
 await assert.rejects(session.partyInput(click),/replaced/);
 pending(world,null);
 world.apply(notice);
 pending(world,click.targetId);
 assert.equal(world.activePartyInvitation.serial,2);
 world.apply({kind:'object-control',major:5,minor:2,playerId:0,objectId:0xfffffffb});
 world.apply({kind:'object-control',major:5,minor:2,playerId:0,objectId:input.actorId});
 pending(world,click.targetId);
 assert.equal(world.activePartyInvitation,null);
 await assert.rejects(session.partyInput({...click,noticeSerial:2}),/replaced/);
 assert.deepEqual(sent,[]);
});
test('an invitation cannot acquire authority from delayed flags after the sender has left',async()=>{
 const {session,input,sent}=fixture(),world=session.world;
 world.apply({kind:'party-invite-notice',name:'Inviter'});
 world.apply({kind:'player-list-delete',playerId:20});
 pending(world,0xfffffffe);
 assert.equal(world.activePartyInvitation,null);
 await assert.rejects(session.partyInput({...input,operation:'accept',targetId:0xfffffffe,noticeSerial:1}),/replaced/);
 assert.deepEqual(sent,[]);
 pending(world,null);
 world.players.set(20,{character:{id:0xfffffffe}});
 pending(world,0xfffffffe);
 assert.equal(world.activePartyInvitation,null);
 world.apply({kind:'party-invite-notice',name:'Inviter'});
 assert.equal(world.activePartyInvitation.inviterPlayerId,20);
});
test('a late notice for withdrawn flags cannot authorize the next sender',async()=>{
 for(const change of ['player-list-delete','player-list-add','player-list-all']){
  const {session,input,sent}=fixture(),world=session.world;
  pending(world,0xfffffffe);
  const playerId=change==='player-list-delete'?21:20;
  const next={playerId,objectId:0xfffffffd,character:{id:0xfffffffd}};
  if(change==='player-list-delete')world.apply({kind:change,playerId:20});
  world.apply({kind:change==='player-list-all'?change:'player-list-add',players:[next]});
  world.apply({kind:'party-invite-notice',name:'Departed'});
  assert.deepEqual(world.partyInviteNotice,{name:'Departed',serial:1});
  assert.equal(world.activePartyInvitation,null);
  pending(world,null);
  pending(world,next.objectId);
  assert.equal(world.activePartyInvitation,null,change);
  const click={...input,operation:'accept',targetId:next.objectId,inviterPlayerId:playerId};
  await assert.rejects(session.partyInput({...click,noticeSerial:1}),/replaced/);
  assert.deepEqual(sent,[]);
  world.apply({kind:'party-invite-notice',name:'Current'});
  assert.deepEqual(world.activePartyInvitation,{name:'Current',serial:2,inviter:next.objectId,inviterPlayerId:playerId});
  await session.partyInput({...click,noticeSerial:2});
  assert.deepEqual(sent,[partyRequest({operation:'accept',targetId:next.objectId})]);
 }
});
