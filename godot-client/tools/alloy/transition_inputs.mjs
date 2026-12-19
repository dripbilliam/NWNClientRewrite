// Offline fixture only. Use real module identities and authored heights.
// The local server stores XY for containment. The type 7 wire has XYZ.
import assert from 'node:assert/strict';
import {fileURLToPath} from 'node:url';
import {openLocalModule} from '../../../scripts/local-module.mjs';
import {ModuleSession} from '../../../src/module_session.js';
import fs from 'node:fs/promises';
import path from 'node:path';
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
