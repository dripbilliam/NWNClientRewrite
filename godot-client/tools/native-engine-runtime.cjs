// Launch selection and file verification only. No model, texture, particle,
// world decoding or render staging is allowed in this protocol-side helper.
const fs=require('node:fs/promises'),{createReadStream}=require('node:fs'),path=require('node:path'),crypto=require('node:crypto');
async function digest(file){const hash=crypto.createHash('sha256');for await(const chunk of createReadStream(file))hash.update(chunk);return hash.digest('hex');}
// A receiver protocol is admitted only for the exact verified patch/executable pair.
const stockSecondStoryPatch='616dc4ca4695e1e3452010c4fd20c0991d85b780ec9ca8c932c392f6129c04d9';
const stockSecondStoryExecutable='c2a2ced7276e466a1718e0d228973b9a04d3ba1dc0e07e879d4e5721405a3867';
// The 4x Vulkan profile is compiled into this image. Its startup gate stays off
// until the scene owner can control which physical depth attachments adopt it.
const stockJointRecipe='a5c890c9beddb48fd366f81c051260ad59e91f4edb72e2c373db13f59f196a75';
const stockJointExecutable='05fcead478157ebb6d2124678553f4414536981f12c347de7a1cb0c9c4351640';
const stockJointPatches=[{"file":"native/engine_patches/stock-vulkan-4x-depth-profile.patch","sha256":"48557495abf3dad6243514a7085ff49e7f8a3e2987912958ebaf8f72c46d22cf"},{"file":"native/engine_patches/stock-ordered-shadow-phases.patch","sha256":"90e8ab6d2262a98c8075f3b911d9cd60b159c57f5bedec065544f28d6f4e58f3"},{"file":"native/engine_patches/stock-shadow-mesh-module.patch","sha256":"58e6c6c5769722c47a39c05eaad97e8376c6a995c8239be0d1e7739eec9482c6"}];
const scopedAoRecipe='8bcdbc1c0c4d8883d6bc2747404edbbb8a3cc402a13700cab5698d53b58d704f';
const scopedAoExecutable='c93a2968df7a3447c799e91cb0f1b8361b5feee42ce99e3b452ad319d210df04';
const scopedAoPatch={file:'native/engine_patches/stock-vulkan-scoped-ao-depth.patch',sha256:'520983d57b15c9ae5299749741535a0fa255d0806adc62e56dc1fe5583c9c904'};
const waterAoRecipe='e2e9e24366f7484b461a4c7d49c577dd078fe1b79f8fcf59e165018e4c6bc83b';
const waterAoExecutable='cc074d4bd698383839aa2386f57d1d5a547ff827ebe0c6cb9b9b10c62fbb6b3f';
const waterAoPatch={file:'native/engine_patches/stock-vulkan-msaa-water-and-actor-ao.patch',sha256:'72e4ee459b23a90089f28f82b938d673c9ae99a80a6c5d14af22a4a443fb4511'};
const compositeAoRecipe='acf3a2e4269894e9dab53649072fd2aa39e773b5a9e9b4e0feecfaabf7a2cb9c';
const compositeAoExecutable='10183106dc89573ebd22a61ae0c3ad4ef210ae38847724439a5336ad3754e01a';
const compositeAoPatch={"file":"native/engine_patches/stock-vulkan-ao-grass-water-keyhole.patch","sha256":"90433f7ff0a077b7bd9d208775c42b21069a46831386b3d5e17ba590ec80895e"};
async function stockJointCapabilities(project,recipe,recipeSha256,executableSha256){
 const compositeAo=recipeSha256===compositeAoRecipe&&executableSha256===compositeAoExecutable;
 const waterAo=compositeAo||(recipeSha256===waterAoRecipe&&executableSha256===waterAoExecutable);
 const scoped=waterAo||(recipeSha256===scopedAoRecipe&&executableSha256===scopedAoExecutable);
 const joint=recipeSha256===stockJointRecipe&&executableSha256===stockJointExecutable;
 if(!scoped&&!joint)return {};
 const patches=scoped?[...stockJointPatches,scopedAoPatch]:stockJointPatches;
 if(waterAo)patches.push(waterAoPatch);
 if(compositeAo)patches.push(compositeAoPatch);
 for(const {file,sha256} of patches){
  if(!recipe.patches?.some(row=>row.file===file&&row.sha256===sha256))return {};
  try{
   const patch=await fs.readFile(path.join(project,file),'utf8');
   if(crypto.createHash('sha256').update(patch.replace(/\r\n/g,'\n')).digest('hex')!==sha256)return {};
  }catch{return {};}
 }
 return{stockSecondStoryAbi:2,stockOrderedShadowAbi:1,stockRendererPatchFiles:patches.map(row=>row.file),
  ...(scoped?{stockAoRawViewAbi:2}:{stockAoRawCompiledAbi:1}),
  ...(waterAo?{stockWaterMsaaAbi:1,stockAoOpaqueActors:true}:{}),
  ...(compositeAo?{stockAoCombinedDrawAbi:1}:{})};
}
function stockSecondStoryAbi(recipe,executableSha256){
 return executableSha256===stockSecondStoryExecutable&&recipe.patches?.some(row=>row.sha256===stockSecondStoryPatch)?2:0;
}
async function selectInstalledNativeRuntime(project,portable=false){
 const recipe=await fs.readFile(path.join(project,'client-runtime-lock.json'),'utf8');
 const recipeSha256=crypto.createHash('sha256').update(recipe.replace(/\r\n/g,'\n')).digest('hex');
 const directory=portable?path.resolve(project,'../engine'):path.join(project,'.tools','client-runtime',recipeSha256);
 const executable=path.join(directory,'Godot_client_win64.exe'),buildReceipt=path.join(directory,'runtime.json');
 let build;
 try{build=JSON.parse(await fs.readFile(buildReceipt,'utf8'));}
 catch(error){
  if(error.code==='ENOENT')throw Error(portable?'The bundled engine is missing. Extract the full ZIP.':'The standard client engine is missing. Run godot-client/tools/setup.ps1.');
  throw error;
 }
 if(build.kind!=='native-client-runtime'||build.recipeSha256!==recipeSha256||!/^[a-f0-9]{64}$/.test(build.executableSha256)||
  await digest(executable)!==build.executableSha256)throw Error('Installed client engine does not match its build receipt.');
 const parsed=JSON.parse(recipe);
 const joint=await stockJointCapabilities(project,parsed,recipeSha256,build.executableSha256);
 return {kind:'client',executable,directory:path.dirname(project),executableSha256:build.executableSha256,requiresProjectPath:true,buildReceipt,recipeSha256,stockSecondStoryAbi:stockSecondStoryAbi(parsed,build.executableSha256),...joint};
}
async function selectCxReviewRuntime(project){
 const stage=path.join(project,'.cache/native-font-atlas/cx-font-preflight-v1');
 const buildReceipt=path.join(stage,'build.json'),buildReceiptSha256='7b76dc7bd9c449a42ae1be5a25ae357dd74e93b48329d863df3b3ef2905c2754';
 const executable=path.join(stage,'source/bin/godot.windows.template_release.x86_64.exe'),executableSha256='29fd276a6dc7cd8a647ac89b31614625e820e02a62747e41b52fe2e7c14c1766';
 const bytes=await fs.readFile(buildReceipt);
 if(crypto.createHash('sha256').update(bytes).digest('hex')!==buildReceiptSha256)throw Error('CX review engine build receipt changed');
 const build=JSON.parse(bytes);
 if(build.success!==true||build.exitCode!==0||build.executableSha256!==executableSha256||path.resolve(build.executable)!==path.resolve(executable)||await digest(executable)!==executableSha256)throw Error('CX review engine differs from the verified build');
 return{kind:'review-cx',executable,directory:path.dirname(project),executableSha256,requiresProjectPath:true,buildReceipt,buildReceiptSha256};
}
async function selectRigApplyReviewRuntime(project){
 const stage=path.join(project,'.cache/native-140fps/render-agent/engine-rd-nwn-rig-apply-release-b');
 const buildReceipt=path.join(stage,'patched.receipt.json');
 const buildReceiptSha256='d2f949263d9249af9654f5e4bda62e529a36f810d785e3d697d9e1629649dd70';
 const executable=path.join(stage,'Godot_rig_apply_patched.exe');
 const executableSha256='e18349d0080c4d95df135d5401cfa01ad2d3d280b59f260a809fff3ddc2643b6';
 const bytes=await fs.readFile(buildReceipt);
 if(crypto.createHash('sha256').update(bytes).digest('hex')!==buildReceiptSha256)throw Error('Rig review build receipt changed');
 const build=JSON.parse(bytes);
 if(build.buildExitCode!==0||build.sourceState!=='patched'||path.resolve(build.executable)!==path.resolve(executable)||
  build.executableSha256!==executableSha256||await digest(executable)!==executableSha256)throw Error('Rig review engine differs from the verified build');
 return{kind:'review-rig-apply',executable,directory:path.dirname(project),executableSha256,requiresProjectPath:true,buildReceipt,buildReceiptSha256};
}
async function selectNativeRuntime(project,kind='editor',selection,useInstalledClient=false,portable=false){
 if(!['editor','release','review-cx','review-rig-apply'].includes(kind))throw Error('Invalid native engine runtime');
 if(kind==='review-rig-apply'){
  if(selection)throw Error('Rig review runtime uses its fixed build receipt');
  return selectRigApplyReviewRuntime(project);
 }
 if(kind==='review-cx'){
  if(selection)throw Error('CX review runtime uses its fixed build receipt');
  return selectCxReviewRuntime(project);
 }
 if(kind==='editor'){
  if(selection)throw Error('Editor runtime does not take a release package');
  if(useInstalledClient)return selectInstalledNativeRuntime(project,portable);
  const executable=path.join(project,'.tools/Godot_v4.7.2-stable_win64.exe');
  return{kind,executable,directory:path.dirname(project),executableSha256:await digest(executable)};
 }
 if(!selection)throw Error('Release runtime requires a prepared package');
 const info=JSON.parse(await fs.readFile(selection,'utf8'));
 if(info.kind!=='native-release-package'||!/^[a-f0-9]{64}$/.test(info.sourceSignature)||!/^[a-f0-9]{64}$/.test(info.packSha256)||info.originalGameAssetsPacked!==false)throw Error('Invalid prepared release runtime receipt');
 const directory=path.join(project,'.cache/release-tests',info.sourceSignature.slice(0,16),'project');
 const executable=path.join(directory,'NwnReleaseTest.exe'),pack=path.join(directory,'NwnReleaseTest.pck');
 for(const [actual,expected]of [[info.directory,directory],[info.executable,executable],[info.pack,pack],[selection,path.join(directory,'runtime.json')]])if(path.resolve(actual).toLowerCase()!==path.resolve(expected).toLowerCase())throw Error('Release package escaped its authored cache stage');
 const executableSha256=await digest(executable);
 const installed=await selectInstalledNativeRuntime(project);
 if(executableSha256!==installed.executableSha256||await digest(pack)!==info.packSha256)throw Error('Prepared release executable or pack changed');
 return{kind,executable,directory,executableSha256,pack,packSha256:info.packSha256,sourceSignature:info.sourceSignature,receipt:info.receipt,buildReceipt:installed.buildReceipt,recipeSha256:installed.recipeSha256,stockSecondStoryAbi:installed.stockSecondStoryAbi,
  ...(installed.stockOrderedShadowAbi===1?{stockOrderedShadowAbi:1,stockRendererPatchFiles:installed.stockRendererPatchFiles}:{}),
  ...(installed.stockAoRawCompiledAbi===1?{stockAoRawCompiledAbi:1}:{}),
  ...(installed.stockAoRawViewAbi===2?{stockAoRawViewAbi:2}:{}),
  ...(installed.stockWaterMsaaAbi===1?{stockWaterMsaaAbi:1}:{}),
  ...(installed.stockAoOpaqueActors===true?{stockAoOpaqueActors:true}:{}),
  ...(installed.stockAoCombinedDrawAbi===1?{stockAoCombinedDrawAbi:1}:{})};
}
module.exports={selectNativeRuntime};
