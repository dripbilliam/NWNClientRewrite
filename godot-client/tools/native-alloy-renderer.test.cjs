const test=require('node:test');
const assert=require('node:assert/strict');
const fs=require('node:fs');
const path=require('node:path');
const {runInNewContext}=require('node:vm');
const {validateHostOptions,resolvePerformanceOptions}=require('./native-client-flags.cjs');

test('retired JS services reject legacy desktop messages',()=>{
 const {validateCommand}=require('./local-protocol.cjs');
 const current={connection:4,areaId:17,generation:3};
 for(const kind of ['journal-open','journal-close','journal-page','players-open','players-close','players-attitude',
  'sheet-open','sheet-page','sheet-close','sheet-assign','party-menu','party-rest','party-target','map-open','map-close']){
  assert.throws(()=>validateCommand({...current,kind,viewId:1,entryId:1,requestId:1,token:1,likes:true,page:1,index:0},current),/Unsupported native command/,kind);
 }
});

test('retired Godot spellbook messages cannot reach shortcut or preparation handlers',()=>{
 const {validateCommand}=require('./local-protocol.cjs');
 const current={connection:4,areaId:17,generation:3};
 const input={...current,viewId:2,entryId:1,index:12,quickbarId:1,classIndex:0,level:1,metamagic:0};
 for(const kind of ['spellbook-open','spellbook-close','spellbook-query','book-family','book-family-back',
  'book-inspect','book-activate','book-prepare','book-clear','quickbar-assign']){
  assert.throws(()=>validateCommand({...input,kind},current),/Unsupported native command/,kind);
 }
});

test('retired widget commands cannot reach the local inventory protocol',()=>{
 const {validateCommand}=require('./local-protocol.cjs');
 const current={connection:4,areaId:17,generation:3};
 for(const kind of ['inventory-open','inventory-close','inventory-page','inventory-action','inventory-activate',
  'inventory-menu','inventory-store','inventory-container','inventory-shortcut']){
  const message={...current,kind,viewId:2,entryId:1,index:12,quickbarId:1,requestId:1,page:0,
   operation:kind==='inventory-action'?'equip':'close'};
  assert.throws(()=>validateCommand(message,current),/Unsupported native command/,kind);
 }
});

const host=fs.readFileSync(path.join(__dirname,'native-session-host.cjs'),'utf8');

test('loading samples track the engine, native progress and the delivered completion',()=>{
 const source=host.slice(host.indexOf('const verifiedBarStatus='),host.indexOf('const verifiedLoading='));
 const validate=runInNewContext(source+'\nverifiedBarStatus');
 const sample=(engineStatus,cxProgress)=>({percent:100,engineStatus,cxProgress,sample:engineStatus/30,length:3.33333});
 assert.ok(validate(sample(100)));
 assert.ok(!validate(sample(65)));
 assert.ok(validate(sample(65,{shown:0.65,bake:false,delivered:null})));
 const held={shown:0.825,bake:true,delivered:82.5};
 assert.ok(validate(sample(82.5,held)));
 assert.ok(!validate(sample(100,held)));
 assert.ok(!validate({...sample(82.5,held),sample:65/30}));
 assert.ok(!validate(sample(82.5,{...held,delivered:null})));
 assert.ok(!validate(sample(82.5,{...held,shown:0.65})));
 assert.ok(validate({...sample(100,{shown:0,bake:false,delivered:100}),sample:3.33333}));
 assert.ok(!validate(sample(65,{shown:0,bake:false,delivered:65})));
 assert.ok(!validate(sample(NaN,held)));
});
const join=fs.readFileSync(path.join(__dirname,'../join-native.ps1'),'utf8');
const normal=['--local-only','--server=127.0.0.1:5123','--native-screen=1','--run=alloy-smoke'];
const trial=[...normal,'--alloy-renderer','--alloy-live-trial'];

test('the recorded-load notice follows the actual recorder flag, even with inherited overrides',()=>{
 const enabled=host.match(/^const recordLoading=process\.argv\.includes\('--record-loading'\);/m);
 const title=host.match(/^ if\(recordLoading\)nativeArgs\.push\([^\n]*'--recording=true'\);/m);
 const notice=host.match(/^ nativeEnvironment\.NWNANALOG_ALLOY_RECORDING_NOTICE=.*;$/m);
 assert.ok(enabled&&title&&notice);
 for(const on of [true,false]){
  const nativeEnvironment={NWNANALOG_ALLOY_RECORDING_NOTICE:on?'0':'1'},nativeArgs=[];
  runInNewContext([enabled[0],title[0],notice[0]].join('\n'),{
   process:{argv:on?['--record-loading']:[]},path,temporary:'test',nativeArgs,nativeEnvironment
  });
  assert.equal(nativeArgs.includes('--recording=true'),on);
  assert.equal(nativeEnvironment.NWNANALOG_ALLOY_RECORDING_NOTICE,on?'1':'0');
 }
});

test('graphical catalogs use the stock background by default and allow a loose skin on request',()=>{
 const choice=host.match(/^const stockWindowBackground=.*;$/m);
 const launch=host.match(/^ nativeEnvironment\.NWNANALOG_ALLOY_STOCK_WINDOW_BACKGROUND=.*;$/m);
 assert.ok(choice&&launch);
 for(const [alloyRenderer,flag,expected] of [[true,undefined,'1'],[true,'0','0'],[true,'1','1'],[false,undefined,'0'],[false,'1','0']]){
  const nativeEnvironment={},env=flag===undefined?{}:{NWNANALOG_ALLOY_STOCK_WINDOW_BACKGROUND:flag};
  runInNewContext(choice[0]+'\n'+launch[0],{alloyRenderer,process:{env},nativeEnvironment});
  assert.equal(nativeEnvironment.NWNANALOG_ALLOY_STOCK_WINDOW_BACKGROUND,expected);
 }
});

test('a pregame display check must stay offline and local',()=>{
 const guard=host.match(/const preMainTrial=menuCheck&&alloyRenderer&&[^;]+;[\s\S]*?throw Error\('Menu display check requires [^;]+;/);
 assert.ok(guard);
 const run=(extra={},env={},argv=[])=>runInNewContext(guard[0],{
  localOnly:true,menuCheck:true,alloyRenderer:true,portableData:null,arg:()=>undefined,
  process:{env:{NWNANALOG_ALLOY_PRE_MAIN_CHECK:'1',NWNANALOG_ALLOY_PRE_MAIN_DISPLAY_CHECK:'1',...env},argv},...extra
 });
 run();
 for(const change of [{localOnly:false},{menuCheck:false},{alloyRenderer:false},{portableData:'dir'},
   {arg:name=>name==='server'?'127.0.0.1:5135':undefined},{arg:name=>name==='player-name'?'test':undefined}])
  assert.throws(()=>run(change),/isolated offline/);
 for(const env of [{NWNANALOG_ALLOY_LOGIN_CHECK:'draft'},{NWNANALOG_ALLOY_DETAILS_CHECK:'1'},{NWNANALOG_ALLOY_PRE_MAIN_CHECK:'0'}])
  assert.throws(()=>run({},env),/isolated offline/);
 assert.throws(()=>run({}, {}, ['--public-servers']),/isolated offline/);
});

test('a held Main must survive minimize and a separate visible browser replacement',()=>{
 const code=host.match(/const pending=main\?\.pendingDisplay, replacement=[\s\S]*?const verifiedDisplay=[\s\S]*?;/)?.[0];
 assert.ok(code);
 const check=(change=()=>{},menuDisplayTrial=true,stockWindowBackground=true)=>{
  const main={view:1,openingFailure:{view:6},controls:{coverage:{source:'key',changed:180,leaks:0}},
   pendingDisplay:{view:5,before:80,restored:81,hides:1,matched:[2432,2560]},
   replacementDisplay:{view:7,before:88,after:89,hides:0,matched:[2559,2544],owner:8,same:2450,slot:5,profile:false}};
  const preMainBrowser={restored:true,replaced:true};
  change(main,preMainBrowser);
  return runInNewContext(code+'\nverifiedDisplay',{main,preMainBrowser,menuDisplayTrial,stockWindowBackground});
 };
 assert.equal(check(),true);
 assert.equal(check(m=>Object.assign(m.replacementDisplay,{profile:true,slot:1})),true);
 assert.equal(check(m=>{delete m.replacementDisplay},false),true);
 assert.equal(check(m=>{m.controls.coverage={source:'loose',changed:89,leaks:86}},true,false),true);
 for(const change of [
  m=>{delete m.controls.coverage},m=>{delete m.controls},
  ...[{source:'loose'},{source:undefined},{changed:39},{changed:641},{changed:90.1},{changed:'40'},{leaks:-1},{leaks:2},{leaks:0.5},{leaks:null}]
   .map(bad=>m=>Object.assign(m.controls.coverage,bad)),
  m=>{delete m.pendingDisplay},m=>{delete m.replacementDisplay},
  (m,b)=>{b.replaced=false},(m,b)=>{b.restored=false},
  m=>{m.pendingDisplay.hides=0},m=>{m.pendingDisplay.restored=80},m=>{m.openingFailure.view=5},
  ...[{view:6},{before:80},{after:88},{owner:7},{hides:1},{same:2560},{same:-1},
   {slot:1},{profile:true},{matched:[2431,2560]},{matched:[2560]},{matched:[2561,2560]}]
   .map(bad=>m=>Object.assign(m.replacementDisplay,bad))
 ]) assert.equal(check(change),false);
});

test('offline menu holds each open before disk I/O even when its release arrives in the same read',async t=>{
 const {NativeCommandPump}=await import('./native-command-pump.mjs');
 const {ServerBrowserStore}=await import('./server-browser-store.mjs');
 const start=host.indexOf("  if(menuDisplayTrial&&message.kind==='browser-input'");
 const end=host.indexOf("   if(preMainTrial&&message.operation==='advanced-filter')",start);
 assert.ok(start>0&&end>start);
 const browserPath=path.join(require('node:os').tmpdir(),'menu-'+require('node:crypto').randomUUID()+'.json');
 const io=fs.promises;
 const store=new ServerBrowserStore(browserPath);
 await store.update(state=>state);
 t.after(async()=>{for(const p of [browserPath,browserPath+'.invalid'])await io.rm(p,{force:true});});
 const calls=[],errors=[];
 const browser={store,async command(message){
  calls.push(message);
  if(calls.length===1)await assert.rejects(this.store.load());
  else assert.equal((await this.store.load()).version,1);
 }};
 const context={fs:io,browserPath,browser,ServerBrowserStore,preMainTrial:true,menuDisplayTrial:true,
  preMainBrowser:{filterPersisted:true},session:null,ending:false,lobby:{connection:9}};
 const step=runInNewContext('let heldMenuOpen; (async message=>{'+host.slice(start,end)+'}})',context);
 const pump=new NativeCommandPump(step,error=>errors.push(error.message));
 const first={kind:'browser-input',operation:'open',connection:9},second={...first};
 const restore={kind:'menu-check-restored',connection:9},swap={kind:'menu-check-replace',connection:9};
 await assert.rejects(step(restore),/release/);
 await assert.rejects(step({...first,connection:8}),/connection/);
 await step(first);
 await assert.rejects(step(second),/repeat/);
 await assert.rejects(step(swap),/release/);
 await assert.rejects(step({...restore,connection:8}),/release/);
 assert.deepEqual(calls,[]);
 assert.equal(fs.existsSync(browserPath+'.invalid'),false);
 context.ending=true;
 await assert.rejects(step(restore),/release/);
 context.ending=false;
 await step(restore);
 assert.equal(calls[0],first);
 await assert.rejects(step(restore),/release/);
 await Promise.all([pump.push(second),pump.push(swap)]);
 assert.deepEqual(errors,[]);
 assert.equal(calls[1],second);
 await assert.rejects(step(swap),/release/);
 await assert.rejects(step(first),/repeat/);
 assert.equal(calls.length,2);
 assert.ok(context.preMainBrowser.repaired&&context.preMainBrowser.replaced);
});

// Exercise just the real option guards and forwarding without launching a client.
function forwarded(argv,portableData=null){
 validateHostOptions(argv);
 const guard=host.match(/const localOnly=process\.argv\.includes\('--local-only'\);[\s\S]*?if\(alloyLiveTrial\)\{[\s\S]*?\n\}/);
 const forward=host.match(/if\(alloyRenderer\)nativeArgs\.push\('--alloy-renderer'\);\s*if\(alloyLiveTrial\)nativeArgs\.push\('--alloy-live-check'\);/);
 const separator=host.indexOf("'res://native_session_world.gd']:[]),'--'");
 assert.ok(guard&&forward&&separator>=0&&forward.index>separator&&forward.index<host.indexOf('launchArgs=nativeArgs'));
 const nativeArgs=[];
 runInNewContext(guard[0]+'\n'+forward[0],{
  process:{argv:['node','host',...argv],env:{}},portableData,performanceOptions:resolvePerformanceOptions(argv),
  nativeScreen:argv.find(v=>v.startsWith('--native-screen='))?.split('=')[1],
  menuCheck:argv.includes('--menu-check'),actionCheck:argv.includes('--action-check'),
  headless:argv.includes('--native-headless'),nativeArgs
 });
 return nativeArgs;
}

test('A removed Godot preview cannot satisfy an action test or leave the launcher waiting for a packet',()=>{
 assert.doesNotMatch(host,/native-character-preview-proof|characterPreviewProof|preview-check-key/);
 const gate=host.match(/^if\(actionCheck&&!creationCheck&&!headlessPlayersCheck\)throw Error\(.*?\);$/m);
 assert.ok(gate&&gate.index<host.indexOf('async function finish('));
 const run=(actionCheck,creationCheck,headlessPlayersCheck)=>runInNewContext(gate[0],{actionCheck,creationCheck,headlessPlayersCheck});
 assert.throws(()=>run(true,false,false),/Godot character preview test was retired/);
 run(false,false,false);
 run(true,false,true);
 run(true,true,false);
});

test('the retired creation wizard cannot run and the separate vault reconnect guard survives',()=>{
 const gate=host.match(/^if\(creationCheck&&!creationReconnectFrom\)throw Error\(.*?\);$/m);
 assert.ok(gate && gate.index < host.indexOf('const creationCompletion='));
 assert.throws(()=>runInNewContext(gate[0],{creationCheck:true,creationReconnectFrom:''}),/creation wizard test was retired/);
 runInNewContext(gate[0],{creationCheck:true,creationReconnectFrom:'owned-report'});
 runInNewContext(gate[0],{creationCheck:false,creationReconnectFrom:''});
 assert.doesNotMatch(host,/kind:'probe-native-creation'/);
 assert.match(join,/if\(\$CreationCheck -and !\$CreationReconnectFrom\)/);
});

test('Every graphical launch prepares Alloy and prefers a secondary display',()=>{
 assert.match(join,/\[switch\]\$AlloyRenderer\b/);
 assert.match(join,/\[switch\]\$AlloyLiveCheck\b/);
 assert.match(join,/if\(-not \$Headless\)\{\s*if\(-not \$serverNuiTrial\)\{\s*& \(Join-Path \$nativeRoot 'alloy-host\/updates\/client-build\.ps1'\)\s*\}\s*\$nativeStart\.ArgumentList\.Add\('--alloy-renderer'\)/);
 assert.match(join,/if\(\$AlloyLiveCheck\)\{[\s\S]*?\$Server -cne '127\.0\.0\.1:5123'[\s\S]*?\$denseOwners\.Count -ne 1[\s\S]*?Loading Module: DensePerf/);
 const liveLaunch=join.match(/if\(\$AlloyLiveCheck\)\{\s*if\(\$policyTrial -and \$nativeSecondaryScreen -lt 0\)\{throw '[^']+'\}\s*if\(\$preludeTrial -and \$nativeSecondaryScreen -lt 0\)\{throw '[^']+'\}\s*\$nativeStart\.ArgumentList\.Add\('--alloy-live-trial'\)\s*\}/);
 assert.ok(liveLaunch,'Private trials enforce their display checks before the live flag');
 assert.match(join,/if\(\$nativeSecondaryScreen-ge0\).*'--native-screen='/);
 assert.match(host,/alloyLiveTrial\)policy\.allowed\.delete\('127\.0\.0\.1:5121'\)/);
 assert.match(host,/if\(!loginTrial&&\(localCheck\|\|menuCheck\|\|alloyLiveTrial\)\)nativeArgs\.push\('--lobby-preferences='/);
});

test('Startup selects the supported process clock independently of old GPU receivers',()=>{
 const clock=host.match(/if\(runtimeSelection\.nativeProcessClock===true\)nativeArgs\.push\('--native-process-clock=true'\);/);
 assert.ok(clock);
 assert.doesNotMatch(host,/--stock-(?:water-msaa-copy|second-story-receiver|raw-ao-|ao-)/);
 for(const supported of [undefined,false,0,1,true]){
  const nativeArgs=[];
  runInNewContext(clock[0],{nativeArgs,runtimeSelection:{nativeProcessClock:supported}});
  assert.deepEqual(nativeArgs,supported===true?['--native-process-clock=true']:[]);
 }
 assert.throws(()=>validateHostOptions(['--native-process-clock=true']),/Unknown/);
});

test('Alloy and its live check use the font-enabled client and retain normal gameplay flags',()=>{
 assert.deepEqual(forwarded(normal),['--alloy-renderer']);
 assert.deepEqual(forwarded(normal,'portable'),['--alloy-renderer']);
 assert.deepEqual(forwarded(['--menu-check']),['--alloy-renderer']);
 assert.deepEqual(forwarded(['--native-headless']),[]);
 assert.deepEqual(forwarded(['--native-headless','--native-runtime=editor']),[]);
 assert.deepEqual(forwarded(['--alloy-renderer']),['--alloy-renderer']);
 assert.deepEqual(forwarded(trial),['--alloy-renderer','--alloy-live-check']);
 assert.deepEqual(forwarded([...trial,'--native-shadow-lights=4','--detailed-profiling=on']),forwarded(trial));
 const gui=require('./alloy/gui-runtime.json'),base=resolvePerformanceOptions(normal);
 assert.equal(base.renderCore.engineSha256,gui.sha256);
 assert.match(gui.nativeKernelSha256,/^[a-f0-9]{64}$/);
 assert.deepEqual(base.renderCore.flags,["--visibility-chain-cache=epochs","--pair-record-reuse=exact"]);
 for(const flag of ['particle-animation-snapshot','particle-sim-reuse'])
  assert.throws(()=>resolvePerformanceOptions([...normal,'--'+flag+'=on']),/Retired Godot particle option/);
 assert.equal(base.renderCore.nativeKernelSha256,gui.nativeKernelSha256);
 assert.notEqual(gui.nativeKernelSha256,require('./accepted-core-e-character-rig.json').nativeKernelSha256);
 assert.notEqual(gui.sha256,gui.baseSha256);
 assert.deepEqual(resolvePerformanceOptions(trial),base);
 assert.deepEqual(resolvePerformanceOptions([...normal,'--alloy-renderer']),base);
 const menu=resolvePerformanceOptions(['--menu-check','--alloy-renderer']);
 assert.equal(menu.runtime,'verified-native');
 assert.equal(menu.renderCore.enabled,false);
 assert.equal(menu.renderCore.nativeKernelSha256,gui.nativeKernelSha256);
 assert.deepEqual(resolvePerformanceOptions(['--menu-check']),menu);
 assert.equal(resolvePerformanceOptions(['--menu-check','--native-headless']).runtime,'standard');
 for(const option of ['--alloy-renderer','--alloy-live-trial']){
  assert.throws(()=>forwarded([...trial,option]),/Repeated/);
  assert.throws(()=>forwarded([option+'=true']),/bare switch/);
 }
 assert.throws(()=>forwarded([...normal,'--alloy-live-check']),/Unknown/);
});

test('Alloy refuses mixed renderers and headless, and its smoke check is loopback-only',()=>{
 assert.throws(()=>forwarded(['--alloy-renderer','--native-headless']),/Alloy requires/);
 for(const option of ['--performance-runtime=standard','--native-runtime=editor','--native-runtime=release'])
  assert.throws(()=>forwarded([option]),/Alloy requires/);
 assert.deepEqual(forwarded(trial.filter(arg=>!arg.startsWith('--native-screen='))),forwarded(trial));
 assert.deepEqual(forwarded(trial.filter(arg=>arg!=='--alloy-renderer')),forwarded(trial));
 for(const required of normal.slice(0,2))
  assert.throws(()=>forwarded(trial.filter(arg=>arg!==required)),/Alloy live check/);
 const isolated=trial.map(arg=>arg.startsWith('--server=')?'--server=127.0.0.1:5135':arg);
 assert.deepEqual(forwarded(isolated),forwarded(trial));
 assert.throws(()=>forwarded([...isolated,'--server=127.0.0.1:5123']));
 for(const endpoint of ['127.0.0.1:5121','127.0.0.1:5133','127.0.0.1:5134','example.org:5123','example.org:5135'])
  assert.throws(()=>forwarded(trial.map(arg=>arg.startsWith('--server=')?'--server='+endpoint:arg)),/Alloy live check/);
 for(const option of ['--local-check','--menu-check','--public-servers','--record-loading','--action-check','--native-debugger'])
  assert.throws(()=>forwarded([...trial,option]),/Alloy live check/);
 assert.throws(()=>forwarded(trial,'portable'),/Alloy live check/);
});

function completeCheck(){
 const stats={mean:17,p95:21,p99:27};
 const phase={frames:120,player_frames:120,max_position_error:0,max_facing_error_deg:0,grass_frames:120,window_presents:120,window_totals:{gpu_frames:120},window_ms:2040,end_particles:2400,
  shadow_min:4,point_frames:120,sun_frames:120,instances_min:128,instances_max:129,wall_ms:stats,draw_ms:stats,publication_ms:stats};
 const sweep={...phase,peak_degrees:54,end_degrees:0};
 const inactive={active:false,uploaded:false,camera:0,scene:0,type:0,shape:0,spell:0,feat:0,flags:0,origin:0,
  sizeX:0,sizeY:0,range:0,x:0,y:0,z:0,r:0,g:0,b:0,a:0};
 const active={active:true,uploaded:true,camera:13,scene:11,type:2,shape:1,spell:58,feat:-1,flags:19,origin:1,
  sizeX:4,sizeY:0,range:10,x:42,y:39,z:0,r:1,g:0,b:0,a:1};
 const visit=(connection,frames,retired)=>({connection,generation:1,area_id:2147483649,
  worldScene:11+retired,glow:{scene:11+retired,rejectedOwners:2},
  width:1280,height:800,screenW:1280,screenH:800,swapWidth:1280,swapHeight:800,
  renderWidth:1280,renderHeight:800,targetRenderWidth:1280,targetRenderHeight:800,tiles:100,
  entryPresented:true,surfaceVisible:true,surfaceAligned:true,poseArmed:true,poseOwners:140,
  map:{success:true,marker:true,view:1,prior_view:0,tiles:3,explored:3,presents:4,
   scope:retired===1?[2,2147483780,21]:[1,2147483649,21]},
  grassRefreshWait:0,
  grass:{sampledMask:1,reuseFrames:0,active:true,enrolled:840,aabbEnrolled:100,materials:1,ready:1,casters:true,castLive:true,cascadeMask:1,refused:0,overflow:0,capped:false,drawn:130,
   faces:1365,resident:152880,patches:26,scale:1,gain:2,mode:2,procedural:true,classified:1,kinds:15,near:27440,ground:true},
  player:true,actorVerified:true,controlled:{id:21,pieces:16,scale:1,opacity:1,hitAlpha:1},playingActors:10,actors:12,publishedActors:12,pieces:140,actorParts:120,plt:25,
  particles:{emitters:336,visible:314,liveEmitters:74,particles:2420,gpuParticles:2420,gpuGroups:31,additive:341,blended:2079,missingTextures:0,lostBirths:0},
  fogVerified:true,environmentVerified:true,startWorldMs:43000,cameraChecks:120,cameraSunFrames:120,cameraFramesAtBudget:120,
  lighting:{eyeX:3,eyeY:4,eyeZ:5,rotX:0,rotY:0,rotZ:0,rotW:1,verticalFov:45,timeOfDay:45000,areaFlags:19,windX:1,windY:0,windZ:0,fog:true,followsPlayer:true,fogStart:-5,fogEnd:45,fogAmount:35,fogR:0.2,fogG:0.7,fogB:0.6,near:0.1,far:135,
   latched:true,ambient:true,diffuse:true,sun:true,sunShadows:true,radius:2,inverse:0.41,factor:136.3,dayDim:0.333,directionZ:0.758,ambientR:0.187,diffuseR:0.73},
  shadowMin:4,shadowSamples:120,shadowLights:4,localLights:49,placeableLights:48,
  localOwners:{placed:48,invalid:0,player:[{program:302,model:'fx_light_clr'}]},
  shadows:{cascades:4,sunViews:29,sunFrames:frames,warming:false,boundsWaits:0,requested:4,boundMaps:4,currentBound:4,departing:0,fadeReserve:4,gatherActive:true,staged:20,areaViews:24,areaDispatches:1,areaDrawCalls:4},props:80,published:80,propParts:80,draws:27,frames,presents:frames,retired,faults:0,skipped:0,camera_degrees:16});
 return {success:true,step:'disconnected',screen:1,visits:[
   {...visit(1,243,0),actor_pick:{id:123,leg:0.3,torso:1.1,distance:0.12,same_owner:true},interaction:{picked:42,examined:42,resident:true},trigger:37,trigger_pick:{id:37,destination:[50,20,0]},
    worldCamera:13,spell_preview:{...active,presents:205,cleared:true,replacement:{...active,x:45,presents:210},
     disabled:{...inactive,camera:13,scene:11,uploaded:true,presents:211}},
    highlights:{picked:42,cleared:true,detached:true,scene:11,
     axisFirst:{present:301,axis:0.5,quads:21},axisChanged:{present:305,axis:0.6,quads:21},
     hover:{scene:11,texture:'fxpa_dot02',roots:1,quads:21,resident:true},tab:{scene:11,texture:'fxpa_dot02',roots:128,quads:4036,resident:true}},
    travel:{...visit(1,180,1),area_id:2147483780,generation:2},
    idle:phase,orbit:sweep,busy:{...sweep,server_distance:3,display_distance:3},
    walk:{...phase,ground_hit:true,server_distance:1.4,client_distance:1.4,alloy_distance:1.4,joint_poses:12,clips:['walk'],presents:122,walk_sun_frames:122,lit_frames:122,
     requested:4,currentBound:4,departing:0,boundMaps:4,framesWithDepartures:3}},{...visit(3,368,2),grassChanges:[
     {...visit(3,368,2).grass,mode:1,procedural:false,cards:50,near:0,far:0},
     {...visit(3,368,2).grass,scale:0.5,gain:1},
     {mode:0,active:false,patches:0,ground:false,casters:false,cascadeMask:0,sampledMask:0},
     visit(3,368,2).grass]}],
  final:{grass:{active:false,casters:false,castLive:true,held:0,pending:false,cascadeMask:0,sampledMask:0,reuseFrames:0,ground:false,materials:0,ready:0,classified:0,enrolled:0,aabbEnrolled:0,faces:0,patches:0,
   resident:0,drawn:0,cards:0,near:0,far:0},targetPreview:inactive,worldCamera:0,worldScene:0,glow:{scene:0,texture:'',axis:0,roots:0,quads:0,resident:false},particles:{emitters:0,liveEmitters:0,particles:0,gpuParticles:0,gpuGroups:0},retired:3,generation:-1,tiles:0,textures:0,actors:0,pieces:0,actorParts:0,plt:0,props:0,propParts:0,placeableLights:0,surfaceVisible:false,poseOwners:0,lights:0,localLights:0,shadowLights:0,
   shadows:{warming:false,boundsWaits:0,localLights:0,boundMaps:0,currentBound:0,departing:0,movingPages:0,cascades:0,sunFrames:0,sunViews:0,
    framesAtBudget:0,framesWithDepartures:0,queuedViews:0,bakedViews:0,areaViews:0,areaDispatches:0,areaDrawCalls:0},faults:0}};
}

const triggerSend={connection:1,areaId:2147483649,generation:1,targetId:37,position:[50,20,0],sequence:4,sent:true};
function receipt(overrides={},active=true,hostState={},functional=false,display=false,items=false,chatTrial=false,selfTellCheck=false,traceHudTravel=false,shadowOverride='4',barProfileTrial=false,inspectorTrial=false){
 const finish=host.slice(host.indexOf('async function finish('));
 // The pregame checks between these two blocks await files and do not
 // execute in this trial. Exercise just the two production guards.
 const renderer=finish.match(/^  if\(alloyRenderer\)\{[\s\S]*?\n  \}/m);
 const live=finish.match(/^  if\(alloyLiveTrial\)\{[\s\S]*?\n  \}/m);
 assert.ok(renderer&&live);
 const entries=[[1,1,2147483649,4],[1,2,2147483780,15],[3,1,2147483649,41]];
 const report={success:true,nativeExit:0,alloyTriggerSends:[triggerSend],
  areas:entries.map(([connection,generation,id])=>({connection,generation,id})),
  entryPlayerArrivals:entries.map(([connection,generation,areaId,serial])=>({connection,generation,areaId,
   controlledId:21,controlledBridgeId:21,controlledBridgeSerial:serial,areaReadyPeerAcceptedUsec:1})),...hostState};
 const value={success:true,alloy_renderer:true,alloy_live_check:completeCheck(),launch_shadow_limit:4,clean_exit:true,
  entry_player_arrivals:entries.map(([connection,generation,area_id,serial])=>({connection,generation,area_id,
   controlled_chunk_id:21,controlled_chunk_serial:serial,controlled_canonical_id:21,controlled_canonical_serial:serial})),
  data_retirement:{pending:0,waiting_frames:0,submitted:5,completed:5,deferred:97,worker_payloads:95,shutdown_payloads:2,min_release_frames:2},
  workers_remaining:0,protocol_finish_ack:true,...overrides};
 const env=functional?{NWNANALOG_ALLOY_FUNCTIONAL_CHECK:'1'}:{};
 if(display)env.NWNANALOG_ALLOY_DISPLAY_CHECK='1';
 if(items)env.NWNANALOG_ALLOY_ITEM_CHECK='1';
 const arg=k=>k==='native-shadow-lights'?shadowOverride:undefined;
 const renderConfiguration=require('./native-render-configuration.cjs').resolveNativeRenderConfiguration({arg});
 const crowdControl=hostState.crowdControl||'';
 const crowdArm=crowdControl?require('./alloy/crowd_control.cjs').select(crowdControl):null;
 runInNewContext(renderer[0]+'\n'+live[0],{process:{env},require,chatTrial,barProfileTrial,traceHudTravel,crowdControl,crowdArm,
  loginTrial54:false,preludeTrial:false,barterFixture:false,
  flightTrial:false,driveTrial:false,serverNuiFixture:false,combatTextFixture:false,conversationFixture:false,
  levelClassTrial:false,levelSchoolTrial:false,levelStockTrial:false,levelSubmitTrial:false,
  voiceMenuTrial:false,inspectorTrial,optionsGearTrial:false,connectTrial:false,selfTellCheck,playersFixture:false,journalFixture:false,storeFixture:false,
  identifyFixture:false,associateTrial:false,effectFixture:false,sheetTrial:false,spellActionTrial:false,macroTrial:false,alloyRenderer:true,alloyLiveTrial:active,nativeScreen:'1',arg,renderConfiguration,report,value});
 return report;
}

test('private crowd controls require both native targets and continuous shadow coverage',()=>{
 const {select}=require('./alloy/crowd_control.cjs');
 assert.throws(()=>select('unknown'));
 for(const [control,width,height,renderWidth,renderHeight] of [
  ['full',3440,1369,3440,1369],['internal',3440,1369,1720,684],['window',1720,685,1720,685]]){
  const arm=select(control);
  assert.equal(arm.profile,'post.aa=fsr\npost.scale='+(control==='internal'?'0.5':'1')+'\n');
  const check=completeCheck();
  const samples=check.visits[0].crowdWindow=[100,400].map(frame=>({
   control,width,height,renderWidth,renderHeight,shadows:4,frame,sun:frame-1,atBudget:frame-2
  }));
  if(control==='internal'){
   for(const scene of [check.visits[0],check.visits[0].travel,check.visits[1]]){
    Object.assign(scene,{renderWidth:640,targetRenderWidth:640,renderHeight:400,targetRenderHeight:400});
   }
   assert.equal(receipt({alloy_live_check:check}).success,false);
  }
  const accepts=()=>receipt({alloy_live_check:check},true,{crowdControl:control}).success;
  assert.equal(accepts(),true,control);
  const original=samples[1];
  for(const fault of [{control:''},{width:1},{renderHeight:height+1},{shadows:3},{atBudget:397},{sun:398},{frame:100}]){
   samples[1]={...original,...fault};
   assert.equal(accepts(),false,control+' '+JSON.stringify(fault));
  }
  samples.pop();
  assert.equal(accepts(),false);
 }
});

test('ordinary close cannot satisfy an Alloy smoke check, and Alloy cannot claim DensePerf success',()=>{
 const passed=receipt();
 assert.equal(passed.success,true);
 assert.equal(passed.alloyLiveCheck.success,true);
 assert.equal(passed.alloyAreaCheck.complete,true);
 for(const absent of [{areas:[]},{entryPlayerArrivals:[]}])assert.equal(receipt({},true,absent).success,false);
 assert.equal(receipt({entry_player_arrivals:[]}).success,false);
 assert.equal(passed.denseRendererCheck,undefined);
 for(const fault of [{alloy_renderer:false},{custom_renderer:true},{alloy_live_check:null},{alloy_live_check:{success:1}},
  {alloy_live_check:{success:false},dense_renderer_check:{success:true}},{success:false},{clean_exit:false},
  {protocol_finish_ack:false},{workers_remaining:1},{failure:'draw failed'}])
  assert.equal(receipt(fault).success,false);
 for(const fault of [{nativeExit:1},{forcedNativeStop:true}])assert.equal(receipt({},true,fault).success,false);
 assert.equal(receipt({alloy_live_check:null},false).success,true);
 assert.equal(receipt({alloy_renderer:false},false).success,false);
});

test('Alloy validates the saved point-shadow limit at launch and honors explicit overrides',()=>{
 const launch=(limit,override)=>receipt({launch_shadow_limit:limit},true,{},false,false,false,false,false,false,override).success;
 // The fixture contains four requested, drawn point lights. An omitted
 // override must work even when the saved limit differs from the default.
 assert.equal(launch(4,null),true);
 assert.equal(launch(4,'1'),false);
 for(const bad of [undefined,null,0,1,'4',-1,5,3.5])assert.equal(launch(bad,null),false);
});

test('DensePerf requires the two-frame data hold and a drained worker queue after travel',()=>{
 const clean={pending:0,waiting_frames:0,submitted:5,completed:5,deferred:97,worker_payloads:95,shutdown_payloads:2,min_release_frames:2};
 for(const fault of [null,{pending:1},{waiting_frames:1},{completed:4},{min_release_frames:1},
  {worker_payloads:94},{shutdown_payloads:-1},{deferred:0}]){
  assert.equal(receipt({data_retirement:fault&&{...clean,...fault}}).success,false);
 }
});

test('Alloy entry, travel and rejoin require their own visible image, live poses and current shadow maps',()=>{
 for(const select of [c=>c.visits[0],c=>c.visits[0].travel,c=>c.visits[1]]){
  const check=completeCheck(),visit=select(check);
  visit.shadowLights=5;
  Object.assign(visit.shadows,{boundMaps:5,departing:1});
  assert.equal(receipt({alloy_live_check:check}).success,true);
  for(const fault of [{entryPresented:false},{surfaceVisible:false},{surfaceAligned:false},{poseArmed:false},{poseOwners:139},
    {shadows:{...visit.shadows,currentBound:3,departing:2}},{shadows:{...visit.shadows,departing:0}},
    {shadows:{...visit.shadows,fadeReserve:0}},{shadowLights:4}]){
   const bad=completeCheck();
   Object.assign(select(bad),visit,fault);
   assert.equal(receipt({alloy_live_check:bad}).success,false,JSON.stringify(fault));
  }
 }
});

test('DensePerf separates click and movement shadow counts and allows a fading map',()=>{
 const check=completeCheck(),first=check.visits[0],walk=first.walk;
 const valid=()=>receipt({alloy_live_check:check}).success;
 Object.assign(walk,{departing:1,boundMaps:5});
 assert.equal(valid(),true);
 for(const change of [{requested:3},{currentBound:3},{boundMaps:4},{departing:5,boundMaps:9},
   {framesWithDepartures:0},{framesWithDepartures:123},{framesWithDepartures:1.5},
   {walk_sun_frames:120},{sun_frames:122},{point_frames:122},{lit_frames:120},
   {presents:119,walk_sun_frames:119,lit_frames:119}]){
  first.walk={...walk,...change};
  assert.equal(valid(),false,JSON.stringify(change));
 }
 first.walk=walk;
 for(const name of ['idle','walk','orbit','busy']){
  const phase=first[name];
  first[name]={...phase,sun_frames:undefined};
  assert.equal(valid(),false,name);
  first[name]=phase;
 }
});

test('Zero requested point shadows still require sun coverage',()=>{
 const check=completeCheck(),first=check.visits[0];
 for(const v of [first,first.travel,check.visits[1]]){
  Object.assign(v,{shadowMin:0,shadowLights:0,cameraFramesAtBudget:0});
  Object.assign(v.shadows,{requested:0,currentBound:0,boundMaps:0});
 }
 for(const name of ['idle','walk','orbit','busy'])Object.assign(first[name],{shadow_min:0,point_frames:0});
 Object.assign(first.walk,{lit_frames:0,requested:0,currentBound:0,boundMaps:0,framesWithDepartures:0});
 const valid=()=>receipt({alloy_live_check:check,launch_shadow_limit:0},true,{},false,false,false,false,false,false,'0').success;
 assert.equal(valid(),true);
 first.walk.sun_frames--;
 assert.equal(valid(),false);
 first.walk.sun_frames++;
 first.walk.lit_frames++;
 assert.equal(valid(),false);
});

test('DensePerf rejects area lighting that survived disconnect',()=>{
 const check=completeCheck(),end=check.final;
 for(const [state,keys] of [[end.shadows,Object.keys(end.shadows)],[end,['lights','localLights','shadowLights']]]){
  for(const name of keys){
   state[name]=1;
   assert.equal(receipt({alloy_live_check:check}).success,false,name);
   state[name]=0;
  }
 }
});

test('Alloy requires two independently presented visits and complete area retirement on any display',()=>{
 const {visits,final}=completeCheck();
 const accepted=state=>receipt({alloy_live_check:{...completeCheck(),...state}}).success;
 for(const screen of [0,1,2])assert.equal(accepted({screen}),true);
 for(const invalid of [{step:'enter world'},{screen:-1},{screen:null},{screen:0.5},{failure:'area lost'},{visits:null},{visits:[visits[0]]},
  {visits:[...visits,visits[1]]},{visits:[null,visits[1]]},{visits:[visits[0],{...visits[1],connection:visits[0].connection}]},
  {final:null}])assert.equal(accepted(invalid),false);
 for(const fault of [{ground_hit:false},{server_distance:0},{client_distance:2},{client_distance:0.7},{presents:1},{lit_frames:121},{walk_sun_frames:121},{sun_frames:119},{alloy_distance:0.5},{joint_poses:1},{clips:[]}]){
  assert.equal(accepted({visits:[{...visits[0],walk:{...visits[0].walk,...fault}},visits[1]]}),false);
 }
 for(const fault of [{surfaceVisible:true},{poseOwners:1},{shadows:{...final.shadows,departing:1}},{particles:null},{particles:{...final.particles,gpuGroups:1}},{retired:1},{generation:1},{tiles:1},{textures:1},{props:1},{propParts:1},{actors:1},{pieces:1},{actorParts:1},{plt:1},{placeableLights:1},{shadows:{boundMaps:1}},{faults:1}])
  assert.equal(accepted({final:{...final,...fault}}),false);
});

test('opt-in window checks prove movement and restoration without requiring a second display',()=>{
 const verify=change=>{
  const check=completeCheck(),visit=check.visits[0];
  const origin={screen:0,x:-1600,y:64,width:1280,height:800};
  const shown=(stage,patch)=>({...origin,stage,visible:true,aligned:true,stable:24,presents:24,shadows:4,requested:4,departing:0,boundMaps:4,faults:0,
   partyScene:4194306,partyCamera:4194307,mapHit:'pb_but_map',...patch});
  visit.windowStart=origin;
  visit.windowChanges=[shown('move',{x:-1550}),shown('maximize',{width:1920,height:1009}),
   shown('fullscreen',{width:1920,height:1080}),{stage:'minimize',stable:6,presents:0,visible:false,
    partyScene:4194306,partyCamera:4194307,mapHit:false},shown('restore')];
  change(visit.windowChanges);
  return receipt({alloy_live_check:check},true,{},false,true).success;
 };
 assert.equal(receipt({},true,{},false,true).success,false);
 assert.equal(verify(()=>{}),true);
 for(const reject of [r=>r.pop(),r=>r.reverse(),r=>r[0].x=-1600,r=>r[1].aligned=false,
  r=>r[2].presents=23,r=>r[3].visible=true,r=>r[3].presents=1,r=>r[3].stable=5,
  r=>r[0].partyScene=0,r=>delete r[1].mapHit,r=>r[2].mapHit='',r=>r[4].mapHit='pb_portrait',
  r=>r[3].partyScene++,r=>delete r[3].partyCamera,r=>r[3].mapHit=true,r=>r[4].partyScene++,r=>r[4].partyCamera++,
  r=>r[4].x++,r=>r[4].width--,r=>r[4].shadows--,r=>r[1].boundMaps--,r=>r[0].requested--,r=>r[2].departing++])assert.equal(verify(reject),false);
});

test('DensePerf requires all 48 lamp owners and the controlled wizard’s duration light',()=>{
 const owners=completeCheck().visits[0].localOwners;
 for(const fault of [{localLights:48},{placeableLights:47},{localOwners:null},
  ...[{placed:47},{invalid:1},{player:[]},{player:[...owners.player,...owners.player]},
   {player:[{program:333,model:'fx_light_clr'}]},{player:[{program:302,model:'fx_placeable01'}]}]
    .map(change=>({localOwners:{...owners,...change}}))]){
  const check=completeCheck();
  Object.assign(check.visits[0],fault);
  assert.equal(receipt({alloy_live_check:check}).success,false);
 }
});

test('a picked Alloy object must be examined before traveling on the same connection to a new area',()=>{
 const invalid=patch=>{
  const check=completeCheck();
  Object.assign(check.visits[0],patch);
  assert.equal(receipt({alloy_live_check:check}).success,false);
 };
 const first=completeCheck().visits[0];
 for(const patch of [{interaction:null},{trigger:0},{trigger_pick:null},{trigger_pick:{id:38,destination:[50,20,0]}},
  {trigger_pick:{id:37,destination:[49,20,0]}},{travel:null},{actor_pick:null}])invalid(patch);
 for(const sends of [[],[triggerSend,triggerSend],...[{connection:3},{areaId:1},{generation:2},{sent:false},
  {targetId:38},{position:null},{sequence:-1},{sequence:256}].map(patch=>[{...triggerSend,...patch}])])
  assert.equal(receipt({},true,{alloyTriggerSends:sends}).success,false);
 for(const fault of [{id:0},{same_owner:false},{distance:0.09},{distance:Infinity},{leg:-1},{leg:0.7},{torso:0.7},{torso:2}])
  invalid({actor_pick:{...first.actor_pick,...fault}});
 for(const fault of [{picked:0},{examined:43},{resident:false}])invalid({interaction:{...first.interaction,...fault}});
 for(const fault of [{area_id:first.area_id},{connection:3},{generation:1},{retired:0},{tiles:99},
  {props:79,published:79},{player:false},{actorVerified:false},{environmentVerified:false},{startWorldMs:45000},
  {lighting:{...first.lighting,windX:NaN}},{lighting:{...first.lighting,areaFlags:2**31}},{controlled:{...first.controlled,scale:0}},
  {controlled:{...first.controlled,opacity:0.5}},{controlled:{...first.controlled,hitAlpha:0}},{shadowMin:3},{presents:0},{faults:1}])
  invalid({travel:{...first.travel,...fault}});
});

test('ground spell preview requires an active shape, cancellation and clean shader constants on disconnect',()=>{
 for(const fault of [null,{type:0},{shape:0},{range:Infinity},{sizeX:0},{a:0},{spell:-1},{active:false},{cleared:false}]){
  const check=completeCheck(),v=check.visits[0];
  v.spell_preview=fault&&{...v.spell_preview,...fault};
  assert.equal(receipt({alloy_live_check:check}).success,false);
 }
 for(const [field,fault] of [['replacement',{x:42}],['replacement',{presents:205}],['replacement',{uploaded:false}],
  ['replacement',{scene:14}],['replacement',{spell:11}],['disabled',{camera:0}],['disabled',{r:1}],
  ['disabled',{uploaded:false}],['disabled',{flags:16}],['disabled',{presents:209}]]){
  const check=completeCheck();
  Object.assign(check.visits[0].spell_preview[field],fault);
  assert.equal(receipt({alloy_live_check:check}).success,false);
 }
 for(const fault of [null,{type:2},{active:true},{range:1},{shape:1},{camera:13},{uploaded:true},{feat:-1}]){
  const check=completeCheck(),v=check.final;
  v.targetPreview=fault&&{...v.targetPreview,...fault};
  assert.equal(receipt({alloy_live_check:check}).success,false);
 }
});

test('all three area maps require current player and area scope, revealed tiles and ongoing Vulkan presents',()=>{
 for(const select of [c=>c.visits[0],c=>c.visits[0].travel,c=>c.visits[1]]){
  for(const fault of [null,{success:false},{marker:false},{view:0},{tiles:2},{explored:4},{presents:1},
   {scope:[]},{scope:[1,2147483649,22]},{scope:[2,2147483649,21]}]){
   const check=completeCheck(),v=select(check);
   v.map=fault&&{...v.map,...fault};
   assert.equal(receipt({alloy_live_check:check}).success,false);
  }
 }
});

test('hover must match the examined object, Tab must draw multiple highlights and all glow must retire',()=>{
 const {highlights}=completeCheck().visits[0];
 const {hover,tab}=highlights;
 for(const fault of [null,{picked:43},{cleared:false},{detached:false},{scene:12},{hover:{...hover,texture:''}},
  {tab:{...tab,scene:12}},{axisFirst:null},{axisChanged:{...highlights.axisFirst,present:320}},
  {axisChanged:{...highlights.axisChanged,present:301}},{axisChanged:{...highlights.axisChanged,quads:32}},{hover:null},{hover:{...hover,roots:2}},{hover:{...hover,quads:0}},
  {hover:{...hover,resident:false}},{tab:null},{tab:{...tab,roots:1}},{tab:{...tab,quads:1.5}},{tab:{...tab,resident:false}}]){
  const check=completeCheck();
  check.visits[0].highlights=fault&&{...highlights,...fault};
  assert.equal(receipt({alloy_live_check:check}).success,false);
 }
 for(const field of ['travel','rejoin']){
  const check=completeCheck(),next=field==='travel'?check.visits[0].travel:check.visits[1];
  next.glow.scene=next.worldScene=check.visits[0].worldScene;
  assert.equal(receipt({alloy_live_check:check}).success,false);
 }
 for(const fault of [null,{scene:11},{texture:'fxpa_dot02'},{axis:1},{roots:1},{quads:1},{resident:true}]){
  const check=completeCheck();
  check.final.glow=fault&&{...check.final.glow,...fault};
  assert.equal(receipt({alloy_live_check:check}).success,false);
 }
});

test('DensePerf requires live grass on all visits, every measured present and no retained grass on disconnect',()=>{
 for(const field of ['first','travel','rejoin']){
  for(const fault of [{active:false},{mode:0},{ready:0},{kinds:0},{faces:0},{enrolled:99},{enrolled:100},{aabbEnrolled:99},{aabbEnrolled:101},{patches:0},{casters:false},
    {ground:false},{castLive:false},{cascadeMask:0},{sampledMask:0},{sampledMask:2},{sampledMask:17},{near:0},{overflow:1},{refused:1},{capped:true},{scale:0},{classified:0},{drawn:0}]){
   const check=completeCheck();
   const visit=field==='first'?check.visits[0]:field==='travel'?check.visits[0].travel:check.visits[1];
   Object.assign(visit.grass,fault);
   assert.equal(receipt({alloy_live_check:check}).success,false);
  }
 }
 for(const phase of ['idle','walk','orbit','busy']){
  const check=completeCheck();
  check.visits[0][phase]={...check.visits[0][phase],grass_frames:119};
  assert.equal(receipt({alloy_live_check:check}).success,false);
 }
 for(const [i,fault] of [[0,{cards:0}],[1,{gain:2}],[2,{patches:1}],[3,{scale:0.5}]]){
  const check=completeCheck();
  Object.assign(check.visits[1].grassChanges[i],fault);
  assert.equal(receipt({alloy_live_check:check}).success,false);
 }
 for(const fault of [{active:true},{held:1},{pending:true},{enrolled:1},{aabbEnrolled:1},{resident:1},{classified:1},{casters:true},{cascadeMask:1},{sampledMask:1},{reuseFrames:1},{faces:1},{ready:1},{drawn:1}]){
  const check=completeCheck();
  Object.assign(check.final.grass,fault);
  assert.equal(receipt({alloy_live_check:check}).success,false);
 }
});

test('Grass needs a fresh sampled cascade within four frames even after a valid cache hit',()=>{
 for(const [wait,reused,ok] of [[3,3,true],[4,4,false],[3,2,false],[-1,0,false]]){
  const check=completeCheck();
  check.visits[0].travel.grassRefreshWait=wait;
  check.visits[0].travel.grass.reuseFrames=reused;
  assert.equal(receipt({alloy_live_check:check}).success,ok);
 }
});

test('Alloy measurements reject a missing or divergent player transform in any phase',()=>{
 for(const phase of ['idle','walk','orbit','busy']){
  for(const fault of [{player_frames:119},{max_position_error:0.01},{max_position_error:null},
   {max_facing_error_deg:0.2},{max_facing_error_deg:-1},{max_facing_error_deg:undefined}]){
   const check=completeCheck();
   check.visits[0][phase]={...check.visits[0][phase],...fault};
   assert.equal(receipt({alloy_live_check:check}).success,false);
  }
 }
});

test('functional Alloy visits require full gameplay checks and cannot satisfy a timing run',()=>{
 function functionalCheck(){
  const check=completeCheck(),first=check.visits[0];
  check.functional_only=true;
  for(const current of [...check.visits,first.travel,check.final])current.timing=null;
  for(const phase of [first.idle,first.orbit,first.walk,first.busy]){
   phase.functional_only=true;
   for(const field of ['window_totals','window_ms','wall_ms','draw_ms','publication_ms'])delete phase[field];
  }
  return check;
 }
 const accepts=(check,enabled=true)=>receipt({alloy_live_check:check},true,{},enabled).success;
 assert.equal(accepts(functionalCheck()),true);
 assert.equal(accepts(functionalCheck(),false),false);
 const scaled=functionalCheck();
 for(const scene of [scaled.visits[0],scaled.visits[0].travel,scaled.visits[1]]){
  Object.assign(scene,{renderWidth:1152,targetRenderWidth:1152,renderHeight:720,targetRenderHeight:720});
 }
 assert.equal(accepts(scaled),true);
 for(const fault of [{screenW:1152},{screenH:720},{swapWidth:1152},{swapHeight:720},
  {renderHeight:800},{targetRenderWidth:1280},{targetRenderHeight:undefined},
  {renderWidth:0,targetRenderWidth:0},{renderHeight:1.5,targetRenderHeight:1.5}]){
  const changed=structuredClone(scaled);
  Object.assign(changed.visits[0].travel,fault);
  assert.equal(accepts(changed),false);
 }
 const noInventory=receipt({alloy_live_check:functionalCheck()},true,{},true,false,false,false,false,true);
 assert.equal(noInventory.success,false);
 assert.equal(noInventory.alloyBackpackCheck.stage,'entry');
 const inspect=proof=>{
  const check=functionalCheck();
  check.visits[0].inspector=proof;
  return receipt({alloy_live_check:check},true,{},true,false,false,false,false,false,'4',false,true);
 };
 const row={id:22,lifetime:6,commands:14,bytes:161820,pages:4,maxPayload:50400,pieces:10,runs:2,models:10,sources:12};
 const player={...row,id:21,lifetime:5};
 const proof={settings:1,view:2,owner:21,closed:true,records:[row,player]};
 assert.equal(inspect(proof).success,true);
 assert.equal(inspect(null).success,false);
 for(const failure of [{settings:2},{owner:22},{closed:false},{records:[row]},{records:[player,player]},
  {records:[row,{...player,lifetime:6}]},{records:[{...row,maxPayload:131073},player]},
  {records:[{...row,pieces:0},player]},{records:[row,{...player,runs:0}]},
  {records:[{...row,commands:0},player]},{records:[row,{...player,sources:0}]}]){
  const report=inspect({...proof,...failure});
  assert.equal(report.inspectorVerified,false);
  assert.equal(report.success,false);
 }
 const withChat=functionalCheck();
 const chatVisit=(view)=>({view,cancelled:true,godotArt:false,quickbarBlocked:true,quickbarRestored:true,sent:0,
  focusEvents:2,length:1,textCommands:1,skinCommands:1,delivered:2,lines:2,staleRejected:true,unsupportedKey:true,completion:[22,21,12]});
 withChat.visits[0].chat={active:true,view:11};
 withChat.visits[0].travel.chat={active:true,view:11};
 withChat.visits[1].chat={active:true,view:21};
 withChat.final.chat=null;
 withChat.visits[0].chatInput=chatVisit(11);
 withChat.visits[0].travel.chatInput=chatVisit(11);
 withChat.visits[1].chatInput={...chatVisit(21),tell:{sent:1,lines:1,portraits:1}};
 withChat.visits[0].chatInput.travelTyping=true;
 withChat.visits[0].chatInput.channelLabels=63;
 withChat.visits[0].chatInput.settingsCancelled=true;
 withChat.visits[0].travel.chatInput.travelReleased=true;
 withChat.visits[0].travel.chatInput.releasedAt=2;
 withChat.visits[1].chatInput.releasedAt=3;
 const chatAccepted=(check,echoes=1)=>receipt({alloy_live_check:check},true,{selfTell:{echoes}},true,false,false,true,true).success;
 assert.equal(chatAccepted(withChat),true);
 const savedBar=structuredClone(withChat);
 const profileAccepted=check=>receipt({alloy_live_check:check},true,{},true,false,false,true,false,false,'4',true).success;
 const barSamples=check=>[check.visits[0],check.visits[0].travel,check.visits[1]];
 for(const v of barSamples(savedBar)){
  Object.assign(v.chatInput,{custom:true,key:74,ctrl:true,slot:1,requests:0});
  v.quickbar={...v.quickbar,restoredFlags:13,profile:{rows:2,slots:24,side:false,locked:true,compass:true}};
 }
 assert.equal(profileAccepted(savedBar),true);
 for(const change of [v=>v.chatInput.custom=false,v=>v.chatInput.key=70,v=>v.chatInput.ctrl=false,
  v=>v.chatInput.slot=0,v=>v.chatInput.requests=1,v=>v.quickbar.restoredFlags=8,
  v=>v.quickbar.profile.slots=12,v=>v.quickbar.profile.side=true,v=>v.quickbar.profile.compass=false]){
  for(let i=0;i<3;i++){
   const bad=structuredClone(savedBar);
   change(barSamples(bad)[i]);
   assert.equal(profileAccepted(bad),false,String(change));
  }
 }
 assert.equal(chatAccepted(withChat,0),false);
 for(let i=0;i<3;i++){
  const missingSkin=structuredClone(withChat);
  barSamples(missingSkin)[i].chatInput.skinCommands=0;
  assert.equal(chatAccepted(missingSkin),false,`Missing native chat skin at visit ${i}`);
 }
 for(const change of [c=>delete c.visits[0].travel.chatInput,c=>c.visits[1].chatInput.view=c.visits[1].chat.view=11,
  c=>c.visits[0].chat.active=false,c=>c.visits[0].travel.chat.view=19,c=>delete c.visits[1].chat,
  c=>delete c.visits[0].travel.chatInput.releasedAt,c=>c.visits[0].travel.chatInput.releasedAt=3,
  c=>delete c.visits[1].chatInput.releasedAt,c=>c.visits[1].chatInput.releasedAt=2,
  c=>c.final.chat={active:false,view:21},c=>delete c.final.chat,
  c=>c.visits[0].chatInput.godotArt=true,c=>c.visits[0].chatInput.staleRejected=false,
  c=>c.visits[0].chatInput.channelLabels=31,c=>c.visits[0].chatInput.settingsCancelled=false,
  c=>c.visits[0].travel.chatInput.completion[1]=0,
  c=>c.visits[0].travel.chatInput.travelReleased=false,c=>c.visits[1].chatInput.tell.portraits=0,
  c=>c.visits[1].chatInput.textCommands=0,c=>c.visits[1].chatInput.quickbarRestored=false]){
  const changed=structuredClone(withChat);change(changed);
  assert.equal(chatAccepted(changed),false,String(change));
 }
 const withItems=functionalCheck();
 withItems.final.retired=4;
 withItems.item_visit={retired:3,connection:5,generation:1,epoch:1,area_id:2147483649,tiles:100,skipped:0,timing:null,faults:0,
  cleric:{active:true,items:4,spellRows:840,hits:Array.from({length:12},(_,i)=>i),buttons:[
   {index:4,item:17,second:18,icon:''},
   {index:5,item:19,second:0,param:0xff0000,icon:'is_resurrec',recorded:true},
   {index:6,item:20,second:0,param:0xff0000,icon:'is_flmstrike',recorded:true}]}};
 const checksItems=c=>receipt({alloy_live_check:c},true,{},true,false,true).success;
 assert.equal(checksItems(withItems),true);
 assert.equal(accepts(withItems),false);
 assert.equal(checksItems(functionalCheck()),false);
 for(const change of [
  c=>c.final.retired=3,c=>c.item_visit.timing={},c=>c.item_visit.connection=c.visits[0].connection,
  c=>c.item_visit.epoch++,c=>c.item_visit.skipped++,c=>c.item_visit.area_id++,
  c=>c.item_visit.cleric.buttons[0].second=0,c=>c.item_visit.cleric.buttons[1].icon='',
  c=>c.item_visit.cleric.buttons[2].recorded=false]){
   const changed=structuredClone(withItems);
   change(changed);
   assert.equal(checksItems(changed),false,String(change));
 }
 assert.equal(accepts(completeCheck()),false);
 for(const change of [
  c=>c.visits[0].travel.timing={},c=>c.visits[1].timing={},
  c=>c.visits[0].idle.wall_ms={},c=>c.visits[0].busy.window_totals={},
  c=>c.visits[0].walk.player_frames--,c=>c.visits[0].walk.walk_sun_frames--,
  c=>c.visits[0].walk.sun_frames--,c=>c.visits[0].orbit.point_frames--,
  c=>c.visits[0].orbit.max_position_error=3,c=>c.visits[0].busy.grass_frames--,
  c=>c.visits[0].busy.server_distance=0,c=>c.visits[0].travel.connection=99,
  c=>c.visits[1].connection=c.visits[0].connection,c=>c.final.textures=1]){
   const check=functionalCheck();
   change(check);
   assert.equal(accepts(check),false,String(change));
 }
});

test('Alloy timings require the full camera sweep and the server-confirmed busy walk',()=>{
 for(const [key,patch] of [['idle',{frames:119}],['walk',{publication_ms:null}],['orbit',{end_degrees:50}],
  ['busy',{frames:14}],['busy',{server_distance:0}],['busy',{display_distance:0}],['busy',{shadow_min:3}],
  ['idle',{window_totals:{gpu_frames:119}}],['busy',{wall_ms:{mean:5,p95:15,p99:10}}]]){
  const check=completeCheck();
  const first=check.visits[0];
  first[key]={...first[key],...patch};
  assert.equal(receipt({alloy_live_check:check}).success,false);
 }
});

test('only initial CX bounds publication can precede DensePerf sun coverage',()=>{
 function run(waits,change=()=>{}){
  const check=completeCheck(),first=check.visits[0];
  first.shadows.boundsWaits=waits;
  first.shadows.sunFrames=first.frames-waits;
  change(first,check);
  return receipt({alloy_live_check:check}).success;
 }
 for(const waits of [0,1,2])assert.equal(run(waits),true);
 for(const waits of [-1,0.5,3,'1',null,undefined])assert.equal(run(waits),false);
 for(const change of [
  v=>v.shadows.sunFrames--,v=>v.shadows.sunFrames++,v=>v.shadows.warming=true,
  v=>v.cameraSunFrames--,v=>v.cameraSunFrames++,
  v=>{v.travel.shadows.boundsWaits=1;v.travel.shadows.sunFrames--},
  (_,t)=>{t.visits[1].shadows.boundsWaits=1;t.visits[1].shadows.sunFrames--},
  (_,t)=>t.final.shadows.boundsWaits=1,(_,t)=>t.final.shadows.warming=true
 ])assert.equal(run(2,change),false);
});

test('both Alloy visits need camera movement, active area, visible draws and fault-free presents',()=>{
 const {visits}=completeCheck();
 for(const index of [0,1]){
  for(const fault of [{connection:0},{area_id:null},{generation:-1},{retired:1-index},{tiles:0},{props:0},{propParts:0},{published:1},{shadowMin:3},{shadowSamples:119},{cameraChecks:119},{renderWidth:1152},
   {lighting:{...visits[index].lighting,rotW:0}},{lighting:{...visits[index].lighting,eyeY:NaN}},
   {lighting:{...visits[index].lighting,verticalFov:180}},
   {particles:null},{particles:{...visits[index].particles,emitters:239}},{particles:{...visits[index].particles,additive:0}},
   {particles:{...visits[index].particles,missingTextures:1}},{particles:{...visits[index].particles,gpuParticles:2419}},
   {particles:{...visits[index].particles,lostBirths:1}},{particles:{...visits[index].particles,gpuGroups:0}},
   {fogVerified:false},{lighting:{...visits[index].lighting,fog:false}},{lighting:{...visits[index].lighting,fogStart:45}},
   {lighting:{...visits[index].lighting,far:30}},{lighting:{...visits[index].lighting,followsPlayer:false}},
   {lighting:{...visits[index].lighting,fogG:NaN}},
   {lighting:null},{lighting:{...visits[index].lighting,latched:false}},{lighting:{...visits[index].lighting,sun:false}},
   {lighting:{...visits[index].lighting,dayDim:1}},{lighting:{...visits[index].lighting,diffuseR:0}},
   {cameraFramesAtBudget:119},{cameraFramesAtBudget:121},
   {shadows:{...visits[index].shadows,cascades:3}},{shadows:{...visits[index].shadows,sunViews:0}},
   {shadows:{...visits[index].shadows,sunFrames:visits[index].frames-1}},
   {shadows:{...visits[index].shadows,sunFrames:visits[index].frames+1}},
   {shadows:{...visits[index].shadows,areaDrawCalls:0}},{shadows:{...visits[index].shadows,boundMaps:0}},{height:0},{width:0},
   {player:false},{controlled:null},{playingActors:0},{actors:0},{publishedActors:0},{actorParts:2},{pieces:0},{plt:0},
   {draws:0},{draws:1.5},{frames:1,presents:1},{presents:0},{presents:127},{camera_degrees:1},
   {camera_degrees:181},{camera_degrees:NaN},{faults:1},{skipped:1}]){
   const check=completeCheck();
   Object.assign(check.visits[index],fault);
   assert.equal(receipt({alloy_live_check:check}).success,false,`visit ${index} ${JSON.stringify(fault)}`);
  }
 }
});
