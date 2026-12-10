import fs from 'node:fs/promises';
import path from 'node:path';
import {ResourceResolver,parseErf,readFileBytes,RESOURCE_TYPE,INSTALLED_PORTRAIT_TYPES} from '../src/resource_archive.js';
import {workshopContent} from './workshop_content.mjs';
import {indexedErf} from './indexed_erf.mjs';

export const localResourceFile=(filename,install)=>({name:path.basename(filename),webkitRelativePath:path.relative(install,filename),arrayBuffer:async()=>{const data=await fs.readFile(filename);return data.buffer.slice(data.byteOffset,data.byteOffset+data.byteLength);}});
const extensions={...Object.fromEntries(Object.entries(RESOURCE_TYPE).map(([name,type])=>[name.toLowerCase(),type])),'2da':RESOURCE_TYPE.TWO_DA};
// Match systems/native_data/resource_extensions.gd when looking up resources
// from a mod profile, including types the unmodified host does not consume.
const profileExtensions={...extensions,
 res:0,bmp:1,mve:2,ini:7,mpg:9,txt:10,key:9999,bif:9998,erf:9997,
 plh:2000,tex:2001,thg:2003,fnt:2005,lua:2007,slt:2008,mod:2011,bic:2015,
 bti:2024,btc:2026,utc:2027,itp:2030,btt:2031,utt:2032,bts:2034,uts:2035,
 ltr:2036,gff:2037,fac:2038,bte:2039,ute:2040,btd:2041,btp:2043,
 dft:2045,gic:2046,css:2048,ccs:2049,btm:2050,utm:2051,btg:2054,utg:2055,
 sav:2057,'4pc':2059,hak:2061,nwm:2062,bik:2063,ndb:2064,ptm:2065,ptt:2066,
 bak:2067,dat:2068,xbc:2070,wbm:2071,mtr:2072,sql:2075,sq3:2077,lod:2078,
 gif:2079,png:2080,jpg:2081,caf:2082,cdb:2084,
};
export async function looseResourceLayer(directory,{types=null,maxEntries=0,profileSafe=false}={}){
 let files;try{
  if(maxEntries){files=[];for await(const entry of await fs.opendir(directory)){if(files.length>=maxEntries)throw Error('Mod directory has too many direct entries');files.push(entry);}}
  else files=await fs.readdir(directory,{withFileTypes:true});
 }catch(error){if(error.code==='ENOENT')return null;throw error;}
 const entries=new Map();for(const file of files){if(!file.isFile())continue;const extension=path.extname(file.name).slice(1).toLowerCase(),type=(profileSafe?profileExtensions:extensions)[extension],name=file.name.slice(0,-extension.length-1).toLowerCase();if(type!==undefined&&name&&(!types||types.includes(type)))entries.set(`${name}:${type}`,path.join(directory,file.name));}
 return{name:directory,resourceKeys:()=>entries.keys(),hasResource:(name,type)=>entries.has(`${name.toLowerCase()}:${type}`),getResource:async(name,type)=>{const file=entries.get(`${name.toLowerCase()}:${type}`);if(!file)throw Object.assign(new Error('Loose resource is unavailable'),{code:'RESOURCE_NOT_FOUND'});if(profileSafe){const info=await fs.lstat(file);if(!info.isFile()||info.isSymbolicLink())throw Error('Configured mod resource changed');}const data=await fs.readFile(file);return data.buffer.slice(data.byteOffset,data.byteOffset+data.byteLength);}};
}

export async function openPlannedModLayers(plan, excludedArchives=new Set()){
 const selected=[];
 for(const entry of plan?.layers??[]){
  if(entry.kind==='archive'&&excludedArchives.has(path.resolve(entry.path).toLowerCase()))continue;
  const target=await fs.lstat(entry.path);
  if(target.isSymbolicLink()||(entry.kind==='archive'?!target.isFile():!target.isDirectory()))throw Error('Configured content changed. Refresh the mod list.');
  let layer;
  if(entry.kind==='archive'){
   const archive=await indexedErf(entry.path,{maxEntries:300000});
   layer={name:entry.label,resourceLocation:3,resourceKeys:()=>archive.entries.keys(),hasResource:(name,type)=>archive.entries.has(name.toLowerCase()+':'+type),getResource:archive.getResource};
  }else{
   layer=await looseResourceLayer(entry.path,{types:entry.types??null,maxEntries:65536,profileSafe:true});
   if(layer){layer.name=entry.label;layer.portraits=entry.portraitAlias==='portraits';}
  }
  if(layer)selected.push({...layer,sourceId:entry.sourceId});
 }
 return selected;
}

// The server's wire list is authoritative. Do not read a local module's IFO
// to rediscover HAKs: its requirements may differ from the running server.
export async function openServerResourceContext({install,userDirectory=null,modsDirectory=null,disabledMods=[],language='en',module=null,resolved=[],modProfilePlan=null,hakPriority=()=>30000000}){
 const workshop=workshopContent(modsDirectory,{disabledMods});
 const gameFiles=[];for(const directory of [path.join(install,'data'),path.join(install,'lang',language,'data')]){
  let files;try{files=await fs.readdir(directory,{withFileTypes:true});}catch(error){if(error.code==='ENOENT')continue;throw error;}
  gameFiles.push(...files.filter(file=>file.isFile()).map(file=>localResourceFile(path.join(directory,file.name),install)));
 }
 // Native PORTRAITSINSTALL maps to data/prt. Its registration is lazy: list
 // image filenames here and read bytes only if the active consumer asks.
 const installedPortraits=await looseResourceLayer(path.join(install,'data','prt'),{types:INSTALLED_PORTRAIT_TYPES});
 if(installedPortraits)gameFiles.push(...[...installedPortraits.resourceKeys()].map(key=>{const split=key.lastIndexOf(':'),name=key.slice(0,split),type=Number(key.slice(split+1));return{name:name+(type===RESOURCE_TYPE.TGA?'.tga':'.dds'),webkitRelativePath:'data/prt/'+name+(type===RESOURCE_TYPE.TGA?'.tga':'.dds'),arrayBuffer:()=>installedPortraits.getResource(name,type)};}));
 const resolver=await ResourceResolver.createGameData(gameFiles);
 if(module){resolver.module=parseErf(await readFileBytes(typeof module==='string'?localResourceFile(module,install):module));resolver.moduleName=typeof module==='string'?path.basename(module):module.name;}
 const haks=resolved.filter(entry=>entry.kind==='hak');
 const registered=new Map(),groups=new Map(),selected=[];
 for(const entry of [...haks].reverse()){
  const base=hakPriority(entry.resource),identity=base+':'+(typeof entry.resource==='string'?entry.resource:entry.name).toLowerCase();
  // Native duplicate registration rebuilds the existing table and does not
  // move it ahead of another archive. Only new registrations advance order.
  if(registered.has(identity))continue;const priority=base+(groups.get(base)??0);groups.set(base,(groups.get(base)??0)+1);registered.set(identity,true);selected.push({...entry,priority});
 }
 resolver.haks=await Promise.all(selected.map(async entry=>({name:entry.name,priority:entry.priority,...(typeof entry.resource==='string'?await indexedErf(entry.resource):parseErf(await readFileBytes(entry.resource)))})));
 resolver.haks.sort((a,b)=>b.priority-a.priority);
 // User-enabled Workshop mods are an explicit global local-content choice.
 // Their HAKs stay below the selected server's NWSync/HAKs, and are indexed
 // lazily rather than copying every installed archive payload into memory.
 resolver.localHaks=[];const serverFiles=new Set(selected.filter(e=>typeof e.resource==='string').map(e=>path.resolve(e.resource).toLowerCase()));for(const directory of modProfilePlan?[]:await workshop.directories('hak'))for(const file of(await fs.readdir(directory,{withFileTypes:true})).sort((a,b)=>a.name.localeCompare(b.name))){if(!file.isFile()||!/\.hak$/i.test(file.name))continue;const filename=path.join(directory,file.name);if(serverFiles.has(path.resolve(filename).toLowerCase()))continue;resolver.localHaks.push({name:file.name,...await indexedErf(filename)});}
 // AddManifest40M registers primary first and selected additional manifests
 // afterwards. AddKeyTable18e330 increments ties: the last manifest wins.
 resolver.layers=[...new Map(resolved.filter(entry=>entry.kind==='nwsync').map(entry=>[entry.name.toLowerCase(),entry.resource])).values()].reverse();
 const localizedOverrides=language==='en'?[]:[path.join(install,'lang',language,'data','ovr')];
 if(modProfilePlan){
  resolver.fallbackLayers.push(...await openPlannedModLayers(modProfilePlan,serverFiles),...resolver.priorityLayers);
  resolver.priorityLayers=[];
 }
 const localOverrides=modProfilePlan?[]:userDirectory?[path.join(userDirectory,'override')]:[];
 const workshopOverrides=modProfilePlan?[]:await workshop.directories('override');
 for(const directory of [...localOverrides,...localizedOverrides,path.join(install,'ovr'),path.join(install,'override'),...workshopOverrides]){
  const layer=await looseResourceLayer(directory);
  if(layer)resolver.fallbackLayers.push(layer);
 }
 // Portraits are user images, never a source of rules or another server's HAKs.
 const portraitLayers=[];for(const directory of modProfilePlan?[]:[...(userDirectory?[path.join(userDirectory,'portraits')]:[]),...await workshop.directories('portraits')]){const layer=await looseResourceLayer(directory,{types:INSTALLED_PORTRAIT_TYPES});if(layer){layer.nativePriority=91000000;portraitLayers.push(layer);}}resolver.priorityLayers.unshift(...portraitLayers);
 resolver.resourceNames=type=>[...new Set([...resolver.key.resources.keys(),...resolver.module.entries.keys(),...resolver.haks.flatMap(h=>[...h.entries.keys()]),...resolver.localHaks.flatMap(h=>[...h.entries.keys()]),...resolver.layers.flatMap(l=>[...(l.catalog?.keys()??[])]),...resolver.priorityLayers.flatMap(l=>[...(l.resourceKeys?.()??[])]),...resolver.fallbackLayers.flatMap(l=>[...(l.resourceKeys?.()??[])])].filter(k=>k.endsWith(':'+type)).map(k=>k.slice(0,k.lastIndexOf(':'))))];
 return resolver;
}
