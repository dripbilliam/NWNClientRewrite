// Installed local Chapter 1 only. Keep the server's area order, including the
// controlled character, hidden creatures and repeated names. CX does the walk.
import assert from 'node:assert/strict';
import {RawWorldDeltas} from '../raw-world-deltas.cjs';

// Sample the installed module clock after the last gameplay check in this
// disposable session. Keep the initial area header fixed across hour updates.
export function chatClockInputs(session) {
  const timer = session.worldTimer;
  const area = {time:{hour:session.commands.GetTimeHour()}};
  const module = {minutesPerHour:session.module.nativeMinutesPerHour3b8};
  assert.equal(module.minutesPerHour, timer.minutesPerHour);
  const read = () => ({area, module, time:{hour:session.commands.GetTimeHour()}});
  const initial = read();
  const {year, month, day} = timer.calendar();
  timer.setCalendar(year, month, day, 23, 0, 0, 0, 1);
  const late = read();
  timer.setTime(timer.time().day + 1, 0, 1);
  const next = read();
  assert.deepEqual([late.time.hour, next.time.hour], [23, 0]);
  const deltas = new RawWorldDeltas();
  return [initial, late, next].map((snapshot, index) => {
    const scope = {connection:1, generation:1, serial:index + 1};
    const update = deltas.plan({...scope, reuseArea:true, data:{...snapshot, objects:[]}});
    assert.equal(update.bridgeMode, index === 0 ? 'full' : 'delta');
    if (index > 0) assert.equal(update.bridgeReuseArea, true);
    assert.equal(deltas.acknowledge(scope), true);
    return update;
  });
}

// Capture decoded local packets in the last visited Chapter 1 room. No
// remote player, original game hook or outgoing client request is involved.
export async function chatSpeechInputs(session, visit) {
  const speaker = visit.rows.find(r => r.visible && r.name === 'Merchant');
  const actor = session.registry.get(speaker.id);
  assert.equal(actor.areaId, session.player.areaId);
  const messages = [];
  const receive = session.onCombatMessage;
  try {
    session.onCombatMessage = event => {
      if (event.type === 'chat-strref' && event.recipientId === session.player.id &&
          event.actorId === actor.id) {
        messages.push({kind:'server-speech', channel:event.channel, objectId:event.wireActorId,
          text:{strRef:event.strRef}});
      }
    };
    for (const volume of [0, 1]) {
      await session.commands.SpeakStringByStrRef([11, volume], {self:actor.id});
    }
  } finally {
    session.onCombatMessage = receive;
  }
  assert.deepEqual(messages.map(m => m.channel), [8, 10]);
  assert.ok(messages.every(m => m.objectId === messages[0].objectId && m.text.strRef === 11));
  return {messages, actor:{objectType:actor.objectType, replicated:{name:{text:speaker.name},
    portrait:actor.authored.PortraitId, portraitRef:actor.authored.Portrait ?? ''}}};
}

export async function chatAreaInputs(session) {
  const me = session.player;
  async function nameOf(o) {
    const words = [];
    for (const loc of [o.authored.FirstName, o.authored.LastName]) {
      if (!loc) continue;
      const text = loc.entries?.[0]?.text ??
        (loc.strRef === 0xffffffff ? '' : await session.talkTable.getString(loc.strRef));
      if (text) words.push(text);
    }
    return words.join(' ');
  }
  async function visit(area, anchor) {
    const map = Array.from(session.areas.values()).find(a => a.resRef === area);
    const actors = () => map.objects.map(id => session.registry.get(id)).filter(o => o?.objectType === 5);
    let arrival;
    for (const o of actors()) if (await nameOf(o) === anchor) { arrival = o.position; break; }
    assert.ok(arrival);
    await session.enterArea(area, [...arrival]);
    assert.equal(session.currentArea, map);
    const rows = [];
    for (const o of actors()) {
      assert.equal(o.areaId, me.areaId);
      if (o !== me) await session.combat.updatePerception(me, o, 1);
      rows.push({id:o.id, name:await nameOf(o), visible:!!session.commands.GetObjectSeen([o.id,me.id]),
        position:[...o.position]});
    }
    assert.ok(rows.some(r => r.id === me.id && r.visible && r.name === me.name));
    assert.ok(rows.some(r => r.visible && r.name === anchor));
    assert.ok(rows.some(r => !r.visible));
    return {area:map.id, self:me.id, position:[...me.position], rows};
  }

  const first = await visit('map_m1q1d', 'Graxx');
  const away = await visit('thepeninsula', 'Militia Soldier');
  const second = await visit('map_m1q1d', 'Merchant');
  for (const scene of [first, second]) {
    assert.ok(scene.rows.some(r => r.name === 'Grimgnaw' && !r.visible));
    assert.ok(scene.rows.filter(r => r.name === 'Mercenary' && r.visible).length > 1);
    assert.ok(scene.rows.some(r => r.name === 'Merchant' && r.visible));
  }
  assert.notEqual(away.area, first.area);
  assert.notDeepEqual(first.position, second.position);
  return [first, second, away];
}