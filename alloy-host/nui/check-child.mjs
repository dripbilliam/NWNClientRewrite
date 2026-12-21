// Offline #56 test input from the same private module as native-actions-fixture.mjs.
// The child is an inline NuiCreate layout. Only the grandchild is a .jui.
import assert from 'node:assert/strict';
import { createHash } from 'node:crypto';
import { lstat, readFile, realpath, writeFile } from 'node:fs/promises';
import path from 'node:path';
import { fileURLToPath } from 'node:url';
import { NCS_OP, parseNcs } from '../../src/ncs.js';
import { parseErf, RESOURCE_TYPE } from '../../src/resource_archive.js';

const root = fileURLToPath(new URL('../../', import.meta.url));
const isolated = path.join(root, '.cache/alloy-host/nui56/isolated');
assert.ok(process.argv.length === 3 && process.argv[2], 'Expected one isolated NUI test output path.');
const output = path.resolve(process.argv[2]);
const relative = path.relative(isolated, output);
assert.ok(relative && !path.isAbsolute(relative) && !relative.includes(':') &&
    !relative.split(path.sep).includes('..'), 'Output must be inside .cache/alloy-host/nui56/isolated.');
assert.equal(path.relative(path.dirname(output), await realpath(path.dirname(output))), '',
    'The isolated output directory must not be redirected.');

const fixture = JSON.parse(await readFile(path.join(root, 'godot-client/reports/native-nui-actions-server-fixture-v1.json'), 'utf8'));
assert.equal(fixture.module, 'GodotNui6');
const mod = await readFile(path.join(root, 'runtime-logs/local-multiplayer-server/modules/GodotNui6.mod'));
assert.equal(createHash('sha256').update(mod).digest('hex'), fixture.sha256, 'Unexpected GodotNui6 module.');
const script = parseErf(mod).entries.get(`godot_nui:${RESOURCE_TYPE.NCS}`);
assert.ok(script, 'Missing godot_nui event script.');
const ops = [...parseNcs(script, 'godot_nui').instructions.values()];
const stringAt = i => ops[i]?.op === NCS_OP.CONST && ops[i].type === 5 ? ops[i].value : undefined;
const matches = Array.from(ops.keys()).filter(i => stringAt(i) === 'child');
assert.equal(matches.length, 1, 'Expected one child window identity in godot_nui.');
const [i] = matches;
assert.equal(stringAt(i - 1), 'godot_nui');
const id = stringAt(i);
const json = stringAt(i + 1);
assert.ok(json, 'Missing inline child JSON.');
// JsonParse, NuiGetEventPlayer, NuiCreate in the pinned server script.
assert.deepEqual(ops.slice(i + 2, i + 5).map(op => [op.op, op.command, op.argc]), [
    [NCS_OP.ACTION, 968, 1], [NCS_OP.ACTION, 1014, 0], [NCS_OP.ACTION, 1011, 4]
]);
const layout = JSON.parse(json);
assert.equal(layout.title, 'Native child menu');
assert.deepEqual(layout.geometry, { x: 850, y: 120, w: 420, h: 180 });
assert.equal(layout.root.type, 'col');
assert.deepEqual(layout.root.children.map(c => [c.type, c.id, c.value ?? c.label, c.height]), [
    ['label', undefined, 'Opened by the real server callback', 35],
    ['button', 'third', 'Open resource-backed grandchild', 35],
    ['button', 'target', 'Select a server target', 35]
]);

// Preserve the server's exact JSON string inside the two native input fields.
const bytes = Buffer.from(`{"id":${JSON.stringify(id)},"layout":${json}}`);
try {
    await writeFile(output, bytes, { flag: 'wx' });
} catch (error) {
    if (error.code !== 'EEXIST') throw error;
    assert.ok((await lstat(output)).isFile() && (await readFile(output)).equals(bytes),
        'Existing isolated NUI test input differs.');
}