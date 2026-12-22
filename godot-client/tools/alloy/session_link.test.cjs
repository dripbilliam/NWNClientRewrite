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
