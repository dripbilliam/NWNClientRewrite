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
  // Node's written count may include buffered writes. Only a successful
  // client read counts toward receipt, even if it ends mid-frame.
  const written = close?.written;
  const received = loss.input_bytes;
  const difference = (a,b) => Number.isSafeInteger(a) && Number.isSafeInteger(b) && a >= b && b >= 0 ? a - b : null;
  host.localDisconnect = {
    step: native.alloy_live_check?.step ?? null,
    // Same wall clock as nativeSocketEvents.at. Each time is an observation,
    // not an assertion about which endpoint closed the connection first.
    clientObservedAt: Number.isSafeInteger(loss.observed_at_ms) ? loss.observed_at_ms : null,
    pollError: loss.poll_error, status: loss.status,
    readError: native.protocol_read_error?.error ?? null,
    writeError: native.protocol_write_error?.error ?? null,
    socketError: error?.code ?? null, socketOperation: error?.syscall ?? null,
    availableAtRead: native.protocol_read_error?.available ?? null,
    hostEndingAtFirstEvent: events[0]?.ending ?? null,
    inputEnded: end?.kind === 'end',
    incompleteFrameBytes: loss.incomplete_frame_bytes ?? null,
    incompleteCommand: close?.incompleteCommand ?? null,
    outputAt: loss.output ? 'disconnect' : 'shutdown',
    acceptedBytes: sent ?? null, hostReadAtClose: read ?? null,
    unconfirmedBytes: difference(sent, read),
    hostWrittenAtClose: written ?? null, clientReadBytes: received ?? null,
    unconfirmedHostBytes: difference(written, received),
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

// The server can send movement before the promise for the local send settles.
// Keep only the controlled player's approach in this isolated DensePerf trial.
// A matching action byte is evidence of a reply, never proof of travel.
function beginExit(host, world, message) {
  const {connection, areaId, generation, targetId, position, sequence} = message;
  const exit = {connection, areaId, generation, targetId, position, sequence, sent:false};
  if (world) {
    const actor = world.localObjectId;
    const start = world.registry.get(actor)?.replicated?.position;
    exit.approach = {actor, start:start?.slice(0, 3) ?? null, clientPath:message.clientPath === true};
  }
  (host.alloyTriggerSends ??= []).push(exit);
  return exit;
}

function observeExit(exit, world, connection, generation, records) {
  if (exit.connection !== connection || exit.generation !== generation || exit.areaId !== world.areaId) return;
  const a = exit.approach;
  if (!a || a.retired) return;
  if (world.localObjectId !== a.actor) { a.retired = true; return; }
  for (const row of records) {
    if (row.id !== a.actor) continue;
    if (row.action === 'delete' || row.action === 'create') { a.retired = true; return; }
    if (row.action !== 'update' || row.objectType !== 5) continue;
    const state = row.state;
    if (state.position) a.lastPosition = state.position.slice(0, 3);
    if (!Array.isArray(state.path)) continue;
    a.lastPath = {sequence:state.actionFlag, animation:state.animation, count:state.path.length,
      end:state.path.at(-1)?.slice(0, 2) ?? null};
    if (state.actionFlag === exit.sequence) a.firstMatchingPath ??= a.lastPath;
  }
}

// A numeric ID may be reused after a creature leaves. Check the actual
// disclosure on the decoded server reply against the live menu selection.
function checkCreatureExamine(host, first) {
  const id = first?.actor_pick?.id, actor = first?.controlled?.id;
  const proof = first?.creatureCheck, view = proof?.examineView;
  return [id, actor, proof?.lifetime].every(n => Number.isSafeInteger(n) && n > 0) && id !== actor &&
    [proof.picked, proof.selected, proof.hud, proof.menu, proof.requested, proof.reply, view?.native?.target]
      .every(target => target === id) &&
    view.native.owner === actor && view.closed === true && view.stale === true &&
    [host.alloyCreatureExamineRequests, host.alloyCreatureExamines].every(rows =>
      Array.isArray(rows) && rows.some(row => row?.connection === first.connection &&
        row.generation === first.generation && row.areaId === first.area_id && row.actorId === actor &&
        row.target === id && row.lifetime === proof.lifetime));
}

// The isolated HUD visit issues one placeable Examine. A click, a completed
// client send and a matching server response are separate observations.
function checkPlaceableExamine(host, first) {
  const menu = first?.actionMenus?.placeable, actor = first?.controlled?.id;
  const target = first?.highlights?.picked, view = first?.examineView, interaction = first?.interaction;
  return [target, actor, menu?.actorLifetime, menu?.lifetime].every(n => Number.isSafeInteger(n) && n > 0) &&
    target !== actor && menu.kind === 'Placeable' && menu.target === target &&
    interaction?.resident === true && interaction.picked === target && interaction.examined === target &&
    view?.native?.target === target && view.native.owner === actor && view.closed === true && view.stale === true &&
    !host.rejectedExamine && [host.alloyPlaceableExamineRequests, host.alloyPlaceableExamines].every(rows => {
      const row = rows?.[0];
      return Array.isArray(rows) && rows.length === 1 && row?.connection === first.connection &&
        row.generation === first.generation && row.areaId === first.area_id && row.actorId === actor &&
        row.actorLifetime === menu.actorLifetime && row.target === target && row.lifetime === menu.lifetime;
    });
}

// Only the private HUD trial opens the same backpack menu twice after a
// page return. Match the CX hits to the requested item and the server reply.
function checkBackpackVisits(host, native) {
  const visits = native.alloy_live_check?.visits;
  const first = visits?.[0];
  const positive = n => Number.isSafeInteger(n) && n > 0;
  for (const [stage, view] of [['entry', first], ['travel', first?.travel], ['rejoin', visits?.[1]]]) {
    const fail = reason => ({complete:false, stage, reason});
    const row = view?.hudTooltips?.item;
    const cell = row?.hits?.Cell;
    if (row?.success !== true || !positive(cell?.item) || !positive(cell.admission) ||
        !positive(row.departure) || !positive(row.returned) || row.returned <= row.departure ||
        ![row.firstPage, row.secondPage].every(page => Number.isSafeInteger(page) && page >= 0) ||
        row.firstPage === row.secondPage || row.dragCancelled !== true)
      return fail('Missing fresh backpack page receipt or drag cancellation');
    if (row.menuCleared !== 2 || !Array.isArray(row.menuCells) || row.menuCells.length !== 2 ||
        !row.menuCells.every(hit => hit?.presented === true && hit.owned === true && hit.channel === 'R' &&
          hit.admission === cell.admission && positive(hit.addSerial) && hit.addSerial >= row.returned) ||
        ![row.menuHit, row.menu, row.child].every(menu => menu?.item === cell.item) || row.examined !== cell.item)
      return fail('Both CX menu openings must use the returned backpack item');
    const actor = view.controlled?.id;
    const identity = view.partyInput?.identity;
    if (!positive(actor) || !Array.isArray(identity) || identity[0] !== actor || !positive(identity[2]) ||
        row.examineActorLifetime !== identity[2] || row.examineAdmission !== cell.admission ||
        !Array.isArray(host.alloyInventoryExamines) ||
        !host.alloyInventoryExamines.some(reply => reply?.connection === view.connection &&
          reply.generation === view.generation && reply.areaId === view.area_id && reply.actorId === actor &&
          reply.actorLifetime === identity[2] && reply.item === cell.item && reply.admission === cell.admission))
      return fail('Missing matching server Examine response for the current player and item');
  }
  return {complete:true};
}

module.exports = {recordLocalDisconnect, checkAreaVisits, checkBackpackVisits, checkCreatureExamine, checkPlaceableExamine, beginExit, observeExit};
