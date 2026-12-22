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

// DensePerf can reuse area, player and generation IDs on a new connection.
// Match each CX view to the server disclosure, ready send, and the same
// controlled model in the first delivered and committed world snapshots.
function checkAreaVisits(host, native) {
  const visits = native.alloy_live_check?.visits;
  const arrivals = host.entryPlayerArrivals;
  const ready = host.areas;
  const deliveries = native.entry_player_arrivals;
  if (!Array.isArray(visits) || ![arrivals, ready, deliveries].every(rows =>
      Array.isArray(rows) && rows.every(row => row && typeof row === 'object')))
    return {complete:false, stage:'entry', reason:'Missing or malformed area evidence'};
  const [first, rejoin] = visits;
  let previous = -1;
  for (const [stage, view] of [['entry', first], ['travel', first?.travel], ['rejoin', rejoin]]) {
    const fail = reason => ({complete:false, stage, reason});
    if (!view) {
      if (stage === 'travel' && host.alloyTriggerSends?.[0]?.sent === true &&
          !arrivals.some(row => row.connection === first.connection && row.generation > first.generation))
        return fail('No server area disclosure after the exit send');
      return fail('No Alloy visit recorded');
    }
    const {connection, generation, area_id:areaId} = view;
    const actor = view.controlled?.id;
    if (![connection, generation, areaId, actor].every(Number.isSafeInteger) || view.entryPresented !== true)
      return fail('Missing presentation or player identity');
    const matches = row => row.connection === connection && row.generation === generation;
    const index = arrivals.findIndex(matches);
    if (index <= previous || arrivals[index].areaId !== areaId || arrivals.findLastIndex(matches) !== index)
      return fail('Missing, repeated or out-of-order server area');
    previous = index;
    const peer = arrivals[index];
    const sends = ready.filter(matches);
    // A repeated ready command can skip the actual send. The peer records
    // acceptance separately. No duration is needed to verify that event.
    if (sends.length !== 1 || sends[0].id !== areaId || !Number.isSafeInteger(peer.areaReadyPeerAcceptedUsec))
      return fail('Expected one matching area ready send accepted by the local peer');
    const [received, duplicate] = deliveries.filter(matches);
    if (duplicate) return fail('Repeated client entry for one area');
    if (received?.area_id !== areaId || peer.controlledId !== actor || peer.controlledBridgeId !== actor ||
        received.controlled_chunk_id !== actor || received.controlled_canonical_id !== actor)
      return fail('Controlled player does not match the delivered world');
    const serial = peer.controlledBridgeSerial;
    if (!Number.isSafeInteger(serial) || serial < 1 || received.controlled_chunk_serial !== serial ||
        received.controlled_canonical_serial !== serial)
      return fail('Controlled player snapshot did not reach the committed world');
  }
  return {complete:true};
}

module.exports = {recordLocalDisconnect, checkAreaVisits};
