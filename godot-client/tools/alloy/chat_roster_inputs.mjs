// Feed the live decoder and host header with local network records. Only
// control assignments change during possession, including for player zero.
import assert from 'node:assert/strict';
import {EventEmitter} from 'node:events';
import {NativeMessageWriter} from '../../../src/native_message.js';
import {playerRosterHeader} from '../../../src/network_player_roster.js';
import {NetworkGameSession} from '../../../electron/network_game_session.mjs';
import {RawCombatEvents} from '../raw-combat-events.cjs';
import {NativeTextEventScope} from '../native-text-event-scope.cjs';
import {RawWorldDeltas} from '../raw-world-deltas.cjs';

function packet(major, minor, payload) {
  const w = new NativeMessageWriter(1);
  w.create(1024, 0xffffffff, 1);
  payload(w);
  w.setPrefix(Uint8Array.of(80, major, minor));
  return Uint8Array.from(w.getWriteMessage().data);
}

function players(minor, entries) {
  return packet(10, minor, w => {
    const name = s => w.writeStringBytes(Buffer.from(s, 'ascii'));
    w.writeBool(0);
    if (minor === 1) w.writeByte(entries.length);
    for (const [id, creature, account, selected, first = 'Selected'] of entries) {
      w.writeDword(id);
      w.writeObjectIdServer(creature);
      w.writeBool(0);
      name(account);
      w.writeBool(selected !== undefined);
      w.writeByte(0);
      name('');
      if (selected === undefined) continue;
      w.writeObjectIdServer(selected);
      for (const word of [first, 'Character']) {
        w.writeBool(0);
        name(word);
      }
      w.writeWord(6);
    }
  });
}

export async function chatRosterInputs(areaId) {
  const peer = new EventEmitter(), build = {number:8193, revision:37, postfix:17};
  peer.connect = async () => ({build});
  peer.sendGameMessage = async () => {};
  peer.disconnect = async () => peer.emit('closed');
  const s = new NetworkGameSession({peer, identity:{dispose(){}}, build:{build, dispose(){}},
    resources:{}, language:0, openModule:async () => null});
  const snapshots = [], delta = new RawWorldDeltas();
  async function receive(bytes) {
    await s.receive(bytes);
    const scope = {connection:1, generation:1, serial:snapshots.length + 1};
    const data = {controlledId:s.world.localObjectId, ui:playerRosterHeader(s.world), objects:[]};
    const update = delta.plan({...scope, data});
    assert.equal(update.bridgeMode, snapshots.length === 0 ? 'full' : 'delta');
    assert.equal(delta.acknowledge(scope), true);
    snapshots.push(update);
  }
  const control = (major, minor, id, object) => packet(major, minor, w => {
    w.writeDword(id);
    w.writeObjectIdServer(object);
  });
  try {
    await s.connect({metadata:{connectionType:16}});
    await s.receive(players(1, [[0, 0x80000003, 'Owned account', 0x80000002],
                                [7, 0x80000013, 'Peer', 0x80000012]]));
    await receive(control(5, 2, 0, 0x80000003));
    await receive(control(14, 14, 7, 0x80000014));
    assert.equal(s.world.localObjectId, 0x80000003);
    assert.equal(s.world.players.get(7).objectId, 0x80000013);
    s.world.areaId = areaId;
    const scope = new NativeTextEventScope(new RawCombatEvents());
    const speech = objectId => scope.capture(s.world, {kind:'server-speech', objectId, channel:1}, 1, 1);
    const peerSpeech = speech(0x80000014);
    assert.deepEqual(peerSpeech.speakerPeer, {id:7, account:'Peer'});
    assert.equal(speech(0x80000013).speakerPeer, undefined);
    await receive(control(5, 2, 0, 0x80000004));
    await receive(players(2, [[8, 0x80000023, 'Guest']]));
    await receive(players(2, [[7, 0x80000014, 'Peer', 0x80000012, 'Other']]));
    await receive(packet(10, 3, w => { w.writeBool(0); w.writeDword(7); }));
    await receive(players(1, [[7, 0x80000034, 'Replacement', 0x80000032],
                              [57, 0x80000044, 'Peer', 0x80000042]]));
    await receive(players(1, []));
    assert.deepEqual(peerSpeech.speakerPeer, {id:7, account:'Peer'});
    // Decode the live party-list messages independently of party panel visibility.
    const targetParty = [];
    for (const [minor, ids] of [[1, [0x80000013]], [3, [0x80000034]], [4, [0x80000013]], [1, []]]) {
      await s.receive(packet(14, minor, w => {
        w.writeInt(ids.length);
        for (const id of ids) w.writeObjectIdClient(id);
      }));
      targetParty.push({party:structuredClone(s.world.party)});
    }
    assert.deepEqual(targetParty.map(v => v.party.map(m => m.id)),
      [[0x80000013], [0x80000013, 0x80000034], [0x80000034], []]);
    return {snapshots, targetParty, line:{kind:'server-speech',objectId:0x80000014,channel:1,
      text:{text:'Delayed'}, nativeTextEvent:peerSpeech}};
  } finally {
    await s.disconnect();
  }
}