'use strict';

// GodotJournal2, Native Speaker. Keep only the authored dialogue markers and
// identifiers. Neither local text history nor a UI resync is a server reply.
const acknowledgements = ['GODOT_PICK_ACK', 'GODOT_END_ACK', 'GODOT_ABORT_ACK'];
const entries = ['FIRST_ENTRY', 'SECOND_ENTRY', 'FIRST_ENTRY'];
const inputs = ['keyboard', 'pointer', 'escape'];
const positive = n => Number.isSafeInteger(n) && n > 0;
const uint = n => Number.isSafeInteger(n) && n >= 0 && n <= 0xffffffff;
const array = (a, n) => Array.isArray(a) && a.length === n;

function attach(report, session, connection, Reader) {
 if (report.conversationProof) throw Error('Unexpected second connection in conversation trial');
 const variant = process.env.NWNANALOG_ALLOY_CONVERSATION_VARIANT || 'custom';
 if (!['custom','stock','hidden','overflow','end'].includes(variant)) throw Error('Invalid conversation trial variant');
 const proof = report.conversationProof = {variant, events:[]};
 const record = event => {
  if (proof.events.length >= 24) throw Error('Unexpected extra dialogue traffic in conversation trial');
  const world = session.world, actorId = world.localObjectId;
  const actor = world.registry.get(actorId), speaker = world.registry.get(proof.speaker);
  proof.events.push(Object.assign(event, {connection, generation:session.areaGeneration, areaId:world.areaId,
   actorId, actorLifetime:world.entityDisclosures.existingToken(actor), players:world.players.size,
   speakerLifetime:world.entityDisclosures.existingToken(speaker), speakerType:speaker?.objectType}));
 };
 const original = session.peer.sendGameMessage.bind(session.peer);
 session.peer.sendGameMessage = async (bytes, ...options) => {
  const major = bytes[1], minor = bytes[2], talk = major === 6 && minor === 8;
  if (bytes[0] !== 112 || !(talk || major === 20 && minor === 3)) return original(bytes, ...options);
  const r = new Reader(1);
  if (r.setReadMessage(bytes.subarray(3),bytes.length-3,0xffffffff,1) !== 1)
   throw Error('Invalid conversation trial packet');
  const row = {kind:talk ? 'talk' : 'reply', major, minor, sent:false};
  if (talk) {
   row.target = r.readObjectIdClient();
   proof.speaker ??= row.target;
  } else {
   row.ownerId = r.readObjectIdClient();
   row.replyId = r.readDword();
   row.abort = r.readByte();
   row.entryId = r.readDword();
  }
  if (r.messageReadOverflow() || r.messageReadUnderflow()) throw Error('Invalid conversation packet fields');
  record(row);
  const result = await original(bytes, ...options);
  row.sent = true;
  return result;
 };
 session.on('message', ({message}) => {
  const {kind,major,minor} = message;
  if (kind === 'dialog-entry') {
   const text = message.text?.text;
   record({kind,major,minor,ownerId:message.ownerId,speakerId:message.speakerId,
    entry:entries.find(marker => typeof text === 'string' && text.includes(marker))});
  } else if (kind === 'dialog-replies') {
   record({kind,major,minor,entryId:message.entryId,firstCount:message.firstCount,
    secondCount:message.secondCount,end:message.end,flag1:message.flag1,replies:message.replies.map(row => row.id)});
  } else if (kind === 'dialog-close') {
   record({kind,major,minor});
  } else {
   const marker = kind === 'combat-feedback' && major === 18 && minor === 11 && message.type === 204
    ? message.data?.strings?.[0]?.text : kind === 'server-speech' && major === 9 && minor === 5
     ? message.text?.text : null;
   if (acknowledgements.includes(marker)) record({kind:'ack',major,minor,marker});
  }
 });
}

function hud(state, hidden) {
 return state?.admitted === true && state.suspended === hidden && state.enabled === !hidden &&
  state.party === !hidden && positive(state.presents);
}

function verifyConversation(report, value) {
 const trial = value?.alloy_live_check, check = trial?.conversation, last = trial?.final;
 const area = report?.areas?.[0], proof = report?.conversationProof, sent = report?.conversationSubmissions;
 const offeredEnd = proof?.variant === 'end', overflow = proof?.variant === 'overflow';
 if (report?.endpoint !== '127.0.0.1:5135' || report.publicConnections !== 0 || report.failure ||
     report.dialogResynchronizations || report.alloyRenderer !== true || report.nativeExit !== 0 ||
     report.forcedNativeStop || value?.failure || value?.success !== true || value.clean_exit !== true ||
     value.protocol_finish_ack !== true || value.workers_remaining !== 0 || trial?.kind !== 'conversation' ||
     trial.endpoint !== report.endpoint || trial.functional_only !== true || trial.success !== true ||
     trial.failure || trial.step !== 'disconnected' || !array(report.areas,1) || !positive(area?.connection) ||
     !positive(area.generation) || !uint(area.id) || trial.generation !== area.generation || !positive(trial.actor) ||
     check?.verified !== true || check.legacyIdle !== true || check.closed !== true || check.stale !== true ||
     !positive(check.speaker) || check.speaker === trial.actor || proof?.speaker !== check.speaker ||
     !['custom','stock','hidden','overflow','end'].includes(proof.variant) || check.variant !== proof.variant ||
     !array(check.pages,3) || !array(sent,3) || last?.generation !== -1 || last.retired !== 1 ||
     last.conversation !== null || last.catalog !== null || last.textureReferences !== 0 ||
     last.textures !== 0 || last.actors !== 0 || last.tiles !== 0 || last.faults !== 0) return false;

 // Check script feedback in its own stream. A close or new entry can arrive
 // before its related acknowledgement, but each ACK needs its own earlier send.
 if (!array(proof.events,16)) return false;
 const start = proof.events[0];
 if (!positive(start?.actorLifetime) || !positive(start.speakerLifetime) ||
     !proof.events.every(r => r?.connection === area.connection && r.generation === area.generation &&
      r.areaId === area.id && r.actorId === trial.actor && r.players === 1 && r.speakerType === 5 &&
      r.actorLifetime === start.actorLifetime && r.speakerLifetime === start.speakerLifetime)) return false;
 const events = [];
 let choices = 0, acknowledged = 0;
 for (const row of proof.events) {
  if (row?.kind === 'ack') {
   if (acknowledged >= choices || row.marker !== acknowledgements[acknowledged] ||
       !(row.major === 18 && row.minor === 11 || row.major === 9 && row.minor === 5)) return false;
   acknowledged++;
  } else {
   if (row?.kind === 'reply') choices++;
   events.push(row);
  }
 }
 if (acknowledged !== 3 || choices !== 3) return false;
 if (overflow ? check.continued !== true : check.pointerAccepted !== true) return false;
 let serial = 0, at = 0;
 for (let i = 0; i < 3; i++) {
  if (i !== 1) {
   const talk = events[at++];
   if (talk?.kind !== 'talk' || talk.major !== 6 || talk.minor !== 8 || talk.target !== check.speaker ||
       talk.sent !== true) return false;
  }
  const page = check.pages[i], n = page?.native, count = i === 1 ? 1 : 2;
  const entry = events[at++], offer = events[at++];
  const hidden = proof.variant === 'hidden' && i === 2;
  const stock = proof.variant === 'stock' || hidden || offeredEnd || overflow;
  const ending = offeredEnd && i === 1;
  const viaKey = overflow && i === 1;
  if (!hud(page?.hud, hidden) || !n || (n.stock === undefined ? false : n.stock) !== stock ||
      !positive(stock ? n.draws : n.vertices)) return false;
  if (typeof n?.bodyHex !== 'string' || !/^(?:[a-f0-9]{2})+$/.test(n.bodyHex)) return false;
  const text = Buffer.from(n.bodyHex,'hex').toString('utf8');
  if (entry?.kind !== 'dialog-entry' || entry.major !== 20 || entry.minor !== 1 ||
      entry.speakerId !== check.speaker || entry.ownerId !== check.speaker || entry.entry !== entries[i] ||
      offer?.kind !== 'dialog-replies' || offer.major !== 20 || offer.minor !== 2 ||
      !uint(offer.entryId) || offer.entryId !== page?.entryId || page.input !== (viaKey ? 'continue' : inputs[i]) ||
      offer.end !== (i === 1 ? 1 : 0) || offer.flag1 !== 0 ||
      !array(offer.replies,count) || !array(page.replies,count) || !array(n?.rows,count) ||
      offer.firstCount !== count || offer.secondCount !== 0 ||
      (i === 1 && offer.replies[0] !== (ending ? 0xffffffff : 0)) ||
      new Set(offer.replies).size !== count || !offer.replies.every((id,j) => uint(id) &&
       page.replies[j] === id && n.rows[j]?.id === id && n.rows[j].selectable === (j < offer.firstCount)) ||
      n.visible !== true || n.open !== true || n.owner !== check.speaker || n.page !== offer.entryId ||
      n.speakerName !== 'Native Speaker' ||
      !text.includes(entries[i]) || (i !== 1 && !text.includes('token-ready')) ||
      (i === 1 && !viaKey && n.rows[0].hit !== true) || !positive(n.serial) || n.serial <= serial) return false;
  serial = n.serial;
  if (overflow && i === 0) {
   if (!text.includes('Entry scroll line 14') || !positive(check.scrolled?.presents) ||
       check.scrolled.presents >= page.hud.presents || n.entryView?.scene === n.replyView?.scene) return false;
   for (const name of ['entryView','replyView']) {
    const before = check.scrolled[name], after = n[name];
    if (!positive(before?.scene) || !positive(before.text) || !positive(before.vertices) || before.top !== 0 ||
        after?.scene !== before.scene || after.text !== before.text || !positive(after.vertices) ||
        !positive(after.top) || after.lines < (name === 'entryView' ? 16 : 80)) return false;
   }
  }
  const row = events[at++], result = sent[i], abort = i === 2, reply = abort ? 0xffffffff : offer.replies[0];
  if (row?.kind !== 'reply' || row.major !== 20 || row.minor !== 3 || row.sent !== true ||
      row.ownerId !== entry.ownerId || row.entryId !== offer.entryId || row.replyId !== reply ||
      row.abort !== Number(abort) || result?.entryId !== row.entryId || result.replyId !== row.replyId ||
      result.abort !== abort || result.sent !== true || result.resynchronized !== false) return false;
  if (i !== 0) {
   const close = events[at++];
   if (close?.kind !== 'dialog-close' || close.major !== 20 || close.minor !== 5) return false;
  }
 }
 if (proof.variant === 'hidden') {
  const {beforeTalk, afterClose, restored, pages} = check;
  if (!hud(beforeTalk,true) || !hud(afterClose,true) || !hud(restored,false) ||
      !(pages[1].hud.presents < beforeTalk.presents && beforeTalk.presents < pages[2].hud.presents &&
        pages[2].hud.presents < afterClose.presents && afterClose.presents < restored.presents)) return false;
 } else if (check.beforeTalk !== undefined || check.afterClose !== undefined || check.restored !== undefined) return false;
 return at === events.length;
}

module.exports = {attach, verifyConversation};
