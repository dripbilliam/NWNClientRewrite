// Offline, in-process receipt exercise. Nothing is transmitted. The installed
// module and wizard own exploration, including SetTileExplored and the
// auto-explore on entry. This test explicitly selects each PlayerInfo encoding.
import assert from 'node:assert/strict';
import fs from 'node:fs/promises';
import path from 'node:path';
import {fileURLToPath} from 'node:url';
import {openLocalModule} from '../../../scripts/local-module.mjs';
import {ModuleSession} from '../../../src/module_session.js';
import {NativeServerMessage, nativeMessageProviders} from '../../../src/native_message.js';
import {sendClientArea, setAreaTransitionBmp, loadingScreenString} from '../../../src/client_area_message.js';
import {decodeServerGameMessage} from '../../../src/network_game_messages.js';
import {NetworkWorld} from '../../../src/network_world.js';
import {RawCombatEvents} from '../raw-combat-events.cjs';
import {RawTileVisibility} from '../raw-tile-visibility.cjs';

const root = fileURLToPath(new URL('../../../', import.meta.url));
const install = process.argv[2] ?? process.env.NWNANALOG_CATALOG_TEST_INSTALL ?? path.resolve(root, '../FullDecomp/NwnRootInstall');
const output = path.join(root, '.cache/alloy-host/exploration_receipts.json');
const moduleName = 'Chapter1.nwm', character = 'wizard.bic';
const resolver = await openLocalModule(install, path.join(install, 'data/nwm', moduleName));
const session = await new ModuleSession(resolver, {
  runStartupScripts:false, runNativeAI:false, serverPvpSetting:0
}).initialize([], {character:await fs.readFile(path.join(install, 'data/lcv', character))});
const player = session.player, client = session.combat.broadcastProviders().client(player.id);
const screens = await session.items.table('loadscreens');
const connection = 1, world = new NetworkWorld(), combat = new RawCombatEvents();
const project = (w, actor) => w.entityDisclosures.transportRow(actor, combat.object(actor));
const raw = new RawTileVisibility(project);
const clientBuild = {number:8193, revision:37, postfix:17};
client.nativePlayerId48 = connection;
client.nativeLanguage4c = 0;

function receive(message, major, minor) {
  message.setPrefix(Uint8Array.of(80, major, minor));
  const decoded = decodeServerGameMessage(message.getWriteMessage().data, {clientBuild});
  assert.equal(world.apply(decoded), true);
  return decoded;
}

async function clientArea(source) {
  const writer = new NativeServerMessage(1);
  client.nativeAreaTransitionBmp20 = -1;
  const native = ([x,y,z]) => [x,-z,y];
  let receipt;
  const sent = await sendClientArea(writer, client, source, native(player.position), native(player.orientation), 0, {
    ...nativeMessageProviders(),
    module:() => session.module, serverMode:() => 2, clientObject:c => session.registry.get(c.object.id),
    setBmp:setAreaTransitionBmp, loadingCount:() => screens.orderedRows.length, tileset:a => a.tilesetResRef,
    loadingString:(row,column) => loadingScreenString(screens,row,column), random:() => session.random.next(),
    packArea:(a,x,y,z,c) => session.areaMessages.pack(writer,a,x,y,z,c,{clients:[client],hasExpansion:() => 1}),
    send:(w,_id,major,minor) => { receipt = receive(w,major,minor); return 1; }
  });
  assert.equal(sent, 1);
  const {id,width,height,fields,resRef} = receipt.area;
  assert.equal(resRef, source.resRef);
  assert.equal(fields['8'], source.flags);
  return {area:{id,width,height,fields:{'8':fields['8']}},position:receipt.position};
}

async function exercise(name, generation) {
  await session.enterArea(name,[5,0,-5]);
  const source = session.currentArea, {area,position} = await clientArea(source), frames = [];
  const slot = player.nativeAutoMapAreaIds6c8.indexOf(source.id);
  assert.ok(slot >= 0);
  const bytes = player.nativeAutoMapBuffers6d8[slot].subarray(0,source.nativeMapByteCount348);
  const command = (key,args) => session.commands[key](args,{self:player.id});
  const change = value => command('SetTileExplored',[player.id,source.id,0,0,value]);
  async function record(label, full, packed) {
    const states = [];
    for (let y=0; y<area.height; y++) for (let x=0; x<area.width; x++)
      states.push(await session.automap.explored(player,source.id,x,y));
    const w = new NativeServerMessage(1);
    w.create(128,client.nativePlayerId48,1);
    w.writeByte('I'.charCodeAt(0)); w.writeObjectIdServer(player.id); w.writeWord(0x200);
    w.writeBool(full); w.writeBool(packed);
    if (packed) {
      w.writeByte(bytes.length);
      for (const byte of bytes) w.writeByte(byte);
    } else if (full) {
      const indices = states.every(Boolean) ? [] : states.flatMap((v,i) => v ? [i] : []);
      assert.ok(states.some(Boolean));
      w.writeDword(indices.length);
      for (const i of indices) { w.writeByte(i%area.width); w.writeByte(Math.floor(i/area.width)); }
    } else {
      w.writeDword(1); w.writeBool(states[0]); w.writeByte(0); w.writeByte(0);
    }
    const message = receive(w,5,1);
    assert.ok(message.complete);
    const deliveries = raw.frames(world,message,generation,connection);
    assert.equal(deliveries.length,1);
    const [frame] = deliveries;
    assert.deepEqual(world.registry.get(frame.actorId).playerState.mapExploration[area.id],states);
    frames.push({label,frame,states});
  }
  await record('initial',false,true);
  assert.equal(frames[0].states[0],1);
  await command('ExploreAreaForPlayer',[source.id,player.id,1]);
  await record('revealed',true,false);
  assert.equal(await change(0),1);
  await record('hidden',false,false);
  assert.equal(await change(1),0);
  await record('reopened',false,false);
  // Clear with auto-exploration disabled so the server does not re-add this
  // creature's own tile or neighbors while constructing the sparse update.
  assert.equal(await command('SetCreatureExploresMinimap',[player.id,0]),1);
  await command('ExploreAreaForPlayer',[source.id,player.id,0]);
  assert.equal(await change(1),0);
  await record('subset',true,false);
  assert.equal(await change(0),1);
  await record('cleared',true,true);
  assert.ok(frames.at(-1).states.every(v => v===0));
  assert.equal(await command('SetCreatureExploresMinimap',[player.id,1]),0);
  const {actorId,lifetime} = frames[0].frame;
  assert.ok(lifetime.every(row => row[1]));
  for (const {frame} of frames) assert.deepEqual(frame.lifetime,lifetime);
  // The ClientArea entry carries this controlled subject's position. Do not
  // manufacture a perception list from exploration bits or export BIC fields.
  const row = project(world,world.registry.get(actorId));
  const {id,areaId,objectType,nativeLifetime,clientKnownLifetime} = row;
  assert.equal(areaId,area.id);
  const actor = {id,areaId,objectType,nativeLifetime,clientKnownLifetime,replicated:{position}};
  if (row.playerState?.visibility) actor.playerState = {visibility:row.playerState.visibility};
  return {name,area,connection,generation,actorId,lifetime,actor,frames};
}

const areas = [await exercise('map_m1s4f',1),await exercise('map_m1q3p001',2)];
assert.deepEqual(areas.map(a => a.area.fields['8'] & 3),[3,0]);
await fs.mkdir(path.dirname(output),{recursive:true});
await fs.writeFile(output,JSON.stringify({moduleName,character,areas})+'\n');
for (const {name,area,frames} of areas)
  console.log(name,area,frames.map(f => [f.label,f.states.join('')]));
