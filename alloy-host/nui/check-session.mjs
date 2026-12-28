// Offline #56 transport diagnostic. Layouts, identifiers, initial binds and the
// replacement come from the pinned module. Tokens, packet order and grouping
// are diagnostic inputs. No script execution, server or client is involved.
import assert from 'node:assert/strict';
import { createHash } from 'node:crypto';
import { EventEmitter } from 'node:events';
import { lstat, readFile, realpath, writeFile } from 'node:fs/promises';
import path from 'node:path';
import { fileURLToPath } from 'node:url';
import { NetworkGameSession } from '../../electron/network_game_session.mjs';
import transport from '../../godot-client/tools/native-nui-inbound-numbers.cjs';
import { NativeMessageWriter } from '../../src/native_message.js';
import { NCS_OP, parseNcs } from '../../src/ncs.js';
import { writeNuiJson } from '../../src/network_nui.js';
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
const { entries } = parseErf(mod);
function script(name) {
    const bytes = entries.get(`${name}:${RESOURCE_TYPE.NCS}`);
    assert.ok(bytes, `Missing script ${name}.`);
    return [...parseNcs(bytes, name).instructions.values()];
}
const event = script('godot_nui');
const chat = script('godot_chat');
const literal = op => op?.op === NCS_OP.CONST && op.type === 5 ? op.value : undefined;
const action = (op, command, argc) => op?.op === NCS_OP.ACTION && op.command === command && op.argc === argc;
function inline(ops, name, player) {
    const index = ops.findIndex((op, i) => literal(op) === name && literal(ops[i - 1]) === 'godot_nui');
    assert.ok(index >= 0 && action(ops[index + 2], 968, 1) && action(ops[index + 3], player, 0) &&
        action(ops[index + 4], 1011, 4), `Missing inline NuiCreate for ${name}.`);
    return { id:literal(ops[index]), layout:JSON.parse(literal(ops[index + 1])) };
}
const child = inline(event, 'child', 1014);
const toolbar = inline(event, 'toolbar', 1014);
const initial = inline(chat, 'root', 838);
assert.equal(child.layout.title, 'Native child menu');
assert.equal(toolbar.layout.root.children.length, 12);
assert.equal(initial.layout.root.type, 'col');
assert.ok(initial.layout.root.children.some(e => e.type === 'list' && e.id === 'rows'));

const fromResource = event.findIndex(op => action(op, 1010, 4)); // NuiCreateFromResRef
assert.ok(fromResource >= 4 && action(event[fromResource - 1], 1014, 0));
assert.equal(literal(event[fromResource - 4]), 'godot_nui');
const grandchild = { id:literal(event[fromResource - 3]), resref:literal(event[fromResource - 2]) };
assert.equal(grandchild.id, 'grandchild');
assert.equal(grandchild.resref, fixture.jui);
const jui = entries.get(`${grandchild.resref}:${RESOURCE_TYPE.JUI}`);
assert.equal(JSON.parse(new TextDecoder().decode(jui)).title, 'Resource-backed grandchild');

// Read only the literal JsonParse + NuiSetBind / NuiSetGroupLayout calls.
// The module splits the names array into CONST strings joined by ADD (ss).
const updates = [];
for (let i = 0; i < event.length && literal(event[i]) !== 'watch'; ++i) {
    if (!action(event[i], 968, 1)) continue;
    let start = i - 1;
    let value = '';
    while (event[start]?.op === NCS_OP.ADD && event[start].type === 0x23) {
        const chunk = literal(event[start - 1]);
        assert.equal(typeof chunk, 'string');
        value = chunk + value;
        start -= 2;
    }
    assert.equal(typeof literal(event[start]), 'string');
    const bind = literal(event[i + 1]);
    assert.ok(bind && action(event[i + 2], 1015, 0) && action(event[i + 3], 1014, 0) &&
        action(event[i + 4], 1021, 4), 'Expected initial NuiSetBind.');
    updates.push({ bind, value:JSON.parse(literal(event[start]) + value) });
}
assert.equal(updates.length, 17);
const columns = Object.fromEntries(updates.map(({bind, value}) => [bind, value]));
assert.equal(columns.count, fixture.rows);
assert.equal(columns.names.length, fixture.rows);
assert.equal(columns.checks.length, fixture.rows);
const replace = event.findIndex(op => action(op, 1022, 4));
assert.ok(replace >= 5 && action(event[replace - 4], 968, 1) && action(event[replace - 2], 1015, 0) &&
    action(event[replace - 1], 1014, 0), 'Missing NuiSetGroupLayout.');
const replacement = { element:literal(event[replace - 3]), layout:JSON.parse(literal(event[replace - 5])) };
assert.ok(initial.layout.root.children.some(e => e.type === 'group' && e.id === replacement.element));

const session = new NetworkGameSession({ peer:new EventEmitter(), identity:{},
    build:{build:{number:8193, revision:37, postfix:17}}, resources:{}, language:0 });
session.deferNuiResources = true;
session.captureNuiDestroySerial = true;
const { windows } = session.world.nui;
const frames = [];
session.on('message', ({message, areaGeneration}) => {
    const frame = transport.alloyProtocolFrame(message, areaGeneration, windows);
    assert.equal(frame?.kind, 'ui-protocol');
    assert.equal(frame.generation, session.areaGeneration);
    const json = JSON.parse(JSON.stringify(frame)).message.nativeNuiJson;
    assert.equal(typeof json, 'string');
    assert.equal(json, frame.message.nativeNuiJson);
    frames.push(json);
});
const text = (w, s) => w.writeStringBytes(new TextEncoder().encode(s));
async function receive(minor, write, expected) {
    const w = new NativeMessageWriter(1);
    w.create(64, 0xffffffff, 1);
    write(w);
    w.setPrefix(Uint8Array.of(80, 55, minor));
    const index = frames.length;
    await session.receive(Uint8Array.from(w.getWriteMessage().data));
    assert.equal(frames.length, index + 1);
    assert.deepEqual(JSON.parse(frames[index]), { major:55, minor, ...expected });
}
function create(token, nativeSerial, source) {
    const format = source.resref ? 0 : 1;
    return receive(1, w => {
        w.writeInt(token);
        text(w, source.id);
        w.writeInt(format);
        if (format === 1) writeNuiJson(w, source.layout);
        else {
            const bytes = new Uint8Array(16);
            bytes.set(new TextEncoder().encode(source.resref));
            w.writeCResRef(bytes);
        }
    }, { kind:'nui-create', token, nativeSerial, format, ...source });
}
const destroy = (token, nativeSerial) => receive(2, w => w.writeInt(token),
    { kind:'nui-destroy', token, nativeSerial });

await create(11, 1, child);
await create(12, 2, grandchild);
await destroy(11, 1);
await create(11, 3, child);
await destroy(12, 2);
await destroy(11, 3);
await create(13, 4, initial);
await receive(4, w => {
    w.writeInt(updates.length);
    for (const {bind, value} of updates) {
        w.writeInt(13);
        text(w, bind);
        writeNuiJson(w, value);
    }
}, { kind:'nui-binds', updates:updates.map(update => ({token:13, nativeSerial:4, ...update})) });
await receive(5, w => {
    w.writeInt(13);
    text(w, replacement.element);
    writeNuiJson(w, replacement.layout);
}, { kind:'nui-layout', token:13, nativeSerial:4, ...replacement });
await create(14, 5, toolbar);
await destroy(14, 5);
await destroy(13, 4);
assert.equal(windows.size, 0);

// Borrow a tagged string from the same module for a supplemental bind.
const colored = chat.filter(op => literal(op)?.includes('GODOT_FLOAT_ACK'));
assert.equal(colored.length, 1);
const [{ pc, next }] = colored;
const sample = entries.get(`godot_chat:${RESOURCE_TYPE.NCS}`).subarray(pc + 4, next);
for (const [file, bytes] of [
    [output, Buffer.from(JSON.stringify(frames))],
    [path.join(path.dirname(output), 'color.bin'), sample],
]) {
    try {
        await writeFile(file, bytes, { flag:'wx' });
    } catch (error) {
        if (error.code !== 'EEXIST') throw error;
        assert.ok((await lstat(file)).isFile() && (await readFile(file)).equals(bytes),
            'Existing isolated NUI test input differs.');
    }
}
console.log(JSON.stringify({ module:fixture.module, frames:frames.length, binds:updates.length,
    rows:columns.count, file:relative }));
