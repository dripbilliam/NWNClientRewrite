import fs from 'node:fs/promises';import path from 'node:path';import {randomUUID} from 'node:crypto';

export async function defaultModsDirectory(install,{steamDirectory=path.join(process.env['ProgramFiles(x86)']??'C:/Program Files (x86)','Steam')}={}){
 const candidates=[];for(let directory=path.resolve(install),i=0;i<6;i++){candidates.push(path.join(directory,'steamapps/workshop/content/704450'));const parent=path.dirname(directory);if(parent===directory)break;directory=parent;}
 try{const text=await fs.readFile(path.join(steamDirectory,'steamapps/libraryfolders.vdf'),'utf8');for(const m of text.matchAll(/"path"\s*"([^"]+)"/g))candidates.push(path.join(m[1].replaceAll('\\\\','\\'),'steamapps/workshop/content/704450'));}catch(error){if(error.code!=='ENOENT')throw error;}
 candidates.push(path.join(steamDirectory,'steamapps/workshop/content/704450'));for(const directory of [...new Set(candidates)]){try{if((await fs.stat(directory)).isDirectory())return path.resolve(directory);}catch(error){if(error.code!=='ENOENT')throw error;}}return'';
}

// Only metadata leaves this main-process store. The OS-protected key is never
// sent back to the renderer, placed in localStorage, or written as plaintext.
export class ClientSettings{
 #file;#encryption;#windowsProtection;#default;#initialVersion;#state;#queue=Promise.resolve();
 constructor({directory,encryption,windowsProtection=null,modsDirectory='',initialVersion=2}){this.#file=path.join(directory,'client-settings.json');this.#encryption=encryption;this.#windowsProtection=windowsProtection;this.#default=modsDirectory;this.#initialVersion=initialVersion;}
 async #load(required=false){if(this.#state)return this.#state;try{const s=JSON.parse(await fs.readFile(this.#file,'utf8'));if(![1,2,3].includes(s.version)||typeof s.modsDirectory!=='string'||s.modsDirectory.length>4096||s.modsDirectory.includes('\0')||s.modsDirectory&&!path.isAbsolute(s.modsDirectory)||s.disabledMods!==undefined&&(!Array.isArray(s.disabledMods)||s.disabledMods.length>10000||s.disabledMods.some(id=>typeof id!=='string'||!/^(?:local|[0-9]{1,32})$/.test(id)))||!protectedValue(s.protectedCdKey,s.version))throw Error();
  const profiles=s.loginProfiles??[];if(!Array.isArray(profiles)||profiles.length>64||profiles.some(p=>!p||!profileId(p.id)||!profileLabel(p.label)||!playerName(p.playerName)||!protectedValue(p.protectedCdKey,s.version))||new Set(profiles.map(p=>p.id)).size!==profiles.length||s.activeProfileId!=null&&!profiles.some(p=>p.id===s.activeProfileId))throw Error();this.#state={...s,loginProfiles:profiles,activeProfileId:s.activeProfileId??null};
 }catch(error){if(error.code!=='ENOENT')throw Error('Saved client settings could not be read');if(required)throw Error('Previous NWNAnalog settings could not be found');this.#state={version:this.#initialVersion,modsDirectory:this.#default,loginProfiles:[],activeProfileId:null};}return this.#state;}
 #protectionAvailable(version){return Boolean(version===3?this.#windowsProtection?.available():this.#encryption?.isEncryptionAvailable());}
 async status(){await this.#queue;const s=await this.#load(),active=s.loginProfiles.find(p=>p.id===s.activeProfileId);return{modsDirectory:s.modsDirectory,defaultModsDirectory:this.#default,disabledMods:[...(s.disabledMods??[])],hasSavedCdKey:Boolean(active?active.protectedCdKey:s.protectedCdKey),hasLegacyCdKey:Boolean(s.protectedCdKey),protectedStorageAvailable:this.#protectionAvailable(s.version),activeProfileId:s.activeProfileId,loginProfiles:s.loginProfiles.map(({id,label,playerName,protectedCdKey})=>({id,label,playerName,hasSavedCdKey:Boolean(protectedCdKey)}))};}
 async #protect(value,version){
  const key=value.trim().toUpperCase();
  if(!/^[A-Z0-9]{5}(?:-[A-Z0-9]{5}){6}$/.test(key))throw Error('Enter a CD key with seven groups of five characters');
  if(!this.#protectionAvailable(version))throw Error('Windows-protected key storage is unavailable');
  if(version!==3)return this.#encryption.encryptString(key).toString('base64');
  const plaintext=Buffer.from(key,'utf8');
  try{return Buffer.concat([nativeProfilePrefix,await this.#windowsProtection.protect(plaintext)]).toString('base64');}
  finally{plaintext.fill(0);}
 }
 #change(change){const work=this.#queue.then(async()=>{const s=structuredClone(await this.#load());if(await change(s)===false)return;s.version=Math.max(s.version,2);
  await fs.mkdir(path.dirname(this.#file),{recursive:true});const temporary=this.#file+'.'+randomUUID()+'.tmp';try{await fs.writeFile(temporary,JSON.stringify(s)+'\n',{mode:0o600});await fs.rename(temporary,this.#file);}finally{await fs.rm(temporary,{force:true});}this.#state=s;
 });this.#queue=work.catch(()=>{});return work.then(()=>this.status());}
 update(request){return this.#change(async s=>{if(!request||typeof request!=='object'||Object.keys(request).some(k=>!['modsDirectory','disabledMods','cdKey','removeCdKey'].includes(k)))throw Error('Invalid client settings');
  if(request.modsDirectory!==undefined){const directory=request.modsDirectory;if(typeof directory!=='string'||directory.length>4096||directory.includes('\0')||directory&&!path.isAbsolute(directory))throw Error('Select a valid mods folder');if(directory&&!(await fs.stat(directory)).isDirectory())throw Error('Select a valid mods folder');const selected=directory?path.resolve(directory):'';if(selected!==s.modsDirectory)s.disabledMods=[];s.modsDirectory=selected;}
  if(request.disabledMods!==undefined){if(!Array.isArray(request.disabledMods)||request.disabledMods.length>10000||request.disabledMods.some(id=>typeof id!=='string'||!/^(?:local|[0-9]{1,32})$/.test(id)))throw Error('Invalid mod selection');s.disabledMods=[...new Set(request.disabledMods)];}
  if(request.removeCdKey!==undefined&&typeof request.removeCdKey!=='boolean')throw Error('Invalid key removal option');if(request.removeCdKey&&request.cdKey)throw Error('Choose key replacement or removal');
  if(request.cdKey!==undefined&&typeof request.cdKey!=='string')throw Error('Invalid CD-key format');const target=s.loginProfiles.find(p=>p.id===s.activeProfileId)??s;if(request.cdKey)target.protectedCdKey=await this.#protect(request.cdKey,s.version);if(request.removeCdKey)delete target.protectedCdKey;
 });}
 saveProfile(request){return this.#change(async s=>{if(!request||typeof request!=='object'||Array.isArray(request)||Object.keys(request).some(k=>!['id','label','playerName','cdKey'].includes(k))||!profileLabel(request.label)||!playerName(request.playerName)||request.cdKey!==undefined&&typeof request.cdKey!=='string')throw Error('Enter a profile name and player name (up to 32 characters)');
  if(request.id!==undefined&&!profileId(request.id))throw Error('This login profile no longer exists');
  let p;if(request.id){p=s.loginProfiles.find(p=>p.id===request.id);if(!p)throw Error('This login profile no longer exists');}else{if(s.loginProfiles.length>=64)throw Error('You can save up to 64 login profiles');p={id:randomUUID()};}
  if(request.cdKey)p.protectedCdKey=await this.#protect(request.cdKey,s.version);
  else if(!p.protectedCdKey&&s.loginProfiles.length===0&&s.protectedCdKey)p.protectedCdKey=s.protectedCdKey;
  if(!p.protectedCdKey)throw Error('Enter a CD key for this login profile');
  if(s.loginProfiles.some(other=>other.id!==p.id&&other.label.toLocaleLowerCase()===request.label.trim().toLocaleLowerCase()))throw Error('Choose a unique profile name');
  p.label=request.label.trim();p.playerName=request.playerName.trim();if(!request.id)s.loginProfiles.push(p);s.activeProfileId=p.id;
 });}
 selectProfile(id){return this.#change(s=>{if(id!==null&&!s.loginProfiles.some(p=>p.id===id&&p.protectedCdKey))throw Error('Select a saved login profile with a CD key');s.activeProfileId=id;});}
 deleteProfile(id){return this.#change(s=>{if(!profileId(id)||!s.loginProfiles.some(p=>p.id===id))throw Error('This login profile no longer exists');s.loginProfiles=s.loginProfiles.filter(p=>p.id!==id);if(s.activeProfileId===id)s.activeProfileId=null;});}
 async importProtectedProfiles(sourceDirectory){
  if(typeof sourceDirectory!=='string'||sourceDirectory.length>4096||sourceDirectory.includes('\0')||!path.isAbsolute(sourceDirectory))
   throw Error('Select a valid previous NWNAnalog settings folder');
  const previous=new ClientSettings({directory:sourceDirectory});
  const source=await previous.#load(true);
  if(source.version!==3)throw Error('Previous Electron-protected keys must be entered again in the portable client');

  const sourceFile=await fs.realpath(previous.#file).catch(()=>null);
  if(sourceFile===null)throw Error('Previous NWNAnalog settings could not be read');
  const targetFile=await fs.realpath(this.#file).catch(error=>{if(error.code==='ENOENT')return null;throw Error('Portable settings could not be read');});
  if(targetFile!==null&&(process.platform==='win32'?sourceFile.toLowerCase()===targetFile.toLowerCase():sourceFile===targetFile))
   throw Error('Select a previous settings folder other than the current portable one');

  const summary={importedProfiles:0,skippedProfiles:0,hasSelectedProfile:false};
  await this.#change(target=>{
   if(target.version!==3)throw Error('The portable settings file must use Windows-protected version 3');
   const labels=new Set(target.loginProfiles.map(profile=>profile.label.trim().toLocaleLowerCase()));
   let firstCarried=null, activeCarried=null, changed=false;
   for(const row of source.loginProfiles){
    if(!row.protectedCdKey){summary.skippedProfiles++;continue;}
    let carried=target.loginProfiles.find(profile=>profile.id===row.id||
     profile.playerName===row.playerName&&profile.protectedCdKey===row.protectedCdKey);
    if(carried!==undefined||target.loginProfiles.length>=64)summary.skippedProfiles++;
    else{
     const label=importedProfileLabel(row.label,labels);
     labels.add(label.toLocaleLowerCase());
     carried={id:row.id,label,playerName:row.playerName,protectedCdKey:row.protectedCdKey};
     target.loginProfiles.push(carried);summary.importedProfiles++;changed=true;
    }
    if(carried?.protectedCdKey){
     firstCarried??=carried.id;
     if(row.id===source.activeProfileId)activeCarried=carried.id;
    }
   }
   if(target.activeProfileId===null&&firstCarried!==null){
    target.activeProfileId=activeCarried??firstCarried;
    changed=true;
   }
   // The old singleton is a fallback for an unnamed login. If named keys
   // are usable, keep the destination's existing fallback policy.
   if(!target.protectedCdKey&&source.protectedCdKey&&!target.loginProfiles.some(profile=>profile.protectedCdKey)){
    target.protectedCdKey=source.protectedCdKey;changed=true;
   }
   summary.hasSelectedProfile=target.loginProfiles.some(profile=>profile.id===target.activeProfileId&&Boolean(profile.protectedCdKey));
   return changed;
  });
  return summary;
 }
 async cdKey(){
  await this.#queue;
  const s=await this.#load();
  return this.#loginKey(s,s.loginProfiles.find(p=>p.id===s.activeProfileId)??s);
 }
 // Local two-player launcher only. Never change the selected profile or
 // expose a profile selector through the settings IPC broker.
 async otherLocalPlayerKey(){
  await this.#queue;
  const s=await this.#load();
  const players=s.loginProfiles.filter(p=>p.protectedCdKey);
  if(players.length!==2||!players.some(p=>p.id===s.activeProfileId))
   throw Error('The Players test requires two saved logins with one selected');
  return this.#loginKey(s,players.find(p=>p.id!==s.activeProfileId));
 }
 async #loginKey(s,target){
  if(!target.protectedCdKey)throw Error('Save or enter a CD key before connecting');
  if(!this.#protectionAvailable(s.version))throw Error('Windows-protected key storage is unavailable');
  const stored=Buffer.from(target.protectedCdKey,'base64');
  try{
   if(s.version!==3)return this.#encryption.decryptString(stored);
   const plaintext=await this.#windowsProtection.unprotect(stored.subarray(nativeProfilePrefix.length));
   try{return plaintext.toString('utf8');}finally{plaintext.fill(0);}
  }catch{throw Error('The saved CD key could not be unlocked for this Windows user');}
 }
 toJSON(){return{kind:'client-settings'};}
}
function importedProfileLabel(value,labels){
 const label=value.trim();
 if(!labels.has(label.toLocaleLowerCase()))return label;
 for(let number=1;;number++){
  const suffix=number===1?' (imported)':' (imported '+number+')';
  const prefix=label.slice(0,32-suffix.length).replace(/[\uD800-\uDBFF]$/,'').trimEnd();
  const candidate=prefix+suffix;
  if(!labels.has(candidate.toLocaleLowerCase()))return candidate;
 }
}

const nativeProfilePrefix=Buffer.from('NWN1','ascii');
function protectedValue(value,version){
 if(value===undefined)return true;
 if(typeof value!=='string'||value.length>16384||!/^[A-Za-z0-9+/]*={0,2}$/.test(value))return false;
 if(version!==3)return true;
 const bytes=Buffer.from(value,'base64');
 return bytes.length>nativeProfilePrefix.length&&bytes.subarray(0,nativeProfilePrefix.length).equals(nativeProfilePrefix);
}
const profileId=v=>typeof v==='string'&&/^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/.test(v);
const profileLabel=v=>typeof v==='string'&&v.trim().length>0&&v.length<=32&&!/[\x00-\x1f\x7f]/.test(v);
const playerName=profileLabel;
