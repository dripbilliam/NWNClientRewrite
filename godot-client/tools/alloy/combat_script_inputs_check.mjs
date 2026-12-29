import assert from 'node:assert/strict';
import fs from 'node:fs';
import path from 'node:path';
import {spawnSync} from 'node:child_process';
import {fileURLToPath} from 'node:url';
import test from 'node:test';
import {noticeReceipts,whirlwindReceipts} from './combat_text_fixture.mjs';
import {receivedScriptFloatingFixture} from '../native-script-floating-received-fixture.mjs';

const project = path.resolve(path.dirname(fileURLToPath(import.meta.url)), '../..');
const install = path.resolve(process.argv[2] ?? path.join(project, '../../FullDecomp/NwnRootInstall'));

test('Combat notices, CC11 and Whirlwind reach the correct disclosure without legacy widget members', () => {
  // The fixture authors packets from the original receiver traces. It uses
  // the production decoder, host dispatch and disclosure owner.
  const main = receivedScriptFloatingFixture({disclosure:'redisclosed'});
  assert.equal(main.packets.length, 16);
  assert.deepEqual(main.messages.map(frame => frame.message.type), main.packets.map(p => p.type));
  assert.equal(main.previousMessages.length, 1);
  assert.equal(main.target.id, main.previousTarget.id);
  assert.equal(main.target.nativeLifetime, main.previousTarget.nativeLifetime);
  assert.notEqual(main.target.clientKnownLifetime, main.previousTarget.clientKnownLifetime);
  const missing = receivedScriptFloatingFixture({targetState:'missing'});
  const detached = receivedScriptFloatingFixture({worldAreaAvailable:false});
  const root = path.join(project, '.cache/overhead-integration');
  fs.mkdirSync(root, {recursive:true});
  const work = fs.mkdtempSync(path.join(root, 'cx39-script-'));
  const inputs = path.join(work, 'inputs.json');
  const report = path.join(work, 'result.json');
  fs.writeFileSync(inputs, JSON.stringify({main, missing, detached, whirlwind:whirlwindReceipts(), notices:noticeReceipts()}), {flag:'wx'});
  const client = path.join(project, '.tools/Godot_v4.7.2-stable_win64_console.exe');
  const run = spawnSync(client, ['--headless', '--path', project, '--log-file', path.join(work, 'engine.log'),
    '--script', 'res://tools/alloy/combat_script_inputs_check.gd', '--', '--install='+install,
    '--fixture='+inputs, '--report='+report], {encoding:'utf8', windowsHide:true, timeout:65000});
  if (run.error) throw run.error;
  const output = run.stdout + '\n' + run.stderr;
  assert.doesNotMatch(output, /SCRIPT ERROR|^ERROR:|ObjectDB instances leaked/m);
  assert.ok(fs.existsSync(report), output);
  const result = JSON.parse(fs.readFileSync(report, 'utf8'));
  assert.deepEqual(result.failures, []);
  assert.equal(run.status, 0, output);
  assert.equal(result.inputs, 16);
  assert.equal(result.echoes, 12);
  assert.deepEqual(result.legacyMembers, []);
  assert.ok(result.success && result.checks > 0);
  console.log(result.checks + ' checks passed. Report ' + report);
});
