'use strict';

// Evidence for the disposable Players pair. Never synthesize a trade or an
// inventory update. Both clients must see each settled result before advancing.
const invalid=0x7f000000;
const id=value=>Number.isSafeInteger(value)&&value>=0&&value<=0xffffffff&&value!==invalid;
const same=(a,b)=>Array.isArray(a)&&a.length===b.length&&a.every((v,i)=>v===b[i]);
const has=(world,channel,item)=>world.inventories.get(channel)?.entries.some(row=>row.id===item)===true;
const gold=world=>world.registry.get(world.localObjectId)?.playerState?.combat?.field898;
const located=m=>Number.isInteger(m.x)&&m.x>=0&&m.x<3&&Number.isInteger(m.y)&&m.y>=0&&m.y<10;
const plan=['start','prepare-item','add','lock','accept','start-trade','add','lock','close'];
const retract=[...plan.slice(0,5),'retract','accept',...plan.slice(5)];
function check(value,why){
 if(!value)throw Error('Isolated barter '+why);
}

function create(report,send){
 const proof=report.barterProof={requests:[],replies:[],reservations:[],results:[],statusSerial:0};
 let operation='',offerItemId=null;
 const publish=state=>{
  if(!operation||!state.ready||state.phase!=='playing'||report.playersPartner?.removed)return;
  const serial=++proof.statusSerial;
  send({kind:'test-barter-peer-status',serial,connection:report.playersSolo.connection,
   value:{...state,serial,operation,offerItemId}});
 };
 function current(world,peer){
  const self=report.playersSolo,other=report.playersPartner;
  check(peer&&other&&!other.removed&&world.players.size===2&&world.localObjectId===self.actorId&&world.areaId===self.areaId,
   'player pair retired');
  const row=world.players.get(other.playerId),state=peer.snapshot();
  check(row?.name==='NativeBarterPartner'&&row.character?.id===other.characterId&&row.objectId===other.objectId&&
   state.ready&&state.phase==='playing'&&state.mainViewActorId===proof.partner&&state.actorId===proof.peerActor&&
   state.mainTargetId===proof.peerTarget&&state.areaId===proof.peerArea,'disclosure changed');
  return state;
 }
 function start(world,peer){
  const s=peer.snapshot(),other=report.playersPartner;
  check(id(s.actorId)&&id(s.areaId)&&id(s.mainTargetId)&&id(s.mainViewActorId)&&
   [other.objectId,other.characterId].includes(s.mainViewActorId)&&s.mainViewActorId!==world.localObjectId&&
   s.actorId!==s.mainTargetId&&!s.trade.open&&!world.barter.open,'expected two admitted characters');
  Object.assign(proof,{partner:s.mainViewActorId,peerActor:s.actorId,peerTarget:s.mainTargetId,peerArea:s.areaId});
  operation='start';
  publish(current(world,peer));
 }
 function receive(world,message){
  if(!message.kind.startsWith('barter-'))return;
  const {kind,major,minor,firstId,secondId,initiator,value,completed}=message;
  if(proof.replies.length>=64||kind==='barter-reject')proof.refused=true;
  if(proof.replies.length<64)proof.replies.push({kind,major,minor,serial:world.barter.serial,firstId,secondId,initiator,value,completed});
 }
 function request(world,peer,m){
  const p=current(world,peer),self=report.playersSolo,t=world.barter;
  check(m.connection===self.connection&&m.generation===self.generation&&m.areaId===self.areaId&&
   m.actorId===self.actorId&&m.targetId===proof.partner,'command owner or destination');
  const op=m.kind==='inventory-gold'?'gold':m.operation;
  const i=proof.results.length;
  check(i<2||op==='window'&&m.value===false,'extra trade');
  if(op==='start'){
   check(!t.open&&i===0&&operation==='prepare-item'&&proof.before===undefined&&
    id(p.preparedItemId)&&p.backpack.includes(p.preparedItemId),'unexpected start');
   check(Number.isSafeInteger(gold(world))&&gold(world)>=8&&Number.isSafeInteger(p.gold)&&p.gold>=0,'initial balances');
   Object.assign(proof,{before:gold(world),peerBefore:p.gold,peerItem:p.preparedItemId});
  }else{
   check(t.serial===(op==='gold'?m.barterSerial:m.serial)&&t.actorId===self.actorId&&t.partnerId===proof.partner&&
    (t.open||op==='window'&&m.value===false),'stale trade');
  }
  if(op==='add'||op==='start'&&m.itemId!=null&&m.itemId!==invalid){
   const item=world.registry.get(m.itemId);
   check(id(m.itemId)&&has(world,'R',m.itemId)&&item?.inventoryLocation?.ownerId===self.actorId&&
    Number.isSafeInteger(item.inventoryAdmission)&&m.sourceCell?.inventoryAdmission===item.inventoryAdmission,'undisclosed backpack item');
   if(i===0&&proof.ownItem===undefined)proof.ownItem=m.itemId;
   check(proof.ownItem!==proof.peerItem&&m.itemId===(i?proof.peerItem:proof.ownItem),'changed offered item');
  }else if(op==='move'||op==='remove'){
   check(m.itemId===(i?proof.peerItem:proof.ownItem)&&has(world,'B',m.itemId),'unowned offer edit');
  }else if(op==='gold'){
   check(m.placement===true&&m.amount===(i?3:5)&&gold(world)===proof.before-(i?5:0)&&
    !proof.requests.some(r=>r.op==='gold'&&r.serial===t.serial),'unexpected payment');
  }else if(op==='lock'){
   check(m.value===true&&has(world,'B',i?proof.peerItem:proof.ownItem)&&has(world,'A',i?proof.ownItem:proof.peerItem)&&
    gold(world)===proof.before-(i?8:5),'unreserved or missing offer');
   proof.reservations.push({serial:t.serial,gold:gold(world),local:i?proof.peerItem:proof.ownItem,remote:i?proof.ownItem:proof.peerItem});
  }else if(op==='accept'){
   check(!i&&m.value===true&&m.offerLockRevision===t.offerLockRevision&&t.ownLocked&&t.otherLocked,
    'invalid confirmation');
  }else if(op==='close'){
   check(i===1&&t.ownLocked&&t.otherLocked&&!t.ownAccepted&&!t.otherAccepted,'cancel without locked return offers');
  }else check(op==='window'||op==='start','unexpected command');
  check(proof.requests.length<64,'command limit');
  if(op==='add'||op==='gold'||op==='move')check(located(m),'missing explicit offer cell');
  const ticket={op,x:m.x,y:m.y,serial:op==='start'?null:t.serial,itemId:m.itemId,amount:m.amount,value:m.value,sent:false};
  proof.requests.push(ticket);
  return ticket;
 }
 function settled(world,p,complete){
  const t=world.barter;
  return !t.open&&!p.trade.open&&t.completed===complete&&p.trade.completed===complete&&
   t.partnerId===proof.partner&&p.trade.partnerId===proof.peerTarget&&
   t.initiator===complete&&p.trade.initiator!==complete&&
   !world.inventories.get('A')?.entries.length&&!world.inventories.get('B')?.entries.length&&!p.offered.length&&!p.received.length&&
   has(world,'R',proof.peerItem)&&!has(world,'R',proof.ownItem)&&
   world.registry.get(proof.peerItem)?.inventoryLocation?.ownerId===world.localObjectId&&
   p.backpack.includes(proof.ownItem)&&!p.backpack.includes(proof.peerItem)&&
   gold(world)===proof.before-5&&p.gold===proof.peerBefore+5;
 }
 async function perform(world,peer,step,live){
  const steps=report.playersPartner.operations,seq=steps.includes('retract')||step==='retract'?retract:plan;
  check(same(steps,seq.slice(0,steps.length))&&step===seq[steps.length],'unexpected participant operation');
  const returning=step==='start-trade'||step==='close',complete=step==='start-trade';
  const deadline=Date.now()+10000;
  let opened=false;
  for(;;){
   check(live(),'session retired');
   const p=current(world,peer),t=world.barter;
   if(returning&&settled(world,p,complete)){
    proof.results.push({completed:complete,serial:t.serial,peerSerial:p.trade.serial,mainItem:proof.peerItem,
     partnerItem:proof.ownItem,gold:gold(world),peerGold:p.gold});
    break;
   }
   if(!returning){
    if(step==='prepare-item'){check(!t.open&&!p.trade.open,'already open');break;}
    const local=t.initiator?proof.ownItem:proof.peerItem,remote=t.initiator?proof.peerItem:proof.ownItem;
    check(t.open&&t.partnerId===proof.partner&&t.initiator===(proof.results.length===0),'unexpected counterpart');
    if(step==='add'&&p.trade.open&&!opened&&p.trade.partnerId===proof.peerTarget&&p.trade.initiator!==t.initiator){
     await peer.perform('window',true);
     opened=true;
     continue;
    }
    if(p.trade.open&&p.trade.partnerId===proof.peerTarget&&p.trade.initiator!==t.initiator&&
       has(world,'B',local)&&p.received.includes(local)){
     if(step==='add'&&p.backpack.includes(remote)){offerItemId=remote;break;}
     if(has(world,'A',remote)&&p.offered.includes(remote)&&t.ownLocked&&p.trade.otherLocked){
      if(step==='lock'&&!p.trade.ownLocked)break;
      if((step==='accept'||step==='retract')&&p.trade.ownLocked&&t.otherLocked&&
         t.otherAccepted===(step==='retract')&&p.trade.ownAccepted===(step==='retract'))break;
     }
    }
   }
   check(Date.now()<deadline,'missing replicated offer or transfer');
   await new Promise(resolve=>setTimeout(resolve,25));
  }
  if(step==='close'){await peer.close();return;}
  if(step==='start-trade')offerItemId=null;
  const action=step==='start-trade'?'start':step==='retract'?'accept':step;
  const value=step==='add'?offerItemId:action==='accept'||step==='lock'?step!=='retract':undefined;
  await peer.perform(action,value);
  check(live(),'participant retired during command');
  operation=step;
  publish(current(world,peer));
 }
 return {start,publish,receive,request,perform};
}

function verify(report,trial){
 const p=report.barterProof,t=trial?.barter,other=report.playersPartner;
 if(!p||!t||!other||report.playersIdentity?.distinct!==true||report.playersRejected||report.barterRejected||
    report.invitationFixture||trial.peer!=null||trial.invitations!=null||!other.removed||p.refused||
    (trial.final?.barter!==null||!same(t.operations,retract)||!same(other.operations,t.operations)||!Array.isArray(t.trades)||t.trades.length!==2)||!same(report.playersActions,[])||
    !id(p.ownItem)||!id(p.peerItem)||p.ownItem===p.peerItem||t.owner!==report.playersSolo?.actorId||
    ['partner','before','peerBefore','ownItem','peerItem'].some(k=>t[k]!==p[k])||
    ['completed','exchanged','cancelled','refunded','closed','legacyIdle'].some(k=>t[k]!==true)||
    !Array.isArray(p.requests)||!p.requests.every(r=>r?.sent===true)||!Array.isArray(p.replies)||
    !Array.isArray(p.reservations)||!Array.isArray(p.results)||p.results.length!==2||p.reservations.length!==2)return false;
 // The original server can repeat 35/4 after cancellation. Retain every
 // reply, but count settlements by trade and reject conflicting outcomes.
 const starts=p.replies.filter(r=>r?.kind==='barter-start');
 if(starts.length!==2||starts[0].serial>=starts[1].serial||
    p.replies.some(r=>!starts.some(s=>s.serial===r.serial)))return false;
 const closeRequests=p.requests.filter(r=>r.op==='close');
 if(closeRequests.length!==1||closeRequests[0].serial!==starts[1].serial)return false;
 return p.results.every((result,i)=>{
  const {serial,firstId,secondId}=starts[i],reservation=p.reservations[i];
  const sent=p.requests.filter(r=>r.serial===serial),reply=p.replies.filter(r=>r.serial===serial);
  const end=reply.findIndex(r=>r.kind==='barter-close');
  if(reply[0]!==starts[i]||end<1||reply.slice(end).some(r=>
     r.kind!=='barter-close'||r.major!==35||r.minor!==4||r.completed!==!i))return false;
  const proof=t.trades[i],items=proof?.offers?.items;
  if(proof?.serial!==serial||proof.peerSerial!==result?.peerSerial||proof.stale!==true||proof.deniedGold!==true||
     proof.reserved!==reservation?.gold||proof.settled?.gold!==result?.gold||proof.settled?.peerGold!==result?.peerGold||
     !same(proof.hits,i?[5,5,8,2,3]:[5,8,2,1])||!Array.isArray(items)||!Array.isArray(t.status)||
     !t.status.some(s=>s.operation==='add'&&s.offerItemId===reservation?.remote&&s.trade?.serial===proof.peerSerial))return false;
  const moves=sent.filter(r=>r.op==='move');
  if(i){
   if(moves.length||!Number.isSafeInteger(proof.retiredCarry)||!(proof.retiredCarry>=proof.start.view&&proof.retiredCarry<proof.locked.view))return false;
  }else{
   const before=items.find(q=>q.own&&q.item===reservation.local);
   if(!before||!located(proof.moved??{})||proof.moved.item!==reservation.local||!proof.moved.own||
      (proof.moved.x===before.x&&proof.moved.y===before.y)||moves.length!==1||
      moves[0].itemId!==reservation.local||moves[0].x!==proof.moved.x||moves[0].y!==proof.moved.y)return false;
   if(!Array.isArray(proof.menus)||proof.menus.length!==2||![true,false].every(own=>
      proof.menus.some(m=>m.remove===own&&m.header===true&&m.item===(own?reservation.local:reservation.remote))))return false;
   const edits=sent.filter(r=>['add','remove'].includes(r.op));
   if(!same(edits.map(r=>r.op),['add','remove','add'])||!proof.held||proof.held.item!==reservation.local||
      proof.held.recipe<0||!proof.returned||proof.returned.channel!=='R'||edits[1].itemId!==reservation.local||
      edits[1].x!==proof.returned.x||edits[1].y!==proof.returned.y||edits[1].x===255||edits[1].y===255)return false;
  }
  const local=items.find(q=>q.own&&q.item===reservation.local),remote=items.find(q=>!q.own&&q.item===reservation.remote);
  return located(local??{})&&located(remote??{})&&starts[i].major===35&&starts[i].minor===2&&firstId===(i?t.partner:t.owner)&&secondId===(i?t.owner:t.partner)&&
   reservation?.serial===serial&&reservation.gold===t.before-(i?8:5)&&reservation.local===(i?t.peerItem:t.ownItem)&&
   reservation.remote===(i?t.ownItem:t.peerItem)&&result?.serial===serial&&result.completed===!i&&
   result.mainItem===t.peerItem&&result.partnerItem===t.ownItem&&result.gold===t.before-5&&result.peerGold===t.peerBefore+5&&
   sent.some(r=>r.op==='window'&&r.value)&&sent.some(r=>r.op==='lock'&&r.value)&&
   sent.some(r=>r.op==='add'&&located(r)&&r.itemId===local.item&&r.x===local.x&&r.y===local.y)&&
   sent.some(r=>r.op==='gold'&&located(r)&&r.amount===(i?3:5))&&sent.some(r=>r.op===(i?'close':'accept'))&&
   [true,false].every(side=>reply.some(r=>r.minor===8&&r.initiator===side&&r.value))&&
   (i||reply.some(r=>r.minor===10&&r.value));
 });
}

module.exports={create,verify};
