// Durable, bounded metadata only: never serialize command payloads or login data.
const fs=require('node:fs/promises'),{createReadStream}=require('node:fs');
const path=require('node:path'),crypto=require('node:crypto'),{execFile}=require('node:child_process');

async function identity(file){
 const digest=crypto.createHash('sha256');
 for await(const bytes of createReadStream(file))digest.update(bytes);
 const stat=await fs.stat(file);
 return {file,sha256:digest.digest('hex'),bytes:stat.size};
}

async function dumpPolicy(executable){
 if(process.platform!=='win32')return {status:'unsupported-platform'};
 const key='HKLM\\SOFTWARE\\Microsoft\\Windows\\Windows Error Reporting\\LocalDumps\\'+path.basename(executable);
 return new Promise(resolve=>execFile('reg.exe',['query',key,'/reg:64'],{windowsHide:true,timeout:5000,maxBuffer:16384},(error,stdout)=>{
  const type=/\bDumpType\s+REG_DWORD\s+0x([0-9a-f]+)/i.exec(stdout??'');
  const folder=/\bDumpFolder\s+REG_EXPAND_SZ\s+([^\r\n]+)/i.exec(stdout??'');
  resolve({status:!error&&parseInt(type?.[1],16)===2?'full-dumps-configured':'not-configured',registryKey:key,
   ...(folder?{folder:folder[1].trim()}:{}),scope:'Per-executable WER policy; a saved dump is the proof of capture.'});
 }));
}

async function enableProcessReporting(project){
 if(process.platform!=='win32')return 'unsupported-platform';
 const directory=path.join(project,'.tools','crash-reporting'),binary=path.join(directory,'windows-crash-reporting.node');
 const source=await identity(path.join(project,'native','windows_crash_reporting.cpp'));
 const ready=async()=>{
  try{const receipt=JSON.parse((await fs.readFile(path.join(directory,'receipt.json'),'utf8')).replace(/^\uFEFF/,''));
   return receipt.sourceSha256===source.sha256&&receipt.binarySha256===(await identity(binary)).sha256;
  }catch{return false;}
 };
 if(!await ready())await new Promise((resolve,reject)=>execFile('pwsh.exe',['-NoProfile','-NonInteractive','-File',path.join(project,'tools','build-windows-crash-reporting.ps1')],{windowsHide:true,timeout:30000,maxBuffer:16384},error=>error?reject(error):resolve()));
 if(!await ready())throw Error('Crash reporting helper identity differs');
 const state=require(binary);
 if(!Number.isInteger(state.errorMode)||(state.errorMode&2)!==0||state.jobGuard!==1)throw Error('Windows crash reporting guard could not initialize');
 return {enabled:true,...state};
}

async function preserveBinary(file,archive){
 const binary=await identity(file),directory=path.join(archive,binary.sha256);
 await fs.mkdir(directory,{recursive:true});
 const saved=path.join(directory,path.basename(file));
 // Never overwrite a previous build. A changing source binary fails the receipt.
 try{await fs.copyFile(file,saved,require('node:fs').constants.COPYFILE_EXCL);}catch(error){if(error.code!=='EEXIST')throw error;}
 const retained=await identity(saved);
 if(retained.sha256!==binary.sha256)throw Error('Crash archive binary identity changed');
 let symbols=null;
 try{symbols=JSON.parse(await fs.readFile(path.join(directory,'symbols.json'),'utf8'));}catch{}
 return {...binary,archivedFile:saved,symbolManifest:symbols?.binarySha256===binary.sha256?path.join(directory,'symbols.json'):null};
}

async function buildManifest({project,output,runtime,renderConfiguration,archive}){
 const binaries=[await preserveBinary(runtime.executable,archive)],seen=new Set([path.resolve(runtime.executable)]);
 // Record declared Windows extension libraries. The dump supplies actual loaded modules.
 for(const entry of await fs.readdir(path.join(project,'native'),{withFileTypes:true})){
  if(!entry.isFile()||!entry.name.endsWith('.gdextension'))continue;
  const text=await fs.readFile(path.join(project,'native',entry.name),'utf8');
  for(const match of text.matchAll(/^windows[^=\r\n]*=\s*"res:\/\/([^"\r\n]+)"/gm)){
   const file=path.resolve(project,match[1]);
   if(!file.startsWith(path.resolve(project)+path.sep)||seen.has(file))continue;
   seen.add(file);
   try{binaries.push(await preserveBinary(file,archive));}catch(error){if(error.code!=='ENOENT')throw error;}
  }
 }
 return {version:1,startedAt:new Date().toISOString(),report:output,engineLog:output.replace(/\.json$/,'.engine.log'),
  journal:output.replace(/\.json$/,'.crash-context.jsonl'),binaries,renderConfiguration,dumpCapture:await dumpPolicy(runtime.executable),
  scope:'Exact engine and declared Windows extension identities retained before spawn; no arguments, credentials, chat or packet bodies.'};
}

function createCrashContext({output,report,maxBytes=2*1024*1024,maxPending=256,now=Date.now}){
 const file=output.replace(/\.json$/,'.crash-context.jsonl');
 let writes=Promise.resolve(),bytes=0,pending=0,opened=false,closed=false,lastPhase='',lastAction='',lastActionAt=-Infinity;
 const stats=report.crashContext={journal:file,manifest:output.replace(/\.json$/,'.crash.json'),written:0,dropped:0,errors:0};
 function record(kind,details={}){
  if(!opened||closed)return false;
  if(pending>=maxPending){stats.dropped++;return false;}
  const row={at:now(),kind};
  // Explicit fields prevent a caller from accidentally persisting private payloads.
  for(const key of ['connection','areaId','generation','pid','exitCode'])if(Number.isSafeInteger(details[key]))row[key]=details[key];
  for(const key of ['action','phase','signal','code'])if(typeof details[key]==='string'&&/^[a-zA-Z0-9_-]{1,96}$/.test(details[key]))row[key]=details[key];
  const line=JSON.stringify(row)+'\n',size=Buffer.byteLength(line);pending++;
  writes=writes.then(async()=>{
   if(bytes+size>maxBytes){await fs.rename(file,file+'.previous');bytes=0;}
   await fs.appendFile(file,line,{mode:0o600});bytes+=size;stats.written++;
  }).catch(()=>{stats.errors++;}).finally(()=>{pending--;});
  return true;
 }
 return {
  async open(options){
   try{
    await fs.mkdir(path.dirname(output),{recursive:true});
    await fs.writeFile(file,'',{flag:'wx',mode:0o600});opened=true;
    stats.dumpCapture=await dumpPolicy(options.runtime.executable);
    if(options.processReporting!==false&&stats.dumpCapture.status==='full-dumps-configured'){
     try{stats.processReporting=await enableProcessReporting(options.project);}catch(error){stats.processReporting='unavailable';stats.processReportingError=error.code??'helper-unavailable';}
    }
    const manifest=await buildManifest({...options,output});
    manifest.processReporting=stats.processReporting??'not-requested';
    await fs.writeFile(stats.manifest,JSON.stringify(manifest,null,2)+'\n',{flag:'wx',mode:0o600});
    stats.dumpCapture=manifest.dumpCapture;
    record('launch');
   }catch(error){stats.errors++;stats.setupError=error.code??'crash-context-setup-failed';}
  },
  record,
  action(message,connection){
   if(typeof message?.kind!=='string'||!/^[a-z0-9-]{1,96}$/.test(message.kind))return;
   // Observations/heartbeats are high-volume and contain no user action.
   if(/observation|profile|heartbeat|frame|snapshot|mouse-motion|camera-motion/.test(message.kind))return;
   const at=now();if(message.kind===lastAction&&at-lastActionAt<1000)return;
   lastAction=message.kind;lastActionAt=at;
   record('action',{action:message.kind,connection,areaId:message.areaId,generation:message.generation});
  },
  phase(phase,connection){const key=connection+':'+phase;if(key===lastPhase)return;lastPhase=key;record('phase',{phase,connection});},
  async close(){if(closed)return;record('host-finish');closed=true;await writes;},
  settled(){return writes;}
 };
}
module.exports={createCrashContext,buildManifest,preserveBinary,dumpPolicy,enableProcessReporting};
