import assert from 'node:assert/strict';
import fs from 'node:fs/promises';
import path from 'node:path';
import {openServerResourceContext} from '../../../../electron/server_resource_context.mjs';
import {decodeResourceText,parseErf} from '../../../../src/resource_archive.js';
import {parseGff} from '../../../../src/gff.js';
import {typedGff,writeGff} from '../../../../src/gff_writer.js';
import {parseScriptApi,parseNcs} from '../../../../src/ncs.js';
import {OracleScript,writeMod} from '../../../../scripts/native-oracle-data.mjs';

// Run only while the private trial server is stopped.
assert.ok(process.argv.length===2 || (process.argv.length===3 && process.argv[2]==='--retain'));
const dir=path.resolve('.cache/cx-policy54/modules');
for (const name of ['serve55.lock','ready55.json']) {
 const live=await fs.stat(path.join(dir,'..',name)).catch(e=>{if(e.code!=='ENOENT')throw e;return null;});
 assert.ok(!live,'Stop the private policy trial before staging a new module');
}
await fs.mkdir(dir,{recursive:true});
const file=path.join(dir,'DensePerf.mod'),src='.cache/alloy-host/denseperf/modules/DensePerf.mod';
const entries=new Map(parseErf(await fs.readFile(src)).entries);
const catalog=await openServerResourceContext({install:path.resolve('../FullDecomp/NwnRootInstall')});
const api=parseScriptApi(decodeResourceText(await catalog.getResource('nwscript',2009)));
const op=(call,...args)=>({call,args});
const pc=op('GetEnteringObject'), mod=op('GetModule');
const marker='policy54_first';
// Login one requires a confirmed announcement before the plugin can set
// the marker. No second login can receive a successful release without
// a new affirmative device property from its own player object.
const send=(script,cmd)=>{
 script.statement(op('NWNXPushObject',pc));
 script.statement(op('NWNXCall','NWNX_Policy54',cmd));
 script.ifThen(op('NWNXPopInt'),()=>script.statement(op('SetLocalInt',mod,marker,1)));
};
for(const area of ['dense_a','dense_b']){
 const id=area+':2012', parsed=parseGff(entries.get(id)).root;
 const name=area==='dense_a'?'policy_enter':'policy_leave';
 const s=new OracleScript(api);
 s.ifThen(op('GetIsPC',pc),()=>{
  if(process.argv.includes('--retain')){
   if(area==='dense_a')s.ifThen(op('GetLocalInt',mod,marker),()=>{},()=>send(s,'Hold'));
  }else if(area==='dense_a')s.ifThen(op('GetLocalInt',mod,marker),()=>send(s,'Release'),()=>send(s,'Hold'));
  else send(s,'Release');
 });
 const bytes=s.finish(); parseNcs(bytes,name);
 assert.equal(parsed.OnEnter,'');
 parsed.OnEnter=name;
 entries.set(id,writeGff('ARE ',typedGff(parsed)));
 entries.set(name+':2010',bytes);
}
const data=writeMod([...entries].map(([id,b])=>{const [name,t]=id.split(':');return [name,Number(t),b]}));
const written=parseErf(data).entries;
assert.equal(written.size,entries.size);
for(const [key,raw] of entries)assert.deepEqual(Buffer.from(written.get(key)),Buffer.from(raw));
await fs.writeFile(file,data);
console.log('Private DensePerf module ready',written.size,data.length);
