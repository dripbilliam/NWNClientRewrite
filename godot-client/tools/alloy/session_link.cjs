'use strict';

// The native client and its local host keep the same TCP connection through
// lobby returns and area changes. These counters cover that whole connection.
// A successful write only means the local socket accepted those bytes.
function recordLocalDisconnect(host, native) {
  const loss = native.protocol_disconnect;
  if (!loss) return;
  const events = host.nativeSocketEvents ?? [];
  const error = events.find(event => event.kind === 'error');
  const end = events.find(event => event.kind === 'end' || event.kind === 'close');
  const close = events.find(event => event.kind === 'close');
  const output = loss.output ?? native.protocol_output;
  const sent = output?.bytes_sent;
  const read = close?.read;
  const comparable = Number.isSafeInteger(sent) && Number.isSafeInteger(read);
  host.localDisconnect = {
    step: native.alloy_live_check?.step ?? null,
    pollError: loss.poll_error, status: loss.status,
    readError: native.protocol_read_error?.error ?? null,
    writeError: native.protocol_write_error?.error ?? null,
    socketError: error?.code ?? null,
    hostEndingAtFirstEvent: events[0]?.ending ?? null,
    inputEnded: end?.kind === 'end',
    incompleteFrameBytes: loss.incomplete_frame_bytes ?? null,
    incompleteCommand: close?.incompleteCommand ?? null,
    outputAt: loss.output ? 'disconnect' : 'shutdown',
    acceptedBytes: sent ?? null, hostReadAtClose: read ?? null,
    unconfirmedBytes: comparable && sent >= read ? sent - read : null,
    queuedBytes: output?.queued_bytes ?? null, blockedWrites: output?.would_block ?? null
  };
  host.success = false;
  if (!host.failure || host.failure === 'Native engine exited with failure')
    host.failure = 'Local client connection closed before shutdown';
}

module.exports = {recordLocalDisconnect};
