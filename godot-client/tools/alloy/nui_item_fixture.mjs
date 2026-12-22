// In-memory variant of the locally authored GodotNui6 trial. No inventory changes.
import assert from 'node:assert/strict';
import { createHash } from 'node:crypto';
import { readFile } from 'node:fs/promises';
import { fileURLToPath } from 'node:url';
import { openServerResourceContext } from '../../../electron/server_resource_context.mjs';
import { OracleScript } from '../../../scripts/native-oracle-data.mjs';
import { NCS_OP, parseNcs, parseScriptApi } from '../../../src/ncs.js';
import { decodeResourceText, parseErf } from '../../../src/resource_archive.js';

const originalHash = '71623937f71bf943c8437faaeb130280251f2327b2636f4da614a6fc70bd869b';
const call = (call, ...args) => ({ call, args });

// Keep the rest of the authored scripts intact, including the underlying chat
// handler. Only the enclosing forward conditionals cross either edited block.
function assemble(source, steps, start, end, body, expectedGuards) {
  const code = Buffer.concat([source.subarray(0, start), body, source.subarray(end)]);
  const delta = code.length - source.length;
  code.writeUInt32BE(code.length, 9);
  let guards = 0;
  for (const step of steps) {
    if (step.pc >= start || step.target == null || step.target < end) continue;
    assert.equal(step.op, NCS_OP.JZ);
    code.writeInt32BE(step.offset + delta, step.pc + 2);
    guards++;
  }
  assert.equal(guards, expectedGuards);
  parseNcs(code);
  return code;
}

function chat(source, api, swordLook, missingSword) {
  const steps = [...parseNcs(source).instructions.values()];
  const root = steps.findIndex((step, i) => step.value === 'root' && steps[i - 1]?.value === 'godot_nui');
  assert.ok(root > 0);
  const layout = steps[root + 1];
  assert.equal(api[steps[root + 2].command].name, 'JsonParse');
  const window = JSON.parse(layout.value);
  const row = window.root.children[0];
  assert.equal(row.type, 'row');
  assert.deepEqual(row.children[4], { type: 'spacer' });
  const size = swordLook ? 64 : 48;
  row.children[4] = { type: 'image', id: 'item_pic', value: { bind: 'real_icon' },
    width: size, height: size, image_aspect: 5 };
  if (swordLook) {
    row.height = size;
    row.children.push({ type: 'image', id: 'look_pic', value: swordLook,
      width: size, height: size, image_aspect: 5 });
    if (missingSword) {
      // The server toggles this binding in response to the checkbox click.
      // The jar already has a rendered target when the reply arrives.
      window.cx = { ...window.cx, background: { bind: 'echo_check' } };
      row.children.push({ type: 'image', id: 'model_pic', value: '@model:jar',
        width: size, height: size, image_aspect: 5,
        cx: { model: { target: 'model:plc_x0_jar', size: '64x64',
          drag: 1, dragrange: '-45,45', dist: 3, zoom: '1,5', zoomstep: 0.25 } } });
      row.children.push({ type: 'image', id: 'model_missing', value: '@model:absent',
        width: 32, height: 32, image_aspect: 5,
        cx: { model: { target: 'model:nwn_absent_56', size: '32x32' } } });
      // Same unavailable target, separate key. With no model size override,
      // CX's model-standin-crop.policy supplies the native image dimensions.
      row.children.push({ type: 'image', id: 'model_portrait', value: '@model:portrait',
        width: 32, height: 32, image_aspect: 5,
        cx: { model: { target: 'model:nwn_absent_56', standin: 'po_crimprpht_h', standinrect: '0,0,256,400' } } });
      row.children.push({ type: 'image', id: 'model_sword', value: '@model:sword',
        width: 24, height: 32, image_aspect: 5,
        cx: { model: { target: 'item:' + swordLook, size: '48x96' } } });
      row.children.push({ type: 'image', id: 'model_missing_sword', value: '@model:missing_sword',
        width: 24, height: 32, image_aspect: 5,
        cx: { model: { target: missingSword, size: '48x96' } } });
      const helm = 'item:@look:001100000001' + '0000'.repeat(18) + '010203040506';
      row.children.push({ type: 'image', id: 'model_helm', value: '@model:helm',
        width: 24, height: 32, image_aspect: 5,
        cx: { model: { target: helm, size: '60x60' } } });
      row.children.push({ type: 'image', id: 'model_equipped', value: '@model:equipped',
        width: 24, height: 32, image_aspect: 5,
        cx: { model: { target: { bind: 'equipped_model' }, size: '72x88' } } });
    }
  }
  const script = new OracleScript(api);
  script.expr(JSON.stringify(window));
  const code = assemble(source, steps, layout.pc, layout.next, Buffer.from(script.code), 1);
  assert.deepEqual(JSON.parse(parseNcs(code).instructions.get(layout.pc).value), window);
  return code;
}

function events(source, api, header, withModel) {
  const steps = [...parseNcs(source).instructions.values()];
  // Insert only inside the original "open" and root window checks.
  const root = steps.findIndex(step => step.value === 'root');
  assert.equal(steps[0].value, 'open');
  assert.equal(api[steps[1].command].name, 'NuiGetEventType');
  assert.equal(api[steps[root + 2].command].name, 'NuiFindWindow');
  assert.equal(api[steps[root + 3].command].name, 'NuiGetEventWindow');
  assert.equal(steps[root + 4].op, NCS_OP.EQUAL);
  const guard = steps[root + 5];
  assert.equal(guard.op, NCS_OP.JZ);
  assert.equal(guard.target, steps[3].target);

  // The server chooses the first occupied ordinary slot on the event player.
  // No valid item means no bind, so the trial cannot pass on a synthetic ID.
  const slots = [...header.matchAll(/^int\s+INVENTORY_SLOT_([A-Z_]+)\s*=\s*(\d+);/gm)];
  const last = slots.findIndex(([, name]) => name === 'BOLTS');
  assert.equal(slots[0][1], 'HEAD');
  assert.ok(last > 0);
  const script = new OracleScript(api);
  const player = call('NuiGetEventPlayer');
  function bindFirst(index) {
    const item = call('GetItemInSlot', Number(slots[index][2]), player);
    script.ifThen(call('GetIsObjectValid', item), () => {
      const token = { concat: ['@item:', call('ObjectToString', item)] };
      script.statement(call('NuiSetBind', player, call('NuiGetEventWindow'), 'real_icon', call('JsonString', token)));
      if (withModel) {
        const target = { concat: ['item:', call('ObjectToString', item)] };
        script.statement(call('NuiSetBind', player, call('NuiGetEventWindow'), 'equipped_model', call('JsonString', target)));
      }
    }, index < last ? () => bindFirst(index + 1) : null);
  }
  bindFirst(0);
  return assemble(source, steps, guard.next, guard.next, Buffer.from(script.code), 2);
}

export async function generateNuiItemFixture(bytes, withLook = false, withModel = false) {
  const original = Buffer.from(bytes);
  assert.equal(createHash('sha256').update(original).digest('hex'), originalHash);
  assert.equal(typeof withLook, 'boolean');
  assert.equal(typeof withModel, 'boolean');
  assert.ok(!withModel || withLook, 'The model fixture requires the original look and item images');
  let swordLook, missingSword;
  if (withLook) {
    const ladder = new URL('../../../references/cx/tools/live/ladder/cxnui.nss', import.meta.url);
    const source = await readFile(ladder, 'utf8');
    const match = /^const string SWORD_LOOK = "([0-9a-f]{96})";$/m.exec(source);
    assert.ok(match && source.includes('JsonString("@look:" + SWORD_LOOK)'), 'Missing CX ladder sword image');
    swordLook = '@look:' + match[1];
  }
  if (withModel) {
    const hostile = new URL('../../../references/cx/tools/live/showcase/hostile.policy', import.meta.url);
    const match = /^model\.miss\.target=(item:@look:[0-9a-f]{96})$/m.exec(await readFile(hostile, 'utf8'));
    assert.ok(match && match[1] !== 'item:' + swordLook, 'Missing CX showcase unavailable item model');
    missingSword = match[1];
  }
  const install = fileURLToPath(new URL('../../../../FullDecomp/NwnRootInstall', import.meta.url));
  const catalog = await openServerResourceContext({ install });
  const header = decodeResourceText(await catalog.getResource('nwscript', 2009));
  const api = parseScriptApi(header);
  const { entries } = parseErf(original);
  entries.set('godot_chat:2010', chat(entries.get('godot_chat:2010'), api, swordLook, missingSword));
  entries.set('godot_nui:2010', events(entries.get('godot_nui:2010'), api, header, withModel));

  // Preserve the module header, names and resource order.
  const table = original.readUInt32LE(28);
  const directory = original.subarray(0, original.readUInt32LE(table));
  assert.equal(directory.length, table + 8 * entries.size);
  let record = table, at = directory.length;
  for (const entry of entries.values()) {
    directory.writeUInt32LE(at, record);
    directory.writeUInt32LE(entry.length, record + 4);
    record += 8;
    at += entry.length;
  }
  const result = Buffer.concat([directory, ...entries.values()]);
  const saved = parseErf(result).entries;
  assert.equal(saved.size, entries.size);
  for (const [name, entry] of entries) assert.ok(Buffer.from(saved.get(name)).equals(entry), name);
  return result;
}
