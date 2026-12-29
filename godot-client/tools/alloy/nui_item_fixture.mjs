// In-memory GodotNui6 trial. Only the model variant moves the private actor’s own dagger and chest armour.
import assert from 'node:assert/strict';
import { createHash } from 'node:crypto';
import { readFile } from 'node:fs/promises';
import { join } from 'node:path';
import { fileURLToPath } from 'node:url';
import { openServerResourceContext } from '../../../electron/server_resource_context.mjs';
import { OracleScript } from '../../../scripts/native-oracle-data.mjs';
import { parse2da } from '../../../src/area.js';
import { parseGff } from '../../../src/gff.js';
import { gffField, typedGff, writeGff } from '../../../src/gff_writer.js';
import { NCS_OP, parseNcs, parseScriptApi } from '../../../src/ncs.js';
import { decodeResourceText, parseErf } from '../../../src/resource_archive.js';

const originalHash = '71623937f71bf943c8437faaeb130280251f2327b2636f4da614a6fc70bd869b';
const call = (call, ...args) => ({ call, args });

// Keep the rest of the authored scripts intact, including the underlying chat
// handler. Only the enclosing forward conditionals cross an edited block.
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

const helmLook = '@look:001100000001' + '0000'.repeat(18) + '010203040506';

function chat(source, api, swordLook, withModel, header) {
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
    if (withModel) {
      // The server toggles this binding in response to the checkbox click.
      // The jar already has a rendered target when the reply arrives.
      window.cx = { ...window.cx, background: { bind: 'echo_check' },
        held: { image: { bind: 'heldimg' }, confirm: 5000, cursor: 25 } };
      const check = row.children[3];
      assert.equal(check.id, 'check');
      assert.equal(check.type, 'check');
      assert.deepEqual(row.children.filter(child => child.type === 'image').map(child => child.id),
        ['item_pic', 'look_pic']);
      const instant = { width: 260, delay: 0, fadein: 0, fadeout: 0 };
      check.cx = { ...check.cx, pick: { bind: 'heldpick' }, card: { ...instant,
        blocks: [{ type: 'status', icon: 'is_light', px: 32, text: 'Light' }],
        images: [{ src: 'po_crimprpht_h', at: 'tr', w: 32, h: 50, crop: [0, 0, 1, 0.78125] }] } };
      const item = row.children[4], look = row.children.at(-1);
      look.cx = { card: { ...instant,
        blocks: [{ type: 'status', icon: swordLook, px: 40, text: 'Longsword' }] } };
      item.cx = { card: { ...instant, blocks: [
        { type: 'status', icon: '@item:', px: 40, text: '{item.name}' },
        { type: 'text', text: 'Stack: {item.stack}' }] } };
      row.children.push({ type: 'image', id: 'model_pic', value: '@model:jar',
        width: size, height: size, image_aspect: 5,
        cx: { model: { target: 'model:plc_x0_jar', size: '64x64',
          drag: 1, dragrange: '-45,45', dist: 3, zoom: '1,5', zoomstep: 0.25 } } });
      row.children.push({ type: 'image', id: 'model_missing', value: '@model:absent',
        width: 32, height: 32, image_aspect: 5,
        cx: { model: { target: { bind: 'doll_target' }, wear: { bind: 'doll_wear' }, size: '32x32' } } });
      // Same unavailable target, separate key. With no model size override,
      // CX's model-standin-crop.policy supplies the native image dimensions.
      row.children.push({ type: 'image', id: 'model_portrait', value: { bind: 'portrait_image', default: '@model:portrait' },
        width: 32, height: 32, image_aspect: 5,
        cx: { pick: 'is_light', model: { target: 'model:nwn_absent_56', standin: 'po_crimprpht_h', standinrect: '0,0,256,400' } } });
      row.children.push({ type: 'image', id: 'model_sword', value: '@model:sword',
        width: 24, height: 32, image_aspect: 5,
        cx: { model: { target: { bind: 'sword_target' }, size: '48x96' } } });
      row.children.push({ type: 'image', id: 'ground_pic', value: { bind: 'ground_icon' },
        width: 24, height: 32, image_aspect: 5 });
      row.children.push({ type: 'image', id: 'model_missing_sword', value: '@model:missing_sword',
        width: 24, height: 32, image_aspect: 5,
        cx: { model: { target: { bind: 'actor_target' }, wear: { bind: 'actor_wear' }, vfx: { bind: 'actor_fx' }, vfxmute: { bind: 'actor_mute' }, size: '48x96' } } });
      const helm = 'item:' + helmLook;
      row.children.push({ type: 'image', id: 'model_helm', value: '@model:helm',
        width: 24, height: 32, image_aspect: 5,
        cx: { model: { target: helm, size: '60x60' } } });
      row.children.push({ type: 'image', id: 'model_equipped', value: '@model:equipped',
        width: 24, height: 32, image_aspect: 5,
        cx: { model: { target: { bind: 'equipped_model' }, size: '72x88' } } });
      row.children.push({ type: 'image', id: 'worn_pic', value: { bind: 'worn_icon' },
        width: 24, height: 32, image_aspect: 5 });
      // Both nonmodular rows come from CX's tools/live/showcase/creatures.policy.
      // Keep the same camera, clip and composite weapon across rows. Only
      // one of these real creature models has the requested hand socket.
      row.children.push({ type: 'image', id: 'model_hound', value: '@model:hound',
        width: 24, height: 32, image_aspect: 5,
        cx: { model: { target: { bind: 'sample_target' }, size: '280x300', wear: swordLook, pitch: 8, yaw: 290, anim: { bind: 'hound_pose' },
          animspeed: { bind: 'hound_speed' }, animloop: { bind: 'hound_loop' }, vfx: { bind: 'hound_fx' }, fit: 1.3 } } });
    }
  }
  const script = new OracleScript(api);
  const json = JSON.stringify(window);
  if (withModel) {
    // CX requires a literal card icon. Supply the same equipped chest ID as
    // real_icon at window creation, leaving the hovered item as the text subject.
    assert.equal(api[steps[root + 3].command].name, 'GetPCChatSpeaker');
    const chest = Number(/^int\s+INVENTORY_SLOT_CHEST\s*=\s*(\d+);/m.exec(header)?.[1]);
    assert.ok(Number.isInteger(chest));
    const marker = '"icon":"@item:';
    const at = json.indexOf(marker);
    assert.ok(at >= 0 && at === json.lastIndexOf(marker));
    const split = at + marker.length;
    const armor = call('GetItemInSlot', chest, call('GetPCChatSpeaker'));
    script.expr({ concat: [json.slice(0, split), call('ObjectToString', armor), json.slice(split)] });
  } else script.expr(json);
  const code = assemble(source, steps, layout.pc, layout.next, Buffer.from(script.code), 1);
  const emitted = [...parseNcs(code).instructions.values()].filter(step =>
    step.pc >= layout.pc && step.pc < layout.pc + script.code.length);
  const strings = emitted.filter(step => typeof step.value === 'string').map(step => step.value);
  assert.equal(strings.length, withModel ? 2 : 1);
  assert.deepEqual(JSON.parse(strings.join('')), window);
  return code;
}

// ActionEquipItem requires a matching proficiency. Only this disposable
// creature in the in-memory model trial needs the native-parry sword.
const sword = 'nw_wswls001';
const npcHelmet = 'db_orcishhelm';
const cloakTemplate = 'x2_it_mcloak001';
const cloakBase = 80;
async function prepareSpeaker(entries, catalog, header) {
  const cloak = parseGff(await catalog.getResource(cloakTemplate, 2025)).root;
  assert.equal(Number(/^int\s+BASE_ITEM_CLOAK\s*=\s*(\d+);/m.exec(header)?.[1]), cloakBase);
  assert.equal(cloak.BaseItem, cloakBase);
  assert.equal(cloak.ModelPart1, 3);
  const cloaks = parse2da(decodeResourceText(await catalog.getResource('cloakmodel', 2017))).orderedRows;
  const great = cloaks[cloak.ModelPart1];
  assert.deepEqual([great.MODEL, great.TEXTURE, great.HIDESHOR, great.HIDESHOL, great.HIDEWING, great.HIDETAIL],
    ['2', '2', '1', '1', '1', '0']);
  const helm = parseGff(await catalog.getResource(npcHelmet, 2025)).root;
  assert.equal(helm.BaseItem, 17);
  assert.equal(helm.ModelPart1, 3);
  assert.ok((await catalog.getResource('helm_003', 2002)).byteLength > 0);
  const base = parseGff(await catalog.getResource(sword, 2025)).root.BaseItem;
  assert.equal(base, 1);
  const row = parse2da(decodeResourceText(await catalog.getResource('baseitems', 2017))).orderedRows[base];
  const martial = Number(/^int\s+FEAT_WEAPON_PROFICIENCY_MARTIAL\s*=\s*(\d+);/m.exec(header)?.[1]);
  assert.ok(Number.isInteger(martial) && Number(row.ReqFeat0) === martial);
  const area = typedGff(parseGff(entries.get('dense_a:2023')).root);
  const speakers = area.fields['Creature List'].value.filter(o => o.fields.Tag.value === 'native_speaker');
  assert.equal(speakers.length, 1);
  const npc = speakers[0].fields;
  assert.equal(npc.IsPC.value, 0);
  assert.equal(npc.FeatList.value.length, 0);
  npc.FeatList.value.push({ type: 1, fields: { Feat: gffField(2, martial) } });
  entries.set('dense_a:2023', writeGff('GIT ', area));
}

// Same zero-local AssignCommand continuation as the authored server fixture.
// The delayed action reads only the saved object, never a later NUI event.
class EquipmentScript extends OracleScript {
  // Hold the iterator's own effect on the stack, as in dpl_control.nss.
  // Never remove another spell from the private trial character.
  removeTagged(player, tag, advance) {
    const current = { currentEffect: true };
    this.expr(call('GetFirstEffect', player));
    const loop = this.code.length;
    let done;
    this.ifThen(call('GetIsEffectValid', current), () => {
      this.whenEqual(call('GetEffectTag', current), tag, 0x23, () => {
        this.statement(call('RemoveEffect', player, current));
        advance();
        done = this.code.length;
        this.byte(NCS_OP.JMP, 0); this.i32(0);
      });
      this.byte(NCS_OP.MOVSP, 0); this.i32(-4);
      this.expr(call('GetNextEffect', player));
      const repeat = this.code.length;
      this.byte(NCS_OP.JMP, 0); this.i32(loop - repeat);
    });
    this.patchBranch(done, this.code.length);
    this.byte(NCS_OP.MOVSP, 0); this.i32(-4);
  }

  expr(node) {
    if (!node?.currentEffect) return super.expr(node);
    this.byte(NCS_OP.CPTOPSP, 1); this.i32(-4); this.byte(0, 4);
  }

  bindText(player, name, value, window = call('NuiGetEventWindow')) {
    this.statement(call('NuiSetBind', player, window, name, call('JsonString', value)));
  }

  poseSpeed(player, speed) {
    this.statement(call('NuiSetBind', player, call('NuiGetEventWindow'), 'hound_speed', call('JsonFloat', { float: speed })));
  }

  poseLoop(player, loop) {
    this.statement(call('NuiSetBind', player, call('NuiGetEventWindow'), 'hound_loop', call('JsonInt', loop)));
  }

  withSpeaker(player, creatureType, body) {
    const speaker = call('GetObjectByTag', 'native_speaker', 0);
    const area = call('GetArea', player);
    this.ifThen(call('GetIsObjectValid', speaker), () => {
      this.whenEqual(call('GetObjectType', speaker), creatureType, 0x20, () => {
        this.whenEqual(call('GetIsPC', speaker), 0, 0x20, () => {
          this.ifThen(call('GetIsObjectValid', area), () => {
            this.whenEqual(call('GetArea', speaker), area, 0x22, () => {
              body(speaker);
            });
          });
        });
      });
    });
  }

  whenEqual(left, right, type, body) {
    this.expr(left);
    this.expr(right);
    this.byte(NCS_OP.EQUAL, type);
    const branch = this.code.length;
    this.byte(NCS_OP.JZ, 0);
    this.i32(0);
    body();
    this.patchBranch(branch, this.code.length);
  }

  assign(player, body) {
    this.continuation('AssignCommand', 'object', player, body);
  }

  delay(seconds, body) {
    this.continuation('DelayCommand', 'float', { float: seconds }, body);
  }

  continuation(name, type, arg, body) {
    this.byte(NCS_OP.STORESTATE, 16);
    this.i32(0);
    this.i32(0);
    const skip = this.code.length;
    this.byte(NCS_OP.JMP, 0);
    this.i32(0);
    body();
    this.byte(NCS_OP.RETN, 0);
    this.patchBranch(skip, this.code.length);
    this.expr(arg);
    const action = this.api.get(name);
    assert.deepEqual(action.args.map(arg => arg.type), [type, 'action']);
    this.byte(NCS_OP.ACTION, 0, action.id >>> 8, action.id & 255, 2);
  }
}

function handler(source, api, element, write) {
  const steps = [...parseNcs(source).instructions.values()];
  const watch = element === 'watch';
  const i = steps.findIndex(s => s.value === element);
  assert.ok(i > 0 && api[steps[i + 1].command].name === (watch ? 'NuiGetEventType' : 'NuiGetEventElement'));
  assert.equal(steps[i + 2].op, NCS_OP.EQUAL);
  const guard = steps[i + 3];
  assert.equal(guard.op, NCS_OP.JZ);
  const script = new EquipmentScript(api);
  write(script);
  return assemble(source, steps, guard.next, guard.next, Buffer.from(script.code), watch ? 1 : 2);
}

const daggerKey = 'godot_nui56_dagger';
const watchKey = 'godot_nui56_watch';
const speakerKey = 'godot_nui56_speaker';
const groundKey = 'godot_nui56_ground';
const cloakKey = 'godot_nui56_cloak';
const daggerTag = 'NW_WSWMDG009';

function withOwnedItem(script, owner, item, body) {
  script.ifThen(call('GetIsObjectValid', item), () => {
    script.whenEqual(call('GetItemPossessor', item, 1), owner, 0x22, body);
  });
}

function equipDagger(script, player, right, header, itemType) {
  const module = call('GetModule');
  const item = call('GetItemPossessedBy', player, daggerTag);
  const dagger = /^int\s+BASE_ITEM_DAGGER\s*=\s*(\d+);/m.exec(header);
  assert.ok(dagger);
  script.statement(call('DeleteLocalObject', module, daggerKey));
  script.statement(call('SetLocalInt', module, watchKey, 0));
  withOwnedItem(script, player, item, () => {
    script.whenEqual(call('GetObjectType', item), itemType, 0x20, () => {
      script.whenEqual(call('GetBaseItemType', item), Number(dagger[1]), 0x20, () => {
        script.whenEqual(call('GetIsObjectValid', call('GetItemInSlot', right, player)), 0, 0x20, () => {
          script.statement(call('SetLocalObject', module, daggerKey, item));
          script.assign(player, () => {
            script.statement(call('ActionEquipItem', call('GetLocalObject', module, daggerKey), right));
          });
        });
      });
    });
  });
}

// Each real root check watch can advance at most one stage. Keep the dagger
// bind unchanged through both server actions so CX sees the same object ID.
function wearWatch(script, player, right, chest, creatureType, itemType, longsword, shieldLook, swordLook, effects, head) {
  const module = call('GetModule');
  const item = call('GetLocalObject', module, daggerKey);
  const ground = call('GetLocalObject', module, groundKey);
  const cloak = call('GetLocalObject', module, cloakKey);
  const hand = call('GetItemInSlot', right, player);
  const equipped = body => script.whenEqual(hand, item, 0x22, body);
  function withGround(target, base, body) {
    script.ifThen(call('GetIsObjectValid', target), () => {
      script.whenEqual(call('GetObjectType', target), itemType, 0x20, () => {
        script.whenEqual(call('GetBaseItemType', target), base, 0x20, () => {
          script.whenEqual(call('GetArea', target), call('GetArea', player), 0x22, () => {
            script.whenEqual(call('GetIsObjectValid', call('GetItemPossessor', target, 1)), 0, 0x20, body);
          });
        });
      });
    });
  }
  function withMarkedCloak(body) {
    script.ifThen(call('GetIsObjectValid', call('GetArea', player)), () => {
      withGround(cloak, cloakBase, () => {
        script.whenEqual(call('GetLocalObject', cloak, cloakKey), player, 0x22, body);
      });
    });
  }
  const menuIds = ['inspect', 'away', 'escape', 'enter', 'keypad', 'withdraw'];
  function stage(previous, body) {
    script.whenEqual(call('GetLocalInt', module, watchKey), previous, 0x20, () => {
      body(() => {
        const step = previous + 1;
        script.statement(call('SetLocalInt', module, watchKey, step));
        if (step >= 12 && step < 12 + menuIds.length) openMenu(step);
        if (step === 12 + menuIds.length) closeCarrier();
      });
    });
  }
  // A headless policy is session-scoped. Release its keys a separate watch
  // before destroying the carrier, so CX applies the release while it is live.
  const dragWindow = call('NuiFindWindow', player, 'drag56');
  const ownerKey = 'godot_nui56_drag_owner';
  const tokenKey = 'godot_nui56_drag_token';
  const rootKey = 'godot_nui56_drag_root';
  const advertised = name => ({ ge: [call('GetPlayerDeviceProperty', player, name), 1] });
  function dragPolicy(active) {
    // CX's hit carries at most 96 bytes. The server's full appearance
    // belongs in its declared pick. The item ID fits in the hit as drawn.
    const policy = { 'drag.item_pic': active ? 1 : '', 'held.pick.look_pic': active ? swordLook : '',
      'drag.look_pic': active ? 1 : '' };
    script.statement(call('NuiSetBind', player, dragWindow, 'drag_policy', call('JsonParse', JSON.stringify(policy))));
  }
  function openDragPolicy() {
    script.whenEqual(dragWindow, 0, 0x20, () => {
      script.ifThen(advertised('cx_cap_drag'), () => {
        script.ifThen(advertised('cx_cap_policy'), () => {
          const layout = JSON.stringify({ cx_policy: { bind: 'drag_policy' } });
          const token = call('NuiCreate', player, call('JsonParse', layout), 'drag56', '');
          script.statement(call('SetLocalInt', module, tokenKey, token));
          script.ifThen({ ge: [call('GetLocalInt', module, tokenKey), 1] }, () => {
            script.statement(call('SetLocalObject', module, ownerKey, player));
            script.statement(call('SetLocalInt', module, rootKey, call('NuiGetEventWindow')));
            dragPolicy(true);
          });
        });
      });
    });
  }
  function withCarrier(pc, body) {
    const token = call('GetLocalInt', module, tokenKey);
    script.whenEqual(pc, call('GetLocalObject', module, ownerKey), 0x22, () => {
      script.ifThen({ ge: [token, 1] }, () => {
        script.whenEqual(call('NuiFindWindow', pc, 'root'), call('GetLocalInt', module, rootKey), 0x20, () => {
          script.whenEqual(call('NuiFindWindow', pc, 'drag56'), token, 0x20, () => body(token));
        });
      });
    });
  }
  // Reuse the existing headless carrier. The server supplies whole PolicySet
  // strings so the rows precede the open and each change is a distinct bind.
  function openMenu(step) {
    const id = menuIds[step - 12];
    const lines = [`menu.row.1=${id};Inspect;is_light;1`, 'menu.row.2=disabled;Unavailable;;0;1', 'menu.open=pointer'];
    withCarrier(player, token => {
      script.ifThen(advertised('cx_cap_menu'), () => {
        script.bindText(player, 'drag_policy', lines.join('\n'), token);
        if (id !== 'withdraw') return;
        // Change the action under a held press, then withdraw the menu.
        // Never consult a later NUI event from either delayed command.
        for (const [seconds, update] of [[2, 'menu.row.1=changed;Changed;is_light;1'], [4, 'menu.*=']]) {
          script.assign(player, () => script.delay(seconds, () => {
            const pc = { self: true };
            script.whenEqual(call('GetLocalInt', module, watchKey), step, 0x20, () => {
              withCarrier(pc, live => script.bindText(pc, 'drag_policy', update, live));
            });
          }));
        }
      });
    });
  }
  function closeCarrier() {
    withCarrier(player, token => {
      script.statement(call('NuiDestroy', player, token));
      script.statement(call('DeleteLocalInt', module, tokenKey));
      script.statement(call('DeleteLocalInt', module, rootKey));
      script.statement(call('DeleteLocalObject', module, ownerKey));
    });
  }
  function materials(stage) {
    script.withSpeaker(player, creatureType, speaker => {
      script.whenEqual(speaker, call('GetLocalObject', module, speakerKey), 0x22, () => {
        const helm = call('GetItemInSlot', head, speaker);
        withOwnedItem(script, speaker, helm, () => {
          script.whenEqual(call('GetBaseItemType', helm), 17, 0x20, () => {
            if (stage === 2) {
              script.statement(call('ResetMaterialShaderUniforms', speaker, 'pmh0_chest001', 'Specularity'));
              script.statement(call('ResetMaterialShaderUniforms', speaker, 'pmh0_chest001', 'Roughness'));
              script.statement(call('ResetMaterialShaderUniforms', helm, 'helm_003', 'Metallicness'));
            } else {
              const vector = [{float:stage ? 0.75 : 0.25}, {float:0.5}, {float:0.125}, {float:1}];
              script.statement(call('SetMaterialShaderUniformInt', speaker, 'pmh0_chest001', 'Specularity', stage + 1));
              script.statement(call('SetMaterialShaderUniformVec4', speaker, 'pmh0_chest001', 'Roughness', ...vector));
              script.statement(call('SetMaterialShaderUniformVec4', helm, 'helm_003', 'Metallicness', ...vector));
            }
            script.bindText(player, 'material_write', ['set','changed','reset'][stage]);
          });
        });
      });
    });
  }
  const tag = row => 'godot_nui56_fx_' + row;
  function apply(row, scale = 1, height = 0, yaw = 0) {
    const rotation = call('Vector', {float:yaw}, {float:0}, {float:0});
    const offset = call('Vector', {float:0}, {float:0}, {float:height});
    const effect = call('EffectVisualEffect', row, 0, {float:scale}, offset, rotation);
    script.statement(call('ApplyEffectToObject', 1, call('TagEffect', effect, tag(row)), player, {float:120}));
  }
  // The client checks actual receipt of the same NPC and weapon before
  // step three. Record the separate server AI perception result as well.
  function withSword(body) {
    script.withSpeaker(player, creatureType, speaker => {
      script.whenEqual(speaker, call('GetLocalObject', module, speakerKey), 0x22, () => {
        script.statement(call('NuiSetBind', player, call('NuiGetEventWindow'), 'speaker_seen',
          call('JsonInt', call('GetObjectSeen', speaker, player))));
        const weapon = call('GetItemInSlot', right, speaker);
        withOwnedItem(script, speaker, weapon, () => {
          script.whenEqual(call('GetObjectType', weapon), itemType, 0x20, () => {
            script.whenEqual(call('GetBaseItemType', weapon), longsword, 0x20, () => body(weapon));
          });
        });
      });
    });
  }
  withOwnedItem(script, player, item, () => {
    const check = call('NuiGetBind', player, call('NuiGetEventWindow'), 'check');
    script.ifThen(call('JsonGetInt', check), () => {
      stage(0, advance => script.withSpeaker(player, creatureType, speaker => {
        // Confirm the first press. No subsequent checkbox press should
        // start a second pending hold over the server's active image.
        script.bindText(player, 'heldimg', 'is_light');
        script.bindText(player, 'heldpick', '');
        script.statement(call('SetLocalObject', module, speakerKey, speaker));
        script.bindText(player, 'actor_target', 'player');
        script.bindText(player, 'actor_wear', shieldLook);
        script.bindText(player, 'doll_target', call('ObjectToString', speaker));
        script.bindText(player, 'doll_wear', helmLook);
        script.statement(call('SetLocalObject', module, groundKey,
          call('CreateObject', itemType, sword, call('GetLocation', player), 0, groundKey)));
        withGround(ground, longsword, () => {
          script.statement(call('SetLocalInt', ground, groundKey, 1));
          const id = call('ObjectToString', ground);
          script.bindText(player, 'sword_target', { concat: ['item:', id] });
          script.bindText(player, 'ground_icon', { concat: ['@item:', id] });
          advance();
        });
      }));
      stage(2, advance => equipped(() => withSword(weapon => {
        const armor = call('GetLocalObject', module, chestKey);
        withOwnedItem(script, player, armor, () => {
          script.whenEqual(call('GetItemInSlot', chest, player), armor, 0x22, () => {
            script.bindText(player, 'heldimg', { concat: ['@item:', call('ObjectToString', armor)] });
          });
        });
        script.bindText(player, 'actor_wear', call('ObjectToString', weapon));
        script.bindText(player, 'worn_icon', { concat: ['@item:', call('ObjectToString', weapon)] });
        script.bindText(player, 'sword_target', 'item:' + swordLook);
        script.assign(player, () => script.statement(call('ActionUnequipItem', item)));
        advance();
      })));
      stage(4, advance => equipped(() => {
        script.bindText(player, 'heldimg', '@model:jar');
        script.bindText(player, 'sample_target', 'app:179');
        script.bindText(player, 'doll_wear', '');
        script.bindText(player, 'actor_wear', shieldLook);
        advance();
      }));
      stage(6, advance => equipped(() => {
        script.poseLoop(player, 0);
        script.bindText(player, 'heldimg', '');
        script.bindText(player, 'doll_wear', '');
        advance();
      }));
      stage(14, advance => equipped(() => {
        script.bindText(player, 'actor_fx', 'all');
        advance();
      }));
      stage(16, advance => equipped(() => {
        apply(408);
        advance();
      }));
      stage(18, advance => equipped(() => script.removeTagged(player, tag(408), advance)));
      stage(20, advance => equipped(() => script.removeTagged(player, tag(153), advance)));
      stage(22, advance => equipped(() => script.removeTagged(player, tag(247), advance)));
      stage(12, advance => equipped(() => {
        materials(2);
        script.bindText(player, 'hound_fx', '548');
        script.statement(call('NuiSetBind', player, call('NuiGetEventWindow'), 'actor_mute', call('JsonInt', 0)));
        script.bindText(player, 'actor_fx', '147,295,465,175,513,65000');
        advance();
      }));
      stage(10, advance => equipped(() => {
        materials(0);
        script.bindText(player, 'hound_fx', '549,352');
        withCarrier(player, () => dragPolicy(false));
        script.bindText(player, 'actor_fx', effects + ',351,175,243,153,512');
        advance();
      }));
      stage(8, advance => equipped(() => withMarkedCloak(() => {
        // No bind change. The preview must lose the actual withdrawn source.
        script.statement(call('DestroyObject', cloak, { float: 0 }));
        advance();
      })));
    }, () => {
      stage(1, advance => equipped(() => withGround(ground, longsword, () => {
        // Leave both ground bindings intact through withdrawal. Only destroy
        // this fixture's marked object, never a picked-up or recycled item.
        script.whenEqual(call('GetLocalInt', ground, groundKey), 1, 0x20, () => {
          script.statement(call('DestroyObject', ground, { float: 0 }));
          script.statement(call('DeleteLocalObject', module, groundKey));
          script.bindText(player, 'heldimg', '');
          // CX's malformed-token case. The previous shield must retire.
          script.bindText(player, 'actor_wear', 'zz');
          script.bindText(player, 'sample_target', 'app:127');
          script.bindText(player, 'doll_wear', call('ObjectToString', item));
          advance();
        });
      })));
      stage(3, advance => script.whenEqual(call('GetIsObjectValid', hand), 0, 0x20, () => {
        script.bindText(player, 'heldimg', swordLook);
        script.assign(player, () => script.statement(call('ActionEquipItem', item, right)));
        advance();
      }));
      stage(5, advance => equipped(() => {
        // Borrow the actual chest piece for the NPC preview only. Neither
        // inventory may change until the later scripted equipment test.
        const armor = call('GetLocalObject', module, chestKey);
        withOwnedItem(script, player, armor, () => {
          script.whenEqual(call('GetItemInSlot', chest, player), armor, 0x22, () => {
            // Leave the held jar alone. Only the portrait releases a model slot.
            script.poseSpeed(player, 1.5);
            script.bindText(player, 'portrait_image', 'is_light');
            script.bindText(player, 'doll_wear', call('ObjectToString', armor));
            advance();
          });
        });
      }));
      stage(7, advance => equipped(() => {
        script.whenEqual(call('GetIsObjectValid', cloak), 0, 0x20, () => {
          script.statement(call('SetLocalObject', module, cloakKey,
            call('CreateObject', itemType, cloakTemplate, call('GetLocation', player), 0, cloakKey)));
          withGround(cloak, cloakBase, () => {
            script.statement(call('SetLocalObject', cloak, cloakKey, player));
            withMarkedCloak(() => {
              script.poseSpeed(player, 1);
              script.poseLoop(player, 1);
              script.bindText(player, 'portrait_image', '@model:portrait');
              script.bindText(player, 'doll_wear', call('ObjectToString', cloak));
              // Withdraw the actual item next, leaving the same hold in force.
              script.bindText(player, 'heldimg', { concat: ['@item:', call('ObjectToString', cloak)] });
              advance();
            });
          });
        });
      }));
      stage(15, advance => equipped(() => {
        // Use the original CX vfxxform showcase's scaled and raised case.
        apply(147, 2.2, 1.5, 90);
        advance();
      }));
      stage(17, advance => equipped(() => script.removeTagged(player, tag(147), advance)));
      stage(19, advance => equipped(() => {
        // Same priority as the player's white light. Both source effects remain live.
        apply(153);
        advance();
      }));
      stage(21, advance => equipped(() => {
        // The player can own this gated light even though the installed
        // model has no darkness clip. The world keeps white attached.
        apply(247);
        advance();
      }));
      stage(23, advance => equipped(() => {
        // Keep a server-confirmed hold through the subsequent Options visit.
        script.bindText(player, 'heldimg', 'is_light');
        script.bindText(player, 'actor_fx', '');
        advance();
      }));
      stage(13, advance => equipped(() => {
        script.bindText(player, 'hound_fx', '');
        script.bindText(player, 'actor_fx', '');
        advance();
      }));
      stage(11, advance => equipped(() => {
        materials(1);
        script.bindText(player, 'hound_fx', '');
        script.bindText(player, 'actor_fx', '');
        advance();
      }));
      stage(9, advance => equipped(() => {
        script.whenEqual(call('GetIsObjectValid', cloak), 0, 0x20, () => {
          script.statement(call('DeleteLocalObject', module, cloakKey));
          script.bindText(player, 'heldimg', '');
          script.bindText(player, 'doll_wear', '');
          openDragPolicy();
          advance();
        });
      }));
    });
  });
}

const chestKey = 'godot_nui56_chest';
function equipmentClick(script, player, chest, element, shieldLook) {
  const module = call('GetModule');
  const saved = call('GetLocalObject', module, chestKey);
  const worn = call('GetItemInSlot', chest, player);
  script.whenEqual(call('NuiGetEventWindow'), call('NuiFindWindow', player, 'root'), 0x20, () => {
    script.bindText(player, 'actor_wear', element === 'row' ? helmLook : '');
    script.bindText(player, 'hound_pose', element === 'row' ? '1' : 'ctaunt');
    // Each bind can reach a separate CX frame. Wear requires a creature
    // even during the transition back to the absent model.
    if (element === 'row') {
      script.bindText(player, 'doll_target', 'app:6');
      script.bindText(player, 'doll_wear', shieldLook);
    } else {
      script.bindText(player, 'doll_wear', '');
      script.bindText(player, 'doll_target', 'model:nwn_absent_56');
    }
    script.ifThen(call('GetIsObjectValid', saved), () => {
      script.whenEqual(call('GetItemPossessor', saved, 1), player, 0x22, () => {
        if (element === 'row') {
          script.whenEqual(worn, saved, 0x22, () => {
            script.assign(player, () => script.statement(call('ActionUnequipItem', saved)));
          });
        } else {
          assert.equal(element, 'next');
          // Never displace another item if the player changed equipment.
          script.whenEqual(call('GetIsObjectValid', worn), 0, 0x20, () => {
            script.bindText(player, 'actor_target', call('ObjectToString', player));
            script.assign(player, () => {
              script.statement(call('ActionEquipItem', saved, chest));
              script.statement(call('DeleteLocalObject', module, chestKey));
            });
          });
        }
      });
    });
  });
}

function events(source, api, header, missingSword, shieldLook, swordLook, effects) {
  const steps = [...parseNcs(source).instructions.values()];
  // Only the original root open event publishes the initial bindings.
  const root = steps.findIndex(step => step.value === 'root');
  assert.equal(steps[0].value, 'open');
  assert.equal(api[steps[1].command].name, 'NuiGetEventType');
  assert.equal(api[steps[root + 2].command].name, 'NuiFindWindow');
  assert.equal(api[steps[root + 3].command].name, 'NuiGetEventWindow');
  assert.equal(steps[root + 4].op, NCS_OP.EQUAL);
  const guard = steps[root + 5];
  assert.equal(guard.op, NCS_OP.JZ);
  assert.equal(guard.target, steps[3].target);

  // The model trial requires the actual chest slot. Other variants keep the first occupied ordinary slot.
  // No valid item means no bind, so the trial cannot pass on a synthetic ID.
  const slots = [...header.matchAll(/^int\s+INVENTORY_SLOT_([A-Z_]+)\s*=\s*(\d+);/gm)];
  const last = slots.findIndex(([, name]) => name === 'BOLTS');
  assert.equal(slots[0][1], 'HEAD');
  assert.ok(last > 0);
  const script = new EquipmentScript(api);
  const player = call('NuiGetEventPlayer');
  function bindIcon(item) {
    const token = { concat: ['@item:', call('ObjectToString', item)] };
    script.statement(call('NuiSetBind', player, call('NuiGetEventWindow'), 'real_icon', call('JsonString', token)));
  }
  function bindFirst(index) {
    const item = call('GetItemInSlot', Number(slots[index][2]), player);
    script.ifThen(call('GetIsObjectValid', item), () => bindIcon(item), index < last ? () => bindFirst(index + 1) : null);
  }
  if (!missingSword) {
    bindFirst(0);
    return assemble(source, steps, guard.next, guard.next, Buffer.from(script.code), 2);
  }
  script.bindText(player, 'sample_target', 'app:179');
  script.bindText(player, 'heldimg', '');
  script.bindText(player, 'heldpick', 'is_light');
  script.bindText(player, 'portrait_image', '@model:portrait');
  script.bindText(player, 'hound_pose', 'ctaunt');
  script.poseSpeed(player, 1);
  script.poseLoop(player, 1);
  script.bindText(player, 'doll_target', 'model:nwn_absent_56');
  script.bindText(player, 'doll_wear', '');
  script.bindText(player, 'actor_target', missingSword);
  script.statement(call('NuiSetBind', player, call('NuiGetEventWindow'), 'actor_mute', call('JsonInt', 1)));
  script.bindText(player, 'actor_fx', '');
  script.bindText(player, 'actor_wear', '');
  script.bindText(player, 'sword_target', 'item:' + swordLook);
  const index = slots.findIndex(([, name]) => name === 'CHEST');
  const armor = /^int\s+BASE_ITEM_ARMOR\s*=\s*(\d+);/m.exec(header);
  assert.ok(index >= 0 && armor);
  const chest = Number(slots[index][2]), item = call('GetItemInSlot', chest, player);
  script.ifThen(call('GetIsObjectValid', item), () => {
    script.whenEqual(call('GetBaseItemType', item), Number(armor[1]), 0x20, () => {
      script.whenEqual(call('GetItemPossessor', item, 1), player, 0x22, () => {
        script.statement(call('SetLocalObject', call('GetModule'), chestKey, item));
        bindIcon(item);
        const target = { concat: ['item:', call('ObjectToString', item)] };
        script.statement(call('NuiSetBind', player, call('NuiGetEventWindow'), 'equipped_model', call('JsonString', target)));
      });
    });
  });
  const creature = /^int\s+OBJECT_TYPE_CREATURE\s*=\s*(\d+);/m.exec(header);
  const right = Number(slots.find(([, name]) => name === 'RIGHTHAND')?.[2]);
  const itemType = Number(/^int\s+OBJECT_TYPE_ITEM\s*=\s*(\d+);/m.exec(header)?.[1]);
  const longsword = Number(/^int\s+BASE_ITEM_LONGSWORD\s*=\s*(\d+);/m.exec(header)?.[1]);
  assert.ok(creature && [right, itemType, longsword].every(Number.isInteger));
  equipDagger(script, player, right, header, itemType);
  script.withSpeaker(player, Number(creature[1]), speaker => {
    script.assign(speaker, () => {
      // Check each actual slot. Never displace an equipped item.
      const self = { self: true };
      const head = Number(slots[0][2]);
      script.whenEqual(call('GetIsObjectValid', call('GetItemInSlot', head, self)), 0, 0x20, () => {
        script.statement(call('ActionEquipItem', call('CreateItemOnObject', npcHelmet, self, 1, ''), head));
      });
      script.whenEqual(call('GetIsObjectValid', call('GetItemInSlot', right, self)), 0, 0x20, () => {
        script.statement(call('ActionEquipItem', call('CreateItemOnObject', sword, self, 1, ''), right));
      });
    });
  });
  const opened = assemble(source, steps, guard.next, guard.next, Buffer.from(script.code), 2);
  const eventWindow = call('NuiGetEventWindow');
  const rootWindow = call('NuiFindWindow', player, 'root');
  const watched = handler(opened, api, 'watch', event => {
    event.whenEqual(eventWindow, rootWindow, 0x20, () => {
      event.ifThen({ equalString: [call('NuiGetEventElement'), 'check'] }, () => {
        wearWatch(event, player, right, chest, Number(creature[1]), itemType, longsword, shieldLook, swordLook, effects, Number(slots[0][2]));
      });
    });
  });
  const row = handler(watched, api, 'row', event => equipmentClick(event, player, chest, 'row', shieldLook));
  const next = handler(row, api, 'next', event => equipmentClick(event, player, chest, 'next', shieldLook));
  return handler(next, api, 'third', event => {
    event.whenEqual(eventWindow, call('NuiFindWindow', player, 'child'), 0x20, () => {
      event.ifThen({ ge: [rootWindow, 1] }, () => {
        // The bare equipped item ID must never resolve as a creature.
        event.ifThen(call('GetIsObjectValid', item), () => {
          event.whenEqual(call('GetItemPossessor', item, 1), player, 0x22, () => {
            event.bindText(player, 'actor_target', call('ObjectToString', item), rootWindow);
          });
        });
      });
    });
  });
}

export async function generateNuiItemFixture(bytes, withLook = false, withModel = false) {
  const original = Buffer.from(bytes);
  assert.equal(createHash('sha256').update(original).digest('hex'), originalHash);
  assert.equal(typeof withLook, 'boolean');
  assert.equal(typeof withModel, 'boolean');
  assert.ok(!withModel || withLook, 'The model fixture requires the original look and item images');
  const cx = process.env.NWNANALOG_CX_TEST_ROOT || fileURLToPath(new URL('../../../references/cx/', import.meta.url));
  let swordLook, missingSword, shieldLook, effects;
  if (withLook) {
    const ladder = join(cx, 'tools/live/ladder/cxnui.nss');
    const source = await readFile(ladder, 'utf8');
    const match = /^const string SWORD_LOOK = "([0-9a-f]{96})";$/m.exec(source);
    assert.ok(match && source.includes('JsonString("@look:" + SWORD_LOOK)'), 'Missing CX ladder sword image');
    swordLook = '@look:' + match[1];
  }
  if (withModel) {
    const hostile = join(cx, 'tools/live/showcase/hostile.policy');
    const match = /^model\.miss\.target=(item:@look:[0-9a-f]{96})$/m.exec(await readFile(hostile, 'utf8'));
    assert.ok(match && match[1] !== 'item:' + swordLook, 'Missing CX showcase unavailable item model');
    missingSword = match[1];
    const wear = join(cx, 'tools/live/ladder/model-wear.policy');
    const shield = /^model\.me\.wear=(@look:[0-9a-f]{96})$/m.exec(await readFile(wear, 'utf8'));
    assert.ok(shield, 'Missing CX ladder shield preview');
    shieldLook = shield[1];
    const policy = join(cx, 'tools/live/ladder/model-vfx.policy');
    const rows = /^model\.me\.vfx=([\d,:]+)$/m.exec(await readFile(policy, 'utf8'));
    assert.ok(rows, 'Missing CX ladder effect list');
    effects = rows[1];
    const mirror = join(cx, 'tools/live/ladder/model-vfx-all.policy');
    assert.match(await readFile(mirror, 'utf8'), /^model\.me\.vfx=all$/m);
    assert.equal(effects, '147,408');
  }
  const install = process.env.NWNANALOG_CATALOG_TEST_INSTALL || fileURLToPath(new URL('../../../../FullDecomp/NwnRootInstall', import.meta.url));
  const catalog = await openServerResourceContext({ install });
  const header = decodeResourceText(await catalog.getResource('nwscript', 2009));
  const api = parseScriptApi(header);
  const { entries } = parseErf(original);
  if (withModel) await prepareSpeaker(entries, catalog, header);
  entries.set('godot_chat:2010', chat(entries.get('godot_chat:2010'), api, swordLook, withModel, header));
  entries.set('godot_nui:2010', events(entries.get('godot_nui:2010'), api, header, missingSword, shieldLook, swordLook, effects));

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
