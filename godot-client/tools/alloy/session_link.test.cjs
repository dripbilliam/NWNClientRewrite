'use strict';
const {test} = require('node:test');
const assert = require('node:assert/strict');
const {recordLocalDisconnect} = require('./session_link.cjs');

test('a travel timeout or orderly close alone does not imply link loss', () => {
  const host = {success:false, failure:'Timed out', nativeSocketEvents:[{kind:'end'}, {kind:'close'}]};
  const before = structuredClone(host);
  recordLocalDisconnect(host, {protocol_finish_ack:true});
  assert.deepEqual(host, before);
});

test('separate bytes accepted by the client from unsent bytes at disconnect', () => {
  const host = {failure:'Native engine exited with failure', nativeSocketEvents:[
    {kind:'error', code:'ECONNRESET', ending:false},
    {kind:'close', read:70, ending:true, incompleteCommand:true}
  ]};
  recordLocalDisconnect(host, {
    protocol_disconnect:{poll_error:0,status:0,incomplete_frame_bytes:9,output:{bytes_sent:80,queued_bytes:3,would_block:4}},
    protocol_output:{bytes_sent:100,queued_bytes:15}, alloy_live_check:{step:'journal open'}
  });
  assert.equal(host.success, false);
  assert.match(host.failure, /Local client connection/);
  assert.deepEqual(host.localDisconnect, {
    step:'journal open', pollError:0, status:0, readError:null, writeError:null,
    socketError:'ECONNRESET', hostEndingAtFirstEvent:false, inputEnded:false,
    incompleteFrameBytes:9, incompleteCommand:true, outputAt:'disconnect',
    acceptedBytes:80, hostReadAtClose:70, unconfirmedBytes:10, queuedBytes:3, blockedWrites:4
  });
});

test('keep earlier errors and leave missing or incomparable counters unknown', () => {
  for (const events of [[], [{kind:'close',ending:true,read:9}]]) {
    const host = {failure:'Earlier failure', nativeSocketEvents:events};
    recordLocalDisconnect(host, {protocol_disconnect:{status:0,poll_error:0},
      protocol_output:{bytes_sent:5}, protocol_read_error:{error:11}, protocol_write_error:{error:12}});
    assert.equal(host.failure, 'Earlier failure');
    assert.equal(host.localDisconnect.unconfirmedBytes, null);
    assert.equal(host.localDisconnect.hostEndingAtFirstEvent, events.length ? true : null);
    assert.equal(host.localDisconnect.outputAt, 'shutdown');
    assert.equal(host.localDisconnect.readError, 11);
    assert.equal(host.localDisconnect.writeError, 12);
  }
});

// Run the production socket reader without starting the host or sending chat.
function localReader() {
  const fs = require('node:fs');
  const vm = require('node:vm');
  const {PassThrough} = require('node:stream');
  const host = fs.readFileSync(require.resolve('../native-session-host.cjs'), 'utf8');
  const start = host.indexOf('let buffered=', host.indexOf('server=net.createServer(client=>'));
  const stop = host.indexOf('const socketEvent=', start);
  assert.ok(start >= 0 && stop > start);
  const install = vm.compileFunction(host.slice(start, stop) + '\nreturn () => buffered.length;',
    ['client', 'socket', 'cxDevice', 'authenticated', 'isCxCommand', 'creationBridge',
      'directHandoffCheck', 'commandPump', 'finish']);
  const client = new PassThrough();
  const commands = [], errors = [], sizes = [];
  const remaining = install(client, client, undefined, true, () => false,
    (_stage, _kind, size) => sizes.push(size), false, commands, reason => errors.push(reason));
  return {client, commands, errors, sizes, remaining};
}

test('split UTF-8 in a HUD command reaches the command pump intact and in order', async () => {
  const {once} = require('node:events');
  const {client, commands, errors, sizes, remaining} = localReader();
  const first = {kind:'chat', connection:7, channel:1, text:'Étoile, 雪, 🌙'};
  const second = {kind:'chat', connection:7, channel:1, text:'second'};
  const encode = value => Buffer.from(JSON.stringify(value) + '\n');
  const one = encode(first), two = encode(second);
  const end = once(client, 'end');
  for (const byte of one.subarray(0, -1)) client.write(Buffer.from([byte]));
  assert.equal(commands.length, 0);
  client.end(Buffer.concat([one.subarray(-1), two]));
  await end;
  assert.deepEqual(errors, []);
  assert.deepEqual(commands, [first, second]);
  assert.deepEqual(sizes, [one.length, two.length]);
  assert.equal(remaining(), 0);
});

test('a local close in a multibyte HUD command never submits the partial line', async () => {
  const {once} = require('node:events');
  const {client, commands, errors, remaining} = localReader();
  const end = once(client, 'end');
  client.end(Buffer.from('{"kind":"chat","text":"É').subarray(0, -1));
  await end;
  assert.ok(remaining() > 0);
  assert.deepEqual(commands, []);
  assert.deepEqual(errors, []);
});
