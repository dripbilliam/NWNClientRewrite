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
const receipt = JSON.parse(await readFile(path+'.tab-attack','utf8'));
assert.equal(actor.id,facts.playerOid);
assert.equal(prior.id,doorId);
assert.equal(door.id,doorId);
assert.equal(door.nativeLifetime,prior.nativeLifetime);
assert.notEqual(receipt.known,prior.clientKnownLifetime,'CX attacked the retired door disclosure');
assert.deepEqual(receipt,{id:door.id,native:door.nativeLifetime,known:door.clientKnownLifetime,player:actor.id},
  'CX attack did not emit the renewed Wizard door disclosure');

const packet = attackRequest({targetId:receipt.id});
assert.deepEqual([...packet.subarray(0,3)],[112,6,2]);
const reader = new NativeMessageReader(1);
assert.equal(reader.setReadMessage(packet.subarray(3),packet.length-3,0xffffffff,1),1);
assert.equal(reader.readObjectIdServer(),doorId);
assert.equal(reader.messageReadOverflow(),0);
assert.equal(reader.byteCursor44,reader.byteSize40);
console.log('CX target attack callback=renewed packet=6/2 target=matched');
