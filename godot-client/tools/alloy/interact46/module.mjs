// Private Interact trial only. The installed API supplies command ordinals.
// Only the server changes placeable state, independently of client disclosure.
import assert from 'node:assert/strict';
import {createHash} from 'node:crypto';
import fs from 'node:fs/promises';
import path from 'node:path';
import {fileURLToPath} from 'node:url';
import {openServerResourceContext} from '../../../../electron/server_resource_context.mjs';
import {parseGff} from '../../../../src/gff.js';
import {gffField, typedGff, writeGff} from '../../../../src/gff_writer.js';
import {parseNcs, parseScriptApi} from '../../../../src/ncs.js';
import {decodeResourceText, parseErf} from '../../../../src/resource_archive.js';
import {OracleScript, writeMod} from '../../../../scripts/native-oracle-data.mjs';

const run = /^--run=([a-z0-9-]+)$/.exec(process.argv[2] ?? '')?.[1];
const camera = process.argv[3] === '--camera';
const flight = process.argv[3] === '--flight';
assert.ok(run && process.argv.length === (camera || flight ? 4 : 3), 'Provide --run=<lowercase-or-digits-or-dashes> [--camera|--flight]');
const root = fileURLToPath(new URL('../../../../', import.meta.url));
const source = path.join(root, '.cache/alloy-host/denseperf/modules/DensePerf.mod');
const entries = new Map(parseErf(await fs.readFile(source)).entries);
assert.equal(parseGff(entries.get('module:2014')).root.Mod_OnPlrChat, 'dense_transfer');
const tags = [];
for (const area of ['a', 'b']) {
  const key = `dense_${area}:2023`;
  const git = typedGff(parseGff(entries.get(key)).root);
  const braziers = git.fields['Placeable List'].value.filter(row => row.fields.Appearance.value === 57);
  assert.equal(braziers.length, 48);
  for (const [index, {fields}] of braziers.entries()) {
    assert.equal(fields.Tag.value, `prop_${area}_${index}`);
    assert.equal(fields.Static.value, 0);
    assert.equal(fields.Useable.value, 1);
    fields.Lockable = gffField(0, 1);
    fields.Locked = gffField(0, 0);
    if (area === 'a') tags.push(fields.Tag.value);
  }
  entries.set(key, writeGff('GIT ', git));
}

const trial = process.env.NWNANALOG_ALLOY_FUNCTIONAL_CHECK === '1' && process.env.NWNANALOG_CATALOG_TEST_INSTALL;
if (trial) assert.ok(path.isAbsolute(trial), 'Expected an absolute trial installation directory');
const catalog = await openServerResourceContext({install:trial || path.resolve(root, '../FullDecomp/NwnRootInstall')});
const api = parseScriptApi(decodeResourceText(await catalog.getResource('nwscript', 2009)));
const script = new OracleScript(api);
const op = (call, ...args) => ({call, args});
const prop = tag => op('GetObjectByTag', tag, 0);
for (const [message, operation, value, marker] of [
  ['-lock46', 'Locked', 1, 'INTERACT46_LOCKED='],
  ['-unlock46', 'Locked', 0, 'INTERACT46_LOCKED='],
  ['-off46', 'UseableFlag', 0, 'INTERACT46_USEABLE='],
  ['-on46', 'UseableFlag', 1, 'INTERACT46_USEABLE='],
]) {
  script.ifThen({equalString:[op('GetPCChatMessage'), message]}, () => {
    for (const tag of tags) script.statement(op('Set' + operation, prop(tag), value));
    const observed = op('Get' + operation, prop('prop_a_35'));
    const line = {concat:[marker, op('IntToString', observed)]};
    script.statement(op('WriteTimestampedLogEntry', line));
    script.statement(op('SendMessageToPC', op('GetPCChatSpeaker'), line));
    script.byte(0x20, 0); // Return from this command only.
  });
}

if (camera) {
  const pc = op('GetPCChatSpeaker');
  for (const [message, target, clear, marker] of [
    ['-attach51', prop('prop_a_35'), 1, 'CAMERA51_ATTACH'],
    ['-self51', pc, 0, 'CAMERA51_SELF'],
  ]) {
    script.ifThen({equalString:[op('GetPCChatMessage'), message]}, () => {
      script.statement(op('AttachCamera', pc, target, clear));
      script.statement(op('WriteTimestampedLogEntry', marker));
      script.byte(0x20, 0);
    });
  }
}

if (flight) {
  const pc = op('GetPCChatSpeaker');
  const unset = {float:-1};
  const limits = max => op('SetCameraLimits', pc, unset, unset, unset, {float:max});
  // ActionAttack runs on the actual player. The authored crowd is immortal.
  const fight = new OracleScript(api);
  const target = prop('crowd_a_12');
  fight.statement(op('SetIsTemporaryEnemy', target, {self:true}, 1, {float:10}));
  fight.statement(op('ActionAttack', target, 0));
  const combat = fight.finish();
  parseNcs(combat, 'trial53fight');
  entries.set('trial53fight:2010', combat);
  for (const [message, marker, ...actions] of [
    ['-limit53', 'LIMIT', limits(12)],
    ['-watch53', 'WATCH', op('AttachCamera', pc, prop('prop_a_35'), 0)],
    ['-self53', 'SELF', op('AttachCamera', pc, pc, 0)],
    ['-fight53', 'FIGHT', op('ExecuteScript', 'trial53fight', pc)],
    ['-rest53', 'REST', op('ClearAllActions', 1, pc), limits(-1)],
  ]) {
    script.ifThen({equalString:[op('GetPCChatMessage'), message]}, () => {
      for (const action of actions) script.statement(action);
      script.statement(op('WriteTimestampedLogEntry', 'FLIGHT53_' + marker));
      script.byte(0x20, 0);
    });
  }
}

// Unmatched chat reaches the original travel script with every relative
// branch unchanged. OracleScript.finish supplies the final RETN.
const prior = entries.get('dense_transfer:2010');
parseNcs(prior, 'dense_transfer');
assert.deepEqual([...prior.slice(-2)], [0x20, 0]);
script.byte(...prior.subarray(13, -2));
const chat = script.finish();
parseNcs(chat, 'dense_transfer');
assert.deepEqual(chat.subarray(-prior.length + 13), Buffer.from(prior.subarray(13)));
entries.set('dense_transfer:2010', chat);

const bytes = writeMod([...entries].map(([key, data]) => {
  const [name, type] = key.split(':');
  return [name, Number(type), data];
}));
const output = parseErf(bytes).entries;
assert.equal(output.size, entries.size);
for (const [key, data] of entries) assert.deepEqual(Buffer.from(output.get(key)), Buffer.from(data));

let directory = root;
for (const part of ['runtime-logs', 'interact-trials', run, 'modules']) {
  directory = path.join(directory, part);
  await fs.mkdir(directory).catch(error => { if (error.code !== 'EEXIST') throw error; });
  assert.ok((await fs.lstat(directory)).isDirectory(), 'Expected a real trial directory');
}
const file = path.join(directory, 'DensePerf.mod');
await fs.writeFile(file, bytes, {flag:'wx'});
console.log(JSON.stringify({run, braziers:tags.length, sha256:createHash('sha256').update(bytes).digest('hex')}));
