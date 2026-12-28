import assert from 'node:assert/strict';
import {writeFile} from 'node:fs/promises';
import {NativeMessageWriter} from '../../../../src/native_message.js';
import {decodeServerGameMessage} from '../../../../src/network_game_messages.js';
import {NetworkWorld} from '../../../../src/network_world.js';

// Exercise the actual player-state decoder and queue merge. Only the last
// two groups could cancel a door action, and the HUD need not be open.
const world = new NetworkWorld();
const actor = 3;
function receive(rows) {
  const writer = new NativeMessageWriter(1);
  writer.create(1024, 0xffffffff, 1);
  writer.setPrefix(Uint8Array.of(80, 5, 1));
  writer.writeByte('I'.charCodeAt(0));
  writer.writeObjectIdServer(actor);
  writer.writeWord(0x100);
  writer.writeByte(rows.length);
  for (const [op, type, group, target] of rows) {
    writer.writeByte(op.charCodeAt(0));
    writer.writeWord(type);
    writer.writeWord(group);
    if (op !== 'D') writer.writeObjectIdServer(target);
  }
  const packet = decodeServerGameMessage(Uint8Array.from(writer.getWriteMessage().data),
    {serverBuild:{number:8193,revision:37,postfix:17}});
  assert.equal(packet.complete, true);
  assert.equal(world.apply(packet), true);
  return structuredClone(world.registry.get(0x80000000 + actor).playerState.actionQueue);
}

const rows = Array.from({length:66}, (_, i) => ['A', i < 64 ? 15 : 6, 65470 + i, 100 + i]);
const full = receive(rows);
const promoted = receive([['D', 15, 65470]]);
const special = receive([['S', 15, 200, 999]]);
const empty = receive(special.map(entry => ['D', entry.type, entry.group]));
assert.equal(full.length, 66);
assert.equal(full[65].widgetSerial, 65);
assert.deepEqual(promoted, full.slice(1));
assert.equal(special[0].widgetSerial, 66);
assert.deepEqual(special.slice(1), promoted);
assert.deepEqual(empty, []);
await writeFile(process.argv[2], JSON.stringify({full, promoted, special, empty}));
console.log('CX Interact network queue 66 -> 65 -> 66 -> 0 with current promotion and special insertion');
