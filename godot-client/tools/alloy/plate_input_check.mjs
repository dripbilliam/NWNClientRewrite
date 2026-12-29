import assert from 'node:assert/strict';
import fs from 'node:fs';
import path from 'node:path';
import {spawnSync} from 'node:child_process';
import {fileURLToPath} from 'node:url';
import test from 'node:test';
import {parseGff} from '../../../src/gff.js';
import {decodeServerGameMessage} from '../../../src/network_game_messages.js';
import {GameObjectArray} from '../../../src/game_object_array.js';
import {EntityDisclosureLifetimes} from '../../../src/network_entity_lifetimes.js';
import {NativeTextEventScope} from '../native-text-event-scope.cjs';
import {RawCombatEvents} from '../raw-combat-events.cjs';
import {RawVoiceEvents} from '../raw-voice-events.cjs';
import {receivedAttack, receivedDamage} from './combat_damage_receipt.mjs';
import {receivedSpeechFixture} from '../native-overhead-received-fixture.mjs';

const project = path.resolve(path.dirname(fileURLToPath(import.meta.url)), '../..');
const install = process.argv[2] ? path.resolve(process.argv[2]) : path.resolve(project, '../../FullDecomp/NwnRootInstall');

function quickChatFixture({scope, speaker}) {
  const sender = JSON.parse(fs.readFileSync(path.resolve(project, '../backups/animations/native-network-quickchat-response-observations.json')));
  assert.equal(sender.target, '3b7cb1252e0edb2ce22d7971f333aade027039ae30a45b4bc64732c3e6bec73a');
  const sample = sender.cases.find(({case:c, sent}) => c.format === 1 && c.objectId === 100 && c.quickChat === 4 && sent.length === 1);
  const message = decodeServerGameMessage(Buffer.from(sample.sent[0].packet, 'hex'));
  assert.equal(message.kind, 'quick-chat');
  const wizard = parseGff(fs.readFileSync(path.join(install, 'data/lcv/wizard.bic'))).root;
  const actor = {objectType:5, areaId:scope.areaId, replicationRemoved:false, appearance:{field8A0:wizard.SoundSetFile},
    replicated:{name:{firstName:{text:wizard.FirstName.entries[0].text},lastName:{text:wizard.LastName.entries[0].text}}}};
  const registry = new GameObjectArray({clientMode:true});
  assert.equal(registry.addObjectAtPos(message.objectId, actor).status, 0);
  const world = {areaId:scope.areaId, registry, entityDisclosures:new EntityDisclosureLifetimes(),
    localObjectId:speaker.id, players:new Map([[sample.sent[0].playerId, {objectId:message.objectId}]])};
  const identities = new RawCombatEvents(), events = new NativeTextEventScope(identities), voices = new RawVoiceEvents(identities);
  const receive = () => voices.frame(world, message, scope.generation, scope.connection,
    events.capture(world, message, scope.generation, scope.connection));
  const heard = receive(), hidden = receive();
  hidden.hideQuickChatLog = true;
  world.localObjectId = message.objectId;
  world.players.clear();
  const self = receive(), stale = receive();
  const disclosed = world.entityDisclosures.transportRow(actor, identities.object(actor));
  actor.replicationRemoved = true;
  assert.equal(receive(), null);
  return {speaker:disclosed, heard, hidden, self, stale};
}

test('Alloy nameplate inputs from received chat, Quick Chat and installed localized speech', async () => {
  const fixture = receivedSpeechFixture();
  fixture.quick = quickChatFixture(fixture);
  const wire = process.env.NWNANALOG_COMBAT_WIRE;
  if (wire) fixture.combat = await receivedDamage(wire, install);
  const attack = process.env.NWNANALOG_ATTACK_WIRE;
  if (attack) fixture.attack = await receivedAttack(attack, install);
  const root = path.join(project, '.cache/overhead-integration');
  fs.mkdirSync(root, {recursive:true});
  const work = fs.mkdtempSync(path.join(root, 'cx39-plate-'));
  const inputs = path.join(work, 'received.json');
  const report = path.join(work, 'result.json');
  fs.writeFileSync(inputs, JSON.stringify(fixture), {flag:'wx'});
  const client = process.argv[4] || path.join(project, '.tools/Godot_v4.7.2-stable_win64_console.exe');
  const extra = process.argv[3] ? ['--receipts='+path.join(work, 'receipts.json')] : [];
  const run = spawnSync(client, ['--headless', '--path', project, '--log-file', path.join(work, 'engine.log'),
    '--script', 'res://tools/alloy/plate_input_check.gd', '--', '--install='+install, '--fixture='+inputs, '--report='+report, ...extra],
    {encoding:'utf8', windowsHide:true, timeout:65000});
  if (run.error) throw run.error;
  const output = run.stdout + '\n' + run.stderr;
  assert.doesNotMatch(output, /SCRIPT ERROR|^ERROR:|ObjectDB instances leaked/m);
  assert.ok(fs.existsSync(report), output);
  const result = JSON.parse(fs.readFileSync(report, 'utf8'));
  assert.deepEqual(result.failures, []);
  assert.equal(run.status, 0, output);
  assert.ok(result.success && result.checks > 0);
  if (extra.length) {
    const bytes = fs.readFileSync(path.join(work, 'receipts.json'));
    assert.equal(JSON.parse(bytes).length, 77);
    fs.writeFileSync(process.argv[3], bytes);
    fs.copyFileSync(path.join(work, 'receipts.json.bands'), process.argv[3] + '.bands');
  }
  console.log(result.checks + ' checks passed. Report ' + report);
});
