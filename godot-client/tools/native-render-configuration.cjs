// Graphical startup supplies only the optional native shadow override.
// The client resolves the saved preference before CX starts its window.
const headlessRenderOptions=Object.freeze([
 'render-profile','native-lighting','native-light-history','native-max-lights','native-surface-output',
 'native-postprocess-mask','native-postprocess-midpoint','native-postprocess-intensity','native-postprocess-vibrance',
 'particle-presentation','particle-lighting','particle-soft-depth','native-gamma','light-fade-view'
]);
function shadowLimit(requested){
 const value=Number(requested??1);
 if(String(requested??1).trim()===''||!Number.isInteger(value)||value<0||value>4)throw Error('Invalid native point-shadow limit');
 return value;
}
function resolveNativeRenderConfiguration({arg=()=>undefined,env={},isolated=false,headless=false}={}){
 if(headless)return headlessConfiguration(arg,env,isolated);
 for(const name of headlessRenderOptions)if(arg(name)!==undefined)throw Error('--'+name+' is available only for headless data checks');
 const override=arg('native-shadow-lights'),value=override??env.NWN_NATIVE_SHADOW_LIGHTS;
 const summary={engine:'alloy',shadow_selection:'CX Alloy'};
 if(value===undefined)return {arguments:[],environment:{},summary:{...summary,
  point_shadow_source:'client preference',point_shadow_default:shadowLimit()}};
 const count=shadowLimit(value);
 return {arguments:['--native-shadow-lights='+count],environment:{},summary:{...summary,
  point_shadow_source:override===undefined?'environment':'argument',point_shadow_lights:count}};
}

// Preserve the older input contract only for non-rendering data fixtures.
const profiles=Object.freeze({
 gameplay:Object.freeze({lighting:'enhanced',history:'1',surface:'true',presentation:'cx',particleLighting:'pooled'}),
 legacy:Object.freeze({lighting:'godot',history:'0',surface:'false',presentation:'individual',particleLighting:'scene'})
});
function headlessConfiguration(arg,env,isolated){
 const explicit=arg('render-profile');
 if(explicit!==undefined&&!Object.hasOwn(profiles,explicit))throw Error('Invalid native render profile');
 // Preserve explicit historical research commands. An individual lighting flag
 // without a named profile starts from the old baseline, then records "custom".
 const lightingOverrides=['native-lighting','native-light-history','native-surface-output'].some(name=>arg(name)!==undefined)||['NWN_NATIVE_LIGHTING','NWN_NATIVE_LIGHT_HISTORY','NWN_NATIVE_SURFACE_OUTPUT'].some(name=>env[name]!==undefined);
 const profile=explicit??(isolated||lightingOverrides?'legacy':'gameplay');
 const defaults=profiles[profile];
 // An explicitly named complete profile wins over inherited research switches.
 // Individual command-line overrides are still deliberate and remain supported.
 const inherited=explicit===undefined?env:{};
 const lighting=arg('native-lighting')??inherited.NWN_NATIVE_LIGHTING??defaults.lighting;
 const history=arg('native-light-history')??inherited.NWN_NATIVE_LIGHT_HISTORY??defaults.history;
 const surface=arg('native-surface-output')??inherited.NWN_NATIVE_SURFACE_OUTPUT??defaults.surface;
 if(!['godot','enhanced'].includes(lighting))throw Error('Invalid native lighting mode');
 if(!['0','1'].includes(history))throw Error('Invalid native light history switch');
 if(!['true','false'].includes(surface))throw Error('Invalid native surface-output switch');
 if(history==='1'&&lighting!=='enhanced')throw Error('Native light history requires enhanced lighting');
 if(surface==='true'&&(lighting!=='enhanced'||history!=='1'))throw Error('Native surface output requires enhanced lighting and native light history');
 const presentation=arg('particle-presentation')??inherited.NWN_PARTICLE_PRESENTATION??defaults.presentation;
 const particleLighting=arg('particle-lighting')??inherited.NWN_PARTICLE_LIGHTING??defaults.particleLighting;
 if(!['individual','shared','cx'].includes(presentation))throw Error('Invalid native particle presentation');
 if(presentation==='cx'&&surface!=='true')throw Error('CX particles require native surface output');
 if(!['scene','pooled'].includes(particleLighting))throw Error('Invalid native particle lighting');
 const args=[];
 const softParticleDepth=arg('particle-soft-depth');
 if(softParticleDepth!==undefined){
  if(!['on','off'].includes(softParticleDepth))throw Error('Invalid particle soft-depth switch');
  args.push('--particle-soft-depth='+softParticleDepth);
 }
 let maximumLights;
 const requestedShadows=arg('native-shadow-lights')??inherited.NWN_NATIVE_SHADOW_LIGHTS;
 const shadowLights=shadowLimit(requestedShadows);
 if(requestedShadows!==undefined)args.push('--native-shadow-lights='+shadowLights);
 const postprocess={mask:16,midpoint:.4,intensity:0,vibrance:0};
 if(lighting==='enhanced')args.push('--native-lighting=enhanced');
 const requestedMaximum=arg('native-max-lights')??inherited.NWN_NATIVE_MAX_LIGHTS;
 if(requestedMaximum!==undefined&&history!=='1')throw Error('Native maximum lights requires native light history');
 if(history==='1'){
  maximumLights=Number(requestedMaximum??32);
  if(String(requestedMaximum??32).trim()===''||!Number.isInteger(maximumLights)||maximumLights<0||maximumLights>128)throw Error('Invalid native maximum lights');
  args.push('--native-light-history','--native-max-lights='+maximumLights);
  if(requestedMaximum===undefined)args.push('--native-max-lights-preference=true');
 }
 if(surface==='true'){
  args.push('--native-surface-output=true');
  // Match the original client's enabled high-contrast/vibrance stages. Gamma
  // alone can fix brightness while leaving this room's colors visibly flat.
  const tonalDefaults=profile==='gameplay'?{mask:'29',midpoint:'.4',intensity:'.15',vibrance:'.7'}:{};
  const stockPreferenceFields=[];
  for(const field of ['mask','midpoint','intensity','vibrance']){
   const override=arg('native-postprocess-'+field)??env['NWN_NATIVE_POSTPROCESS_'+field.toUpperCase()];
   const value=override??tonalDefaults[field];
   if(value!==undefined){
    const numeric=Number(value);
    if(String(value).trim()===''||!Number.isFinite(numeric)||!Number.isFinite(Math.fround(numeric))||(field==='mask'&&(!Number.isInteger(numeric)||numeric<0||numeric>61||(numeric&~61)!==0)))throw Error('Invalid native postprocess '+field);
    args.push('--native-postprocess-'+field+'='+numeric);postprocess[field]=numeric;
    if(override===undefined)stockPreferenceFields.push(field);
   }
  }
  if(profile==='gameplay'){
   stockPreferenceFields.push('force_pass');
   if(stockPreferenceFields.includes('mask'))stockPreferenceFields.push('dof');
  }
  if(stockPreferenceFields.length)args.push('--native-postprocess-preferences='+stockPreferenceFields.join(','));
 }
 const gamma=arg('native-gamma')??env.NWN_NATIVE_GAMMA;
 let gammaValue;
 if(gamma!==undefined){
  gammaValue=Number(gamma);
  if(String(gamma).trim()===''||!Number.isFinite(gammaValue)||gammaValue<0||gammaValue>1000)throw Error('Invalid native gamma setting');
  args.push('--native-gamma='+gammaValue);
 }
 const lightFadeView=arg('light-fade-view');
 if(lightFadeView!==undefined){
  if(!['script','native'].includes(lightFadeView))throw Error('Invalid light fade view mode');
  args.push('--light-fade-view='+lightFadeView);
 }
 const selected={lighting,history,surface,presentation,particleLighting};
 let effective=Object.keys(profiles).find(name=>Object.entries(profiles[name]).every(([key,value])=>selected[key]===value))??'custom';
 if(effective==='gameplay'&&(maximumLights!==32||postprocess.mask!==29||postprocess.midpoint!==.4||postprocess.intensity!==.15||postprocess.vibrance!==.7))effective='custom';
 if(shadowLights!==1)effective='custom';
 return {
  arguments:args,
  environment:{NWN_PARTICLE_PRESENTATION:presentation,NWN_PARTICLE_LIGHTING:particleLighting},
  summary:{profile:effective,base_profile:profile,selection:explicit!==undefined?'explicit':lightingOverrides?'lighting overrides':isolated?'isolated check':'normal gameplay',engine:'none',lighting,light_history:history==='1',...(maximumLights!==undefined?{maximum_lights:maximumLights}:{}),point_shadow_lights:shadowLights,shadow_selection:'none',surface_output:surface==='true',particle_presentation:presentation,particle_lighting:particleLighting,particle_soft_depth:surface==='true'&&presentation!=='individual'&&softParticleDepth!=='off',postprocess,...(gammaValue!==undefined?{gamma:gammaValue}:{})}
 };
}
module.exports={resolveNativeRenderConfiguration,headlessRenderOptions};
