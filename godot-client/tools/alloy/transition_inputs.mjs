// Offline fixture only. Use real module identities and authored heights.
// The local server stores XY for containment. The type 7 wire has XYZ.
import assert from 'node:assert/strict';
import {fileURLToPath} from 'node:url';
import {openLocalModule} from '../../../scripts/local-module.mjs';
import {ModuleSession} from '../../../src/module_session.js';
import {EXTERNAL_OBJECT} from '../../../src/game_object_array.js';
import {NativeMessageWriter} from '../../../src/native_message.js';
import {decodeServerGameMessage} from '../../../src/network_game_messages.js';
import {NetworkWorld} from '../../../src/network_world.js';
import fs from 'node:fs/promises';
import path from 'node:path';

// DensePerf only has area exits. Separately exercise an offline disclosure
// on the same polygon, with a signed height and two ordered wire messages.
function floorTrap({id,areaId,objectType,replicated:{vertices,name}}){
  const world=new NetworkWorld();
  world.areaId=areaId;
  const receive=(tag,write)=>{
    const w=new NativeMessageWriter(1);
    w.create(128,0xffffffff,1);
    w.setPrefix(Uint8Array.of(80,5,1));
    w.writeByte(tag.charCodeAt(0));
    w.writeByte(objectType);
    w.writeObjectIdServer(id);
    write(w);
    const packet=decodeServerGameMessage(Uint8Array.from(w.getWriteMessage().data),{
      serverBuild:{number:8193,revision:37,postfix:17},
      objectRules:{objectState:key=>world.registry.get(key)?.replicated}
    });
    assert.equal(packet.complete,true);
    assert.equal(packet.records.length,1);
    assert.equal(packet.records[0].id,EXTERNAL_OBJECT+id);
    assert.equal(world.apply(packet),true);
    const owner=world.registry.get(packet.records[0].id);
    assert.equal(owner.areaId,areaId);
    assert.equal(owner.objectType,objectType);
    assert.deepEqual(owner.replicated.vertices,vertices);
    assert.equal(owner.replicated.field40c,-2);
    // Both local fixtures use the module ID. Only the client registry carries
    // the external namespace bit written by writeObjectIdServer.
    return {...structuredClone(owner),id,clientKnownLifetime:world.entityDisclosures.token(owner)};
  };
  assert.ok(vertices.length>=3 && vertices.length<=255);
  const hostile=receive('A',w=>{
    w.writeBool(0);
    w.writeStringBytes(Buffer.from(name.text));
    w.writeBool(1); // isTrap
    w.writeBool(0); // hasTransition
    w.writeByte(0);
    w.writeBool(1); // reaction
    w.writeFloat(-2);
    w.writeByte(vertices.length);
    for(const point of vertices)for(const coordinate of point)w.writeFloat(coordinate);
  });
  const friendly=receive('U',w=>{
    w.writeDword(0x10);
    w.writeBool(0);
    w.writeBool(1);
  });
  assert.deepEqual(hostile.replicated.trapPresentation,{revealed:true,hostile:true,revision:1});
  assert.deepEqual(friendly.replicated.trapPresentation,{revealed:true,hostile:false,revision:2});
  assert.equal(friendly.clientKnownLifetime,hostile.clientKnownLifetime);
  return {hostile,friendly};
}

const root=fileURLToPath(new URL('../../../',import.meta.url));
const install=process.env.NWNANALOG_CATALOG_TEST_INSTALL ?? path.resolve(root,'../FullDecomp/NwnRootInstall');
const modulePath=path.resolve(root,'.cache/alloy-host/denseperf/modules/DensePerf.mod');
const resolver=await openLocalModule(install,modulePath);
const session=await new ModuleSession(resolver,{runStartupScripts:false,runNativeAI:false,serverPvpSetting:0}).initialize([],{character:await fs.readFile(path.join(install,'data/lcv/wizard.bic'))});
const rows={};
for (const [area,record] of session.areas) {
  const trigger=session.source(area+':trigger:0');
  assert.equal(trigger.areaId,record.id);
  assert.equal(trigger.objectType,7);
  const t=trigger.authored;
  assert.equal(t.Type,1);
  assert.ok(t.LinkedTo && !t.TrapFlag);
  const vertices=trigger.geometry.map(([x,y],i)=>[x,y,Math.fround(t.ZPosition+t.Geometry[i].PointZ)]);
  rows[area]={id:trigger.id,areaId:trigger.areaId,objectType:trigger.objectType,replicated:{
    hasTransition:true,isTrap:false,vertices,field40c:t.HighlightHeight,name:{text:trigger.name}
  }};
  console.log(area,trigger.id,t.LinkedTo,vertices.length);
}
assert.deepEqual(Object.keys(rows).sort(),['dense_a','dense_b']);
await fs.writeFile(path.join(root,'.cache/alloy-host/transition_inputs.json'),JSON.stringify(rows));
const traps=Object.fromEntries(Object.entries(rows).map(([area,row])=>[area,floorTrap(row)]));
await fs.writeFile(path.join(root,'.cache/alloy-host/trap_inputs.json'),JSON.stringify(traps));
