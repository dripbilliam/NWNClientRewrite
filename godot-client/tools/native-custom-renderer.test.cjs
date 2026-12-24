const test=require('node:test');
const assert=require('node:assert/strict');
const fs=require('node:fs');
const path=require('node:path');
const {validateHostOptions,resolvePerformanceOptions}=require('./native-client-flags.cjs');
const {resolveNativeRenderConfiguration}=require('./native-render-configuration.cjs');

test('old renderer selectors cannot bypass the Alloy startup path',()=>{
 const launcher=fs.readFileSync(path.join(__dirname,'../join-native.ps1'),'utf8');
 const publicLauncher=fs.readFileSync(path.join(__dirname,'../join-arelith.ps1'),'utf8');
 assert.doesNotMatch(launcher,/CustomRenderer|DenseRendererCheck|custom-renderer|dense-renderer-trial/);
 assert.match(publicLauncher,/join-native\.ps1/);
 const entry=fs.readFileSync(path.join(__dirname,'../native_session_world.gd'),'utf8');
 const live=fs.readFileSync(path.join(__dirname,'../native_live_world.gd'),'utf8');
 assert.doesNotMatch(entry,/tools\/custom-renderer\/|--dense-renderer-check/);
 assert.match(live,/args\.has\("dense-renderer-check"\)/);
 assert.ok(fs.existsSync(path.join(__dirname,'alloy/live_map_check.gd')));
 for(const name of ['run.ps1','live_check.gd','terrain_reader.gdextension','admitted_world.gd'])
  assert.equal(fs.existsSync(path.join(__dirname,'custom-renderer',name)),false,name);
 assert.doesNotMatch(publicLauncher,/StagedRenderer|local-host\.cjs/);
 for(const flag of ['--custom-renderer','--dense-renderer-trial','--dense-renderer-check','--renderer=godot']){
  assert.throws(()=>validateHostOptions([flag]),/Unknown/);
  assert.throws(()=>validateHostOptions(['--alloy-renderer',flag]),/Unknown/);
 }
});

test('the inventory uses CX without the retired backpack selector',()=>{
 const launcher=fs.readFileSync(path.join(__dirname,'../join-native.ps1'),'utf8');
 assert.doesNotMatch(launcher,/CombinedBackpack|combined-backpack/);
 for(const flag of ['--combined-backpack','--combined-backpack=on','--combined-backpack=off']){
  for(const parser of [validateHostOptions,resolvePerformanceOptions])
   assert.throws(()=>parser([flag]),/Retired Godot inventory option/);
 }
});

test('Alloy accepts loading selections without Godot scenery batching',()=>{
 const {resolveNativeLoadingPipeline}=require('./native-loading-pipeline.cjs');
 const launcher=fs.readFileSync(path.join(__dirname,'../join-native.ps1'),'utf8');
 assert.match(launcher,/\[ValidateSet\('ordinary','streamed'\)\]\[string\]\$LoadingPipeline/);
 const {features}=require('../systems/native_data/client_feature_registry.json');
 assert.deepEqual(features.find(row=>row.name==='loading-pipeline').choices,['ordinary','packed','streamed']);
 assert.equal(features.some(row=>['static-scenery','base-scenery-draw','native-draw-cache','native-draw-cache-gib'].includes(row.name)),false);
 assert.doesNotMatch(launcher,/NativeDrawCache|NativeCacheGiB/i);
 assert.match(launcher,/\[switch\]\$SharedAnimationPreparation,/);
 for(const parse of [validateHostOptions,resolvePerformanceOptions,resolveNativeLoadingPipeline]){
  for(const option of ['static-scenery=merged','static-scenery=batched','base-scenery-draw=merged','native-draw-cache','native-draw-cache=prepared','native-draw-cache-gib=25'])
   assert.throws(()=>parse(['--'+option]),/Retired Godot scenery option/);
  for(const value of ['static-merged','base-merged','merged'])
   assert.throws(()=>parse(['--loading-pipeline='+value]),/Invalid .*loading[ -]pipeline/);
 }
 assert.deepEqual(resolveNativeLoadingPipeline([]).arguments,[]);
 assert.deepEqual(resolveNativeLoadingPipeline(['--loading-pipeline=packed']).arguments,['--model-template=packed']);
 const streamed=['--loading-pipeline=streamed'];
 validateHostOptions(streamed);
 assert.deepEqual(resolveNativeLoadingPipeline(streamed).arguments,[
  '--base-scenery-owner=retained','--base-scenery-templates=retained','--base-scenery-template-probe=ready',
  '--base-scenery-admission=timed','--base-scenery-stream=continuous','--model-template=recipe'
 ]);
});

test('retired Godot light options cannot be requested',()=>{
 for(const option of ['light-input-registry=builtin','light-input-registry=script','light-input-read=typed',
   'light-input-proof=segments','light-pair-layer-repair=exact','light-pair-filter=consumers',
   'light-dictionary-read=single','light-input-lifetime=guarded','light-member-read=indices']){
  for(const parser of [validateHostOptions,resolvePerformanceOptions])
   assert.throws(()=>parser(['--'+option]),/Retired Godot light option/);
 }
});

test('the Alloy launcher preserves the ordinary runtime and explicit shadow budget',()=>{
 for(const renderer of [[],['--alloy-renderer']]){
  const args=['--local-only','--server=127.0.0.1:5123',...renderer,'--native-shadow-lights=4'];
  const runtime=resolvePerformanceOptions(args);
  assert.equal(runtime.runtime,'verified-native');
  assert.equal(runtime.renderCore.enabled,true);
  assert.equal(Object.hasOwn(runtime.renderCore,'typed'),false);
  assert.equal(runtime.nativeArguments.some(flag=>flag.startsWith('--light-')),false);
  assert.deepEqual(runtime.engineArguments,['--render-thread','separate']);
  const config=resolveNativeRenderConfiguration({arg:name=>args.find(v=>v.startsWith('--'+name+'='))?.split('=')[1]});
  assert.equal(config.summary.point_shadow_lights,4);
  assert.deepEqual(config.arguments,['--native-shadow-lights=4']);
  assert.equal(config.summary.point_shadow_source,'argument');
 }
 const ordinary=resolveNativeRenderConfiguration();
 assert.deepEqual(ordinary.arguments,[]);
 assert.equal(Object.hasOwn(ordinary.summary,'point_shadow_default'),false);
 assert.equal(ordinary.summary.point_shadow_source,'CX profile');
 assert.equal(Object.hasOwn(ordinary.summary,'point_shadow_lights'),false);
 assert.equal(ordinary.summary.engine,'alloy');
 assert.equal(ordinary.summary.shadow_selection,'CX Alloy');
 assert.equal(resolveNativeRenderConfiguration({headless:true}).summary.engine,'none');
 for(const value of ['0','1','2','3','4']){
  const config=resolveNativeRenderConfiguration({arg:name=>name==='native-shadow-lights'?value:undefined});
  assert.equal(config.summary.point_shadow_lights,Number(value));
  assert.ok(config.arguments.includes('--native-shadow-lights='+value));
 }
 for(const value of ['','-1','5','8','1.5']){
  assert.throws(()=>resolveNativeRenderConfiguration({arg:name=>name==='native-shadow-lights'?value:undefined}),/Invalid native point-shadow limit/);
 }

 assert.deepEqual(ordinary.arguments,[]);
 const env={NWN_NATIVE_SHADOW_LIGHTS:'3'};
 const fromEnvironment=resolveNativeRenderConfiguration({env});
 assert.deepEqual(fromEnvironment.arguments,['--native-shadow-lights=3']);
 assert.equal(fromEnvironment.summary.point_shadow_source,'environment');
 assert.deepEqual(resolveNativeRenderConfiguration({arg:name=>name==='native-shadow-lights'?'0':undefined,env}).arguments,['--native-shadow-lights=0']);
});

test('Graphical menu and live launches ignore old renderer defaults and reject explicit overrides',()=>{
 const stale={NWN_NATIVE_LIGHTING:'godot',NWN_NATIVE_LIGHT_HISTORY:'1',NWN_NATIVE_SURFACE_OUTPUT:'false',NWN_NATIVE_MAX_LIGHTS:'128',
  NWN_NATIVE_POSTPROCESS_MASK:'29',NWN_NATIVE_GAMMA:'64',NWN_PARTICLE_PRESENTATION:'shared',NWN_PARTICLE_LIGHTING:'pooled'};
 for(const args of [[],['--public-servers'],['--menu-check'],['--local-only','--server=127.0.0.1:5135','--alloy-renderer','--alloy-live-trial','--native-shadow-lights=4','--detailed-profiling=off']]){
  validateHostOptions(args);
  const arg=name=>args.find(v=>v.startsWith('--'+name+'='))?.split('=')[1];
  const config=resolveNativeRenderConfiguration({arg,env:stale,isolated:args.includes('--menu-check')});
  assert.deepEqual(config.arguments,args.includes('--alloy-live-trial')?['--native-shadow-lights=4']:[]);
  assert.deepEqual(config.environment,{});
  for(const name of ['lighting','light_history','maximum_lights','surface_output','particle_presentation','particle_lighting','particle_soft_depth','postprocess','gamma'])
   assert.equal(Object.hasOwn(config.summary,name),false);
 }
 const obsolete={'render-profile':'gameplay','native-lighting':'enhanced','native-light-history':'1','native-max-lights':'32','native-surface-output':'true',
  'native-postprocess-mask':'29','native-postprocess-midpoint':'0.4','native-postprocess-intensity':'0.15','native-postprocess-vibrance':'0.7',
  'particle-presentation':'cx','particle-lighting':'pooled','particle-soft-depth':'off','native-gamma':'1','light-fade-view':'script'};
 for(const [key,value] of Object.entries(obsolete)){
  assert.throws(()=>validateHostOptions(['--'+key+'='+value]),/headless/);
  assert.throws(()=>resolveNativeRenderConfiguration({arg:name=>name===key?value:undefined}),/headless/);
 }
 const headless=['--native-headless',...Object.entries(obsolete).map(([key,value])=>'--'+key+'='+value)];
 validateHostOptions(headless);
 const fixture=resolveNativeRenderConfiguration({headless:true,arg:name=>obsolete[name]});
 assert.ok(fixture.arguments.includes('--native-lighting=enhanced'));
 assert.ok(fixture.arguments.includes('--light-fade-view=script'));
 assert.ok(fixture.arguments.includes('--native-gamma=1'));
 assert.equal(fixture.environment.NWN_PARTICLE_PRESENTATION,'cx');
});

test('Retired lobby probes cannot request a private peer or hold current chooser admission',()=>{
 const read=name=>fs.readFileSync(path.join(__dirname,name),'utf8');
 const host=read('native-session-host.cjs'),bootstrap=read('native-session-bootstrap.cjs'),launcher=read('../join-native.ps1');
 assert.doesNotMatch(launcher,/LobbyPagesCheck|LocalDeleteCheck/);
 assert.doesNotMatch(bootstrap,/--action-lobby-pages-check/);
 assert.doesNotMatch(host,/actionLobbyPagesCheck|actionLocalDeleteCheck|lobbyParticipant|native-local-delete-proof|native-lobby-pages-proof/);
 for(const option of ['--action-lobby-pages-check','--action-local-delete-check']){
  assert.throws(()=>validateHostOptions(['--action-check',option]),/Unknown/);
  assert.throws(()=>validateHostOptions(['--action-check',option],undefined,false),/Unknown/);
 }
 validateHostOptions(['--action-check','--action-local-vault-check']);
 validateHostOptions(['--action-check','--action-barter-check','--action-players-check']);
 assert.match(host,/if\(connectTrial\)throw Error\('Unexpected character mutation during isolated cancellation checks'\);\s*await lobby\.refreshLocal\(message\)/);
 assert.match(host,/verifiedLobbyPages\(p\./);
});
function completeTrial(custom=true){
 const particles=()=>({custom,enabled:true,members:336,draws:30,vertices:9600,generation:12,...(custom?{rgb_pixels:1024}:{})});
 const grass=()=>({enabled:true,mode:2,density:1,...(custom?{rgb_pixels:10000}:{})});
 const visits=[1,2].map(connection=>({connection,disabled_3d:custom,particles:particles(),grass:grass(),
  ...(custom?{draw:{tiles:100,placeables:80,draws:90,actors:49,actor_parts:120,player:true,particle_stream:true,grass_draws:8,grass_vertices:2400}}:{})}));
 visits[0].walk={success:true,frames:30,server_distance:1.5,display_distance:1.48};
 visits[0].orbit={success:true,frames:120,changed_frames:118,peak_degrees:54,end_degrees:0.1,wall_ms:{mean:10,p95:13,p99:14}};
 visits[0].busy={success:true,frames:120,moving_frames:123,server_distance:3,display_distance:2.99,peak_degrees:53,end_degrees:1,
  instances_min:128,instances_max:128,shadow_min:4,shadow_max:4,particle_members:336,particle_draws:3500,
  particle_vertices:1000000,particle_generations:120,wall_ms:{mean:15,p95:20,p99:25}};
 const tab={success:true,cleared:true,eligible:8,marked:7,owners:6,parts:35,...(custom?{rgb_pixels:750,rejected_stale:true}:{})};
 visits[0].interaction={success:true,picked:43,hovered:43,examined:43,parts:3,cleared:true,tab,...(custom?{rgb_pixels:500,rejected_stale:true}:{})};
 Object.assign(visits[0],{epoch:1,area_id:23});
 Object.assign(visits[1],{epoch:3,area_id:23});
 visits[0].travel={success:true,connection:1,epoch:2,area_id:24,disabled_3d:custom,particles:particles(),grass:grass(),...(custom?{draw:{...visits[0].draw}}:{})};
 for(const visit of [...visits,visits[0].travel]){
  visit.controlled_id=40+visit.connection;
  visit.map={success:true,scope:[visit.epoch,visit.area_id,visit.controlled_id],view:52,prior_view:-1,tiles:16,explored:16,marker:true};
 }
 return {success:true,clean_exit:true,protocol_finish_ack:true,workers_remaining:0,...(custom?{custom_renderer:true}:{}),
  dense_renderer_check:{success:true,step:'disconnected',screen:1,custom,visits}};
}
function measuredTrial(custom, matchedFrames=120, mean=15, instances=128, other=127){
 const denseRendererCheck=completeTrial(custom).dense_renderer_check;
 const first=denseRendererCheck.visits[0];
 Object.assign(first,{width:1280,height:800,vsync:0,max_fps:160,focused:false,
  shadow_budget:{active:4,selected:Array.from({length:4},()=>({visible:true,admitted:true,shadow_enabled:true}))}});
 const times=(frames,value)=>{
  const row={frames,viewport_cpu_samples:frames,viewport_gpu_samples:frames,world_samples:frames};
  for(const key of ['wall','viewport_cpu','viewport_gpu','prepare','admission','actor','actor_match','world_cpu','world_gpu'])
   row[key+'_ms']={mean:value,p95:value+2,p99:value+10};
  return row;
 };
 for(const phase of [first,first.walk,first.orbit,first.busy]){
  const group={instances,emitters:336,admitted_lights:32,shadows:4};
  const loads=matchedFrames===120?[{...group,frames:120}]:[
   {...group,...times(matchedFrames,mean+1)},{...group,instances:other,...times(120-matchedFrames,mean-1)}];
  Object.assign(phase,times(120,mean),{shadow_min:4,shadow_max:4,loads});
 }
 return {success:true,nativeExit:0,denseRendererCheck,renderConfiguration:{maximum_lights:32,point_shadow_lights:4},
  performanceConfiguration:{runtime:'verified-native',renderThread:'separate'}};
}

test('comparison reports full and matched medians without substituting smaller populations',()=>{
 const {readRun,compare}=require('./custom-renderer/compare_dense.cjs');
 const result=compare([readRun(measuredTrial(true,60,13),'a'),readRun(measuredTrial(true,120,18),'b'),
  readRun(measuredTrial(true,59,22),'c'),readRun(measuredTrial(false,25,10),'d')]);
 const {custom,godot}=result.byRenderer;
 assert.equal(custom.walk.included,2);
 assert.equal(custom.walk.runs,3);
 assert.equal(custom.walk.full.wall_ms.mean,18);
 assert.deepEqual(custom.walk.matched.wall_ms,{mean:16,p95:18,p99:26});
 assert.equal(godot.walk.matched,null);
 assert.equal(godot.walk.full.wall_ms.mean,10);
 assert.equal(result.samples[2].phases.walk.included,false);
});

test('comparison selects 128 by default and keeps 129 timings separate for both clients',()=>{
 const {readRun,compare,parseArgs}=require('./custom-renderer/compare_dense.cjs');
 const files=['custom.json','godot.json'];
 assert.deepEqual(parseArgs(files),{instances:128,files});
 const hosts=[measuredTrial(true,60,16,128,129),measuredTrial(false,60,10,128,129)];
 const select=instances=>compare(hosts.map((host,i)=>readRun(host,files[i],instances)));
 assert.deepEqual(select(),select(128));
 for(const instances of [128,129]){
  assert.deepEqual(parseArgs(['--instances='+instances,...files]),{instances,files});
  const result=select(instances);
  assert.equal(result.instances,instances);
  for(const [name,mean] of [['custom',16],['godot',10]]){
   for(const phase of Object.values(result.byRenderer[name])){
    assert.equal(phase.full.wall_ms.mean,mean);
    assert.equal(phase.matched.wall_ms.mean,instances===128?mean+1:mean-1);
   }
  }
  const separate=compare([readRun(measuredTrial(true,120,16,128),'custom',instances),
   readRun(measuredTrial(false,120,10,129),'godot',instances)]);
  const [present,missing]=instances===128?['custom','godot']:['godot','custom'];
  assert.equal(separate.byRenderer[present].walk.included,1);
  assert.equal(separate.byRenderer[missing].walk.matched,null);
  assert.equal(separate.byRenderer[missing].walk.included,0);
 }
});

test('comparison rejects invalid or mixed instance requests',()=>{
 const {readRun,compare,parseArgs}=require('./custom-renderer/compare_dense.cjs');
 const custom=measuredTrial(true),godot=measuredTrial(false);
 for(const instances of [127,130,129.5,'129',null])
  assert.throws(()=>readRun(custom,'custom',instances),/128 or 129/);
 for(const flags of [['--instances=127'],['--instances=129.0'],['--instances'],['--instances=128','--instances=129']])
  assert.throws(()=>parseArgs(flags),/--instances/);
 assert.throws(()=>compare([readRun(custom,'custom'),readRun(godot,'godot',129)]),/Cannot mix/);
});

test('comparison rejects crashes, missing samples, changed budgets and unmatched settings',()=>{
 const {readRun,compare}=require('./custom-renderer/compare_dense.cjs');
 for(const change of [h=>h.success=false,h=>h.nativeExit=1,h=>h.denseRendererCheck.visits[0].walk.world_samples--,
  h=>h.denseRendererCheck.visits[0].busy.shadow_min=3,h=>h.denseRendererCheck.visits[0].orbit.loads[0].frames--,
  h=>h.denseRendererCheck.visits[0].viewport_cpu_samples--,
  h=>h.denseRendererCheck.detailed_profiling=true,
  h=>h.performanceConfiguration.requested={'detailed-profiling':{value:'on'}}]){
  const h=measuredTrial(true);change(h);
  assert.throws(()=>readRun(h,'invalid'));
 }
 const custom=readRun(measuredTrial(true),'custom');
 const other=measuredTrial(false);
 other.denseRendererCheck.visits[0].width=960;
 assert.throws(()=>compare([custom,readRun(other,'other')]),/Different client settings/);
 assert.throws(()=>compare([custom,custom]),/distinct/);
 assert.throws(()=>compare([custom,readRun(measuredTrial(true),'second')]),/Both custom and Godot/);
});

test('world verification reads the independent render counters and collision owner',()=>{
 const {worldSelection,verifyWorldSelection}=require('./native-feature-manifest.cjs');
 const manifest=resolvePerformanceOptions([]);
 const state={drive_collision_configuration:{effective:manifest.requested['drive-collision'].value},render_core_counters:{available:true}};
 const selected=worldSelection(state,{});
 assert.equal(verifyWorldSelection(manifest,selected).status,'observed');
 assert.equal(Object.hasOwn(selected,'lighting'),false);
 assert.equal(verifyWorldSelection(manifest,{...selected,collision:{effective:'missing'}}).status,'rejected');
 delete state.render_core_counters;
 assert.equal(verifyWorldSelection(manifest,worldSelection(state,{})).status,'rejected');
});
