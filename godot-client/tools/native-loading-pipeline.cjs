// Pure launch options only. Preparation, rendering, caching and file I/O remain native.
const streamed=Object.freeze([
 '--base-scenery-owner=retained',
 '--base-scenery-templates=retained',
 '--base-scenery-template-probe=ready',
 '--base-scenery-admission=timed',
 '--base-scenery-stream=continuous',
 '--model-template=recipe'
]);
const names=new Set(['loading-pipeline','shared-animation-preparation']);

function rejectRetiredSceneryOption(name){
 if(['static-scenery','base-scenery-draw','native-draw-cache','native-draw-cache-gib'].includes(name))throw Error('Retired Godot scenery option --'+name);
}

function resolveNativeLoadingPipeline(argv=[]){
 if(!Array.isArray(argv)||argv.some(value=>typeof value!=='string'))throw Error('Loading pipeline arguments must be strings');
 const options=new Map();
 for(const argument of argv){
  if(!argument.startsWith('--'))continue;
  const split=argument.indexOf('='),name=argument.slice(2,split<0?undefined:split);
  rejectRetiredSceneryOption(name);
  if(!names.has(name))continue;
  if(options.has(name))throw Error('Repeated loading option: '+name);
  options.set(name,split<0?null:argument.slice(split+1));
 }
 const pipeline=options.has('loading-pipeline')?options.get('loading-pipeline'):'ordinary';
 if(!['ordinary','packed','streamed'].includes(pipeline))throw Error('Invalid native loading pipeline');
 const animation=options.has('shared-animation-preparation')?options.get('shared-animation-preparation'):'false';
 if(animation!==null&&!['true','false'].includes(animation))throw Error('Invalid shared animation preparation switch');
 const sharedAnimation=animation===null||animation==='true';
 const args=pipeline==='ordinary'?[]:pipeline==='packed'?['--model-template=packed']:[...streamed];
 if(sharedAnimation)args.push('--shared-animation-preparation=true');
 return {
  arguments:args,
  summary:{pipeline,selection:options.has('loading-pipeline')?'explicit':'default',shared_animation_preparation:sharedAnimation,scope:'Optional native loading configuration only; ordinary preserves existing defaults; no rendering or asset I/O in the host'}
 };
}

module.exports={resolveNativeLoadingPipeline,rejectRetiredSceneryOption};
