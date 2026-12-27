// Export the local test pages or validate the choices CX made on those pages. A linked
// reply keeps its text while the server gives it a new ordinal on page two.
import assert from 'node:assert/strict';
import {createHash} from 'node:crypto';
import fs from 'node:fs/promises';
import path from 'node:path';
import {openLocalModule} from '../../../scripts/local-module.mjs';
import {ModuleSession} from '../../../src/module_session.js';

const [install, modulePath, output, ...logs] = process.argv.slice(2);
const hash = createHash('sha256').update(await fs.readFile(modulePath)).digest('hex');
assert.equal(hash, '534bd3868fe3bf8c751e215a7ac3ae12df5aa21857490b8157ea5a3a6cd88f0e');
const resolver = await openLocalModule(install, modulePath);
const talk = new File([await fs.readFile(path.join(install, 'lang/en/data/dialog.tlk'))], 'dialog.tlk');
const character = await fs.readFile(path.join(install, 'data/lcv/cleric.bic'));

async function start() {
  const acknowledgements = [];
  const session = await new ModuleSession(resolver, {
    runStartupScripts: false, runNativeAI: false, serverPvpSetting: 0, talkFiles: [talk],
    onMessage({type, text}) {
      if (type === 'pc' && /^GODOT_(PICK|END|ABORT)_ACK$/.test(text)) acknowledgements.push(text);
    }
  }).initialize([], {character});
  const owner = session.byTag('native_speaker')[0];
  await session.enterArea(session.registry.get(owner.areaId).resRef, owner.position);
  assert.ok(await session.talk(owner, session.player));
  return {session, owner, acknowledgements};
}

function page(session) {
  const state = session.conversation.state;
  assert.equal(state.error, null);
  const speaker = session.registry.get(state.speakerId);
  return {
    owner: state.ownerId, speaker: state.speakerId, page: state.entryIndex, version: session.conversation.version,
    name: speaker.name,
    appearance: {portrait: speaker.authored.PortraitId, portraitRef: speaker.authored.Portrait ?? ''},
    body: state.history.at(-1).text.entries[0].text,
    ids: state.replies.map(r => r.ordinal),
    lines: state.replies.map(r => r.node.Text.entries[0].text)
  };
}

// Consume the numeric fields that the real client queue would publish to
// CxDialogEvent. The local server's own version controls stale submissions.
async function check(rows, expected) {
  const {session, owner, acknowledgements} = await start();
  const conversation = session.conversation;
  const script = [];
  for (const [index, fields] of rows.entries()) {
    const [version, id, entry, reply, abort, local] = fields;
    const offer = page(session);
    assert.deepEqual(offer, expected[index]);
    assert.deepEqual([version, id, entry, abort, local], [offer.version, offer.owner, offer.page, 0, 0]);
    assert.ok(offer.ids.includes(reply));
    if (index === 1) {
      assert.equal(await conversation.choose(rows[0][3], rows[0][0]), false);
      assert.equal(await conversation.choose(expected[0].ids[1], version), false);
      assert.deepEqual(page(session), offer);
      assert.deepEqual(acknowledgements, script);
    }
    assert.equal(await conversation.choose(reply, version), true);
    script.push(index + 1 === rows.length ? 'GODOT_END_ACK' : 'GODOT_PICK_ACK');
    assert.deepEqual(acknowledgements, script);
  }
  assert.equal(conversation.state, null);
  assert.equal(owner.conversation, null);
  assert.equal(await conversation.choose(rows.at(-1)[3], rows.at(-1)[0]), false);
  assert.deepEqual(acknowledgements, script);
}

if (!logs.length) {
  const {session} = await start();
  const first = page(session);
  assert.deepEqual(first.ids, [0, 1]);
  assert.ok(await session.conversation.choose(first.ids[0], first.version));
  const next = page(session);
  assert.deepEqual(next.ids, [0]);
  assert.equal(first.lines[1], next.lines[0]);
  assert.ok(await session.conversation.choose(next.ids[0], next.version));
  assert.equal(session.conversation.state, null);
  await fs.writeFile(output, JSON.stringify([first, next]));
} else {
  const pages = JSON.parse(await fs.readFile(output, 'utf8'));
  assert.equal(logs.length, 2);
  for (const log of logs) {
    const lines = (await fs.readFile(log, 'utf8')).split(/\r?\n/).filter(line => line.startsWith('CX dialog output '));
    const rows = lines.map(line => {
      const match = /^CX dialog output (stock|overlay) (\d+ \d+ \d+ \d+ \d+ \d+)$/.exec(line);
      assert.ok(match, 'Bad dialog event');
      return {source: match[1], fields: match[2].split(' ').map(Number)};
    });
    assert.deepEqual(rows.map(r => r.source), ['stock', 'stock', 'overlay', 'stock', 'stock', 'overlay']);
    for (const i of [0, 3]) {
      await check([rows[i].fields, rows[i + 1].fields], pages);
      await check([rows[i + 2].fields], pages);
    }
  }
  console.log('CX dialog server visits=4 choices=12 stale=refused duplicate=refused scripts=matched');
}