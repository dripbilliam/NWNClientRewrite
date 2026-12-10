extends RefCounted

const Normal := preload("res://systems/native_render/native_stock_normal_draw.gd")
const Standard := preload("res://systems/native_render/native_standard_light.gd")
const Fog := preload("res://systems/native_render/native_static_mesh_relight_fog.gd")
const Overlay := preload("res://systems/native_render/native_static_mesh_relight_overlay.gd")
const WeatherSurface := preload("res://systems/native_render/native_weather_surface_shader.gd")

static func code(culling: String, filtering: String, detail_filter: String, quality: int,
		target: bool = false, keyhole: bool = false, weather_surface: bool = false) -> String:
	var header := """
shader_type spatial;
render_mode unshaded,fog_disabled,%s;
#define STOCK_MAPPED_BAKED_QUALITY %d
uniform sampler2D native_texture : repeat_enable,%s;
uniform sampler2D stock_legacy_early_light : filter_nearest,repeat_disable;
global uniform sampler2D nwn_native_environment;
uniform bool native_has_texture;
uniform vec3 stock_material_ambient;
uniform vec3 stock_material_diffuse;
uniform vec3 stock_material_emission;
uniform float native_alpha;
uniform float stock_alpha_discard;
varying vec3 stock_baked_rgb;
varying vec3 stock_baked_direction_view;
""" % [culling,quality,filtering]
	var code := header.strip_edges()+Normal.shader_code(detail_filter)+Standard.reflection_code()+PROGRAM
	if weather_surface:
		code = code.replace("void fragment(){", WeatherSurface.SHADER_CODE + "\nvoid fragment(){").replace(
			"vec3 surface=normalize(FRONT_FACING?nwn_stock_normal_view:-nwn_stock_normal_view);",
			WeatherSurface.fragment("texel.rgb", true) + " vec3 surface=normalize(FRONT_FACING?nwn_stock_normal_view:-nwn_stock_normal_view);")
	var scoped := Overlay.apply(code,target,keyhole,true)
	return Fog.surface_shader(scoped) if not scoped.is_empty() else ""

const PROGRAM := """
const float stock_specularity = 0.04;
const float stock_roughness = 0.55;
const float stock_roughness_sq = stock_roughness*stock_roughness;

float stock_baked_fresnel(float angle) {
 float inverse_angle=1.0-angle;
 float square=inverse_angle*inverse_angle;
 #if STOCK_MAPPED_BAKED_QUALITY > 1
 return inverse_angle*(square*square);
 #else
 return square*square;
 #endif
}

void stock_baked_diffuse(vec3 color, vec3 direction, float attenuation, vec3 normal, vec3 surface,
  vec3 view, float ndotv, inout vec3 diffuse, inout vec3 specular) {
 float ndotl=dot(normal,direction);
 if(!(ndotl>0.0)){return;}
 #if STOCK_MAPPED_BAKED_QUALITY > 1
 attenuation*=clamp(10.0*dot(surface,direction),0.0,1.0);
 attenuation*=smoothstep(0.0,2.0,ndotl*0.8+0.2)*2.0;
 #else
 attenuation*=ndotl;
 #endif
 color*=attenuation;
 diffuse+=color;
 float vdoth=sqrt(dot(view,direction)*0.5+0.5);
 float ndoth=clamp((ndotl+ndotv)*0.5/vdoth,0.0,1.0);
 float distribution=ndoth*ndoth*-(1.0-stock_roughness_sq)+1.0;
 distribution*=distribution;
 #if STOCK_MAPPED_BAKED_QUALITY > 1
 distribution*=ndotl*(1.0-stock_roughness)+stock_roughness;
 specular+=color*(mix(stock_specularity,1.0,stock_baked_fresnel(vdoth))/distribution);
 #else
 specular+=color/distribution;
 #endif
}

void vertex(){
 nwn_stock_normal_view=mat3(MODELVIEW_MATRIX)*CUSTOM1.xyz;
 nwn_stock_tangent_view=vec4(mat3(MODELVIEW_MATRIX)*CUSTOM0.xyz,CUSTOM0.w);
 stock_baked_rgb=COLOR.rgb;
 stock_baked_direction_view=mat3(MODELVIEW_MATRIX)*vec3(CUSTOM3.x,CUSTOM3.z,-CUSTOM3.y);
}

void fragment(){
 vec4 texel=native_has_texture?texture(native_texture,UV):vec4(1.0);
 float alpha=texel.a*clamp(native_alpha,0.0,1.0);
 if(stock_alpha_discard>=0.0&&alpha<=stock_alpha_discard){discard;}
 vec3 surface=normalize(FRONT_FACING?nwn_stock_normal_view:-nwn_stock_normal_view);
 vec3 normal=nwn_stock_map_normal(UV,surface);
 vec3 view=normalize(-VERTEX);
 float ndotv=dot(normal,view);
 if(ndotv<0.0){normal=normalize(normal-ndotv*view);ndotv=0.0;}
 vec4 ambient_count=texelFetch(stock_legacy_early_light,ivec2(0,0),0);
 vec3 ambient=ambient_count.xyz;
 vec3 area_diffuse=texelFetch(stock_legacy_early_light,ivec2(1,0),0).xyz;
 vec3 area_direction=texelFetch(stock_legacy_early_light,ivec2(0,1),0).xyz;
 vec3 scene_floor=texelFetch(stock_legacy_early_light,ivec2(1,1),0).xyz;
 vec3 baked=vec3(0.0);
 vec3 diffuse=vec3(0.0);
 vec3 specular=vec3(0.0);
 stock_baked_diffuse(stock_baked_rgb,stock_baked_direction_view,1.0,normal,surface,view,ndotv,baked,specular);
 stock_baked_diffuse(area_diffuse,area_direction,1.0,normal,surface,view,ndotv,diffuse,specular);
 for(int slot=0;slot<int(ambient_count.w);slot++){
  int row=slot+2;
  vec4 shape=texelFetch(stock_legacy_early_light,ivec2(0,row),0);
  vec4 light=texelFetch(stock_legacy_early_light,ivec2(1,row),0);
  vec3 offset=shape.xyz-VERTEX;
  float distance_squared=dot(offset,offset);
  float attenuation=1.0/(1.0+shape.w*distance_squared);
  if(light.w>0.0){ambient+=light.rgb*attenuation;}
  else if(distance_squared>0.0){
   stock_baked_diffuse(light.rgb,offset*inversesqrt(distance_squared),attenuation,normal,surface,view,ndotv,diffuse,specular);
  }
 }
 ambient*=stock_material_ambient;
 diffuse=(diffuse+baked)*stock_material_diffuse;
 float environment_specularity=stock_specularity;
 float base=stock_roughness_sq*0.25;
 #if STOCK_MAPPED_BAKED_QUALITY > 1
 base/=ndotv*(1.0-stock_roughness)+stock_roughness;
 #endif
 #if STOCK_MAPPED_BAKED_QUALITY > 0
 environment_specularity=mix(mix(stock_specularity,1.0,stock_baked_fresnel(ndotv)),stock_specularity,sqrt(stock_roughness));
 #endif
 specular*=base;
 #if STOCK_MAPPED_BAKED_QUALITY == 1
 specular*=environment_specularity;
 #elif STOCK_MAPPED_BAKED_QUALITY == 0
 specular*=stock_specularity;
 #endif
 vec2 env_uv=nwn_standard_environment_uv(normal,VERTEX);
 vec3 env=nwn_sample_scene_environment(view,normal,mat3(INV_VIEW_MATRIX),env_uv,clamp(stock_roughness*30.0-1.0,0.0,10.0));
 specular+=(ambient+diffuse)*env*environment_specularity;
 vec3 total=stock_material_emission+(1.0-environment_specularity)*(ambient+diffuse);
 total=max(total,min(scene_floor*stock_material_diffuse,vec3(1.0)));
 if(alpha<1.0&&alpha>0.001){specular/=max(alpha,0.1);}
 vec3 result=texel.rgb*clamp(total,vec3(0.0),vec3(1.0))+(texel.rgb*stock_material_diffuse)*specular;
 ALBEDO=OUTPUT_IS_SRGB?result:sign(result)*pow(abs(result),vec3(2.2));
}
"""
