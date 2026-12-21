// In-memory variants for the isolated GodotJournal2 conversation trial.
import assert from 'node:assert/strict';
import { createHash } from 'node:crypto';
import { parseConversation } from '../../../src/conversation.js';
import { typedGff, writeGff } from '../../../src/gff_writer.js';
import { parseErf } from '../../../src/resource_archive.js';

const originalHash = '534bd3868fe3bf8c751e215a7ac3ae12df5aa21857490b8157ea5a3a6cd88f0e';
const dialog = 'godot_dialog:2029';

function variant(original, edit) {
  assert.equal(createHash('sha256').update(original).digest('hex'), originalHash);
  const { entries } = parseErf(original);
  const root = parseConversation(entries.get(dialog));
  edit(root);
  const dlg = writeGff('DLG ', typedGff(root));
  assert.deepEqual(parseConversation(dlg), root);
  entries.set(dialog, dlg);

  // Keep the authored MOD header and key order. Only the packed resource
  // positions and changed DLG length need updating in the directory.
  const input = Buffer.from(original);
  const table = input.readUInt32LE(28);
  const header = input.subarray(0, input.readUInt32LE(table));
  assert.equal(header.length, table + entries.size * 8);
  let at = header.length, record = table;
  for (const bytes of entries.values()) {
    header.writeUInt32LE(at, record);
    header.writeUInt32LE(bytes.length, record + 4);
    record += 8;
    at += bytes.length;
  }
  const archive = Buffer.concat([header, ...entries.values()]);
  const saved = parseErf(archive).entries;
  assert.equal(saved.size, entries.size);
  for (const [name, bytes] of entries) assert.deepEqual(Buffer.from(saved.get(name)), Buffer.from(bytes));
  return archive;
}

export function conversationOverflow(original) {
  return variant(original, root => {
    const first = root.EntryList[0];
    const reply = root.ReplyList[first.RepliesList[0].Index];
    const lines = (label, count) => Array.from({ length: count }, (_, i) =>
      `\n${label} scroll line ${String(i + 1).padStart(2, '0')}`).join('');
    first.Text.entries[0].text += lines('Entry', 14);
    reply.Text.entries[0].text += lines('Reply', 79);
  });
}

export function conversationEnd(original) {
  return variant(original, root => {
    root.EntryList[1].RepliesList = [];
  });
}
