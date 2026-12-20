import assert from 'node:assert/strict';
import fs from 'node:fs';
import path from 'node:path';
import {spawnSync} from 'node:child_process';
import {fileURLToPath} from 'node:url';
import test from 'node:test';
import {receivedSpeechFixture} from '../native-overhead-received-fixture.mjs';

const project = path.resolve(path.dirname(fileURLToPath(import.meta.url)), '../..');
const install = process.argv[2] ? path.resolve(process.argv[2]) : path.resolve(project, '../../FullDecomp/NwnRootInstall');

test('Alloy nameplate inputs from received chat and installed localized speech', () => {
  const fixture = receivedSpeechFixture();
  const root = path.join(project, '.cache/overhead-integration');
  fs.mkdirSync(root, {recursive:true});
  const work = fs.mkdtempSync(path.join(root, 'cx39-plate-'));
  const inputs = path.join(work, 'received.json');
  const report = path.join(work, 'result.json');
  fs.writeFileSync(inputs, JSON.stringify(fixture), {flag:'wx'});
  const client = path.join(project, '.tools/Godot_v4.7.2-stable_win64_console.exe');
  const run = spawnSync(client, ['--headless', '--path', project, '--log-file', path.join(work, 'engine.log'),
    '--script', 'res://tools/alloy/plate_input_check.gd', '--', '--install='+install, '--fixture='+inputs, '--report='+report],
    {encoding:'utf8', windowsHide:true, timeout:65000});
  if (run.error) throw run.error;
  const output = run.stdout + '\n' + run.stderr;
  assert.doesNotMatch(output, /SCRIPT ERROR|^ERROR:|ObjectDB instances leaked/m);
  assert.ok(fs.existsSync(report), output);
  const result = JSON.parse(fs.readFileSync(report, 'utf8'));
  assert.deepEqual(result.failures, []);
  assert.equal(run.status, 0, output);
  assert.ok(result.success && result.checks > 0);
  console.log(result.checks + ' checks passed. Report ' + report);
});
