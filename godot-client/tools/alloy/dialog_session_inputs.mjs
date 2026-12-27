// Export only the two pages returned by the local test session. A linked
// reply keeps its text while the server gives it a new ordinal on page two.
import assert from 'node:assert/strict';
import {createHash} from 'node:crypto';
import fs from 'node:fs/promises';
import path from 'node:path';
import {openLocalModule} from '../../../scripts/local-module.mjs';
import {ModuleSession} from '../../../src/module_session.js';

const [install, modulePath, output] = process.argv.slice(2);
const hash = createHash('sha256').update(await fs.readFile(modulePath)).digest('hex');
assert.equal(hash, '534bd3868fe3bf8c751e215a7ac3ae12df5aa21857490b8157ea5a3a6cd88f0e');
const resolver = await openLocalModule(install, modulePath);
const talk = new File([await fs.readFile(path.join(install, 'lang/en/data/dialog.tlk'))], 'dialog.tlk');
const session = await new ModuleSession(resolver, {
  runStartupScripts: false, runNativeAI: false, serverPvpSetting: 0, talkFiles: [talk]
}).initialize([], {character: await fs.readFile(path.join(install, 'data/lcv/cleric.bic'))});
const owner = session.byTag('native_speaker')[0];
await session.enterArea(session.registry.get(owner.areaId).resRef, owner.position);
assert.ok(await session.talk(owner, session.player));

function page() {
  const state = session.conversation.state;
  assert.equal(state.error, null);
  const speaker = session.registry.get(state.speakerId);
  return {
    owner: state.ownerId, speaker: state.speakerId, page: state.entryIndex,
    name: speaker.name,
    appearance: {portrait: speaker.authored.PortraitId, portraitRef: speaker.authored.Portrait ?? ''},
    body: state.history.at(-1).text.entries[0].text,
    ids: state.replies.map(r => r.ordinal),
    lines: state.replies.map(r => r.node.Text.entries[0].text)
  };
}

const first = page();
assert.deepEqual(first.ids, [0, 1]);
assert.ok(await session.conversation.choose(first.ids[0], session.conversation.version));
const next = page();
assert.deepEqual(next.ids, [0]);
assert.equal(first.lines[1], next.lines[0]);
assert.ok(await session.conversation.choose(next.ids[0], session.conversation.version));
assert.equal(session.conversation.state, null);
await fs.writeFile(output, JSON.stringify([first, next]));