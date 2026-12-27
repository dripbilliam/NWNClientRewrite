// Consume only the asserted offline editor events from ChatSendCheck. No
// socket is opened. The original request handlers write to this local peer.
import assert from 'node:assert/strict';
import {EventEmitter} from 'node:events';
import fs from 'node:fs/promises';
import {NetworkGameSession} from '../../../electron/network_game_session.mjs';
import {NativeMessageReader} from '../../../src/native_message.js';
import {encodeGffText} from '../../../src/gff_text.js';
import {nativeChatReceipt} from '../chat-input.mjs';

export async function verifyChat(world, output) {
  const commands = JSON.parse(await fs.readFile(output + '.commands', 'utf8'));
  assert.equal(commands.length, 41);
  const scope = {areaId:world.areaId, areaGeneration:1};
  const peer = new EventEmitter(), sent = [];
  peer.sendGameMessage = async bytes => sent.push(bytes);
  peer.disconnect = async () => {};
  const session = new NetworkGameSession({peer, identity:{dispose(){}}, build:{dispose(){}}, resources:{}});
  Object.assign(session, {world, phase:'playing', areaReadySent:true, areaGeneration:scope.areaGeneration});
  const tell = commands.find(row => row.playerId === 23);
  const focus = commands[0];
  assert.equal(tell.playerAccount, 'First');
  assert.equal(focus.panel, 'chat-focus');
  function body(packet, major, minor) {
    assert.deepEqual([...packet.subarray(0, 3)], [112, major, minor]);
    const r = new NativeMessageReader(1);
    assert.equal(r.setReadMessage(packet.subarray(3), packet.length - 3, 0xffffffff, 1), 1);
    return r;
  }
  function readText(r, value) {
    const raw = r.readCExoString().bytes;
    assert.deepEqual([...(raw ?? [])], [...encodeGffText(value)]);
  }
  try {
    world.players.set(23, {name:'Replacement'});
    assert.equal((await nativeChatReceipt(session, scope, tell)).accepted, false);
    world.players.delete(23);
    assert.equal((await nativeChatReceipt(session, scope, tell)).accepted, false);
    assert.equal(sent.length, 0);
    world.players.set(23, {name:'First'});
    world.players.set(24, {name:'Second€'});
    const retiredActor = {...tell, actorId:world.localObjectId - 1};
    assert.equal((await nativeChatReceipt(session, scope, retiredActor)).accepted, false);
    assert.equal(sent.length, 0);
    for (const revision of [34, 35]) {
      session.serverBuild = {number:8193, revision, postfix:0};
      let open = false, messages = 0, edges = 0, empty = 0, ids = 0, names = 0;
      for (const row of commands) {
        assert.equal(row.actorId, world.localObjectId);
        assert.equal(row.areaId, scope.areaId);
        assert.equal(row.generation, scope.areaGeneration);
        const before = sent.length;
        let r;
        if (row.kind === 'native-panel') {
          assert.equal(row.panel, 'chat-focus');
          assert.equal(row.open, !open);
          open = row.open;
          await session.hudPanel({...scope, ...row});
          r = body(sent.at(-1), 53, 1);
          assert.equal(r.readWord(), open ? 1 : 2);
          assert.equal(r.readWord(), row.mode);
          assert.equal(r.readObjectIdClient(), 0x7f000000);
          if (revision >= 35) for (let i = 0; i < 3; ++i) assert.equal(r.readFloat(), 0);
          ++edges;
        } else {
          assert.equal(row.kind, 'chat');
          assert.equal(open, true);
          assert.equal(await nativeChatReceipt(session, scope, row), null);
          r = body(sent.at(-1), 9, row.channel);
          if (row.channel === 4) {
            if (row.playerId !== undefined) {
              assert.equal(r.readBool(), 0);
              assert.equal(r.readDword(), row.playerId);
              assert.equal(row.recipient, undefined);
              ++ids;
            } else {
              assert.equal(r.readBool(), 1);
              assert.equal(typeof row.recipient, 'string');
              if (row.recipient === '') ++empty;
              readText(r, row.recipient);
              ++names;
            }
          }
          readText(r, row.text);
          ++messages;
        }
        assert.equal(r.messageReadOverflow(), 0);
        assert.equal(r.messageReadUnderflow(), 0);
        assert.equal(sent.length, before + 1);
      }
      assert.deepEqual([open, messages, edges, ids, names, empty], [false, 11, 30, 3, 2, 1]);
    }
    // Replay only the commands emitted by actual presses on the rendered CX hit.
    // The second press saw the same chat history after the speaker left.
    const clicks = JSON.parse(await fs.readFile(output + '.click-commands', 'utf8'));
    const roster = JSON.parse(await fs.readFile(output, 'utf8')).find(p => p.chatRoster).chatRoster;
    const player = roster[0].ui.players.find(([id]) => id === 7)[1];
    world.players.set(7, player);
    assert.deepEqual(clicks.map(row => row.panel), ['chat-reply', ...Array(4).fill('chat-focus')]);
    const reply = {...scope, ...clicks[0]};
    assert.deepEqual([reply.playerId, reply.playerAccount, reply.targetId], [7, 'Peer', 0x80000014]);
    await assert.rejects(session.hudPanel(reply)); // The earlier roster still controls its first creature.
    world.apply({kind:'object-control', major:14, minor:14, playerId:7, objectId:reply.targetId});
    for (const bad of [{actorId:reply.actorId - 1}, {areaGeneration:0}, {targetId:player.objectId},
      {targetId:player.character.id}, {playerAccount:'peer'}]) await assert.rejects(session.hudPanel({...reply,...bad}));
    world.players.set(7, {...player, name:'Reused'});
    await assert.rejects(session.hudPanel(reply));
    world.players.set(7, player);
    assert.equal(sent.length, 82);
    for (const revision of [34, 35]) {
      session.serverBuild = {number:8193, revision, postfix:0};
      for (const [i, row] of clicks.entries()) {
        assert.equal(row.actorId, world.localObjectId);
        assert.equal(row.areaId, scope.areaId);
        assert.equal(row.generation, scope.areaGeneration);
        assert.equal(row.kind, 'native-panel');
        await session.hudPanel({...scope, ...row});
        const answer = body(sent.pop(), 53, 1);
        assert.equal(answer.readWord(), i === 0 ? 27 : i % 2 ? 1 : 2);
        assert.equal(answer.readWord(), i === 0 ? 0 : row.mode);
        assert.equal(answer.readObjectIdClient(), i === 0 ? 0x80000014 : 0x7f000000);
        if (revision >= 35) for (let j = 0; j < 3; ++j) assert.equal(answer.readFloat(), 0);
        assert.equal(answer.messageReadOverflow(), 0);
        assert.equal(answer.messageReadUnderflow(), 0);
        assert.equal(sent.length, 82);
      }
    }
    assert.equal(player.objectId, 0x80000013);
    assert.equal(player.character.id, 0x80000012);
    world.apply({kind:'object-control', major:14, minor:14, playerId:7, objectId:0x80000015});
    await assert.rejects(session.hudPanel(reply));
    world.apply({kind:'player-list-delete', playerId:7});
    await assert.rejects(session.hudPanel(reply));
    assert.equal(sent.length, 82);
    console.log('CX portrait clicks=2 builds=2 replies=2 focus=8 stale=9 messages=0');
    const party = JSON.parse(await fs.readFile(output + '.party-commands', 'utf8'));
    for (const [id, record] of roster[4].ui.players) world.players.set(id, record);
    // The peer gained another controlled creature after CX picked the selected PC.
    world.apply({kind:'object-control', major:14, minor:14, playerId:7, objectId:0x80000015});
    const actions = party.filter(row => row.kind === 'native-chat-party');
    assert.deepEqual(actions.map(r => [r.operation, r.playerId, r.playerAccount, r.targetId]), [
      ['invite', 0, 'Owned account', 0x80000002], ['invite', 7, 'Peer', 0x80000012],
      ['accept', undefined, undefined, 0x7f000000]
    ]);
    assert.equal(party.length, 19);
    let editing = false;
    for (const row of party) {
      assert.equal(row.actorId, world.localObjectId);
      assert.equal(row.areaId, scope.areaId);
      assert.equal(row.generation, scope.areaGeneration);
      if (row.kind === 'native-panel') {
        assert.equal(row.panel, 'chat-focus');
        assert.equal(row.open, !editing);
        editing = row.open;
        await session.hudPanel({...scope, ...row});
        assert.equal(body(sent.pop(), 53, 1).readWord(), editing ? 1 : 2);
      } else {
        assert.equal(row.kind, 'native-chat-party');
        assert.equal(editing, true);
        assert.deepEqual(await session.partyChatInput({...scope, ...row}), {sent:true, serverAcknowledged:false});
        const request = body(sent.pop(), 14, row.operation === 'invite' ? 9 : 11);
        assert.equal(request.readObjectIdClient(), row.targetId);
        assert.equal(request.messageReadOverflow(), 0);
        assert.equal(request.messageReadUnderflow(), 0);
      }
      assert.equal(sent.length, 82);
    }
    assert.equal(editing, false);
    const invite = {...scope, ...actions[1]}, accept = {...scope, ...actions[2]};
    const member = world.players.get(7);
    for (const bad of [
      {...invite, actorId:invite.actorId - 1}, {...invite, areaGeneration:0},
      {...invite, targetId:0x80000015}, {...invite, targetId:0x7f000000},
      {...accept, playerId:7}, {...accept, targetId:invite.targetId},
      {...invite, playerId:8, playerAccount:'Guest', targetId:0x7f000000}
    ]) await assert.rejects(session.partyChatInput(bad));
    for (const change of [{name:'Reused'}, {character:{id:0x80000016}}, {character:undefined}]) {
      world.players.set(7, {...member, ...change});
      await assert.rejects(session.partyChatInput(invite));
    }
    world.apply({kind:'player-list-delete', playerId:7});
    await assert.rejects(session.partyChatInput(invite));
    assert.equal(sent.length, 82);
    console.log('CX party packets=3 focus=16 rejected=11 control=independent');
    ++session.areaGeneration;
    assert.equal((await nativeChatReceipt(session, scope, tell)).accepted, false);
    await assert.rejects(session.hudPanel({...scope, ...focus}));
    assert.equal(sent.length, 82);
    console.log('CX editor packets=82 builds=2 sends=22 focus=60 stale=5');
  } finally {
    await session.disconnect();
  }
}