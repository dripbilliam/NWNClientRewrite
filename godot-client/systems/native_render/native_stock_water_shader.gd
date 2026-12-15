extends RefCounted

const Source := preload("res://systems/native_render/native_stock_water_source.gd")
const Policy := preload("res://systems/native_render/native_light_policy.gd")
const Digest := preload("res://systems/native_data/prepared_cache.gd")
const WaterView := preload("res://systems/native_render/native_stock_water_view.gd")
const MaterialDetail := preload("res://systems/native_render/material_detail_state.gd")
const ModelMaterial := preload("res://systems/native_render/native_model_material.gd")
const LegacyLight := preload("res://systems/native_render/native_stock_water_legacy_light.gd")
const Keyhole := preload("res://systems/native_render/native_keyhole_shader.gd")
const CopyOffer := preload("res://systems/native_render/stock_water_copy_offer.gd")
const NOISE_SHA := "3de1d29199efddd25c996b02b9bc56513df0fc64efdf7bfc1872803528a75e45"

const FUNCTIONS := [
	["vec3", "DirectionProjectionToView", "inc_framebuffer"],
	["float", "GetPerpendicularPixelDistance", "inc_framebuffer"],
	["float", "GetViewZFromDepth", "inc_framebuffer"],
	["vec3", "GetNormalVector", "inc_framebuffer"],
	["void", "SetupWind", "fswater"],
	["void", "SetupLocalWind", "fswater"],
	["float", "GetMainWaveNoise", "fswater"],
	["vec3", "GetMainWaveOffsetNoiseDisplacement", "fswater"],
	["float", "GetMainWaveOffset", "fswater"],
	["float", "GetWavesOffset", "fswater"],
	["vec3", "GetSurfaceNormal", "fswater"],
	["vec4", "GetRayIntersectCoords", "fswater"],
	["vec4", "GetReflectionCoords", "fswater"],
]
const STATE_NAMES := [
	"vAreaWindDirectionDistorted", "fLocalWaveOffset", "fMainWaveAmplitude", "fMainWavePeriod",
	"fMainWaveSpeed", "fMainWaveNoiseModifier", "fMainWaveNoiseFrequency", "fMainWaveNoiseDisplacement",
	"fArealVariation", "fSurfaceNdotV", "vSurfaceNormalWorld", "vPosWorld", "vSurfaceNormal",
	"fAreaWindForce", "vAreaWindDirection", "fTick", "vPixelSize", "fAspectRatio", "m_proj", "m_view_inv", "farClip",
]
const PROGRAM_HEADER := """
const float nwn_water_pi=3.14159265359;
const float fPixelToDistanceCoeffModifier=0.828427;
const int WAVE_ITERATIONS=3;
#ifdef NWN_WATER_WAVE_LEVEL
#define NWN_WATER_WAVE_ITERATIONS state.wave_iterations
#else
#define NWN_WATER_WAVE_ITERATIONS WAVE_ITERATIONS
#endif
#define WATER_DYNAMIC_DEPTH 0
uniform sampler2D texUnitNoise : filter_linear_mipmap,repeat_enable;
uniform sampler2D texFBDepth : hint_depth_texture,filter_nearest,repeat_disable;
uniform sampler2D texFBColor : hint_screen_texture,filter_linear,repeat_disable;
#ifdef NWN_WATER_FRAME_INPUTS
uniform sampler2D nwn_water_inputs : filter_nearest,repeat_disable;
int nwn_water_point_count() { return int(texelFetch(nwn_water_inputs,ivec2(1,0),0).y); }
#define windPointSourcesCount nwn_water_point_count()
#else
uniform int windPointSourcesCount=0;
uniform vec4 nwn_water_point_shape[128];
uniform vec4 nwn_water_point_duration[128];
#endif
struct NwnWaterState {
 vec3 vAreaWindDirectionDistorted;
 float fLocalWaveOffset;
 float fMainWaveAmplitude;
 float fMainWavePeriod;
 float fMainWaveSpeed;
 float fMainWaveNoiseModifier;
 float fMainWaveNoiseFrequency;
 float fMainWaveNoiseDisplacement;
 float fArealVariation;
 float fSurfaceNdotV;
 vec3 vSurfaceNormalWorld;
 vec3 vPosWorld;
 vec3 vSurfaceNormal;
 float fAreaWindForce;
 vec3 vAreaWindDirection;
 float fTick;
 vec2 vPixelSize;
 float fAspectRatio;
 mat3 m_proj;
 mat3 m_view_inv;
 float nearClip;
 float farClip;
#ifdef NWN_WATER_WAVE_LEVEL
 int wave_iterations;
#endif
};
#ifdef NWN_WATER_FRAME_INPUTS
void nwn_water_read_scene_wind(inout NwnWaterState state) {
 vec4 wind=texelFetch(nwn_water_inputs,ivec2(0,0),0);
 state.vAreaWindDirection=wind.xyz;
 state.fAreaWindForce=wind.w;
 state.fTick=texelFetch(nwn_water_inputs,ivec2(1,0),0).x;
}
#endif
float sqr(float x) { return x*x; }
float GetDepth(inout NwnWaterState state,vec2 coords) {
 float reversed_depth=texture(texFBDepth,vec2(coords.x,1.0-coords.y)).r;
 return state.nearClip/(1.0-(1.0-reversed_depth)*(1.0-state.nearClip/state.farClip));
}
"""
const SURFACE := """
struct NwnWaterSurface {
 vec3 normal_view;
 vec3 view_ray;
 vec3 position_view;
 float bottom_distance;
 float surface_angle;
};
#ifdef NWN_WATER_WAVE_LEVEL
int nwn_water_wave_steps(float view_depth) {
 #if NWN_WATER_WAVE_LEVEL == 1
 return 1;
 #elif NWN_WATER_WAVE_LEVEL == 2
 return view_depth>25.0?1:2;
 #else
 return view_depth>25.0?2:3;
 #endif
}
int nwn_water_displacement_steps(float view_depth) {
 #if NWN_WATER_WAVE_LEVEL == 1
 return 1;
 #elif NWN_WATER_WAVE_LEVEL == 2
 return view_depth>15.0?1:2;
 #else
 return view_depth>35.0?1:(view_depth>15.0?2:4);
 #endif
}
#endif
NwnWaterSurface nwn_water_surface(inout NwnWaterState state,vec3 position_view,vec3 camera_stock,vec2 screen_coords) {
 NwnWaterSurface optical;
 vec3 position_stock=state.vPosWorld;
 optical.position_view=position_view;
 optical.view_ray=normalize(position_view);
 optical.surface_angle=dot(state.vSurfaceNormal,-optical.view_ray);
#ifdef NWN_WATER_WAVE_LEVEL
 state.wave_iterations=nwn_water_wave_steps(-position_view.z);
#endif
#if SHADER_QUALITY_MODE > 0 || defined(NWN_WATER_WAVE_LEVEL)
 float bottom_depth=GetDepth(state,screen_coords);
 state.fSurfaceNdotV=optical.surface_angle;
 SetupWind(state,bottom_depth+position_view.z);
 #ifdef NWN_WATER_WAVE_LEVEL
 const float vector_limit=0.01;
 int displacement_iterations=nwn_water_displacement_steps(-position_view.z);
 #elif SHADER_QUALITY_MODE > 1
 const float vector_limit=0.01;
 const int displacement_iterations=4;
 #else
 const float vector_limit=0.1;
 const int displacement_iterations=2;
 #endif
 vec3 camera_to_world=normalize(position_stock-camera_stock);
 float displace=1.0/(camera_to_world.z>0.0?camera_to_world.z+vector_limit:camera_to_world.z-vector_limit);
 vec2 world_offset=camera_to_world.xy*displace;
 float segment_size=1.0;
 float displacement=GetMainWaveOffset(state,position_stock);
 position_stock.xy=state.vPosWorld.xy+world_offset*displacement;
 for(int i=1;i<displacement_iterations;i++){
  float wave=GetMainWaveOffset(state,position_stock);
  segment_size*=0.5;
  displacement+=(wave-displacement)*segment_size;
  position_stock.xy=state.vPosWorld.xy+world_offset*displacement;
 }
 optical.position_view=position_view+transpose(state.m_view_inv)*(displace*camera_to_world*displacement);
 optical.view_ray=normalize(optical.position_view);
 optical.bottom_distance=max(bottom_depth+optical.position_view.z,0.0);
#else
 state.fSurfaceNdotV=0.0;
 SetupWind(state,position_view.z+1.0);
 #ifdef NWN_WATER_REFLECTION_LEVEL
 optical.bottom_distance=max(GetDepth(state,screen_coords)+position_view.z,0.0);
 #else
 optical.bottom_distance=0.0;
 #endif
#endif
 optical.normal_view=transpose(state.m_view_inv)*GetSurfaceNormal(state,position_stock);
 return optical;
}
vec4 nwn_water_refraction(inout NwnWaterState state,NwnWaterSurface optical) {
 vec3 refracted=optical.view_ray+refract(optical.view_ray,optical.normal_view,1.0/1.33333)
   -refract(optical.view_ray,state.vSurfaceNormal,1.0/1.33333);
 return GetRayIntersectCoords(state,optical.position_view,refracted,optical.bottom_distance,4.0,5);
}
"""
const REFLECTION := """
#ifdef NWN_WATER_REFLECTION_LEVEL
int nwn_water_reflection_steps(float view_depth) {
 #if NWN_WATER_REFLECTION_LEVEL == 1
 return view_depth>20.0?2:4;
 #elif NWN_WATER_REFLECTION_LEVEL == 2
 return view_depth>20.0?4:6;
 #else
 return view_depth>20.0?6:10;
 #endif
}
vec2 nwn_water_project(vec3 position,vec2 focal) {
 return vec2(0.5)+0.5*focal*position.xy/(-position.z);
}
float nwn_water_opaque_depth(inout NwnWaterState state,vec2 coords) {
 float depth=texture(texFBDepth,vec2(coords.x,1.0-coords.y)).r;
 if(depth<=0.0) { return 0.0; }
 return state.nearClip/(depth+(1.0-depth)*(state.nearClip/state.farClip));
}
vec4 nwn_water_reflection_hit(inout NwnWaterState state,NwnWaterSurface optical,vec3 ray,int steps) {
 vec3 origin=optical.position_view;
 vec2 focal=vec2(state.m_proj[0][0],state.m_proj[1][1]);
 float projected_depth=mix(mix(state.farClip,0.0,0.5+0.5*ray.z),100.0,0.1);
 float ray_length=clamp(abs(projected_depth+origin.z),1.0,30.0);
 float angle=mix(1.0,abs(ray.z),0.9);
 float step_limit=ray_length*angle/float(steps);
 float distance_delta=clamp(optical.bottom_distance,0.0,step_limit);
 float distance_along=0.0;
 float best_error=0.2;
 vec4 hit=vec4(0.0);
 bool crossed_surface=false;
 for(int index=0;index<10;index++) {
  if(index>=steps) { break; }
  distance_along=max(0.01,distance_along+clamp(distance_delta,-step_limit,step_limit));
  vec3 point=origin+distance_along*ray/angle;
  if(point.z>=-state.nearClip) { break; }
  vec2 coords=nwn_water_project(point,focal);
  if(any(lessThanEqual(coords,state.vPixelSize)) || any(greaterThanEqual(coords,1.0-state.vPixelSize))) { break; }
  float sample_depth=nwn_water_opaque_depth(state,coords);
  if(sample_depth<=0.0) {
   distance_delta=step_limit;
   continue;
  }
  distance_delta=sample_depth+point.z;
  float error=abs(distance_delta)/(distance_along+1.0);
  if(error<best_error) {
   best_error=error;
   hit=vec4(coords,sample_depth,1.0-error/0.2);
  }
  crossed_surface=crossed_surface || distance_delta<0.0;
  if(crossed_surface) { step_limit*=0.5; }
 }
 return hit;
}
vec3 nwn_water_view_position(vec2 coords,float depth,vec2 focal) {
 return depth*vec3((2.0*coords-1.0)/focal,-1.0);
}
float nwn_water_reflection_facing(inout NwnWaterState state,vec4 hit,vec3 ray) {
 vec2 focal=vec2(state.m_proj[0][0],state.m_proj[1][1]);
 vec2 x=hit.xy+vec2(state.vPixelSize.x,0.0);
 vec2 y=hit.xy+vec2(0.0,state.vPixelSize.y);
 float depth_x=nwn_water_opaque_depth(state,x);
 float depth_y=nwn_water_opaque_depth(state,y);
 if(min(depth_x,depth_y)<=0.0) { return 0.0; }
 vec3 center=nwn_water_view_position(hit.xy,hit.z,focal);
 vec3 across=nwn_water_view_position(x,depth_x,focal)-center;
 vec3 up=nwn_water_view_position(y,depth_y,focal)-center;
 vec3 normal=cross(across,up);
 float length_squared=dot(normal,normal);
 if(length_squared<=1e-16) { return 0.0; }
 return clamp(0.1-4.0*dot(normal*inversesqrt(length_squared),ray),0.0,1.0);
}
#endif
"""
const COLOR := """
float nwn_water_fog(float depth,vec4 fog) {
 return fog.x==0.0?0.0:clamp((depth-fog.y)*fog.w,0.0,1.0);
}
vec3 nwn_water_to_light_space(vec3 color) {
#ifdef NWN_WATER_LEGACY_LIGHT
 return color;
#else
 return sign(color)*pow(abs(color),vec3(2.2));
#endif
}
vec3 nwn_water_to_native_surface(vec3 color,float original_depth,vec4 fog,vec3 fog_rgb) {
#ifdef SCENE_LINEAR_HDR
 return mix(color,nwn_water_to_light_space(fog_rgb),nwn_water_fog(original_depth,fog));
#else
#ifdef NWN_WATER_LEGACY_LIGHT
 vec3 display=color;
#else
 vec3 display=sign(color)*pow(abs(color),vec3(0.45454545));
#endif
 return mix(display,fog_rgb,nwn_water_fog(original_depth,fog));
#endif
}
vec3 nwn_water_scene_color(vec2 stock_coords) {
#ifdef SCENE_LINEAR_HDR
 return texture(texFBColor,vec2(stock_coords.x,1.0-stock_coords.y)).rgb;
#else
 return nwn_water_to_light_space(texture(texFBColor,vec2(stock_coords.x,1.0-stock_coords.y)).rgb);
#endif
}
#ifdef NWN_WATER_REFLECTION_LEVEL
float nwn_water_fresnel(NwnWaterSurface optical) {
 float facing=clamp(dot(optical.normal_view,-optical.view_ray),0.0,1.0);
 float angle=1.0-facing;
 float squared=angle*angle;
 return mix(0.02,1.0,angle*squared*squared);
}
vec3 nwn_water_reflection_color(inout NwnWaterState state,NwnWaterSurface optical,float original_depth,
    vec3 fallback,vec4 fog,float fresnel,float blend_strength) {
 vec3 ray=reflect(optical.view_ray,optical.normal_view);
 if(fresnel<0.03 || ray.z>0.7) { return fallback; }
 vec4 hit=nwn_water_reflection_hit(state,optical,ray,nwn_water_reflection_steps(original_depth));
 if(hit.w<=0.001) { return fallback; }
 vec2 edge=min(hit.xy,1.0-hit.xy);
 float edge_fade=smoothstep(0.0,0.06,min(edge.x,edge.y));
 float weight=hit.w*edge_fade*(1.0-nwn_water_fog(hit.z,fog));
 if(weight<=0.001) { return fallback; }
 weight*=nwn_water_reflection_facing(state,hit,ray);
 if(weight<=0.001) { return fallback; }
 return mix(fallback,nwn_water_scene_color(hit.xy),weight*blend_strength);
}
#endif
float nwn_water_fragment_alpha(vec4 base,NwnWaterSurface optical) {
#if SHADER_QUALITY_MODE == 1
 if(base.a<1.0) {
  return 1.0-exp2(-optical.surface_angle*optical.bottom_distance*0.25*base.a/(1.0-base.a));
 }
#elif SHADER_QUALITY_MODE > 1
 return 1.0;
#endif
 return base.a;
}
vec4 nwn_water_composite(inout NwnWaterState state,NwnWaterSurface optical,vec2 coords,
    float original_depth,vec4 base,vec4 lit,vec3 subsurface,vec4 fog) {
#if SHADER_QUALITY_MODE > 0
 vec4 refracted=nwn_water_refraction(state,optical);
 float refraction_weight=clamp(1.0+10.0*refracted.w,0.0,1.0);
 vec3 transmitted=nwn_water_scene_color(mix(coords,refracted.xy,refraction_weight));
 float transmission=0.0;
 if(base.a<1.0) {
  float submerged=mix(optical.bottom_distance,clamp(optical.position_view.z-refracted.z,0.0,4.0),refraction_weight);
  transmission=exp2(-submerged*0.25*base.a/(1.0-base.a));
 }
 transmitted*=pow(transmission,optical.surface_angle);
 transmission*=1.0-nwn_water_fog(original_depth,fog);
 #if SHADER_QUALITY_MODE > 1
 #ifdef NWN_WATER_REFLECTION_LEVEL
 float fresnel=nwn_water_fresnel(optical);
 vec3 reflection=nwn_water_reflection_color(state,optical,original_depth,lit.rgb,fog,fresnel,1.0);
 vec3 liquid=mix(base.rgb*subsurface,transmitted,transmission);
 #else
 vec3 reflection_ray=reflect(optical.view_ray,optical.normal_view);
 vec4 reflected=GetReflectionCoords(state,optical.position_view,reflection_ray,optical.bottom_distance);
 float reflection_weight=clamp(1.0-reflected.w,0.0,1.0);
 vec3 reflection=lit.rgb;
 if(reflection_weight>=0.0) {
  vec3 reflected_color=nwn_water_scene_color(clamp(reflected.xy,vec2(0.001),vec2(0.999)));
  vec3 reflected_normal=GetNormalVector(state,reflected.xy);
  reflection_weight*=1.0-nwn_water_fog(-reflected.z,fog);
  reflected_color*=clamp(0.1-4.0*dot(reflected_normal,reflection_ray),0.0,1.0);
  reflection=mix(lit.rgb,reflected_color,reflection_weight);
 }
 vec3 liquid=mix(base.rgb*subsurface,transmitted,transmission);
 float inverse_angle=1.0-dot(optical.normal_view,-optical.view_ray);
 float angle_squared=inverse_angle*inverse_angle;
 float fresnel=mix(0.02,1.0,inverse_angle*(angle_squared*angle_squared));
 #endif
 lit.rgb=liquid+reflection*fresnel;
 #else
 lit.rgb=mix(lit.rgb,transmitted,transmission);
 #endif
 lit.a=1.0;
#endif
#if SHADER_QUALITY_MODE <= 1 && defined(NWN_WATER_REFLECTION_LEVEL)
 float fresnel=nwn_water_fresnel(optical);
 lit.rgb=nwn_water_reflection_color(state,optical,original_depth,lit.rgb,fog,fresnel,fresnel);
#endif
 return lit;
}
"""

# Installed fswater/inc_lighting enhanced full-dynamic branch. The scene packet
# uses the existing in-order stock surface light publication and raw RGBAF data.
const FULL_LIGHT := """
uniform sampler2D nwn_water_lights : filter_nearest,repeat_disable;
uniform samplerCube nwn_water_cube : filter_linear_mipmap;
uniform vec3 nwn_water_material_ambient;
uniform vec3 nwn_water_material_diffuse;
uniform vec3 nwn_water_material_emissive;

struct NwnWaterLighting {
 vec3 normal;
 vec3 ambient;
 vec3 diffuse;
 vec3 specular;
 vec3 subsurface;
 float n_dot_v;
 float roughness;
 float roughness_squared;
};
float nwn_water_fresnel(float specularity,float angle) {
 float inverse_angle=1.0-angle;
 float angle_squared=inverse_angle*inverse_angle;
#if SHADER_QUALITY_MODE > 1
 return mix(specularity,1.0,inverse_angle*(angle_squared*angle_squared));
#else
 return mix(specularity,1.0,angle_squared*angle_squared);
#endif
}
void nwn_water_directional(inout NwnWaterLighting light,NwnWaterSurface optical,
    vec3 surface_normal,vec3 light_rgb,vec3 direction,float attenuation) {
#if SHADER_QUALITY_MODE > 1
 light.subsurface+=light_rgb*max(0.0,attenuation*(dot(surface_normal,direction)+1.0));
#endif
 float n_dot_l=dot(light.normal,direction);
 if(n_dot_l<=0.0) { return; }
#if SHADER_QUALITY_MODE > 1
 attenuation*=smoothstep(0.0,2.0,n_dot_l*0.8+0.2)*2.0;
#else
 attenuation*=n_dot_l;
#endif
 vec3 color=light_rgb*attenuation;
 light.diffuse+=color;
 float v_dot_h=sqrt(dot(-optical.view_ray,direction)*0.5+0.5);
 float n_dot_h=clamp((n_dot_l+light.n_dot_v)*0.5/v_dot_h,0.0,1.0);
 float denominator=n_dot_h*n_dot_h*-(1.0-light.roughness_squared)+1.0;
 denominator*=denominator;
#if SHADER_QUALITY_MODE > 1
 denominator*=n_dot_l*(1.0-light.roughness)+light.roughness;
#endif
 light.specular+=color*(1.0/denominator);
}
vec4 nwn_water_lighting(NwnWaterState state,NwnWaterSurface optical,vec3 position_view,vec4 base,
    out vec3 subsurface) {
 vec4 header=texelFetch(nwn_water_lights,ivec2(0,0),0);
 NwnWaterLighting light;
 light.normal=optical.normal_view;
 light.ambient=header.xyz;
 light.diffuse=vec3(0.0);
 light.specular=vec3(0.0);
 light.subsurface=vec3(0.0);
 light.n_dot_v=dot(light.normal,-optical.view_ray);
 if(light.n_dot_v<0.0) {
  light.normal=normalize(light.normal+light.n_dot_v*optical.view_ray);
  light.n_dot_v=0.0;
 }
 light.roughness=0.00025+0.00025*-position_view.z;
 light.roughness_squared=light.roughness*light.roughness;
 nwn_water_directional(light,optical,state.vSurfaceNormal,texelFetch(nwn_water_lights,ivec2(1,0),0).xyz,
     texelFetch(nwn_water_lights,ivec2(0,1),0).xyz,1.0);
#ifndef NWN_WATER_LEGACY_LIGHT
 vec2 falloff=texelFetch(nwn_water_lights,ivec2(0,2),0).xy;
#endif
 for(int index=0;index<int(header.w);index++) {
  vec4 shape=texelFetch(nwn_water_lights,ivec2(0,index+4),0);
  vec3 offset=shape.xyz-position_view;
  float distance_squared=dot(offset,offset);
#ifdef NWN_WATER_LEGACY_LIGHT
  float attenuation=1.0/(1.0+shape.w*distance_squared);
#else
  if(shape.w<distance_squared) { continue; }
  float ratio=distance_squared/shape.w;
  float attenuation=(1.0-ratio)/(falloff.x+falloff.y*ratio);
#endif
  vec4 color=texelFetch(nwn_water_lights,ivec2(1,index+4),0);
  if(color.w==1.0) {
   light.ambient+=color.rgb*attenuation;
  } else {
   nwn_water_directional(light,optical,state.vSurfaceNormal,color.rgb,normalize(offset),attenuation);
  }
 }
 light.ambient*=nwn_water_material_ambient;
 light.diffuse*=nwn_water_material_diffuse;
 subsurface=vec3(0.0);
 float base_modifier=light.roughness_squared*0.25;
#if SHADER_QUALITY_MODE > 1
 vec4 lit=vec4(0.0,0.0,0.0,1.0);
 float specularity=1.0;
 subsurface=(nwn_water_material_diffuse*(light.subsurface/2.0)+light.ambient)*(4.0/(2.0+nwn_water_pi));
 base_modifier/=light.n_dot_v*(1.0-light.roughness)+light.roughness;
#else
 vec4 lit=vec4(base.rgb,nwn_water_fragment_alpha(base,optical));
 float specularity=0.02;
#endif
 vec3 environment_color=light.ambient+light.diffuse;
 vec3 specular=light.specular*base_modifier;
 float environment_fresnel=mix(nwn_water_fresnel(specularity,light.n_dot_v),specularity,sqrt(light.roughness));
#if SHADER_QUALITY_MODE < 2
 specular*=environment_fresnel;
#endif
 vec3 cube_direction=state.m_view_inv*reflect(optical.view_ray,light.normal);
 environment_color*=nwn_water_to_light_space(texture(nwn_water_cube,cube_direction).rgb);
 specular+=environment_color*environment_fresnel;
 vec3 total=nwn_water_material_emissive+(1.0-environment_fresnel)*(light.ambient+light.diffuse);
 vec3 scene_floor=texelFetch(nwn_water_lights,ivec2(1,1),0).xyz;
 total=max(total,min(scene_floor*nwn_water_material_diffuse,vec3(1.0)));
#ifdef NWN_WATER_LEGACY_LIGHT
 total=clamp(total,vec3(0.0),vec3(1.0));
#endif
 lit.rgb*=total;
 if(lit.a<1.0 && lit.a>0.001) { specular/=max(lit.a,0.1); }
 lit.rgb+=specular;
 return lit;
}
"""

const MATERIAL_FRAGMENT := """
void fragment() {
 mat3 to_stock=mat3(vec3(1.0,0.0,0.0),vec3(0.0,0.0,1.0),vec3(0.0,-1.0,0.0));
 NwnWaterState state;
 state.vPosWorld=to_stock*(INV_VIEW_MATRIX*vec4(VERTEX,1.0)).xyz;
 state.vSurfaceNormal=normalize(NORMAL);
 nwn_water_read_scene_wind(state);
#if defined(NWN_WATER_WAVE_LEVEL) || defined(NWN_WATER_REFLECTION_LEVEL)
 vec2 depth_size=vec2(textureSize(texFBDepth,0));
 state.vPixelSize=1.0/depth_size;
 state.fAspectRatio=depth_size.x/depth_size.y;
#else
 state.vPixelSize=1.0/VIEWPORT_SIZE;
 state.fAspectRatio=VIEWPORT_SIZE.x/VIEWPORT_SIZE.y;
#endif
 state.nearClip=PROJECTION_MATRIX[3][2]/(1.0+PROJECTION_MATRIX[2][2]);
 state.farClip=PROJECTION_MATRIX[3][2]/PROJECTION_MATRIX[2][2];
 state.m_view_inv=to_stock*mat3(INV_VIEW_MATRIX);
 state.m_proj=mat3(vec3(PROJECTION_MATRIX[0][0],0.0,0.0),vec3(0.0,abs(PROJECTION_MATRIX[1][1]),0.0),
     vec3(0.0,0.0,-(state.farClip+state.nearClip)/(state.farClip-state.nearClip)));
 vec2 coords=vec2(SCREEN_UV.x,1.0-SCREEN_UV.y);
 NwnWaterSurface optical=nwn_water_surface(state,VERTEX,to_stock*INV_VIEW_MATRIX[3].xyz,coords);
 vec4 base=texture(nwn_water_primary,vec2(0.5),20.0);
 base.rgb=nwn_water_to_light_space(base.rgb);
 vec3 subsurface;
 vec4 lit=nwn_water_lighting(state,optical,VERTEX,base,subsurface);
 vec4 fog=texelFetch(nwn_water_lights,ivec2(0,3),0);
 vec3 fog_color=texelFetch(nwn_water_lights,ivec2(1,2),0).rgb;
 vec4 composed=nwn_water_composite(state,optical,coords,-VERTEX.z,base,lit,subsurface,fog);
 ALBEDO=nwn_water_to_native_surface(composed.rgb,-VERTEX.z,fog,fog_color);
 ALPHA=composed.a;
}
"""

const KEYHOLE_VERTEX := """
void vertex() {
 nwn_keyhole_offset=nwn_keyhole_begin((MODELVIEW_MATRIX*vec4(VERTEX,1.0)).xyz,MODEL_MATRIX,INV_VIEW_MATRIX,MAIN_CAM_INV_VIEW_MATRIX);
}
"""
const KEYHOLE_COLOR := """
 composed.rgb*=nwn_keyhole_factor(VERTEX,(INV_VIEW_MATRIX*vec4(VERTEX,1.0)).xyz,FRAGCOORD.xy,VIEWPORT_SIZE);
 ALBEDO="""

class MaterialFactory extends RefCounted:
	var _quality := -1
	var _water_quality := Vector2i.ZERO
	var _legacy_light := false
	var _ordinary_rendering := false
	var _program := ""
	var _noise: ImageTexture
	var _shaders: Dictionary[Vector4i, Shader]

	func set_quality(quality: int) -> bool:
		if quality < 0 or quality > 2 or _quality == quality:
			return false
		_quality = quality
		return true

	func set_water_quality(wave: int, reflection: int) -> bool:
		if wave < 0 or wave > 3 or reflection < 0 or reflection > 3:
			return false
		var quality := Vector2i(wave, reflection)
		if _water_quality == quality:
			return false
		_water_quality = quality
		return true

	func update_material_quality(material: ShaderMaterial) -> void:
		var filter_mode: int = material.get_meta("stock_water_filter", -1)
		if filter_mode < 0 or (material.get_meta("stock_water_quality", -1) == _quality
			and material.get_meta("stock_water_effect_quality", Vector2i.ZERO) == _water_quality):
			return
		var keyhole: bool = material.shader.get_meta(CopyOffer.KEYHOLE_PROGRAM, "") == Keyhole.INSTALLED_DEPTH_PROGRAM
		material.shader = _shader(filter_mode, keyhole)
		material.set_meta("stock_water_quality", _quality)
		material.set_meta("stock_water_effect_quality", _water_quality)

	func make(geometry: MeshInstance3D, ordinary: Material, part: Dictionary, _angle: float,
			inputs: WaterView.FrameInputs) -> ShaderMaterial:
		if (_noise == null or inputs == null or not inputs.ready or not is_instance_valid(geometry)
			or geometry.material_override != ordinary or not ordinary is ModelMaterial
			or not ordinary.native_surface_output or _legacy_light != (inputs.light_scene is LegacyLight)):
			return null
		var companion: Dictionary = ordinary.get_meta("stock_bumpy_shiny_binding", {})
		var cube: Variant = companion.get("cube")
		var primary: Texture2D = ordinary.albedo_texture
		if (companion.is_empty() or companion.get("identity") != part.get("stock_bumpy_shiny_identity")
			or not cube is Cubemap or not primary is Texture2D):
			return null
		var filter_mode: int = ordinary.filter_mode
		var keyhole: bool = ordinary.stock_keyhole_terrain and Keyhole.depth_program_verified()
		var shader := _shader(filter_mode, keyhole)
		if shader == null:
			return null
		var material := ShaderMaterial.new()
		if _ordinary_rendering:
			# The resolved opaque color and depth are ready. Draw water before
			# the remaining alpha surfaces, with its depth available to them.
			material.render_priority = Material.RENDER_PRIORITY_MIN
		material.shader = shader
		material.set_shader_parameter("nwn_water_primary", primary)
		material.set_shader_parameter("nwn_water_cube", cube)
		material.set_shader_parameter("texUnitNoise", _noise)
		material.set_shader_parameter("nwn_water_inputs", inputs.texture)
		material.set_shader_parameter("nwn_water_lights", inputs.light_scene.texture)
		if _legacy_light:
			var mesh: Dictionary = part.get("mesh", {})
			var diffuse: Array = mesh.get("diffuse", [1.0, 1.0, 1.0])
			var ambient: Array = mesh.get("ambient", diffuse)
			var emission: Array = part.get("selfillum", [0.0, 0.0, 0.0])
			material.set_shader_parameter("nwn_water_material_diffuse", Vector3(diffuse[0], diffuse[1], diffuse[2]))
			material.set_shader_parameter("nwn_water_material_ambient", Vector3(ambient[0], ambient[1], ambient[2]))
			material.set_shader_parameter("nwn_water_material_emissive", Vector3(emission[0], emission[1], emission[2]))
		else:
			var diffuse: Color = ordinary.albedo_color
			var emission: Color = ordinary.emission.linear_to_srgb()
			material.set_shader_parameter("nwn_water_material_diffuse", Policy.linear_rgb([diffuse.r, diffuse.g, diffuse.b]))
			material.set_shader_parameter("nwn_water_material_ambient", ordinary.ambient_color)
			material.set_shader_parameter("nwn_water_material_emissive", Policy.linear_rgb([emission.r, emission.g, emission.b]))
		material.set_meta("native_surface_output", true)
		material.set_meta("stock_water_identity", companion.identity)
		material.set_meta("stock_water_quality", _quality)
		material.set_meta("stock_water_effect_quality", _water_quality)
		material.set_meta("stock_water_filter", filter_mode)
		return material

	func _shader(filter_mode: int, keyhole: bool = false) -> Shader:
		var key := Vector4i(_quality, filter_mode, int(keyhole), _water_quality.x + 4 * _water_quality.y)
		if _shaders.has(key):
			return _shaders[key]
		var shader := Shader.new()
		var fragment := MATERIAL_FRAGMENT
		if keyhole:
			# Stock fswater applies the shared cutout after optical composition,
			# before color-space reversion and before fog, without changing alpha.
			fragment = Keyhole.code() + KEYHOLE_VERTEX + fragment.replace(" ALBEDO=", KEYHOLE_COLOR)
			shader.set_meta(CopyOffer.KEYHOLE_PROGRAM, Keyhole.INSTALLED_DEPTH_PROGRAM)
		var enhancement_flags := ""
		if MaterialDetail.hdr_pbr and not _legacy_light:
			enhancement_flags += "#define SCENE_LINEAR_HDR\n"
		if _water_quality.x > 0:
			enhancement_flags += "#define NWN_WATER_WAVE_LEVEL %d\n" % _water_quality.x
		if _water_quality.y > 0:
			enhancement_flags += "#define NWN_WATER_REFLECTION_LEVEL %d\n" % _water_quality.y
		var depth_mode := "depth_draw_always" if _ordinary_rendering else "depth_draw_never"
		shader.code = ("shader_type spatial;\nrender_mode unshaded,fog_disabled,blend_mix,%s,cull_disabled;\n" % depth_mode
			+ "#define SHADER_QUALITY_MODE %d\n" % _quality
			+ ("#define NWN_WATER_LEGACY_LIGHT\n" if _legacy_light else "") + enhancement_flags + _program
			+ "\nuniform sampler2D nwn_water_primary : %s,repeat_enable;\n" % ModelMaterial.filtering_name(filter_mode)
			+ fragment)
		_shaders[key] = shader
		return shader

static func material_factory(catalog, quality: int, legacy_light: bool = false,
		ordinary_rendering: bool = false) -> MaterialFactory:
	if catalog == null:
		return null
	var program := core_program(Source.programs(catalog), quality, true)
	if not program.error.is_empty():
		return null
	var bytes: PackedByteArray = catalog.get_resource("solid_noise", 2033)
	var image := Image.new()
	if Digest.digest(bytes) != NOISE_SHA or image.load_dds_from_buffer(bytes) != OK:
		return null
	var result := MaterialFactory.new()
	result._noise = ImageTexture.create_from_image(image)
	if result._noise == null:
		return null
	result._quality = quality
	result._legacy_light = legacy_light
	result._ordinary_rendering = ordinary_rendering
	var source: String = program.source
	result._program = source.substr(source.find("\n") + 1) + FULL_LIGHT
	return result

static func original_function(source: String, output: String, name: String) -> String:
	var begin := source.find(output + " " + name + "(")
	if begin < 0:
		return ""
	var brace := source.find("{", begin)
	if brace < 0:
		return ""
	var level := 1
	for index in range(brace + 1, source.length()):
		match source[index]:
			"{": level += 1
			"}": level -= 1
		if level == 0:
			return source.substr(begin, index - begin + 1)
	return ""

static func core_program(profile: Dictionary, quality: int, frame_inputs: bool = false) -> Dictionary:
	if quality < 0 or quality > 2 or not profile.get("error", "No local water program").is_empty():
		return {"error": "Unsupported stock water program or quality"}
	var source := "#define SHADER_QUALITY_MODE %d\n" % quality
	if frame_inputs:
		source += "#define NWN_WATER_FRAME_INPUTS\n"
	source += PROGRAM_HEADER
	var point_shape := "source_shape" if frame_inputs else "nwn_water_point_shape[i]"
	var point_clock := "source_clock" if frame_inputs else "nwn_water_point_duration[i]"
	var tokens := RegEx.new()
	var names := PackedStringArray(STATE_NAMES)
	names.append_array(["texture2D", "GetDepth", "PI"])
	for row in FUNCTIONS:
		names.append(row[1])
	if tokens.compile("\\b(" + "|".join(names) + ")\\b") != OK:
		return {"error": "Cannot resolve stock water shader identifiers"}
	for row in FUNCTIONS:
		var original := original_function(profile.sources.get(row[2], ""), row[0], row[1])
		if original.is_empty():
			return {"error": "Missing installed water helper " + row[1]}
		var open := original.find("(")
		var body := original.find("{")
		var signature := original.substr(0, open + 1) + "inout NwnWaterState state," + original.substr(open + 1, body - open - 1)
		var operations := original.substr(body)
		if row[1] == "GetWavesOffset":
			operations = operations.replace("WAVE_ITERATIONS", "NWN_WATER_WAVE_ITERATIONS")
			operations = operations.replace("#if SHADER_QUALITY_MODE > 0",
				"#if SHADER_QUALITY_MODE > 0 || defined(NWN_WATER_WAVE_LEVEL)")
		if frame_inputs and row[1] == "SetupLocalWind":
			var point_begin := operations.find("if(windPointSourcesDuration[i]")
			if point_begin < 0:
				return {"error": "Missing installed point-source iteration"}
			operations = operations.insert(point_begin,
				"vec4 source_shape=texelFetch(nwn_water_inputs,ivec2(0,i+1),0);\n"
				+ "vec4 source_clock=texelFetch(nwn_water_inputs,ivec2(1,i+1),0);\n")
		operations = operations.replace("windPointSourcesPosition[i]", point_shape + ".xyz")
		operations = operations.replace("windPointSourcesRadius[i]", point_shape + ".w")
		operations = operations.replace("windPointSourcesDuration[i]", point_clock + ".x")
		operations = operations.replace("windPointSourcesIntensity[i]", point_clock + ".y")
		operations = operations.replace("windPointSourcesTimeRemaining[i]", point_clock + ".z")
		var begin := 0
		var rewritten := PackedStringArray([signature])
		for token in tokens.search_all(operations):
			var start := token.get_start()
			var end := token.get_end()
			var identifier := token.get_string()
			rewritten.append(operations.substr(begin, start - begin))
			if identifier in STATE_NAMES:
				rewritten.append("state." + identifier)
			elif identifier == "texture2D":
				rewritten.append("texture")
			elif identifier == "PI":
				rewritten.append("nwn_water_pi")
			else:
				var arguments := operations.find("(", end)
				if arguments < end:
					return {"error": "Missing stock helper call syntax " + identifier}
				rewritten.append(identifier + "(state,")
				end = arguments + 1
			begin = end
		rewritten.append(operations.substr(begin))
		var adapted := "".join(rewritten).replace("mat3(state.m_view_inv)", "state.m_view_inv")
		source += adapted.replace("mat3(state.m_proj)", "state.m_proj") + "\n"
	return {"source": source + SURFACE + REFLECTION + COLOR, "error": ""}
