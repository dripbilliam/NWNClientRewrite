// In-process only. Feed the registered player's actual ClientArea and
// area-weather receipts into NetworkWorld. No transport or renderer runs.
import assert from 'node:assert/strict';
import fs from 'node:fs/promises';
import path from 'node:path';
import {fileURLToPath} from 'node:url';
import {parseArgs} from 'node:util';
import {openLocalModule} from '../../../scripts/local-module.mjs';
import {ModuleSession} from '../../../src/module_session.js';
import {NativeServerMessage, nativeMessageProviders} from '../../../src/native_message.js';
import {sendClientArea, setAreaTransitionBmp, loadingScreenString} from '../../../src/client_area_message.js';
import {decodeServerGameMessage} from '../../../src/network_game_messages.js';
import {NetworkWorld} from '../../../src/network_world.js';

const root = fileURLToPath(new URL('../../../', import.meta.url));
const {values} = parseArgs({options:{install:{type:'string'},output:{type:'string'},lightning:{type:'boolean'},environment:{type:'boolean'},dense:{type:'string'},'area-b':{type:'boolean'}}});
const install = path.resolve(values.install ?? process.env.NWNANALOG_CATALOG_TEST_INSTALL ?? path.resolve(root,'../FullDecomp/NwnRootInstall'));
const cache = path.join(root,'.cache');
const output = path.resolve(root,values.output ?? '.cache/alloy-host/weather_inputs.json');
const relative = path.relative(cache,output);
assert.ok(!relative.startsWith('..') && !path.isAbsolute(relative) && relative.endsWith('.json'), 'Output must be a JSON file in .cache');

const outdoor = 'map_m1q3p001', indoor = 'pensmithy1';
const modulePath = values.dense ? path.resolve(values.dense) : path.join(install,'data/nwm/Chapter1.nwm');
const moduleName = path.basename(modulePath);
if (values['area-b']) assert.ok(values.dense,'--area-b requires --dense');
if (values.dense) {
  assert.equal(moduleName,'DensePerf.mod');
  assert.ok(!values.lightning);
}
const resolver = await openLocalModule(install,modulePath);
const events = [];
const session = await new ModuleSession(resolver,{
  runStartupScripts:false,runNativeAI:false,serverPvpSetting:0,
  onCombatMessage:m => { if (m.type === 'areaWeather') events.push(m); }
}).initialize([],{character:await fs.readFile(path.join(install,'data/lcv/wizard.bic'))});
const player = session.player, client = session.combat.broadcastProviders().client(player.id);
client.nativePlayerId48 = 1;
client.nativeLanguage4c = 0;
const screens = await session.items.table('loadscreens');
const clientBuild = {number:8193,revision:37,postfix:17};
const world = new NetworkWorld();

function receive(writer,major,minor) {
  writer.setPrefix(Uint8Array.of(80,major,minor));
  const message = decodeServerGameMessage(writer.getWriteMessage().data,{clientBuild});
  assert.equal(world.apply(message),true);
  return message;
}

async function enter(name,generation) {
  await session.enterArea(name,[5,0,-5]);
  const source = session.currentArea, writer = new NativeServerMessage(1);
  // Chapter 1 has zero chance here. Change the server's input before packing
  // the first ClientArea, then restore the original value on outdoor reentry.
  if (values.lightning && name === outdoor) source.nativeChanceLightningE3 = generation === 1 ? 80 : 0;
  const native = ([x,y,z]) => [x,-z,y];
  client.nativeAreaTransitionBmp20 = -1;
  let receipt;
  const sent = await sendClientArea(writer,client,source,native(player.position),native(player.orientation),0,{
    ...nativeMessageProviders(),
    module:() => session.module, serverMode:() => 2, clientObject:c => session.registry.get(c.object.id),
    setBmp:setAreaTransitionBmp, loadingCount:() => screens.orderedRows.length, tileset:a => a.tilesetResRef,
    loadingString:(row,column) => loadingScreenString(screens,row,column), random:() => session.random.next(),
    packArea:(a,x,y,z,c) => session.areaMessages.pack(writer,a,x,y,z,c,{clients:[client],hasExpansion:() => 1}),
    send:(w,_recipient,major,minor) => { receipt = receive(w,major,minor); return 1; }
  });
  assert.equal(sent,1);
  assert.equal(receipt.kind,'client-area');
  const {id,resRef,tileset,width,height,fields,weather} = receipt.area;
  assert.equal(resRef,name);
  assert.equal(world.areaId,id);
  assert.equal(fields['8'],source.flags);
  assert.equal(fields.e3,source.nativeChanceLightningE3);
  assert.deepEqual(world.registry.get(id).state.weather,weather);
  return {name,generation,area:{id,resRef,tileset,width,height,fields:{...fields},weather:{...weather}},changes:[]};
}

async function weatherEdge(visit,type,on) {
  // Force a weather decision on the selected real area without waiting five
  // minutes. A zero chance disables a type, so use 1% to exercise its stop
  // edge. Keep the session RNG, recipient, and actual on/off decision.
  const area = session.currentArea, module = session.module;
  assert.equal(world.areaId,visit.area.id);
  assert.equal(area.nativeWeatherOverride344,255);
  assert.equal(area.nativeWeatherOn334,1-on);
  const chance = on ? 100 : 1;
  area.nativeChanceRainE1 = type === 1 ? chance : 0;
  area.nativeChanceSnowE2 = type === 2 ? chance : 0;
  const index = module.nativeAreaIds50.indexOf(area.id);
  assert.ok(index >= 0);
  assert.equal(events.length,0);
  for (let i=0; i<32 && !events.length; i++) {
    area.nativeWeatherTimer338 = 0;
    module.nativeAreaUpdateIndex60 = index;
    await session.updateModuleAI();
  }
  assert.equal(events.length,1);
  const {recipientId,data} = events.shift();
  assert.equal(recipientId,player.id);
  assert.deepEqual(data,{areaId:area.id,kind:type,on});
  // 4/4 contains BYTE + BOOL only. The current ClientArea owns the message.
  const writer = new NativeServerMessage(1);
  writer.create(5,client.nativePlayerId48,1);
  writer.writeByte(data.kind);
  writer.writeBool(data.on);
  const message = receive(writer,4,4);
  assert.equal(message.kind,'area-weather');
  assert.deepEqual(message.weather,{type,enabled:on});
  assert.deepEqual(world.registry.get(visit.area.id).state.weather,message.weather);
  visit.changes.push(message);
}

let areas;
if (values.environment) {
  assert.ok(!values.dense && !values.lightning);
  // Each installed ARE supplies its own ClientArea header. The environment
  // check varies only the dungeon SET in isolated client catalogs.
  areas = [await enter('map_m1q5j',121),await enter('map_m1q4q',122),await enter('townhouse1',123)];
} else if (values.dense) {
  // Window checks use the unaltered module headers. Keep the Chapter 1
  // weather commands out of these packets.
  const [first,next] = values['area-b'] ? ['dense_b','dense_a'] : ['dense_a','dense_b'];
  areas = [await enter(first,1),await enter(next,2),await enter(first,3)];
  assert.equal(areas[0].area.id,areas[2].area.id);
  assert.notEqual(areas[0].area.id,areas[1].area.id);
} else {
  const first = await enter(outdoor,1);
  assert.deepEqual(first.area.weather,{type:0,enabled:0});
  for (const [type,on] of [[1,1],[1,0],[2,1],[2,0],[1,1]]) await weatherEdge(first,type,on);
  const inside = await enter(indoor,2);
  assert.deepEqual(inside.area.weather,{type:0,enabled:0});
  const back = await enter(outdoor,3);
  assert.equal(back.area.id,first.area.id);
  assert.deepEqual(back.area.weather,{type:1,enabled:1});
  for (const [type,on] of [[1,0],[2,1],[2,0]]) await weatherEdge(back,type,on);
  areas = [first,inside,back];
  assert.deepEqual(areas.map(v => v.area.fields['8'] & 1),[0,1,0]);
}
await fs.mkdir(path.dirname(output),{recursive:true});
await fs.writeFile(output,JSON.stringify({moduleName,areas})+'\n');
for (const visit of areas) console.log(visit.generation,visit.name,visit.area.weather,visit.changes.map(c => c.weather));
