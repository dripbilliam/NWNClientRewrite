import assert from 'node:assert/strict';

import { parseConversation } from '../src/conversation.js';
import { gffField as field, gffRecord, writeGff } from '../src/gff_writer.js';
import { NCS_OP, parseNcs } from '../src/ncs.js';
import { NwScriptVm } from '../src/nwscript_vm.js';
import { OracleScript } from './native-oracle-data.mjs';

const dialog = 'sh_travel';
const onUsed = 'sh_tr_open';
const invalid = 0x7f000000;
const call = (name, ...args) => ({ call: name, args });
const lastUser = call('GetLastUsedBy');
const speaker = call('GetPCSpeaker');
const B = value => field(0, value);
const D = value => field(4, value);
const S = value => field(10, value);
const R = value => field(11, value);
const T = value => field(12, value);
const L = value => field(15, value);

class TravelScript extends OracleScript {
  assigned(actor, command) {
    // The continuation captures no stack variables. Its OBJECT_SELF is the
    // action subject, while the dialog's action script remains on its owner.
    this.byte(NCS_OP.STORESTATE, 16);
    this.i32(0);
    this.i32(0);
    const jump = this.code.length;
    this.byte(NCS_OP.JMP, 0);
    this.i32(0);
    this.statement(command);
    this.byte(NCS_OP.RETN, 0);
    this.patchBranch(jump, this.code.length);
    this.expr(actor);
    const action = this.api.get('AssignCommand');
    assert.deepEqual(action.args.map(arg => arg.type), ['object', 'action']);
    this.byte(NCS_OP.ACTION, 0, action.id >>> 8, action.id & 255, 2);
  }
}

function node(text, next, script, reply) {
  return gffRecord({
    ...(reply ? {} : { Speaker: S('') }),
    Text: T(text), Script: R(script), Sound: R(''),
    Animation: D(0xffffffff), Delay: D(0xffffffff), AnimLoop: B(0),
    Comment: S(''), Quest: S(''), [reply ? 'EntriesList' : 'RepliesList']: L(next),
  }, reply ? 1 : 0);
}

function link(index, child = false) {
  return gffRecord({ Index: D(index), Active: R(''), IsChild: B(Number(child)), LinkComment: S('') });
}

function makeDialog(menu) {
  const entries = [];
  const replies = [node('Close', [], '', true)];
  const destinationScripts = new Map();
  function addReply(label, target = null, script = '', back = false) {
    const index = replies.length;
    replies.push(node(label, target === null ? [] : [link(target, back)], script, true));
    return link(index);
  }
  function addPage(choices, parent = null, heading = 'Choose a test room.', ancestors = new Set()) {
    assert(Array.isArray(choices) && choices.length > 0, 'Travel categories must have at least one destination');
    assert(!ancestors.has(choices), 'Travel categories must form a tree');
    const index = entries.length;
    entries.push(null);
    const visiting = new Set(ancestors).add(choices);
    const labels = new Set();
    const options = choices.map(item => {
      assert(item && typeof item === 'object', 'Travel choices must be objects');
      const { label, children, destination } = item;
      assert(typeof label === 'string' && label.trim() === label && label.length > 0, 'Travel labels must be nonempty');
      assert(label !== 'Back' && label !== 'Close' && !labels.has(label), 'Ambiguous travel label ' + label);
      labels.add(label);
      if (children !== undefined) {
        assert.equal(destination, undefined, 'A travel category cannot also warp');
        return addReply(label, addPage(children, index, 'Choose a destination in ' + label + '.', visiting));
      }
      assert.match(destination, /^[a-z0-9_]{1,32}$/i, 'Travel destination must be a waypoint tag');
      if (!destinationScripts.has(destination)) {
        destinationScripts.set(destination, 'sh_tr_w_' + destinationScripts.size.toString(36));
      }
      return addReply(label, null, destinationScripts.get(destination));
    });
    if (parent !== null) options.push(addReply('Back', parent, '', true));
    options.push(link(0, true));
    entries[index] = node(heading, options, '', false);
    return index;
  }

  const start = addPage(menu);
  const data = gffRecord({
    DelayEntry: D(0), DelayReply: D(0), NumWords: D(0),
    EndConversation: R(''), EndConverAbort: R(''),
    EntryList: L(entries), ReplyList: L(replies),
    StartingList: L([gffRecord({ Active: R(''), Index: D(start) })]),
  });
  const bytes = Buffer.from(writeGff('DLG ', data));
  return { bytes, destinationScripts };
}

function verifyDialog(bytes, menu, destinationScripts) {
  const parsed = parseConversation(bytes);
  const pages = new Set();
  const replies = new Set();
  const destinations = [];
  assert.equal(parsed.StartingList.length, 1);

  function checkPage(index, choices, parent, path) {
    assert(!pages.has(index), 'A forward travel choice reaches a recycled page');
    pages.add(index);
    const entry = parsed.EntryList[index];
    assert.equal(entry.Script, '');
    const labels = choices.map(choice => choice.label);
    const options = entry.RepliesList.map(({ Index }) => {
      replies.add(Index);
      return parsed.ReplyList[Index];
    });
    assert.deepEqual(options.map(option => option.Text.entries[0]?.text),
      [...labels, ...(parent === null ? [] : ['Back']), 'Close']);
    for (const [choiceIndex, choice] of choices.entries()) {
      const option = options[choiceIndex];
      if (choice.children !== undefined) {
        assert.equal(option.Script, '');
        assert.equal(option.EntriesList.length, 1);
        checkPage(option.EntriesList[0].Index, choice.children, index, [...path, choice.label]);
      } else {
        assert.equal(option.Script, destinationScripts.get(choice.destination));
        assert.deepEqual(option.EntriesList, []);
        destinations.push({ path: [...path, choice.label], destination: choice.destination, script: option.Script });
      }
    }
    if (parent !== null) {
      const back = options.at(-2);
      assert.equal(back.Script, '');
      assert.deepEqual(back.EntriesList.map(row => row.Index), [parent]);
    }
    const close = options.at(-1);
    assert.equal(close.Script, '');
    assert.deepEqual(close.EntriesList, []);
  }

  checkPage(parsed.StartingList[0].Index, menu, null, []);
  assert.equal(pages.size, parsed.EntryList.length);
  assert.equal(replies.size, parsed.ReplyList.length);
  assert.equal(parsed.EndConversation, '');
  assert.equal(parsed.EndConverAbort, '');
  return { pages: pages.size, replies: replies.size, destinations };
}

async function verifyScripts(api, opener, warps, destinationScripts) {
  const station = 11001;
  const actors = [11002, 11003];
  const waypoints = new Map([...destinationScripts].map(([tag], index) => [tag, index + 12001]));
  const byId = new Map([...waypoints].map(([tag, id]) => [id, tag]));
  let logs = [];
  let user = actors[0];
  let selected = actors[0];
  let noWaypoint = false;
  const vm = new NwScriptVm({ api, command: name => ({
    GetIsPC: ([actor]) => Number(actors.includes(actor)),
    GetLastUsedBy: () => user,
    GetPCSpeaker: () => selected,
    BeginConversation: ([resref, actor], frame) => { logs.push(['open', frame.self, resref, actor]); return 1; },
    GetWaypointByTag: ([tag]) => noWaypoint ? invalid : waypoints.get(tag) ?? invalid,
    GetIsObjectValid: ([id]) => Number(byId.has(id)),
    GetLocation: ([id]) => {
      assert(byId.has(id));
      return { tag: byId.get(id) };
    },
    AssignCommand: async ([actor, action]) => {
      assert(actors.includes(actor), 'Only the selected player can own a jump');
      const result = await vm.run(action.program, actor, { situation: action, depth: 1 });
      assert.equal(result.stack.length, 0);
    },
    ActionJumpToLocation: ([location], frame) => { logs.push(['travel', frame.self, location.tag]); },
  })[name] });

  async function expect(program, output) {
    logs = [];
    const result = await vm.run(program, station);
    assert.deepEqual(result.stack, []);
    assert.deepEqual(logs, output);
  }

  for (const actor of actors) {
    user = actor;
    await expect(opener, [['open', station, dialog, actor]]);
    for (const [destination, program] of warps) {
      selected = actor;
      await expect(program, [['travel', actor, destination]]);
    }
  }
  user = invalid;
  await expect(opener, []);
  for (const [destination, program] of warps) {
    selected = invalid;
    await expect(program, []);
    selected = actors[0];
    noWaypoint = true;
    await expect(program, []);
    noWaypoint = false;
    assert(waypoints.has(destination));
  }
  return { players: actors.length, openerCalls: actors.length + 1, warpCalls: warps.size * 4 };
}

export async function buildDensePerfTravelDialog(api, menu) {
  const { bytes, destinationScripts } = makeDialog(menu);
  const resources = new Map([[dialog + ':2029', bytes]]);
  function compile(name, author) {
    const code = new TravelScript(api);
    author(code);
    const result = code.finish();
    resources.set(name + ':2010', result);
    return parseNcs(result, name);
  }

  const opener = compile(onUsed, code => {
    code.ifThen(call('GetIsPC', lastUser), () => {
      // The interacting placeable owns this ordinary modal conversation.
      // GetPCSpeaker inside a reply then identifies the actual selecting PC.
      code.statement(call('BeginConversation', dialog, lastUser));
      code.byte(NCS_OP.MOVSP, 0);
      code.i32(-4);
    });
  });
  const warps = new Map();
  for (const [destination, script] of destinationScripts) {
    const target = call('GetWaypointByTag', destination);
    const program = compile(script, code => {
      code.ifThen(call('GetIsPC', speaker), () => {
        code.ifThen(call('GetIsObjectValid', target), () => {
          code.assigned(speaker, call('ActionJumpToLocation', call('GetLocation', target)));
        });
      });
    });
    warps.set(destination, program);
  }
  const proof = verifyDialog(bytes, menu, destinationScripts);
  proof.vm = await verifyScripts(api, opener, warps, destinationScripts);
  return { resources, dialog, onUsed, proof };
}
