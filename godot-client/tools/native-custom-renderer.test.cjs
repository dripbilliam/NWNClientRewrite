const test=require('node:test');
const assert=require('node:assert/strict');
const fs=require('node:fs');
const path=require('node:path');
const {runInNewContext}=require('node:vm');
const {validateHostOptions,resolvePerformanceOptions}=require('./native-client-flags.cjs');
const {resolveNativeRenderConfiguration}=require('./native-render-configuration.cjs');

test('custom renderer is an explicit bare switch with the ordinary gameplay runtime',()=>{
 const base=['--local-only','--server=127.0.0.1:5123'];
 const custom=[...base,'--custom-renderer'];
 validateHostOptions(custom);
 assert.deepEqual(resolvePerformanceOptions(custom),resolvePerformanceOptions(base));
 assert.throws(()=>validateHostOptions([...custom,'--custom-renderer']),/Repeated/);
 assert.throws(()=>validateHostOptions([...base,'--custom-renderer=false']),/bare switch/);
});

test('launcher forwards the opt-in once after the Godot user argument separator',()=>{
 const join=fs.readFileSync(path.join(__dirname,'../join-native.ps1'),'utf8');
 const host=fs.readFileSync(path.join(__dirname,'native-session-host.cjs'),'utf8');
 assert.match(join,/\[switch\]\$CustomRenderer\b/);
 assert.match(join,/if\(\$CustomRenderer\)\{\$nativeStart\.ArgumentList\.Add\('--custom-renderer'\)\}/);
 const separator=host.indexOf("'res://native_session_world.gd']:[]),'--'");
 const forward=host.indexOf("if(process.argv.includes('--custom-renderer'))nativeArgs.push('--custom-renderer')");
 assert.ok(separator>=0&&forward>separator&&forward<host.indexOf('launchArgs=nativeArgs'));
 assert.equal(host.match(/nativeArgs\.push\('--custom-renderer'\)/g)?.length,1);
});

// Execute the host's option guard and forwarding statements without starting a session.
function denseArgs(argv){
 validateHostOptions(argv);
 const host=fs.readFileSync(path.join(__dirname,'native-session-host.cjs'),'utf8');
 const guard=host.match(/const localOnly=process\.argv\.includes\('--local-only'\);[\s\S]*?if\(denseRendererTrial\)\{[\s\S]*?\n\}/);
 const forward=host.match(/if\(process\.argv\.includes\('--custom-renderer'\)\)nativeArgs\.push\('--custom-renderer'\);\s*if\(denseRendererTrial\)nativeArgs\.push\('--dense-renderer-check'\);/);
 assert.ok(guard&&forward&&forward.index>host.indexOf("'res://native_session_world.gd']:[]),'--'"));
 const nativeArgs=[];
 runInNewContext(guard[0]+'\n'+forward[0],{
  process:{argv:['node','host',...argv]},portableData:null,performanceOptions:resolvePerformanceOptions(argv),
  nativeScreen:argv.find(v=>v.startsWith('--native-screen='))?.split('=')[1],nativeArgs
 });
 return nativeArgs;
}

const normal=['--local-only','--server=127.0.0.1:5123','--native-screen=1','--run=dense-comparison'];
const trial=[...normal,'--dense-renderer-trial'];
test('the four-shadow comparison preserves the ordinary runtime and explicitly overrides the light budget',()=>{
 for(const renderer of [[],['--custom-renderer']]){
  const args=[...trial,...renderer,'--native-shadow-lights=4'];
  const runtime=resolvePerformanceOptions(args);
  assert.equal(runtime.runtime,'verified-native');
  assert.equal(runtime.renderCore.typed,true);
  assert.equal(runtime.requested['light-input-registry'].value,'builtin');
  assert.deepEqual(runtime.engineArguments,['--render-thread','separate']);
  const config=resolveNativeRenderConfiguration({arg:name=>args.find(v=>v.startsWith('--'+name+'='))?.split('=')[1]});
  assert.equal(config.summary.point_shadow_lights,4);
  assert.deepEqual(config.arguments.filter(v=>v.startsWith('--native-shadow-lights=')),['--native-shadow-lights=4']);
 }
 const ordinary=resolveNativeRenderConfiguration();
 assert.equal(ordinary.summary.point_shadow_lights,1);
 assert.ok(!ordinary.arguments.some(v=>v.startsWith('--native-shadow-lights=')));
});
test('DensePerf keeps ordinary performance defaults and an independent renderer choice',()=>{
 assert.deepEqual(resolvePerformanceOptions(trial),resolvePerformanceOptions(normal));
 assert.deepEqual(denseArgs(normal),[]);
 assert.deepEqual(denseArgs(trial),['--dense-renderer-check']);
 for(const limit of [0,1,2,3,4])
  assert.deepEqual(denseArgs([...trial,'--native-shadow-lights='+limit]),['--dense-renderer-check']);
 assert.throws(()=>denseArgs([...trial,'--native-shadow-lights=5']));
 assert.deepEqual(denseArgs([...trial,'--custom-renderer']),['--custom-renderer','--dense-renderer-check']);
 const join=fs.readFileSync(path.join(__dirname,'../join-native.ps1'),'utf8');
 assert.match(join,/\[switch\]\$DenseRendererCheck\b/);
 assert.match(join,/if\(\$DenseRendererCheck\)\{\s*if\(\$nativeSecondaryScreen -lt 0\)\{throw [^\n]+\s*\$nativeStart\.ArgumentList\.Add\('--dense-renderer-trial'\)/);
});

test('DensePerf can collect callback diagnostics without changing renderer or runtime',()=>{
 for(const renderer of [[],['--custom-renderer']]){
  const argv=[...trial,...renderer,'--detailed-profiling=on'];
  assert.deepEqual(denseArgs(argv),denseArgs([...trial,...renderer]));
  const resolved=resolvePerformanceOptions(argv);
  assert.equal(resolved.policy.normalGameplay,true);
  assert.ok(resolved.nativeArguments.includes('--profile=true'));
  assert.equal(resolved.runtime,'verified-native');
 }
 assert.throws(()=>denseArgs([...trial,'--detailed-profiling=invalid']));
});

test('DensePerf rejects any other endpoint, missing gating options and mixed modes',()=>{
 for(const required of normal.slice(0,3))assert.throws(()=>denseArgs(trial.filter(v=>v!==required)),/Dense renderer trial/);
 for(const address of ['127.0.0.1:5121','127.0.0.1:5133','example.com:5123'])
  assert.throws(()=>denseArgs(trial.map(v=>v.startsWith('--server=')?'--server='+address:v)),/Dense renderer trial/);
 for(const option of ['--native-headless','--local-check','--menu-check','--public-servers','--record-loading','--action-check','--native-debugger','--dense-renderer-trial'])
  assert.throws(()=>denseArgs([...trial,option]),/Dense renderer trial|Repeated/);
 assert.throws(()=>denseArgs([...normal,'--dense-renderer-check']),/Unknown/);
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

function finishTrial(value,{enabled=true,custom=true,...prior}={}){
 const host=fs.readFileSync(path.join(__dirname,'native-session-host.cjs'),'utf8');
 const guard=host.slice(host.indexOf('async function finish(')).match(/  if\(denseRendererTrial\)\{[\s\S]*?\n  \}/);
 assert.ok(guard);
 const report={success:true,nativeExit:0,...prior};
 runInNewContext(guard[0],{report,value,denseRendererTrial:enabled,nativeScreen:'1',process:{argv:custom?['--custom-renderer']:[]}});
 return report;
}
test('a picked placeable must glow, clear, and match the server examine result',()=>{
 for(const custom of [true,false]){
  const value=completeTrial(custom),first=value.dense_renderer_check.visits[0];
  const saved=first.interaction;
  delete first.interaction;
  assert.equal(finishTrial(value,{custom}).success,false);
  for(const change of [{success:false},{cleared:false},{parts:0},{hovered:4},{examined:3},{picked:3},
   {picked:-1,hovered:-1,examined:-1},...(custom?[{rejected_stale:false},{rgb_pixels:0},{rgb_pixels:undefined}]:[])]){
   first.interaction={...saved,...change};
   assert.equal(finishTrial(value,{custom}).success,false);
  }
 }
});
test('DensePerf must mark and clear multiple valid Tab owners independently of hover',()=>{
 for(const custom of [true,false]){
  const value=completeTrial(custom),evidence=value.dense_renderer_check.visits[0].interaction;
  const tab=evidence.tab;
  assert.equal(finishTrial(value,{custom}).success,true);
  delete evidence.tab;
  assert.equal(finishTrial(value,{custom}).success,false);
  for(const change of [{success:false},{cleared:false},{eligible:6},{marked:5},{owners:1},{owners:2.5},{parts:5},
   ...(custom?[{rejected_stale:false},{rgb_pixels:0},{rgb_pixels:undefined}]:[])]){
   evidence.tab={...tab,...change};
   assert.equal(finishTrial(value,{custom}).success,false);
  }
 }
});
test('DensePerf requires visible custom grass on all three captures when enabled',()=>{
 for(const i of [0,1,2]){
  const value=completeTrial(),visits=value.dense_renderer_check.visits;
  const capture=[visits[0],visits[0].travel,visits[1]][i];
  for(const [object,key] of [[capture.grass,'rgb_pixels'],[capture.draw,'grass_draws'],[capture.draw,'grass_vertices']]){
   const saved=object[key];object[key]=0;
   assert.equal(finishTrial(value).success,false);
   object[key]=saved;
  }
  capture.grass={enabled:false,mode:2,density:1};
  assert.equal(finishTrial(value).success,false);
  capture.grass.density=0;
  assert.equal(finishTrial(value).success,true);
 }
});
test('DensePerf checks live particle draws across travel and rejoin, with RGB evidence for custom targets',()=>{
 for(const custom of [true,false])for(const i of [0,1,2]){
  const value=completeTrial(custom),visits=value.dense_renderer_check.visits;
  const capture=[visits[0],visits[0].travel,visits[1]][i];
  const original=capture.particles;
  for(const key of ['members','draws','vertices','generation',...(custom?['rgb_pixels']:[])]){
   capture.particles={...original,[key]:0};
   assert.equal(finishTrial(value,{custom}).success,false);
  }
  capture.particles={...original,custom:!custom};
  assert.equal(finishTrial(value,{custom}).success,false);
  capture.particles={custom,enabled:false};
  assert.equal(finishTrial(value,{custom}).success,true);
  if(custom){
   capture.particles=original;
   capture.draw.particle_stream=false;
   assert.equal(finishTrial(value,{custom}).success,false);
  }
 }
});
test('DensePerf requires the current player, area, exploration and HUD map after travel and rejoin',()=>{
 for(const custom of [false,true])for(const index of [0,1,2])for(const change of [
  v=>delete v.map,v=>v.map.success=false,v=>v.map.scope[0]++,v=>v.map.scope[1]++,v=>v.map.scope[2]++,
  v=>v.map.marker=false,v=>v.map.prior_view=v.map.view,v=>v.map.tiles--,v=>v.map.tiles=v.map.explored=0,
 ]){
  const value=completeTrial(custom),visits=value.dense_renderer_check.visits;
  change([...visits,visits[0].travel][index]);
  assert.equal(finishTrial(value,{custom}).success,false);
 }
});
test('DensePerf needs a new area on the same connection before rejoining',()=>{
 for(const custom of [true,false])for(const change of [
  v=>delete v.travel,v=>v.travel.success=false,v=>v.travel.connection=2,v=>v.travel.area_id=v.area_id,
  v=>v.travel.epoch=v.epoch,v=>delete v.epoch,v=>v.travel.disabled_3d=!custom,
 ]){
  const value=completeTrial(custom);change(value.dense_renderer_check.visits[0]);
  assert.equal(finishTrial(value,{custom}).success,false);
 }
 const value=completeTrial();value.dense_renderer_check.visits[0].travel.draw.player=false;
 assert.equal(finishTrial(value).success,false);
});
test('DensePerf requires two independent visits with the requested renderer and a clean shutdown',()=>{
 for(const custom of [false,true]){
  const value=completeTrial(custom),report=finishTrial(value,{custom});
  assert.equal(report.success,true);
  assert.equal(report.denseRendererCheck,value.dense_renderer_check);
  assert.equal(finishTrial(value,{custom:!custom}).success,false);
 }
 assert.deepEqual(finishTrial({},{enabled:false}),{success:true,nativeExit:0});
 for(const override of [{success:false},{nativeExit:1},{forcedNativeStop:true},{failure:'earlier failure'}])
  assert.equal(finishTrial(completeTrial(),override).success,false);
 for(const override of [{dense_renderer_check:null},{custom_renderer:false},{clean_exit:false},{protocol_finish_ack:false},{workers_remaining:1}])
  assert.equal(finishTrial({...completeTrial(),...override}).success,false);
 for(const change of [c=>c.success=false,c=>c.step='enter world',c=>c.screen=0,c=>c.visits.pop(),
  c=>c.visits[1].connection=c.visits[0].connection,c=>c.visits[1].disabled_3d=false]){
  const value=completeTrial();change(value.dense_renderer_check);
  assert.equal(finishTrial(value).success,false);
 }
});
test('both clients must turn the active camera and reverse direction over the full timed interval',()=>{
 for(const custom of [true,false])for(const change of [
  {success:false},{frames:119},{changed_frames:20},{changed_frames:121},{peak_degrees:0},{end_degrees:52},
  {wall_ms:{mean:10,p95:12}},{wall_ms:{mean:0,p95:12,p99:13}},
 ]){
  const value=completeTrial(custom);
  Object.assign(value.dense_renderer_check.visits[0].orbit,change);
  assert.equal(finishTrial(value,{custom}).success,false);
 }
});
test('both clients require a timed busy walk with simultaneous camera motion and live scene evidence',()=>{
 for(const custom of [false,true]){
  const trial=completeTrial(custom),first=trial.dense_renderer_check.visits[0];
  delete first.busy;
  assert.equal(finishTrial(trial,{custom}).success,false);
  for(const change of [
   {success:false},{frames:0},{frames:14},{frames:124},{moving_frames:undefined},{peak_degrees:0},{end_degrees:51},
   {server_distance:0},{display_distance:3.4},{server_distance:2.8,display_distance:3.2},
   {instances_min:0},{instances_max:127},{shadow_min:-1},{shadow_max:5},{shadow_max:2},{shadow_min:undefined},
   {particle_members:0},{particle_draws:0},{particle_vertices:0},{particle_generations:0},
   {wall_ms:{mean:10,p95:12}},{wall_ms:{mean:NaN,p95:12,p99:13}}
  ]){
   const value=completeTrial(custom);
   Object.assign(value.dense_renderer_check.visits[0].busy,change);
   assert.equal(finishTrial(value,{custom}).success,false);
  }
  const disabled=completeTrial(custom),visit=disabled.dense_renderer_check.visits[0];
  visit.particles={custom,enabled:false};
  Object.assign(visit.busy,{shadow_min:0,shadow_max:0,particle_members:0,particle_draws:0,particle_vertices:0,particle_generations:0});
  assert.equal(finishTrial(disabled,{custom}).success,true);
 }
});
test('both renderers require a measured first-visit walk with matching server and display distances',()=>{
 for(const custom of [false,true]){
  const misplaced=completeTrial(custom),visits=misplaced.dense_renderer_check.visits;
  visits[1].walk=visits[0].walk;delete visits[0].walk;
  assert.equal(finishTrial(misplaced,{custom}).success,false);
  for(const override of [{success:false},{frames:0},{frames:1.5},{frames:'1'},{server_distance:0.2},{display_distance:2},
   {server_distance:'1.5'},{display_distance:NaN},{server_distance:Infinity},{display_distance:1.24}]){
   const value=completeTrial(custom);
   Object.assign(value.dense_renderer_check.visits[0].walk,override);
   assert.equal(finishTrial(value,{custom}).success,false);
  }
 }
});
test('custom captures require the player, actor geometry and positive scene draw counts on both visits',()=>{
 for(const i of [0,1])for(const player of [false,undefined,1]){
  const value=completeTrial();value.dense_renderer_check.visits[i].draw.player=player;
  assert.equal(finishTrial(value).success,false);
 }
 for(const i of [0,1])for(const field of ['tiles','placeables','draws','actors','actor_parts'])for(const n of [0,undefined,'1']){
  const value=completeTrial();value.dense_renderer_check.visits[i].draw[field]=n;
  assert.equal(finishTrial(value).success,false);
 }
});
