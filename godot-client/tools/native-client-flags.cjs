'use strict';
// Configuration/source inventory only. Never imports Electron, decoders or renderers.
const fs=require('node:fs'),path=require('node:path'),crypto=require('node:crypto');
const {rejectRetiredSceneryOption}=require('./native-loading-pipeline.cjs');
const registryFile=path.resolve(__dirname,'../systems/native_data/client_feature_registry.json');
const registry=JSON.parse(fs.readFileSync(registryFile,'utf8'));
if(registry.version!==1)throw Error('Unsupported native feature registry');
const definitions=new Map(registry.features.map(row=>[row.name,row]));
const retiredLightOptions=new Set(['light-input-registry','light-input-read','light-input-proof','light-pair-layer-repair',
 'light-pair-filter','light-dictionary-read','light-input-lifetime','light-member-read']);
const hash=bytes=>crypto.createHash('sha256').update(bytes).digest('hex');
function validateValue(definition,value){
 if(definition.type==='integer'){
  if(!/^[1-9][0-9]*$/.test(value)||!Number.isSafeInteger(Number(value))||Number(value)<definition.minimum||Number(value)>definition.maximum)throw Error('Invalid --'+definition.name+'; expected integer '+definition.minimum+'..'+definition.maximum);
 }else if(!definition.choices.includes(value))throw Error('Invalid --'+definition.name+'; expected '+definition.choices.join('|'));
 return value;
}
function parseManagedOptions(argv=[],{native=false}={}){
 if(!Array.isArray(argv)||argv.some(value=>typeof value!=='string'))throw Error('Client arguments must be strings');
 const values=Object.fromEntries(registry.features.map(row=>[row.name,row.default])),explicit=[];
 for(const argument of argv){
  if(!argument.startsWith('--'))continue;
  const split=argument.indexOf('='),name=argument.slice(2,split<0?undefined:split),definition=definitions.get(name);
  if(retiredLightOptions.has(name))throw Error('Retired Godot light option --'+name);
  if(name==='particle-animation-snapshot'||name==='particle-sim-reuse')throw Error('Retired Godot particle option --'+name);
  if(name==='combined-backpack')throw Error('Retired Godot inventory option --'+name);
  rejectRetiredSceneryOption(name);
  if(!definition)continue;
  if(!native&&definition.directHost===false)throw Error('--'+name+' is a native output; select --loading-pipeline instead');
  if(explicit.includes(name))throw Error('Repeated client option --'+name);
  let value=split<0?definition.bare:argument.slice(split+1);
  if(value===undefined)throw Error('--'+name+' requires a value');
  values[name]=validateValue(definition,value);explicit.push(name);
 }
 for(const name of explicit){
  const definition=definitions.get(name);
  for(const [dependency,value]of Object.entries(definition.requires??{}))if(values[dependency]!==value)throw Error('--'+name+' requires --'+dependency+'='+value);
 }
 return {values,explicit};
}
// Environment choices are canonicalized once at the ingress. Frozen production
// selections persist that argument and revalidate with an empty environment.
function canonicalPerformanceArguments(argv=[],{env={}}={}){
 if(!Array.isArray(argv)||argv.some(value=>typeof value!=='string'))throw Error('Client arguments must be strings');
 const choices=argv.filter(value=>value==='--native-runtime'||value.startsWith('--native-runtime='));
 if(choices.length>1)throw Error('Repeated native client option --native-runtime');
 if(choices.length&&!/^--native-runtime=(editor|release|review-cx|review-rig-apply)$/.test(choices[0]))throw Error('Invalid native engine runtime');
 const choice=choices.length?undefined:env.NWN_GODOT_RUNTIME;
 if(choice!==undefined&&choice!==''&&!['editor','release'].includes(choice))throw Error('Invalid NWN_GODOT_RUNTIME');
 return choice?[...argv,'--native-runtime='+choice]:[...argv];
}
function resolvePerformanceOptions(argv=[],context={}){
 argv=canonicalPerformanceArguments(argv,context);
 const parsed=parseManagedOptions(argv),nativeArguments=[];
 const names=new Set(argv.filter(a=>a.startsWith('--')).map(a=>a.slice(2).split('=',1)[0]));
 // Covers every declared host/bootstrap check, including composed action checks
 // and the visual and particle-crowd routes.
 const isolated=[...names].some(name=>/(?:^|-)(?:check|visual|probe)(?:-|$)/.test(name)||['action-particle-crowd','local-stream-abort','native-headless'].includes(name));
 const runtimeChoice=argv.find(value=>value.startsWith('--native-runtime='))?.slice('--native-runtime='.length);
 const nativeRuntime={value:runtimeChoice??'editor',explicit:runtimeChoice!==undefined};
 const packaged=nativeRuntime.value==='release';
 if(nativeRuntime.explicit&&parsed.explicit.includes('performance-runtime')&&parsed.values['performance-runtime']==='verified-native')throw Error('Explicit editor/release runtime conflicts with --performance-runtime=verified-native');
 const explicitStandard=parsed.explicit.includes('performance-runtime')&&parsed.values['performance-runtime']==='standard';
 if(runtimeChoice==='review-cx'&&!explicitStandard)throw Error('The CX review runtime requires explicit --performance-runtime=standard');
 if(runtimeChoice==='review-rig-apply'&&!explicitStandard)throw Error('The rig review runtime requires explicit --performance-runtime=standard');
 const interactiveGameplay=!isolated&&!packaged;
 const normalGameplay=interactiveGameplay&&!nativeRuntime.explicit&&!explicitStandard;
 const preset=registry.normalGameplayDefaults;
 if(interactiveGameplay){
  if(!preset||preset.version!==1)throw Error('Normal gameplay performance policy is unavailable');
  if(normalGameplay){
   for(const [name,value]of Object.entries(preset.values))if(!parsed.explicit.includes(name))parsed.values[name]=validateValue(definitions.get(name),value);
  }
  if(!parsed.explicit.includes('render-thread'))parsed.values['render-thread']=validateValue(definitions.get('render-thread'),preset.values['render-thread']);
 }
 // Every graphical client needs CX's font exports, including isolated checks.
 // Headless data fixtures keep their existing engine and runtime selection.
 const graphical=!names.has('native-headless');
 if(graphical&&isolated&&!nativeRuntime.explicit&&!explicitStandard)
  parsed.values['performance-runtime']='verified-native';
 // The visible legacy Profile switch still selects logging. Only explicit,
 // conflicting detailed-profiling input rejects; implicit normal OFF yields.
 if(argv.includes('--native-profile')){
  if(parsed.explicit.includes('detailed-profiling')&&parsed.values['detailed-profiling']!=='saved')throw Error('Do not combine --native-profile with an explicit detailed-profiling policy');
  if(!parsed.explicit.includes('detailed-profiling'))parsed.values['detailed-profiling']='saved';
 }
 for(const name of ['drive-collision','drive-height-plan','drive-preview-height-index','drive-preview-worker','drive-preview-surface-cache','world-snapshot-preparation','world-snapshot-verified-packet','entry-commit','entry-commit-budget','binary-clips']){
  if(parsed.explicit.includes(name))nativeArguments.push('--'+name+'='+parsed.values[name]);
 }
 if(parsed.values['detailed-profiling']!=='saved')nativeArguments.push('--profile='+(parsed.values['detailed-profiling']==='on'?'true':'false'));
 const runtimePolicy=require('./native-performance-runtime.cjs');
 const renderCore=runtimePolicy.acceptedRenderCore(normalGameplay&&parsed.values['performance-runtime']==='verified-native',graphical);
 nativeArguments.push(...renderCore.flags);
 const thread=parsed.values['render-thread'];
 return {runtime:parsed.values['performance-runtime'],nativeRuntime,renderThread:thread,engineArguments:thread==='default'?[]:['--render-thread',thread],nativeArguments,renderCore,
  policy:{normalGameplay,isolated,packaged,explicitStandard,defaults:normalGameplay?'accepted-normal-gameplay':interactiveGameplay?'interactive-rendering':'conservative',explicitChoicesHonored:true},
  requested:Object.fromEntries(registry.features.filter(row=>row.forwarder==='performance').map(row=>[row.name,{value:parsed.values[row.name],explicit:parsed.explicit.includes(row.name)}])),
  registry:{version:registry.version,file:registryFile,sha256:hash(fs.readFileSync(registryFile))},
  scope:'Resolved normal-gameplay policy plus explicit selections. Actual executable, render thread and feature use are independently verified.'};
}

function validateHostOptions(argv=[],project=path.resolve(__dirname,'..'),includeBootstrap=true){
 const parsed=parseManagedOptions(argv),inputs=parserInputs(project,includeBootstrap),inputMap=new Map(inputs.map(row=>[row.name,row])),known=new Set(inputMap.keys()),seen=new Set();
 for(const row of registry.features)known.add(row.name);
 const headless=argv.includes('--native-headless');
 known.add('list-flags');
 for(const argument of argv){
  if(!argument.startsWith('--'))continue;
  const name=argument.slice(2).split('=',1)[0];
  if(seen.has(name))throw Error('Repeated native client option --'+name);seen.add(name);
  const research=registry.researchOnly.find(row=>row.name===name);
  if(research)throw Error('--'+name+' is '+research.status+': '+research.reason);
  if(inputMap.get(name)?.headlessOnly&&!headless)throw Error('--'+name+' is available only for headless data checks');
  if(!known.has(name))throw Error('Unknown native client option --'+name+'; use --list-flags');
  const form=inputMap.get(name)?.forms??[];
  if(!definitions.has(name)&&form.length===1&&form[0]==='switch'&&argument.includes('='))throw Error('--'+name+' is a bare switch; scalar values are unsupported');
  if(!definitions.has(name)&&form.length===1&&form[0]==='value'&&!argument.includes('='))throw Error('--'+name+' requires a value');
 }
 if(parsed.values['native-runtime']==='review-cx'){
  const owned=argv.includes('--performance-runtime=standard')&&argv.includes('--local-only')&&argv.includes('--server=127.0.0.1:5133');
  const display=argv.some(value=>/^--native-screen=(0|[1-9][0-9]*)$/.test(value));
  const incompatible=[...seen].some(name=>/(?:^|-)(?:check|visual|probe)(?:-|$)/.test(name)||['public-servers','native-headless','native-debugger','native-runtime-package'].includes(name));
  if(!owned||!display||incompatible||!argv.includes('--render-thread=separate'))throw Error('CX review requires standard performance, separate rendering, an explicit secondary screen and the owned local server 127.0.0.1:5133');
 }
 return parsed;
}
function parserInputs(project=path.resolve(__dirname,'..'),includeBootstrap=true){
 const rows=new Map();
 for(const relative of ['tools/native-session-host.cjs',...(includeBootstrap?['tools/native-session-bootstrap.cjs']:[]),'tools/native-render-configuration.cjs']){
  const source=fs.readFileSync(path.join(project,relative),'utf8');
  const add=(name,index,form)=>{if(!/^[a-z][a-z0-9-]*$/.test(name))return;const record=rows.get(name)??{name,forms:[],parserSources:[]};if(!record.forms.includes(form))record.forms.push(form);const line=source.slice(0,index).split('\n').length;if(!record.parserSources.some(row=>row.file===relative&&row.line===line))record.parserSources.push({file:relative,line});rows.set(name,record);};
  for(const match of source.matchAll(/\barg\(['"]([a-z][a-z0-9-]*)['"]\)/g))add(match[1],match.index,'value');
  for(const match of source.matchAll(/process\.argv\.(?:includes|indexOf)\(['"]--([a-z][a-z0-9-]*)['"]\)/g))add(match[1],match.index,'switch');
  if(relative==='tools/native-render-configuration.cjs'){
   for(const name of require('./native-render-configuration.cjs').headlessRenderOptions){
    // The postprocess parser constructs its field names dynamically.
    if(!rows.has(name))add(name,source.indexOf(name),'value');
    rows.get(name).headlessOnly=true;
   }
  }
  // Protected bootstrap inputs are accepted before the protocol host starts.
  for(const match of source.matchAll(/(?:startsWith|includes)\(['"]--((?:private-login-pipe|barter-peer-key-pipe))=/g))add(match[1],match.index,'value');
 }
 return [...rows.values()].sort((a,b)=>a.name.localeCompare(b.name));
}
function nativeSourceFlags(project=path.resolve(__dirname,'..')){
 const files=[],found=new Map();
 const walk=relative=>{for(const entry of fs.readdirSync(path.join(project,relative),{withFileTypes:true})){if(entry.isSymbolicLink()||entry.name.startsWith('.'))continue;const name=path.posix.join(relative,entry.name);if(entry.isDirectory())walk(name);else if(/\.(gd|cpp|hpp)$/.test(entry.name))files.push(name);}};
 for(const root of ['systems','native','tools/native_parity'])if(fs.existsSync(path.join(project,root)))walk(root);
 for(const entry of fs.readdirSync(project,{withFileTypes:true}))if(entry.isFile()&&entry.name.endsWith('.gd'))files.push(entry.name);
 for(const file of files){const text=fs.readFileSync(path.join(project,file),'utf8');for(const match of text.matchAll(/['"]--([a-z][a-z0-9-]*[a-z0-9])(?:=|['"])/g)){const name=match[1],row=found.get(name)??{name,managed:definitions.has(name),ordinaryHostForwarding:definitions.get(name)?.forwarder??'not-declared',sources:[]};const line=text.slice(0,match.index).split('\n').length;row.sources.push({file,line});found.set(name,row);}}
 return [...found.values()].sort((a,b)=>a.name.localeCompare(b.name));
}
function catalogue(project=path.resolve(__dirname,'..')){
 const ingress=parserInputs(project),parameters=fs.readFileSync(path.join(project,'join-native.ps1'),'utf8').split(/\r?\n\$ErrorActionPreference/)[0];
 const powershell=[...new Set([...parameters.matchAll(/\$([A-Za-z][A-Za-z0-9]*)(?=\s*(?:=|,|\)))/g)].map(match=>match[1]))].sort();
 return {version:registry.version,scope:registry.scope,registrySha256:hash(fs.readFileSync(registryFile)),features:structuredClone(registry.features),normalGameplayDefaults:structuredClone(registry.normalGameplayDefaults),researchOnly:structuredClone(registry.researchOnly),applicationIngress:ingress,nativeSourceFlags:nativeSourceFlags(project),powershellParameters:powershell,defaultsNote:'Base registry defaults preserve direct/isolated routes; normalGameplayDefaults supplies the accepted normal gameplay policy, while explicit choices remain authoritative. Graphical startup uses Alloy and preserves the saved shadow limit unless explicitly overridden. Older rendering options apply only to headless data checks. Parser-only diagnostic options have no invented default. Native source entries list definitions; parser locations identify supported entry points, and runtime capability reports identify binary support.'};
}
function markdown(project){
 const data=catalogue(project),lines=['# Client flags and actual feature selection','','Generated by `node tools/native-client-flags.cjs --markdown`. The registry is `systems/native_data/client_feature_registry.json`. Startup and world reports record the selected implementation and available capabilities.','','Use `./join-native.ps1 -ListFlags` or `node tools/native-client-flags.cjs --list-flags`; both list options without starting a client or building native outputs. Add `--json` to the Node command for structured output.','','Ordinary gameplay through `join-native.ps1` selects the verified Core E runtime and movement DLL, separate rendering and detailed profiling off. Explicit runtime selections are honored. The table shows the base defaults used by isolated checks.','','| Option | Default | Values | Owner |','| --- | --- | --- | --- |'];
 for(const row of data.features)lines.push('| `--'+row.name+'` | `'+row.default+'` | '+(row.choices?row.choices.map(value=>'`'+value+'`').join(', '):row.minimum+'..'+row.maximum)+' | `'+row.owner+'` |');
 lines.push('','## Research options outside normal launch','','These options belong to the diagnostic entry points described below.');
 for(const row of data.researchOnly)lines.push('','- `--'+row.name+'` ('+row.status+'): '+row.reason);
 lines.push('','## Application ingress inventory','','This inventory lists options parsed by the host/bootstrap, including isolated test controls. The managed selections above supply validation and defaults. Use the owning parser to check which entry point accepts an option.','',data.applicationIngress.map(row=>'`--'+row.name+'`'+(row.headlessOnly?' (headless only)':'')).join(', '),'','## Native source option inventory','','This inventory lists literal options in GDScript/native source. Structured output includes their source locations. Managed entries use the defaults above; other entries require their owning diagnostic or native entry point. Check runtime capabilities for binary support.','',data.nativeSourceFlags.map(row=>'`--'+row.name+'`'+(row.managed?'':' (not managed)')).join(', '),'','## PowerShell launcher parameters','',data.powershellParameters.map(name=>'`-'+name+'`').join(', '),'','## Verification contract','','Startup manifests record requested selections, actual executable SHA, current-source signature, engine arguments, forwarded native arguments and native capability/thread/owner observations. Unavailable explicit capabilities return an error. World admission reports the active collision owner. Engine, render-thread, and loading selections are configured independently.','');
 return lines.join('\n');
}
module.exports={catalogue,markdown,parseManagedOptions,resolvePerformanceOptions,canonicalPerformanceArguments,validateHostOptions,registryFile};
if(require.main===module){
 const options=process.argv.slice(2);
 if(options.some(value=>!['--list-flags','--json','--markdown'].includes(value))||(!options.includes('--list-flags')&&!options.includes('--markdown')))throw Error('Use --list-flags [--json] or --markdown');
 process.stdout.write(options.includes('--json')?JSON.stringify(catalogue(),null,2)+'\n':markdown());
}
