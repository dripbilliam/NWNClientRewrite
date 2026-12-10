extends RefCounted
const SurfaceTransfer:=preload("res://systems/native_render/native_surface_transfer.gd")
const QUALITY_NAMES := ["Minimal", "Performance", "High Quality"]
const DEFAULT_QUALITY := 1
# Installed ordinary vslit/fslit quality zero, with explicit draw-state input.
# Stock light colors already use the selected transfer. Authored vertex colors
# and the primary raster enter that transfer in the shader.
const SOURCE_HASHES := {
	"vslit":"431c7ed8779aa76a84c5e2996eb08b1b51bc2bf1ff92d62f1c1782b9648da297",
	"fslit":"c7ff8b64841c40a809ef69a28339a2c4b48c7a5ec5e68f32073f411fe6c0cfa6",
	"inc_common":"20ecd0437d31e26ee797c83422c83870d62c7f910ca3bffc2473553401575337",
	"inc_config":"8ae83f7fa429b2d646e7fe421edd25bdfb8c13724a56d5bdb2346b27ae258a8d",
	"inc_fog":"ba2c4fab9fc0722b06ee90b8e925683e3b4fbf7d863649a45b7af16b1e9d1963",
	"inc_lighting":"8548ea59d662829521e0618edb1511fc2a88a3ecf7108ead86829b8f3d200bf8",
	"inc_standard":"ba71b3946a52552078db408e4949075f548f4cfc40ea29a89aba138d85545148",
	"inc_transform":"1679abae43d77f13e59c3e0b6ca5409ef5adb9df3cd96471ec1c6d5f426dd9de",
}
const Cache := preload("res://systems/native_data/prepared_cache.gd")
const Reflection := preload("res://systems/native_render/native_stock_reflection_quality.gd")
const MAX_LIGHTS := 128
const SCENE_HEADER_ROWS := 4
const PLAIN_REVISION := "stock-vertex-vslit-enhanced-static-basic-bc1-2"

static func source_supported(catalog) -> bool:
	if catalog == null: return false
	for name in SOURCE_HASHES:
		if Cache.digest(catalog.get_resource(name,2069)) != SOURCE_HASHES[name]: return false
	return true

static func valid_scene(value: Dictionary,live_fog: bool=false) -> bool:
	if not value.get("gamma") is bool or not value.get("fog_disabled") is bool: return false
	if not value.fog_disabled:
		if not live_fog: return false
		if not value.get("fog_range") is Vector2 or not value.get("fog_color") is Vector3 or not value.fog_color.is_finite(): return false
		var fog_range: Vector2=value.fog_range
		if not fog_range.is_finite() or fog_range.y<=fog_range.x or not fog_parameters(fog_range).is_finite(): return false
	for name in ["ambient","diffuse","direction_view","scene_color"]:
		if not value.get(name) is Vector3 or not value[name].is_finite(): return false
	if not value.get("falloff") is Vector2 or not value.falloff.is_finite() or value.falloff.x <= 0.0 or value.falloff.y < 0.0: return false
	if not value.get("positions") is PackedVector4Array or not value.get("colors") is PackedVector4Array: return false
	if value.positions.size() != value.colors.size() or value.positions.size() > MAX_LIGHTS: return false
	for i in value.positions.size():
		if not value.positions[i].is_finite() or value.positions[i].w <= 0.0: return false
		if not value.colors[i].is_finite() or value.colors[i].w not in [0.0,1.0]: return false
	return true

static func fog_parameters(fog_range: Vector2) -> Vector4:
	# GLRender::SetUniforms uses scalar f32 subtraction and reciprocal.
	var span:=Vector2(fog_range.y-fog_range.x,0).x
	return Vector4(1.0,fog_range.x,fog_range.y,1.0/span)

static func valid_part(value: Dictionary, has_colors: bool) -> bool:
	if value.get("program") not in ["vslit/fslit",Reflection.PROGRAM]: return false
	if not value.get("static_lighting") is bool or value.static_lighting and not has_colors: return false
	if not value.get("uv_basis") is Vector4 or not value.uv_basis.is_finite(): return false
	var discard: Variant = value.get("discard")
	return (discard is float or discard is int) and is_finite(discard) and discard >= -1.0 and discard <= 1.0

static func prepare_plain_parts(reader,model: Dictionary,textures: Dictionary,reflection_reader: Callable=Callable()) -> Dictionary:
	# Only positively identified direct Part programs use this binding.
	if not model.get("animations",[]).is_empty(): return model
	var binding_by_bitmap: Dictionary={}
	var marks: Dictionary={}
	var parts: Array=model.nodes
	for index in parts.size():
		var row: Dictionary=parts[index]
		var mesh: Dictionary=row.mesh
		if row.flags!=33 or not mesh.get("render",false) or mesh.get("transparency_hint",false) or row.alpha!=1.0: continue
		if mesh.get("native_tilefade",-1)!=0 or not str(mesh.get("material_name","")).is_empty(): continue
		var names: Array=mesh.get("textures",[])
		if names.size()!=1 or str(names[0]).to_lower()!=str(mesh.get("material_bitmap","")).to_lower(): continue
		var name: String=str(names[0]).to_lower()
		var raster: Dictionary=textures.get(name,{})
		if not binding_by_bitmap.has(name):
			binding_by_bitmap[name]=_direct_source(reader,name,raster,reflection_reader)
		var source: Dictionary=binding_by_bitmap[name]
		if not source.is_empty(): marks[index]=source
	if marks.is_empty(): return model
	var prepared:=model.duplicate()
	prepared.nodes=parts.duplicate()
	prepared.stock_vertex_quality_parts={}
	for index in marks:
		var row: Dictionary=parts[index].duplicate()
		var source: Dictionary=marks[index]
		row.stock_vertex_light=source.merged({"live_profile":true,"static_lighting":false,"uv_basis":Vector4(1,0,0,1),"discard":-1.0})
		prepared.stock_vertex_quality_parts[index]=[source.bitmap,source.raster_sha256] if source.program=="vslit/fslit" else source
		prepared.nodes[index]=row
	return prepared

static func _direct_source(reader,name: String,raster: Dictionary,reflection_reader: Callable) -> Dictionary:
	var raster_format: String=raster.get("value",{}).get("format","")
	var plain: bool=raster.get("stock_vertex_txi_absent","")==name and raster_format=="dxt1_rgb"
	var authored: Dictionary=raster.get("stock_vertex_reflection_source",{})
	var reflected: bool=reflection_reader.is_valid() and authored.get("bitmap")==name and raster_format in ["dxt1_rgba","dxt3","dxt5","rgba8"]
	if not (plain or reflected) or reader.has_resource(name,2072): return {}
	var source:={"program":"vslit/fslit","bitmap":name,"raster_sha256":raster.sha256}
	if plain: return source
	var companion: Dictionary=reflection_reader.call(authored.companion)
	if companion.is_empty() or companion.get("cube",false) or not companion.get("error","").is_empty() or not companion.has("sha256"): return {}
	raster.stock_vertex_reflection_map=companion
	source.merge(authored)
	source.program=Reflection.PROGRAM
	source.companion_sha256=companion.sha256
	return source

const WeatherSurface := preload("res://systems/native_render/native_weather_surface_shader.gd")

static func code(filtering: String, culling: String, gamma: bool, alpha_discard: bool, live_scene: bool=false, reflected: bool=false, reflection_anisotropy: bool=false, target_code: String="", keyhole_code: String="", native_surface: bool=false, tile_fog: bool=false, weather_surface: bool=false) -> String:
	var reflection_filter:="filter_linear_mipmap_anisotropic" if reflection_anisotropy else "filter_linear_mipmap"
	var effect_source:=""
	var effect_vertex:=""
	var effect_fragment:=""
	if not target_code.is_empty() or not keyhole_code.is_empty():
		effect_source="varying vec3 stock_vertex_world;\n"+target_code+keyhole_code
		effect_vertex="stock_vertex_world=(MODEL_MATRIX*vec4(VERTEX,1.0)).xyz;"
	if not target_code.is_empty():
		effect_fragment="result=mix(result,vec3(1.0),nwn_target_overlay(stock_vertex_world));"
	if not keyhole_code.is_empty():
		effect_vertex+="nwn_keyhole_offset=nwn_keyhole_begin(position_view,MODEL_MATRIX,INV_VIEW_MATRIX,MAIN_CAM_INV_VIEW_MATRIX);"
		effect_fragment+="result*=nwn_keyhole_factor(VERTEX,stock_vertex_world,FRAGCOORD.xy,VIEWPORT_SIZE);"
	var surface_fragment:=""
	if native_surface:
		effect_source+=SurfaceTransfer.fog_code(tile_fog)
		effect_vertex+=SurfaceTransfer.vertex_code("position_view.z")
		surface_fragment=SurfaceTransfer.fog_fragment_code()+"ALBEDO=nwn_surface_transfer(result);"
	if weather_surface:
		effect_source += WeatherSurface.SHADER_CODE
		if alpha_discard: effect_source += WeatherSurface.CUTOUT_ALPHA_CODE
	var weather_fragment := WeatherSurface.fragment("texture_rgb", not gamma, alpha_discard) if weather_surface else ""
	return "shader_type spatial;\nrender_mode unshaded,fog_disabled,%s;\n#define NWN_VERTEX_GAMMA %d\n#define NWN_VERTEX_ALPHA_DISCARD %d\n#define NWN_VERTEX_LIVE_SCENE %d\n#define NWN_VERTEX_REFLECTION %d\n#define NWN_VERTEX_NATIVE_SURFACE %d\n" % [culling, int(gamma), int(alpha_discard), int(live_scene), int(reflected),int(native_surface)] + ("""
uniform sampler2D native_texture : repeat_enable,%s;
uniform bool native_has_texture;
uniform float native_alpha=1.0;
uniform vec3 stock_vertex_material_ambient;
uniform vec3 stock_vertex_material_diffuse;
uniform vec3 stock_vertex_material_emission;
uniform bool stock_vertex_static;
uniform vec4 stock_vertex_uv_basis=vec4(1.0,0.0,0.0,1.0);
uniform float stock_vertex_discard=-1.0;
#if NWN_VERTEX_LIVE_SCENE == 1
uniform sampler2D stock_vertex_scene : filter_nearest,repeat_disable;
#if NWN_VERTEX_NATIVE_SURFACE == 0
varying float stock_vertex_fog_amount;
#endif
#else
uniform vec3 stock_vertex_area_ambient;
uniform vec3 stock_vertex_area_diffuse;
uniform vec3 stock_vertex_area_direction_view;
uniform vec3 stock_vertex_scene_color;
uniform vec2 stock_vertex_falloff;
uniform int stock_vertex_count;
// Slot W is native radius squared or legacy quadratic attenuation. The color
// W names the ambient-only branch after native signed-alpha packing.
uniform vec4 stock_vertex_positions[%d];
uniform vec4 stock_vertex_colors[%d];
#endif
varying vec3 stock_vertex_energy;
varying vec2 stock_vertex_uv;
#if NWN_VERTEX_REFLECTION == 1
uniform sampler2D native_reflection_map : %s,repeat_disable;
varying vec2 stock_vertex_reflection_uv;
#endif
%s

vec3 stock_vertex_transfer(vec3 value){
#if NWN_VERTEX_GAMMA == 1
 return sign(value)*pow(abs(value),vec3(2.2));
#else
 return value;
#endif
}
void vertex(){
 vec3 position_view=(MODELVIEW_MATRIX*vec4(VERTEX,1.0)).xyz;
 %s
 vec3 normal_view=mat3(MODELVIEW_MATRIX)*NORMAL;
#if NWN_VERTEX_LIVE_SCENE == 1
 vec4 area=texelFetch(stock_vertex_scene,ivec2(0,0),0);
 vec3 ambient=area.rgb;
 vec3 area_diffuse=texelFetch(stock_vertex_scene,ivec2(1,0),0).rgb;
 vec3 area_direction=texelFetch(stock_vertex_scene,ivec2(0,1),0).rgb;
 vec3 scene_color=texelFetch(stock_vertex_scene,ivec2(1,1),0).rgb;
 vec2 falloff=texelFetch(stock_vertex_scene,ivec2(0,2),0).rg;
#if NWN_VERTEX_NATIVE_SURFACE == 0
 vec4 fog_params=texelFetch(stock_vertex_scene,ivec2(0,3),0);
 stock_vertex_fog_amount=fog_params.x==0.0?0.0:(-position_view.z-fog_params.y)*fog_params.w;
#endif
 int count=int(area.a);
#else
 vec3 ambient=stock_vertex_area_ambient;
 vec3 area_diffuse=stock_vertex_area_diffuse;
 vec3 area_direction=stock_vertex_area_direction_view;
 vec3 scene_color=stock_vertex_scene_color;
 vec2 falloff=stock_vertex_falloff;
 int count=stock_vertex_count;
#endif
 vec3 diffuse=area_diffuse*max(0.0,dot(normal_view,area_direction));
 for(int i=0;i<count;i++){
#if NWN_VERTEX_LIVE_SCENE == 1
  vec4 shape=texelFetch(stock_vertex_scene,ivec2(0,i+%d),0);
  vec4 color=texelFetch(stock_vertex_scene,ivec2(1,i+%d),0);
#else
  vec4 shape=stock_vertex_positions[i];
  vec4 color=stock_vertex_colors[i];
#endif
  vec3 offset=shape.xyz-position_view;
  float distance_squared=dot(offset,offset);
  float attenuation;
#if NWN_VERTEX_GAMMA == 1
  if(shape.w<distance_squared){continue;}
  float relative=distance_squared/shape.w;
  attenuation=(1.0-relative)/(falloff.x+falloff.y*relative);
#else
  attenuation=1.0/(1.0+shape.w*distance_squared);
#endif
  if(color.w==1.0){ambient+=color.rgb*attenuation;}
  else{
   float cosine=dot(normal_view,offset*inversesqrt(distance_squared));
   if(cosine>0.0){diffuse+=color.rgb*(attenuation*cosine);}
  }
 }
 vec3 static_light=stock_vertex_static?stock_vertex_transfer(COLOR.rgb):vec3(0.0);
 vec3 total=stock_vertex_material_emission+ambient*stock_vertex_material_ambient+(diffuse+static_light)*stock_vertex_material_diffuse;
 total=max(total,min(scene_color*stock_vertex_material_diffuse,vec3(1.0)));
#if NWN_VERTEX_GAMMA == 0
 total=clamp(total,0.0,1.0);
#endif
 stock_vertex_energy=total;
 stock_vertex_uv=mat2(stock_vertex_uv_basis.xy,stock_vertex_uv_basis.zw)*UV;
#if NWN_VERTEX_REFLECTION == 1
 vec2 reflected=normal_view.xy/(1.0+abs(normal_view.z));
 reflected+=0.5*(position_view.xy/(-position_view.z+0.2));
 stock_vertex_reflection_uv=0.5*reflected+vec2(0.5,0.25);
#endif
}
void fragment(){
 vec4 texel=native_has_texture?texture(native_texture,stock_vertex_uv):vec4(1.0);
#if NWN_VERTEX_ALPHA_DISCARD == 1
 if(stock_vertex_discard>=0.0 && texel.a*native_alpha<=stock_vertex_discard){discard;}
#endif
 vec3 texture_rgb=stock_vertex_transfer(texel.rgb);
#if NWN_VERTEX_REFLECTION == 1
 texture_rgb=mix(texture_rgb,stock_vertex_transfer(texture(native_reflection_map,stock_vertex_reflection_uv,0.0).rgb),1.0-texel.a);
#endif
 %s
 vec3 result=texture_rgb*stock_vertex_energy;
 %s
#if NWN_VERTEX_NATIVE_SURFACE == 1
 %s
#else
#if NWN_VERTEX_GAMMA == 1
 vec3 display_color=sign(result)*pow(abs(result),vec3(0.45454545));
#else
 vec3 display_color=result;
#endif
#if NWN_VERTEX_LIVE_SCENE == 1
 // Stock fslit blends raw display-space fog after lighting transfer. Keep
 // the interpolant unclamped until this fragment stage.
 float fog_alpha=clamp(stock_vertex_fog_amount,0.0,1.0);
 if(fog_alpha>0.0){
  display_color=mix(display_color,texelFetch(stock_vertex_scene,ivec2(1,2),0).rgb,fog_alpha);
  ALBEDO=OUTPUT_IS_SRGB?display_color:sign(display_color)*pow(abs(display_color),vec3(2.2));
 }else{
#endif
#if NWN_VERTEX_GAMMA == 1
  ALBEDO=OUTPUT_IS_SRGB?display_color:result;
#else
  ALBEDO=OUTPUT_IS_SRGB?display_color:sign(display_color)*pow(abs(display_color),vec3(2.2));
#endif
#if NWN_VERTEX_LIVE_SCENE == 1
 }
#endif
#endif
}
""" % [filtering, MAX_LIGHTS, MAX_LIGHTS, reflection_filter, effect_source, effect_vertex, SCENE_HEADER_ROWS, SCENE_HEADER_ROWS, weather_fragment,effect_fragment,surface_fragment])
