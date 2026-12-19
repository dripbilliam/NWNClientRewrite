// Entirely authored module data. Installed resources are referenced by resref;
// no installed module, model, texture or script bodies enter the output archive.
import fs from 'node:fs/promises';
import path from 'node:path';
import crypto from 'node:crypto';
import assert from 'node:assert/strict';
import {openServerResourceContext} from '../electron/server_resource_context.mjs';
import {decodeResourceText,parseErf} from '../src/resource_archive.js';
import {parseScriptApi,parseNcs} from '../src/ncs.js';
import {gffField as f,gffRecord as r,writeGff} from '../src/gff_writer.js';
import {parseGff} from '../src/gff.js';
const stage = process.argv[2] === '--stage';
if (process.argv.length !== (stage ? 3 : 2)) throw Error('Usage: node scripts/create-dense-server-fixture.mjs [--stage]');
const home = path.resolve(stage ? '.cache/alloy-host/denseperf' : 'runtime-logs/dense-performance-server');
const reportFile = stage ? path.join(home,'fixture.json') : 'backups/animations/dense-server-fixture-v1.json';
const resolver=await openServerResourceContext({install:path.resolve('../FullDecomp/NwnRootInstall')});
const api=parseScriptApi(decodeResourceText(await resolver.getResource('nwscript',2009)));
const B=x=>f(0,x),W=x=>f(2,x),D=x=>f(4,x),I=x=>f(5,x),H=x=>f(3,x),F=x=>f(8,x),S=x=>f(10,x),R=x=>f(11,x),T=x=>f(12,x),L=x=>f(15,x);
const record=(fields,type=0xffffffff)=>r(fields,type),empty=()=>L([]);
function randomWalkScript(){const command=api.findIndex(a=>a.name==='ActionRandomWalk');assert.ok(command>=0);assert.equal(api[command].args.length,0);const b=Buffer.from([5,0,command>>>8,command&255,0,0x20,0]),n=Buffer.alloc(13+b.length);n.write('NCS V1.0');n[8]=0x42;n.writeUInt32BE(n.length,9);n.set(b,13);parseNcs(n);return n;}
function transferScript(){
 const code=[],fix=[],labels=new Map(),int=n=>{const b=Buffer.alloc(4);b.writeInt32BE(n);code.push(4,3,...b);},string=s=>{const b=Buffer.from(s,'ascii');code.push(4,5,b.length>>>8,b.length&255,...b);},action=(name,argc)=>{const id=api.findIndex(a=>a.name===name);assert.ok(id>=0,name);code.push(5,0,id>>>8,id&255,argc);},jump=(op,label)=>{fix.push({at:code.length,label});code.push(op,0,0,0,0,0);};
 // Ordinary native module chat event -> assigned server-side JumpToLocation.
 // No client teleport, synthetic renderer state or changes to installed code.
 for(const key of ['a','b']){
  string(`-stress-${key}`);action('GetPCChatMessage',0);code.push(0x0b,0x23);jump(0x1f,`end_${key}`);
  code.push(0x2c,16,0,0,0,0,0,0,0,0);jump(0x1d,`assign_${key}`);
  int(0);string(`entry_${key}`);action('GetWaypointByTag',2);action('GetLocation',1);action('JumpToLocation',1);code.push(0x20,0);
  labels.set(`assign_${key}`,code.length);action('GetPCChatSpeaker',0);action('AssignCommand',2);labels.set(`end_${key}`,code.length);
 }
 code.push(0x20,0);const body=Buffer.from(code);for(const{at,label}of fix)body.writeInt32BE(labels.get(label)-at,at+2);const out=Buffer.alloc(13+body.length);out.write('NCS V1.0');out[8]=0x42;out.writeUInt32BE(out.length,9);out.set(body,13);parseNcs(out);return out;
}
const creature=(i,area)=>{
 const fields={XPosition:F(35+i%8*4),YPosition:F(34+Math.floor(i/8)*4),ZPosition:F(0),XOrientation:F(0),YOrientation:F(1),TemplateResRef:R(''),Race:B(6),FirstName:T(`Stress ${area} ${i}`),LastName:T(''),Appearance_Type:W(6),Gender:B(i%2),Phenotype:I(0),PortraitId:W(96),Description:T('Authored moving multiplayer performance fixture'),Tag:S(`crowd_${area}_${i}`),Conversation:R(''),IsPC:B(0),FactionID:W(2),Disarmable:B(0),Subrace:S(''),Deity:S(''),Wings_New:D(0),Tail_New:D(0),SoundSetFile:W(0),Plot:B(1),IsImmortal:B(1),Interruptable:B(1),Lootable:B(0),NoPermDeath:B(1),BodyBag:B(0),StartingPackage:B(0),DecayTime:D(0),Appearance_Head:B(1+i%8),Color_Skin:B(1+i%7),Color_Hair:B(1+i%16),Color_Tattoo1:B(0),Color_Tattoo2:B(0),Str:B(12),Dex:B(12),Con:B(12),Int:B(10),Wis:B(10),Cha:B(10),WalkRate:I(7),NaturalAC:B(0),HitPoints:H(20),CurrentHitPoints:H(20),MaxHitPoints:H(20),refbonus:H(0),willbonus:H(0),fortbonus:H(0),GoodEvil:B(50),LawfulChaotic:B(50),ChallengeRating:F(1),CRAdjust:I(0),PerceptionRange:B(11),SkillList:L(Array.from({length:28},()=>record({Rank:B(0)}))),FeatList:empty(),TemplateList:empty(),SpecAbilityList:empty(),ClassList:L([record({Class:I(4),ClassLevel:H(1)},2)]),Equip_ItemList:empty()};
 for(const name of ['ArmorPart_RFoot','BodyPart_LFoot','BodyPart_RShin','BodyPart_LShin','BodyPart_LThigh','BodyPart_RThigh','BodyPart_Pelvis','BodyPart_Torso','BodyPart_Neck','BodyPart_RFArm','BodyPart_LFArm','BodyPart_RBicep','BodyPart_LBicep','BodyPart_RHand','BodyPart_LHand'])fields[name]=B(1);
 for(const name of ['BodyPart_Belt','BodyPart_RShoul','BodyPart_LShoul'])fields[name]=B(0);
 for(const name of ['ScriptHeartbeat','ScriptSpawn','ScriptOnNotice','ScriptSpellAt','ScriptAttacked','ScriptDamaged','ScriptDisturbed','ScriptEndRound','ScriptDialogue','ScriptRested','ScriptDeath','ScriptUserDefine','ScriptOnBlocked'])fields[name]=R(name==='ScriptHeartbeat'||name==='ScriptSpawn'?'dense_walk':'');
 return record(fields,4);
};
const placeable=(i,area)=>record({Tag:S(`prop_${area}_${i}`),LocName:T(i<48?'Stress brazier':'Stress chest'),Description:T('Authored stress prop'),TemplateResRef:R(''),Appearance:D(i<48?57:7+i%4),X:F(30+i%10*4.2),Y:F(29+Math.floor(i/10)*4.2),Z:F(0),Bearing:F(0),Static:B(0),Useable:B(1),HasInventory:B(0),Plot:B(1),HP:H(20),CurrentHP:H(20),Hardness:B(5),Faction:D(2),AnimationState:B(0),InventoryList:empty()},9);
const waypoint=area=>record({Appearance:B(1),Tag:S(`entry_${area}`),LocalizedName:T('Stress entry'),TemplateResRef:R(''),LinkedTo:S(''),Description:T(''),HasMapNote:B(0),MapNote:T(''),MapNoteEnabled:B(0),XPosition:F(50),YPosition:F(40),ZPosition:F(0),XOrientation:F(0),YOrientation:F(1)},5);
const trigger=area=>record({Tag:S(`transition_${area}`),TemplateResRef:R(''),LocalizedName:T('Stress area transition'),Type:I(1),Faction:D(2),Cursor:B(1),HighlightHeight:F(0),LinkedTo:S(`entry_${area==='a'?'b':'a'}`),LinkedToFlags:B(2),LoadScreenID:W(0),TrapFlag:B(0),XPosition:F(50),YPosition:F(20),ZPosition:F(0),XOrientation:F(0),YOrientation:F(0),ZOrientation:F(0),Geometry:L([[-2,-1],[2,-1],[2,1],[-2,1]].map(([x,y])=>record({PointX:F(x),PointY:F(y),PointZ:F(0)},3)))},1);
// TTR01 tile 50 joins south to west. A repeating 2x2 bend pattern matches
// every bank and keeps the central two columns and spawn route unchanged.
// ARE rows start at the south. The old linear index % 4 broke 40 joins.
const streamRows = [[0, 1], [2, 3]];
const streamOrientation = index => streamRows[Math.floor(index / 10) % 2][index % 2];
function areaData(key){return record({Tag:S(`dense_${key}`),Name:T(`Dense Performance ${key}`),ResRef:R(`dense_${key}`),Version:D(88),Flags:D(0),Creator_ID:I(0),ID:I(0),Comments:S('Entirely authored local performance fixture'),Expansion_List:empty(),Width:I(10),Height:I(10),Tileset:R('ttr01'),DayNightCycle:B(0),IsNight:B(0),SunAmbientColor:D(0x777777),SunDiffuseColor:D(0xdddddd),SunFogAmount:B(0),SunFogColor:D(0),SunShadows:B(1),MoonAmbientColor:D(0x777777),MoonDiffuseColor:D(0),MoonFogAmount:B(0),MoonFogColor:D(0),MoonShadows:B(0),LightingScheme:B(0),ShadowOpacity:B(50),ChanceRain:I(0),ChanceSnow:I(0),ChanceLightning:I(0),WindPower:I(0),PlayerVsPlayer:B(3),NoRest:B(0),LoadScreenID:W(0),OnEnter:R(''),OnExit:R(''),OnHeartbeat:R(''),OnUserDefined:R(''),Tile_List:L(Array.from({length:100},(_,i)=>record({Tile_ID:I(50),Tile_Orientation:I(streamOrientation(i)),Tile_Height:I(0),Tile_MainLight1:B(0),Tile_MainLight2:B(0),Tile_SrcLight1:B(0),Tile_SrcLight2:B(0),Tile_AnimLoop1:B(1),Tile_AnimLoop2:B(1),Tile_AnimLoop3:B(1)},1))) });}
function gitData(key){return record({AreaProperties:f(14,record({AmbientSndDay:I(0),AmbientSndNight:I(0),AmbientSndDayVol:I(0),AmbientSndNitVol:I(0),EnvAudio:I(0),MusicBattle:I(0),MusicDay:I(0),MusicNight:I(0),MusicDelay:I(0)},100)), 'Creature List':L(Array.from({length:48},(_,i)=>creature(i,key))), 'Placeable List':L(Array.from({length:80},(_,i)=>placeable(i,key))), 'Door List':empty(), 'Encounter List':empty(),List:empty(),SoundList:empty(),StoreList:empty(),TriggerList:L([trigger(key)]),WaypointList:L([waypoint(key)])});}
const ifo={Mod_ID:f(13,crypto.createHash('sha256').update('Authored dense performance module v1').digest().subarray(0,16)),Mod_MinGameVer:S('1.77'),Mod_Creator_ID:I(0),Mod_Version:D(3),Expansion_Pack:W(3),Mod_Name:T('Dense Performance'),Mod_Tag:S('DensePerf'),Mod_Description:T('Authored two-area local performance test'),Mod_IsSaveGame:B(0),Mod_CustomTlk:S(''),Mod_Entry_Area:R('dense_a'),Mod_Entry_X:F(50),Mod_Entry_Y:F(40),Mod_Entry_Z:F(0),Mod_Entry_Dir_X:F(0),Mod_Entry_Dir_Y:F(1),Mod_Expan_List:empty(),Mod_DawnHour:B(6),Mod_DuskHour:B(18),Mod_MinPerHour:B(2),Mod_StartMonth:B(6),Mod_StartDay:B(1),Mod_StartHour:B(13),Mod_StartYear:D(1372),Mod_XPScale:B(10),Mod_StartMovie:R(''),Mod_CutSceneList:empty(),Mod_GVar_List:empty(),Mod_Area_list:L(['a','b'].map(key=>record({Area_Name:R(`dense_${key}`)},6))),Mod_HakList:empty(),Mod_CacheNSSList:empty()};
for(const name of ['Mod_OnHeartbeat','Mod_OnModLoad','Mod_OnModStart','Mod_OnClientEntr','Mod_OnClientLeav','Mod_OnActvtItem','Mod_OnAcquirItem','Mod_OnUsrDefined','Mod_OnUnAqreItem','Mod_OnPlrDeath','Mod_OnPlrDying','Mod_OnPlrEqItm','Mod_OnPlrLvlUp','Mod_OnSpawnBtnDn','Mod_OnPlrRest','Mod_OnPlrUnEqItm','Mod_OnCutsnAbort','Mod_OnPlrChat'])ifo[name]=R('');
const entries=new Map([['module:2014',writeGff('IFO ',record(ifo))],['dense_walk:2010',randomWalkScript()]]);
ifo.Mod_OnPlrChat=R('dense_transfer');entries.set('module:2014',writeGff('IFO ',record(ifo)));entries.set('dense_transfer:2010',transferScript());
for(const key of ['a','b']){entries.set(`dense_${key}:2012`,writeGff('ARE ',areaData(key)));entries.set(`dense_${key}:2023`,writeGff('GIT ',gitData(key)));}
const count=entries.size,keys=160,resources=keys+count*24,data=resources+count*8,bytes=Buffer.alloc(data+[...entries.values()].reduce((n,b)=>n+b.length,0));bytes.write('MOD V1.0');bytes.writeUInt32LE(count,16);bytes.writeUInt32LE(160,20);bytes.writeUInt32LE(keys,24);bytes.writeUInt32LE(resources,28);let cursor=data;
for(const[i,[key,value]]of [...entries].entries()){const p=key.lastIndexOf(':');bytes.write(key.slice(0,p),keys+i*24,16,'ascii');bytes.writeUInt32LE(i,keys+i*24+16);bytes.writeUInt16LE(Number(key.slice(p+1)),keys+i*24+20);bytes.writeUInt32LE(cursor,resources+i*8);bytes.writeUInt32LE(value.length,resources+i*8+4);bytes.set(value,cursor);cursor+=value.length;}
const archive=parseErf(bytes);assert.equal(archive.entries.size,count);for(const[key,value]of archive.entries)if(!key.endsWith(':2010'))parseGff(value);
for(const directory of ['modules','nwm']){await fs.mkdir(path.join(home,directory),{recursive:true});await fs.writeFile(path.join(home,directory,directory==='modules'?'DensePerf.mod':'DensePerf.nwm'),bytes);}
const report={scope:'Entirely authored native-server stress module; installed models referenced, never copied',home,module:'DensePerf',port:5123,areas:2,tilesPerArea:100,creaturesPerArea:48,braziersPerArea:48,otherPlaceablesPerArea:32,sha256:crypto.createHash('sha256').update(bytes).digest('hex'),bytes:bytes.length,resources:[...entries.keys()]};
await fs.writeFile(reportFile,JSON.stringify(report,null,2)+'\n');console.log(JSON.stringify(report));
