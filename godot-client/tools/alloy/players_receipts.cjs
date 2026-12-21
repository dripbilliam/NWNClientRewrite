'use strict';

// Installed ingame_pvp controls and the original player-list hooks checked by
// players_check.gd. The localized captions themselves come from the session.
const buttons = [[0, ''], [2, 'ir_invite'], [3, 'ir_leave'], [4, 'ir_transleader'], [5, 'ir_chat']];
const labels = [[1, 7993], [6, -1], [7, 7994], [8, 7995], [9, 7996], [10, -1]];
const positive = n => Number.isSafeInteger(n) && n > 0;
const index = n => Number.isSafeInteger(n) && n >= 0;
const text = s => typeof s === 'string' && s.trim().length > 0;
const exact = (list, expected) => Array.isArray(list) && list.length === expected.length &&
 expected.every((v, i) => list[i] === v);

function soloPanel(panel, solo, visit) {
 return panel?.closed === true && panel.stale === true && exact(panel.hits, [1, 2, 3, 4, 5, 16, 0]) &&
  exact(panel.moved, visit === 0 ? [20, 25] : [0, 0]) && panel.native?.view === panel.view &&
  Number.isSafeInteger(panel.native?.x) && Number.isSafeInteger(panel.native?.y) &&
  (visit === 0 ? exact(panel.movedCamera, [panel.native.x + 20, panel.native.y - 25]) : panel.movedCamera == null) &&
  presented(panel, solo, false);
}

function presented(panel, solo, occupied) {
 const native = panel?.native, rows = native?.rows, rail = rows?.rail;
 if (!positive(panel?.lifetime) || !positive(panel.record) || !positive(native?.view) ||
     native.owner !== solo.owner || !positive(native.presents) || native.presents < 2 || !index(native.recipe) ||
     (native.issued !== null && !positive(native.issued))) return false;
 if (!Array.isArray(native.buttons) || native.buttons.length !== buttons.length ||
     !buttons.every(([slot, icon], i) => {
      const b = native.buttons[i], close = slot === 0, active = occupied && (slot === 2 || slot === 5);
      const clips = close ? ['up'] : !active ? ['disabled'] :
       panel.phase === 'held' && slot === 2 ? ['uncheckeddown'] : ['uncheckedup', 'hilite'];
      return b?.slot === slot && b.parent === native.panel && b.icon === icon && index(b.recipe) &&
       b.model === (close ? 'ctl_btn_x' : 'ctl_ig_btn_icon') && b.enabled === (close || active) &&
       clips.includes(b.clip);
     })) return false;
 if (!Array.isArray(native.labels) || native.labels.length !== labels.length ||
     !labels.every(([slot, ref], i) => {
      const l = native.labels[i];
      return l?.slot === slot && l.parent === native.panel && l.labelRef === ref &&
       (slot === 10 ? l.caption === '' && l.vertices === 0 : text(l.caption) && positive(l.vertices)) &&
       (slot !== 6 || l.caption === solo.caption);
     })) return false;
 return rows?.viewport === 330 && rows.step === 31 && rows.top === 0 &&
  (occupied ? positive(rows.total) && rows.total <= rows.viewport && Array.isArray(rows.items) &&
   rows.items.length === 1 : rows.total === 0 && exact(rows.items, [])) &&
  rail != null && rail.parent === native.list && index(rail.thumbPart) &&
  rail.upClip === 'down' && rail.downClip === 'down';
}

// Scene, camera and object IDs live in different CX tables. Within each
// table the second opening must acquire fresh generation-checked IDs.
function distinct(ids) {
 return ids.every(id => positive(id) && id <= 0xffffffff) && new Set(ids).size === ids.length;
}

function panelIds(n) {
 return [n.panel, n.list, ...n.buttons.map(c => c.button), ...n.labels.map(c => c.text)];
}

function rowIds({rail, items}) {
 return [rail.bar, rail.up, rail.down, ...items.flatMap(r =>
  [r.button, r.nameText, r.attitude, r.attitudeText, r.reactionText])];
}

// OnPlayerGuiEvent reports the event, account and integer for each request.
// Focusing and leaving chat can also generate unrelated GUI events.
function playerEvents(events) {
 if (!Array.isArray(events) || !events.every(s => typeof s === 'string')) return false;
 const types = [];
 for (let i = 0; i < events.length; ++i) {
  const match = /^NATIVE_PLAYERS_GUI_TYPE:(12|28)$/.exec(events[i]);
  if (!match) continue;
  if (events[i + 1] !== 'NATIVE_PLAYERS_GUI_TARGET:NativeBarterPartner' ||
      events[i + 2] !== 'NATIVE_PLAYERS_GUI_INT:0') return false;
  types.push(Number(match[1]));
 }
 return exact(types, [12, 28, 12, 12]);
}

// A click and its transport receipt aren't replicated state. Require
// both dispositions from the server, including each one-sided restore.
function attitudes(report, peer) {
 const rows = report.playersAttitudes;
 if (!Array.isArray(rows) || !rows.every(row =>
  row?.sourcePlayerId === report.playersSolo.playerId && row.playerId === peer.playerId &&
  [0, 1].includes(row.own) && [0, 1].includes(row.likes) && [1, 2, 3, 4, 5].includes(row.step))) return false;
 return [[1, 1, 0], [1, 0, 0], [2, 0, 1], [3, 0, 0], [3, 1, 1], [4, 0, 1]].every(
  ([step, own, likes]) => rows.some(row => row.step === step && row.own === own && row.likes === likes));
}

function peerActions(report, peer) {
 const partner = report.playersPartner, start = report.playersSolo, actions = report.playersActions;
 const operations = ['start', 'like', 'dislike', 'like', 'close'];
 const commands = ['select', 'tell', 'select', 'attitude', 'select', 'attitude'];
 return partner?.removed === true && exact(partner.operations, operations) && exact(peer.operations, operations) &&
  index(partner.playerId) && partner.playerId < 0xfffffffe && partner.playerId !== start.playerId &&
  peer.playerId === partner.playerId && peer.objectId === partner.objectId && peer.characterId === partner.characterId &&
  [peer.objectId, peer.characterId].every(id => positive(id) && id <= 0xffffffff &&
   id !== 0x7f000000 && id !== start.actorId) &&
  exact(peer.commands, commands) && Array.isArray(actions) && actions.length === commands.length &&
  commands.every((command, i) => {
   const a = actions[i];
   if (a?.connection !== start.connection || a.generation !== start.generation || a.areaId !== start.areaId ||
       a.actorId !== start.actorId || a.playerId !== peer.playerId ||
       a.targetId !== (command === 'tell' ? peer.objectId : peer.characterId)) return false;
   return command === 'attitude' ?
    a.kind === 'native-player-attitude' && a.operation === undefined && a.likes === (i === 5) :
    a.kind === 'native-players' && a.operation === command && a.likes === undefined;
  }) && playerEvents(report.playersEvents) && attitudes(report, peer);
}

function peerRow(row, peer, own, incoming) {
 const clips = own ? ['uncheckedup', 'hilite'] : ['checkedup', 'checkedhilite'];
 return row?.index === 0 && row.playerId === peer.playerId && row.member === false &&
  row.ownLikes === own && row.incomingLikes === incoming && row.model === 'ctl_ig_btn_pvp' &&
  row.icon === (incoming ? 'gui_ig_happyface' : 'gui_ig_madface') &&
  row.clip === 'checkedup' && clips.includes(row.attitudeClip) && index(row.recipe) && index(row.attitudeRecipe) &&
  text(row.name) && text(row.attitudeLabel) && text(row.reactionLabel) && index(row.reaction) && row.reaction < 255 &&
  positive(row.nameVertices) && positive(row.attitudeVertices) && positive(row.reactionVertices);
}

function peerVisit(report, trial) {
 const {peer, solo} = trial, windows = peer?.windows;
 const phases = [['empty'], ['joined', true, true], ['selected', true, true], ['initial', false, false], ['disliked', false, true],
  ['mutual', false, false], ['restoring', true, false], ['restored', true, true], ['held', true, true], ['departed']];
 if (peer?.owner !== trial.actor || peer.closed !== true || peer.stale !== true || peer.legacyIdle !== true ||
     peer.tell !== true || !positive(peer.tellLength) || typeof peer.focused !== 'boolean' || peer.sent !== 0 ||
     peer.draft?.sent !== 0 || peer.draft.keyboard !== false || peer.draft.editing !== false ||
     (!peer.focused && peer.draft.length !== peer.tellLength) || !exact(peer.hits, [32, 5, 33, 33, 2, 0]) ||
     !Array.isArray(windows) || windows.length !== phases.length || !peerActions(report, peer)) return false;
 const prior = solo.panels[1], first = windows[0];
 if (!(first?.lifetime > prior.lifetime && first.record > prior.record && first.native?.view > prior.view)) return false;
 const scenes = [], cameras = [], objects = [];
 for (const {native: n} of solo.panels) {
  scenes.push(n.scene, n.rows.scene);
  cameras.push(n.camera, n.rows.camera);
  objects.push(...panelIds(n), ...rowIds(n.rows));
 }
 for (const [i, [phase, own, incoming]] of phases.entries()) {
  const w = windows[i], occupied = own !== undefined;
  if (w?.phase !== phase || w.lifetime !== first.lifetime || !presented(w, solo, occupied)) return false;
  const n = w.native, r = n.rows.items[0];
  if (occupied && (!peerRow(r, peer, own, incoming) || r.parent !== n.list ||
      r.name !== windows[1].native.rows.items[0].name)) return false;
  if (n.labels.some((l, j) => l.caption !== prior.native.labels[j].caption)) return false;
  if (i === 0) {
   scenes.push(n.scene);
   cameras.push(n.camera);
   objects.push(...panelIds(n));
  } else {
   const previous = windows[i - 1], old = previous.native;
   if (n.scene !== old.scene || n.camera !== old.camera || !exact(panelIds(n), panelIds(old))) return false;
   if (n.view === old.view) {
    if (!['selected', 'held'].includes(phase) || w.record !== previous.record ||
        n.rows.scene !== old.rows.scene || n.rows.camera !== old.rows.camera ||
        !exact(rowIds(n.rows), rowIds(old.rows))) return false;
    continue;
   }
   if (n.view <= old.view || w.record <= previous.record) return false;
  }
  // Changed roster records retire the old input surface even while the
  // parent window remains open, including withdrawal under a held invite.
  scenes.push(n.rows.scene);
  cameras.push(n.rows.camera);
  objects.push(...rowIds(n.rows));
 }
 return distinct(scenes) && distinct(cameras) && distinct(objects);
}

function verifyPlayers(report, value) {
 const trial = value?.alloy_live_check, solo = trial?.solo, last = trial?.final;
 const start = report?.playersSolo, area = report?.areas?.[0];
 if (report?.endpoint !== '127.0.0.1:5135' || report.publicConnections !== 0 || report.failure || report.playersRejected ||
     report.alloyRenderer !== true || last?.retired !== 1 || last.textureReferences !== 0 || last.catalog !== null ||
     report.nativeExit !== 0 || report.forcedNativeStop || value?.failure || value?.success !== true ||
     value.clean_exit !== true || value.protocol_finish_ack !== true || value.workers_remaining !== 0 ||
     trial?.kind !== 'players' || trial.endpoint !== report.endpoint || trial.functional_only !== true ||
     trial.success !== true || trial.failure || trial.step !== 'disconnected' ||
     last?.generation !== -1 || last.players !== null || last.invitation !== null || last.textures !== 0 ||
     last.actors !== 0 || last.tiles !== 0 || last.faults !== 0) return false;
 if (!positive(area?.connection) || !positive(area.generation) || !index(area.id) ||
     start?.connection !== area.connection || start.generation !== area.generation || start.areaId !== area.id ||
     trial.generation !== start.generation || !positive(trial.actor) || trial.actor !== start.actorId ||
     solo?.owner !== trial.actor || !index(solo.playerId) || solo.playerId !== start.playerId ||
     start.size !== 1 || solo.roster !== 1 || ![0, 1, 2].includes(start.pvp) || solo.pvp !== start.pvp ||
     !text(solo.caption) || solo.legacyIdle !== true || solo.commands !== 0 ||
     !exact(report.playersCommands, [])) return false;
 const panels = solo.panels;
 if (!Array.isArray(panels) || panels.length !== 2 ||
     !soloPanel(panels[0], solo, 0) || !soloPanel(panels[1], solo, 1)) return false;
 const [a, b] = panels;
 return b.lifetime > a.lifetime && b.record > a.record && b.view > a.view &&
  a.native.labels.every((l, i) => b.native.labels[i].caption === l.caption) &&
  distinct(panels.flatMap(({native: n}) => [n.scene, n.rows.scene])) &&
  distinct(panels.flatMap(({native: n}) => [n.camera, n.rows.camera])) &&
  distinct(panels.flatMap(({native: n}) => [...panelIds(n), ...rowIds(n.rows)])) &&
  (report.barterFixture === true ? report.playersPeer === true && report.invitationFixture === false &&
   require('./barter_receipts.cjs').verify(report, trial) :
   report.invitationFixture === true ? require('./invitation_receipts.cjs').verifyInvitations(report, value) :
   report.invitationFixture === false && trial.invitations == null &&
   (report.playersPeer === true ? report.playersIdentity?.distinct === true && peerVisit(report, trial) :
    report.playersPeer === false && trial.peer == null && report.playersPartner == null &&
    exact(report.playersActions, []) && exact(report.playersEvents, [])));
}

module.exports = {verifyPlayers};
