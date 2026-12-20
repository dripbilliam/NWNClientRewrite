'use strict';

const positive = n => Number.isSafeInteger(n) && n > 0;
const index = n => Number.isSafeInteger(n) && n >= 0;
const text = s => typeof s === 'string' && s.trim().length > 0;
const exact = (a, b) => Array.isArray(a) && a.length === b.length && b.every((v, i) => v === a[i]);
// Ignore ends the invitation sequence on this server. A held release and
// a disabled popup therefore need their own fresh participant visits.
const cases = {
 replies: {
  operations: ['start', 'invite', 'invite', 'leave', 'invite', 'close'],
  windows: [['reject', 2], ['accept', 0], ['ignore', 1]],
  commands: ['reject', 'accept', 'ignore'],
  party: ['ready', 'reject', 'accept', 'split', 'ignore', 'departed']
 },
 withdraw: {
  operations: ['start', 'invite', 'close'], windows: [['withdraw', 0]],
  commands: [], party: ['ready', 'departed']
 },
 hidden: {
  operations: ['start', 'invite', 'close'], windows: [],
  commands: [], party: ['ready', 'departed']
 },
 escape: {
  operations: ['start', 'invite', 'close'], windows: [['ignore', 'escape']],
  commands: ['ignore'], party: ['ready', 'ignore', 'departed']
 },
 preference: {
  operations: ['start', 'invite', 'invite', 'close'], windows: [['reject', 2]],
  commands: ['reject'], party: ['ready', 'reject', 'disabled', 'departed']
 }
};
const labels = [[0, 0x104d6], [1, 0x1051a], [2, 66775], [4, 0x104d8], [5, 66777]];

function ids(n) {
 return [n.panel, ...n.buttons.map(b => b.button), ...n.labels.map(l => l.text)];
}

function fresh(values) {
 return values.every(v => positive(v) && v <= 0xffffffff) && new Set(values).size === values.length;
}

function popup(n, trial, notice, mode) {
 const checked = mode === 'preference';
 if (n?.owner !== trial.owner || n.inviter !== trial.characterId || n.notice !== notice.serial ||
     !positive(n.view) || !positive(n.scene) || !positive(n.camera) || !positive(n.panel) ||
     !Number.isSafeInteger(n.x) || !Number.isSafeInteger(n.y) ||
     !positive(n.presents) || n.presents < 2 || !index(n.recipe) || !positive(n.issued) ||
     n.checkedState !== checked || n.pending !== false || !Array.isArray(n.buttons) || n.buttons.length !== 4 ||
     !Array.isArray(n.labels) || n.labels.length !== labels.length) return false;
 return [0, 1, 2, 3].every(slot => {
  const b = n.buttons[slot], checkbox = slot === 3;
  const clips = checkbox ? (checked ? ['checkedup', 'checkedhilite'] : ['uncheckedup', 'hilite']) :
   mode === 'withdraw' && slot === 0 ? ['down'] : ['up', 'hilite'];
  return b?.slot === slot && positive(b.button) && b.parent === n.panel && b.enabled === true &&
   b.model === (checkbox ? 'ctl_btn_xch' : 'ctl_btn_pre_118') && clips.includes(b.clip) && index(b.recipe);
 }) && labels.every(([slot, ref]) => {
  const l = n.labels.find(item => item?.slot === slot);
  const parent = slot === 4 ? n.panel : n.buttons[slot === 5 ? 3 : slot].button;
  return l?.labelRef === ref && l.parent === parent && positive(l.text) && positive(l.vertices) &&
   text(l.caption) && (slot !== 4 || l.caption.includes(notice.name));
 });
}

function hidden(trial, notice) {
 const phases = ['suspended', 'received', 'removed', 'restored', 'restored', 'restored', 'restored'];
 const samples = trial.hidden;
 return Array.isArray(samples) && samples.length === phases.length && phases.every((phase, i) => {
  const s = samples[i], restored = phase === 'restored';
  if (s?.phase !== phase || s.suspended !== !restored || s.roster !== (i < 2 ? 2 : 1) ||
      s.view !== -1 || s.publications !== 0 || s.pending !== -1 ||
      (restored ? !positive(s.panelPresents) || s.panelPresents <= samples[i - 1].panelPresents :
       s.panelPresents !== 0)) return false;
  if (phase === 'received') return s.inviter === trial.characterId &&
   s.notice?.serial === notice.serial && s.notice.name === notice.name &&
   s.notice.inviter === trial.characterId && s.notice.inviterPlayerId === trial.playerId;
  return s.notice === null && (s.inviter === -1 || (i >= 2 && s.inviter === trial.characterId)) &&
   (phase !== 'removed' || s.inviter === trial.party?.[1]?.inviter);
 });
}

function windows(report, trial, expected) {
 const notices = report.playersInvites, views = trial.windows;
 if (!Array.isArray(notices) || !Array.isArray(views) || views.length !== expected.windows.length ||
     notices.length !== expected.operations.filter(op => op === 'invite').length) return false;
 for (const [i, notice] of notices.entries()) {
  if (!positive(notice?.serial) || !text(notice.name) ||
      (i && (notice.serial <= notices[i - 1].serial || notice.name !== notices[0].name))) return false;
 }
 for (const [i, [phase, pressed]] of expected.windows.entries()) {
  const w = views[i], notice = notices[i];
  if (w?.phase !== phase || w.name !== notice.name || w.stale !== true ||
      !exact(w.hits, [0, 1, 2, 3, 4, 3]) || w.pressed !== pressed ||
      !popup(w.native, trial, notice)) return false;
  if (i && (w.native.view <= views[i - 1].native.view ||
      w.native.labels.some(l => l.caption !== views[0].native.labels.find(first => first.slot === l.slot).caption)))
   return false;
 }
 if (!fresh(views.flatMap(w => ids(w.native))) || !fresh(views.map(w => w.native.scene)) ||
     !fresh(views.map(w => w.native.camera))) return false;
 if (trial.variant !== 'withdraw' && (trial.held != null || trial.releaseBlocked != null)) return false;
 if (trial.variant !== 'preference' &&
     (trial.checked != null || trial.disabledNotice != null || trial.preferenceSaved != null)) return false;
 if (trial.variant === 'replies') {
  const n = views[0].native;
  if (!exact(trial.moved, [n.view, n.x + 17, n.y - 11, 6])) return false;
 } else if (trial.moved != null) return false;
 if (trial.variant === 'hidden') return hidden(trial, notices[0]);
 if (trial.hidden != null) return false;
 if (trial.variant === 'withdraw') {
  if (trial.releaseBlocked !== true) return false;
 } else if (trial.variant === 'preference') {
  if (trial.preferenceSaved !== true || trial.disabledNotice !== notices[1].serial) return false;
 } else return true;
 const initial = views[0].native, changed = trial.variant === 'withdraw' ? trial.held : trial.checked;
 return popup(changed, trial, notices[0], trial.variant) && changed.view === initial.view &&
  changed.scene === initial.scene && changed.camera === initial.camera && changed.presents > initial.presents &&
  exact(ids(changed), ids(initial)) && changed.labels.every((l, i) => l.caption === initial.labels[i].caption);
}

function replies(report, trial, expected) {
 const start = report.playersSolo, sends = report.playersActions, commands = trial.commands;
 if (!Array.isArray(sends) || sends.length !== expected.commands.length ||
     !Array.isArray(commands) || commands.length !== expected.commands.length) return false;
 return expected.commands.every((operation, i) => {
  const a = sends[i], c = commands[i], serial = report.playersInvites[i].serial;
  return a?.kind === 'native-party' && a.sent === true && a.connection === start.connection &&
   a.areaId === start.areaId && a.generation === start.generation && a.actorId === trial.owner &&
   a.targetId === trial.characterId && a.playerId === undefined && c?.targetId === a.targetId &&
   a.operation === operation && c.operation === operation && c.notice === serial && a.notice === serial &&
   positive(a.requestId) && a.requestId === c.requestId && (!i || a.requestId > sends[i - 1].requestId);
 });
}

// A successful send is not a party change. Check both clients' actual lists
// before the peer leaves and again before the following invitation.
function membership(report, trial, expected) {
 const records = trial.party, steps = expected.party;
 if (!Array.isArray(records) || records.length !== steps.length || !steps.every((phase, i) => {
  const r = records[i];
  return r?.phase === phase && r.member === (phase === 'accept') && index(r.revision) &&
   (!i || r.revision >= records[i - 1].revision) &&
   (phase === 'disabled' ? r.inviter === trial.characterId :
    r.inviter === -1 || (phase === 'departed' && r.inviter === trial.characterId));
 })) return false;
 const both = report.playersMembership;
 if (trial.variant !== 'replies') return exact(both, []);
 return records[2].revision > records[1].revision && records[3].revision > records[2].revision &&
  Array.isArray(both) && both.length === 2 && ['joined', 'split'].every((operation, i) => {
   const r = both[i];
   return r?.operation === operation && r.joined === (i === 0) && r.peerJoined === r.joined &&
    positive(r.revision) && r.revision >= records[i + 2].revision && r.revision <= records[i + 3].revision;
  });
}

// Called after the shared solo, session and teardown checks in players_receipts.
function verifyInvitations(report, value) {
 const visit = value?.alloy_live_check, trial = visit?.invitations;
 const start = report?.playersSolo, peer = report?.playersPartner;
 const variant = report?.invitationCase;
 if (typeof variant !== 'string' || !Object.hasOwn(cases, variant) || trial?.variant !== variant) return false;
 const expected = cases[variant];
 return !!(report?.invitationFixture === true && report.playersPeer === true &&
  report.playersIdentity?.distinct === true && visit?.peer == null && visit?.final?.invitation === null &&
  positive(start?.actorId) && trial?.owner === start.actorId && trial.owner === visit.actor &&
  trial.failure === undefined && trial.legacyIdle === true && trial.sent === 0 &&
  trial.closed === true && peer?.removed === true &&
  index(peer.playerId) && peer.playerId < 0xfffffffe && peer.playerId !== start.playerId &&
  trial.playerId === peer.playerId && trial.objectId === peer.objectId && trial.characterId === peer.characterId &&
  [peer.objectId, peer.characterId].every(id => positive(id) && id !== trial.owner && id !== 0x7f000000 && id <= 0xffffffff) &&
  exact(peer.operations, expected.operations) && exact(trial.operations, expected.operations) &&
  windows(report, trial, expected) && replies(report, trial, expected) && membership(report, trial, expected));
}

module.exports = {verifyInvitations};
