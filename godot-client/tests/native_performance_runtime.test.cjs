const test=require('node:test'),assert=require('node:assert/strict'),fs=require('node:fs/promises'),path=require('node:path'),os=require('node:os');
const {selectPerformanceRuntime,resolveRenderThread,acceptedRenderCore}=require('../tools/native-performance-runtime.cjs');
test('standard delegates without touching a project or release package',async()=>{assert.equal(await selectPerformanceRuntime('missing.invalid'),null);assert.equal(await selectPerformanceRuntime(null,'standard'),null);});
test('invalid runtime rejects without filesystem access',async()=>{for(const value of ['','editor','release','VERIFIED-NATIVE',false,null])await assert.rejects(selectPerformanceRuntime('missing.invalid',value),/Invalid/);});
test('default thread selection emits no engine arguments',()=>assert.deepEqual(resolveRenderThread().arguments,[]));
test('safe and separate are exact engine arguments, not user flags',()=>{for(const mode of ['safe','separate'])assert.deepEqual(resolveRenderThread(mode).arguments,['--render-thread',mode]);});
test('thread selection rejects unsupported and malformed values',()=>{for(const value of ['','unsafe','Separate','--safe',false,null])assert.throws(()=>resolveRenderThread(value),/Invalid/);});
test('thread configuration is detached across calls',()=>{const a=resolveRenderThread('separate');a.arguments.length=0;a.requested='changed';assert.deepEqual(resolveRenderThread('separate').arguments,['--render-thread','separate']);});
test('missing or changed executable rejects without fallback or package use',async()=>{
 const root=await fs.mkdtemp(path.join(os.tmpdir(),'nwn-runtime-config-'));
 // The fixture is deliberately tiny, so wrong contents reject before hashing 90 MB.
 const file=path.join(root,'.tools/native-core/Godot_native_core_e_win64.exe');
 await assert.rejects(selectPerformanceRuntime(root,'verified-native'),/ENOENT/);await fs.mkdir(path.dirname(file),{recursive:true});await fs.writeFile(file,'untrusted tiny fixture');
 await assert.rejects(selectPerformanceRuntime(root,'verified-native'),/size changed/);
 // Remove only exact files/directories this fixture created, never an arbitrary tree.
 await fs.unlink(file);let directory=path.dirname(file);while(directory!==root){await fs.rmdir(directory);directory=path.dirname(directory);}await fs.rmdir(root);
});
const project=path.resolve(__dirname,'..');
const runtimeProof='tools/accepted-core-e-movement.json';
const coreEngineSha256='753b3e188068efaf865bda3abd6322ebe44e3a98ef2f5d199c8af1a78624c98b';
const movementKernelSha256='c240dda3648bcb3f51d955fe0e48eeee4d15a1cc2a8245556f9a4de80b507885';

test('tracked Core E movement pairing matches the ordinary render and standard override policies',async()=>{
 const descriptor=JSON.parse(await fs.readFile(path.join(project,runtimeProof),'utf8'));
 assert.equal(descriptor.engineSha256,coreEngineSha256);
 assert.equal(descriptor.nativeKernelSha256,movementKernelSha256);
 assert.equal(acceptedRenderCore().nativeKernelSha256,movementKernelSha256);
 assert.equal(descriptor.originalGameAssetsPacked,false);
 const expectedFlags=require('../systems/native_data/client_feature_registry.json').normalGameplayDefaults.acceptedNativeBundle.flags;
 assert.deepEqual(acceptedRenderCore().flags,expectedFlags);
 assert.equal(acceptedRenderCore().flags.length,16);
 const flags=require('../tools/native-client-flags.cjs'),normal=flags.resolvePerformanceOptions([],{env:{}});
 assert.equal(normal.runtime,'verified-native');
 assert.equal(normal.renderCore.engineSha256,coreEngineSha256);
 assert.deepEqual(normal.renderCore.flags,expectedFlags);
 const conservative=flags.resolvePerformanceOptions(['--performance-runtime=standard'],{env:{}});
 assert.equal(conservative.renderCore.enabled,false);
 assert.equal(conservative.requested['light-input-registry'].value,'script');
 const source=await fs.readFile(path.join(project,'tools/native-performance-runtime.cjs'),'utf8');
 assert.doesNotMatch(source,/spawn\(|exec\(|BrowserWindow|selectNativeRuntime\(/);
});

test('installed Core E and current movement DLL verify with explicit capabilities',async t=>{
 const artifacts=['.tools/native-core/Godot_native_core_e_win64.exe','.cache/native-kernel/nwn-particle-kernel.dll','.godot/global_script_class_cache.cfg'];
 for(const relative of artifacts){
  try{await fs.access(path.join(project,relative));}catch(error){
   if(error.code!=='ENOENT')throw error;
   t.skip('Installed runtime artifact is unavailable: '+relative);
   return;
  }
 }
 const result=await selectPerformanceRuntime(project,'verified-native');
 assert.equal(result.kind,'verified-native');
 assert.equal(result.executableSha256,coreEngineSha256);
 assert.equal(result.requiresProjectPath,true);
 assert.equal(result.directory,path.dirname(project));
 assert.equal(result.pack,undefined);
 assert.equal(result.sourceSignature,undefined);
 assert.ok(result.expectedCapabilities.some(c=>c.class==='NwnBuiltinLightInputRegistry'&&c.operations.join(',')==='0,1,2,3,4,6,8,9'));
 assert.equal(result.selectionEvidence.pathOverridesEnabled,true);
 assert.equal(result.selectionEvidence.revision,'verified-native-normal-bundle-e');
 assert.equal(result.selectionEvidence.referenceEngineDescriptor.relative,runtimeProof);
 assert.deepEqual(result.requiredProjectFiles.map(row=>row.relative),['project.godot','.godot/global_script_class_cache.cfg']);
 assert.ok(result.requiredProjectFiles.every(row=>/^[a-f0-9]{64}$/.test(row.sha256)));
 result.expectedCapabilities[0].methods.length=0;
 result.selectionEvidence.engineVersion.major=0;
 const second=await selectPerformanceRuntime(project,'verified-native');
 assert.equal(second.expectedCapabilities[0].methods.length,1);
 assert.equal(second.selectionEvidence.engineVersion.major,4);
});
