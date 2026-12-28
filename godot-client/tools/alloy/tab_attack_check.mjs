// Installed CX attack callback through the same writer as NetworkGameSession.interact.
// Input 6/2 carries only an object ID. Check the full disclosure before writing it.
import assert from 'node:assert/strict';
import {readFile} from 'node:fs/promises';
import {NativeMessageReader} from '../../../src/native_message.js';
import {attackRequest} from '../../../src/network_player_requests.js';

const path = process.argv[2];
const players = JSON.parse(await readFile(path,'utf8'));
const wizards = players.filter(p=>p.targetObjects);
assert.equal(wizards.length,1);
const {facts,doorId,targetObjects:[actor,prior],targetRenewed:door} = wizards[0];
const [receipt,hostile] = JSON.parse(await readFile(path+'.tab-attack','utf8'));
assert.equal(actor.id,facts.playerOid);
assert.equal(prior.id,doorId);
assert.equal(door.id,doorId);
assert.equal(door.nativeLifetime,prior.nativeLifetime);
assert.notEqual(receipt.known,prior.clientKnownLifetime,'CX attacked the retired door disclosure');
const {targetGuard:guard} = wizards[0];
assert.deepEqual([guard.prior.reaction,guard.enemy.reaction,guard.cleared.reaction],[0,2,0]);
for (const [hit,target] of [[receipt,door],[hostile,guard]]) {
  assert.deepEqual(hit,{id:target.id,native:target.nativeLifetime,known:target.clientKnownLifetime,player:actor.id});
  const packet = attackRequest({targetId:hit.id});
  assert.deepEqual([...packet.subarray(0,3)],[112,6,2]);
  const reader = new NativeMessageReader(1);
  assert.equal(reader.setReadMessage(packet.subarray(3),packet.length-3,0xffffffff,1),1);
  assert.equal(reader.readObjectIdServer(),target.id);
  assert.equal(reader.messageReadOverflow(),0);
  assert.equal(reader.byteCursor44,reader.byteSize40);
}
console.log('CX target attack callback=renewed packet=6/2 target=matched guard=matched');
