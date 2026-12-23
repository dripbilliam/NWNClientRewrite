// Exact accepted engine/native bundle selection; no scene/assets/credentials or subprocesses.
const fs=require('node:fs/promises'),{createReadStream}=require('node:fs'),path=require('node:path'),crypto=require('node:crypto');
const relative=".tools/native-core/Godot_native_core_e_atlas_feet_chain_win64.exe";
const sha256="b0c0789aa404215f1009a55ea118a1474622709a3c94b477b18b1e3f4a4d381b",bytes=91127296;
const proofRelative="tools/accepted-core-e-character-rig.json",proofSha256="2fa4c27ca6ea8acf1aa6e91bfbf9a1af214423107623d12ab36161f76cfca7e2";
const nativeSha256="d6ab6777375f14b2b793e88ee534f42f7c8e49a822916dac2ba0acbf9d7cfee9";
function guiRuntime(){return require('./alloy/gui-runtime.json');}
function resolveRenderThread(requested='default'){
 if(!['default','safe','separate'].includes(requested))throw Error('Invalid native render thread selection');
 return {requested,arguments:requested==='default'?[]:['--render-thread',requested],scope:'Engine argument only; actual rendering thread IDs are verified separately.'};
}
function acceptedRenderCore(lightInput="builtin",enabled=true,alloy=false){
 const typed=enabled&&lightInput==="builtin",typedFlags=new Set(["--light-input-read=typed","--light-input-proof=segments","--light-dictionary-read=single","--light-input-lifetime=guarded","--light-member-read=indices"]);
 const flags=enabled?["--particle-scene-boundary=native","--particle-scene-direct=pod","--particle-setup-boundary=bound","--particle-hot-parameters=bound","--visibility-chain-cache=epochs","--light-input-read=typed","--light-input-proof=segments","--light-pair-layer-repair=exact","--light-pair-filter=consumers","--pair-record-reuse=exact","--rig-skin-publisher=native","--skeleton-force-pass=once","--particle-resident-text=borrow","--particle-empty-clips=skip","--light-dictionary-read=single","--light-input-lifetime=guarded"].filter(flag=>typed||!typedFlags.has(flag)):[];
 return {version:3,enabled,typed,flags,engineSha256:enabled?(alloy?guiRuntime().sha256:sha256):null,nativeKernelSha256:alloy?guiRuntime().nativeKernelSha256:nativeSha256,policy:enabled?"accepted-normal-combined-e":"conservative-or-isolated",diagnosticTimers:false,scope:"Exact selected component bundle. Diagnostic timers OFF; explicit conservative and script-light choices retain their existing branches."};
}
async function selectPerformanceRuntime(project,requested='standard',alloy=false){
 if(!['standard','verified-native'].includes(requested))throw Error('Invalid native performance runtime');
 if(alloy && requested!=='verified-native')throw Error('Alloy requires the native GUI client. Remove the explicit engine override.');
 if(requested==='standard')return null;
 if(typeof project!=='string'||!project.trim())throw Error('Performance runtime requires a project path');
 // Retain the Core E proof as built. Pin both binaries of the current Alloy
 // client separately, since its kernel no longer contains the old light selector.
 const gui=alloy?guiRuntime():null;
 if(alloy && gui.baseSha256!==sha256)throw Error('Alloy GUI engine base differs');
 const expectedKernel=alloy?gui.nativeKernelSha256:nativeSha256;
 if(!/^[a-f0-9]{64}$/.test(expectedKernel))throw Error('Missing native kernel pin');
 const selected=alloy?gui:{relative,bytes,sha256};
 const resolved=path.resolve(project),executable=path.join(resolved,selected.relative),stat=await fs.stat(executable);
 if(!stat.isFile()||stat.size!==selected.bytes)throw Error('Verified native executable size changed');
 const digest=crypto.createHash('sha256');for await(const chunk of createReadStream(executable))digest.update(chunk);
 const actual=digest.digest('hex');if(actual!==selected.sha256)throw Error('Verified native executable SHA256 changed');
 const proof=await fs.readFile(path.join(resolved,proofRelative));
 if(crypto.createHash('sha256').update(proof).digest('hex')!==proofSha256)throw Error('Accepted native bundle proof changed');
 const artifact=JSON.parse(proof);if(artifact.engineSha256!==sha256||artifact.engineBytes!==bytes||artifact.nativeKernelSha256!==nativeSha256||artifact.originalGameAssetsPacked!==false)throw Error('Accepted native bundle proof differs');
 const nativeBytes=await fs.readFile(path.join(resolved,'.cache/native-kernel/nwn-particle-kernel.dll'));
 if(crypto.createHash('sha256').update(nativeBytes).digest('hex')!==expectedKernel)throw Error('Accepted native bundle DLL changed');
 const requiredProjectFiles=[];
 for(const name of ['project.godot','.godot/global_script_class_cache.cfg']){
  let data;try{data=await fs.readFile(path.join(resolved,name));}catch{throw Error('Verified native runtime requires current project file: '+name);}
  requiredProjectFiles.push({relative:name,bytes:data.length,sha256:crypto.createHash('sha256').update(data).digest('hex')});
 }
 return {kind:'verified-native',executable,directory:path.dirname(resolved),executableSha256:actual,requiresProjectPath:true,requiredProjectFiles,
  expectedCapabilities:[
   {class:'NwnBuiltinLightInputRegistry',parent:'RefCounted',instantiable:true,methods:[{name:'dispatch',arguments:2,returns:'Dictionary'}],operations:[0,1,2,3,4,6,8,9]},
   {class:'NwnParticleSceneSnapshot',parent:'RefCounted',methods:[{name:'snapshot_nodes',arguments:2,static:true},{name:'abi_version',arguments:0,static:true}],abiVersions:{abi_version:1}},
   {class:'NwnParticleSceneBoundary',parent:'RefCounted',methods:[{name:'abi_version',arguments:0,static:true},{name:'eligibility_flags',arguments:1,static:true},{name:'global_transform',arguments:1,static:true},{name:'pose_status',arguments:0,static:true},{name:'direct_abi_version',arguments:0,static:true}],abiVersions:{abi_version:1,direct_abi_version:1}},
   {class:'NwnRigSkinPublisher',parent:'RefCounted',instantiable:true,methods:[{name:'abi_version',arguments:0,static:true},{name:'configure',arguments:1},{name:'publish',arguments:0},{name:'remap_skin_indices',arguments:2,static:true,returns:'PackedInt32Array'},{name:'take_continuation',arguments:0,returns:'Dictionary'},{name:'inspect',arguments:0,returns:'Dictionary'}],abiVersions:{abi_version:2}},
   {class:'NwnFrameProbe',parent:'RefCounted',methods:[{name:'feature_totals',arguments:0,static:true,returns:'Dictionary'}]},
   {class:'NwnFramePacing',parent:'RefCounted',methods:[{name:'snapshot',arguments:1,static:true,returns:'Dictionary'}]},
   {class:'NwnParticleShadowAtlas',parent:'Object',methods:[{name:'snapshot',arguments:1,static:true,returns:'Dictionary'},{name:'light_resource_id',arguments:1,static:true}]}
  ],
  selectionEvidence:{nativeKernelSha256:expectedKernel,sourceClosure:artifact.engineBuildProof,revision:alloy?'verified-native-core-e-alloy-gui':'verified-native-normal-bundle-e-shadow-atlas-rig',...(alloy?{guiRuntime:gui}:{}),verification:'Exact engine/native SHA256, engine byte count and accepted component proof',executableBytes:selected.bytes,sourceCommit:'ed1daf0bf001b61586d9930840f2f1394092c079',engineVersion:{major:4,minor:7,patch:2,status:'stable',build:'custom_build',hash:'unknown'},pathOverridesEnabled:true,sourcePolicy:'Caller current project supplied with --path and --script; normal-preset validation remains distinct from installed promotion',particleExtensionPolicy:'Exact selected executable and native kernel with compiled movement and world effects',referenceEngineDescriptor:{relative:proofRelative,sha256:proofSha256}}
 };
}
module.exports={selectPerformanceRuntime,resolveRenderThread,acceptedRenderCore};
