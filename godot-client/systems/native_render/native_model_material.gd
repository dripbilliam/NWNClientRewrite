extends ShaderMaterial
const HeldReflection=preload("res://systems/native_render/native_stock_held_weapon_reflection.gd")
const Policy=preload("res://systems/native_render/native_light_policy.gd")
const Palette=preload("res://systems/native_render/native_light_palette.gd")
const StandardLight=preload("res://systems/native_render/native_standard_light.gd")
const SurfaceTransfer=preload("res://systems/native_render/native_surface_transfer.gd")
const InstanceContract=preload("res://systems/native_render/native_material_contract.gd")
const Timing=preload("res://systems/native_render/frame_profile.gd")
const SpellTarget=preload("res://systems/native_render/native_target_preview_shader.gd")
const Keyhole=preload("res://systems/native_render/native_keyhole_shader.gd")
const StockVertexLight=preload("res://systems/native_render/native_stock_vertex_light.gd")
const StockVertexReflection=preload("res://systems/native_render/native_stock_reflection_quality.gd")
const StockNormalDraw=preload("res://systems/native_render/native_stock_normal_draw.gd")
const WeatherSurface=preload("res://systems/native_render/native_weather_surface_shader.gd")
const MaterialDetail=preload("res://systems/native_render/native_material_detail.gd")
const MaterialDetailState=preload("res://systems/native_render/material_detail_state.gd")
# Forward+'s normal/roughness prepass carries the screen-space receiver
# terms. Codes 4..27 are reserved for these opaque material variants.
const SCREEN_REFLECTION_RECEIVER := """
 if(nwn_material_detail>=3){
  float response=nwn_standard_environment_scale()*max(max(nwn_specular_color.r,nwn_specular_color.g),nwn_specular_color.b);
  vec3 ambient=native_ambient*nwn_native_ambient;
  response*=max(max(ambient.r,ambient.g),ambient.b)*nwn_local_probe_share;
  if(response>0.005 && nwn_roughness<0.5){
   float response_class=response<0.165?0.0:(response<0.4?1.0:2.0);
   float roughness_bin=round(7.0*sqrt(clamp(nwn_roughness,0.0,1.0)));
   ROUGHNESS=(4.0+3.0*roughness_bin+response_class)/127.0;
  }
 }
"""
static var shaders: Dictionary={}
var _configuring_shader:=false
var _stock_vertex_light: Dictionary={}
var _stock_normal: Dictionary={}
@export_storage var _authored_detail: Dictionary = {}
@export_storage var _diffuse_probe_supported := false
@export var weather_surface := false:
	set(value):
		if weather_surface == value: return
		weather_surface = value
		refresh_shader()
@export var native_surface_output:=false:
	set(value): native_surface_output=value; set_meta("native_surface_output",value); refresh_shader()
@export var native_tile_fog_enabled:=false:
	set(value): native_tile_fog_enabled=value; set_meta("native_tile_fog_enabled",value); refresh_shader()
@export var stock_keyhole_terrain:=false:
	set(value): stock_keyhole_terrain=value; refresh_shader()
@export var native_world_fog:=false:
	set(value): native_world_fog=value; set_shader_parameter("native_world_fog",value)
@export var standard_specular:=false:
	set(value): standard_specular=value; refresh_shader()
@export var godot_reflection:=false:
	set(value): godot_reflection=value; refresh_shader()
@export var garment_blend:="":
	set(value): garment_blend=value; refresh_shader()
@export var garment_authored_transparency:=false
@export var godot_garment_shading:="":
	set(value): godot_garment_shading=value; refresh_shader()
@export var programmed_two_sided:=false:
	set(value):
		if programmed_two_sided==value: return
		programmed_two_sided=value
		refresh_shader()
@export var standard_quality:=2:
	set(value):
		standard_quality=clampi(value,1 if _stock_vertex_light.is_empty() and _stock_normal.is_empty() else 0,2)
		refresh_shader()
var _albedo_color := Color.WHITE
var albedo_revision := 0
@export var albedo_color := Color.WHITE:
	get: return _albedo_color
	set(value):
		_albedo_color = value
		albedo_revision += 1
		if uses_godot_surface(): set_shader_parameter("native_godot_color",value)
		else: set_shader_parameter("native_diffuse",Policy.linear_color(value))
		set_shader_parameter("native_alpha",value.a)
@export var emission:=Color.BLACK:
	set(value):
		emission=value
		var raw:=value.linear_to_srgb()
		if uses_godot_surface(): set_shader_parameter("native_godot_emission",raw)
		else: set_shader_parameter("native_emission",Policy.linear_color(raw))
@export var emission_enabled:=false:
	set(value): emission_enabled=value; set_shader_parameter("native_emission_enabled",value)
@export var transparency:=BaseMaterial3D.TRANSPARENCY_DISABLED:
	set(value):
		if transparency==value: return
		transparency=value; refresh_shader()
@export var albedo_texture: Texture2D:
	set(value):
		var revoke_modular:=_stock_legacy_actor_palette!=null and _stock_legacy_actor_palette!=value
		var revoke_held:=_stock_legacy_actor_base!=null and _stock_legacy_actor_base!=value
		albedo_texture=value
		set_shader_parameter("native_texture",value)
		set_shader_parameter("native_has_texture",value!=null)
		if weather_surface and (scissor or not _stock_vertex_light.is_empty()):
			set_shader_parameter(WeatherSurface.CUTOUT_ALPHA_PARAMETER,value)
		if revoke_modular or revoke_held: set_stock_legacy_actor_light(null)
@export var ambient_color:=Vector3.ONE:
	set(value): ambient_color=value; set_shader_parameter("native_ambient",value)
@export var filter_mode:=BaseMaterial3D.TEXTURE_FILTER_LINEAR_WITH_MIPMAPS:
	set(value): filter_mode=value; refresh_shader()
@export var scissor:=false:
	set(value): scissor=value; refresh_shader()
@export var reflection_alpha:=false:
	set(value): reflection_alpha=value; refresh_shader()
@export var named_reflection_anisotropy:=false:
	set(value): named_reflection_anisotropy=value; refresh_shader()
@export var reflection_texture: Texture:
	set(value):
		if reflection_texture==value: return
		var has_map_changed: bool=(reflection_texture==null)!=(value==null) or (reflection_texture is Cubemap)!=(value is Cubemap)
		reflection_texture=value
		if _stock_legacy_actor_reflection!=null and _stock_legacy_actor_reflection!=value:
			set_stock_legacy_actor_light(null)
		elif has_map_changed: refresh_shader()
		elif named_reflection(): set_shader_parameter("native_reflection_map",value)
func named_reflection() -> bool:
	return reflection_alpha and (standard_specular or uses_godot_surface()) and reflection_texture!=null
func uses_godot_surface() -> bool:
	return godot_reflection or not godot_garment_shading.is_empty()
func configure(source: StandardMaterial3D,ambient_value: Array,raw_emission: Array,standard: bool=false,quality: int=2,surface_policy: Variant=null,reflection_mask: bool=false,keyhole: bool=false,stock_vertex_light: Dictionary={},weather_surface_value: bool=false) -> void:
	configure_values(source.albedo_color,source.albedo_texture,source.texture_filter,source.transparency,ambient_value,raw_emission,standard,quality,surface_policy,reflection_mask,false,null,{},false,keyhole,stock_vertex_light,{},weather_surface_value)
func configure_values(diffuse_value: Color,texture_value: Texture2D,filter_value: int,transparency_value: int,ambient_value: Array,raw_emission: Array,standard: bool=false,quality: int=2,surface_policy: Variant=null,reflection_mask: bool=false,use_godot_reflection: bool=false,reflection_map: Texture=null,garment: Dictionary={},reflection_anisotropy: bool=false,keyhole: bool=false,stock_vertex_light: Dictionary={},stock_normal: Dictionary={},weather_surface_value: bool=false,authored_detail: Dictionary={}, diffuse_probe_supported := false) -> void:
	# Configure one final shader variant. Intermediate setter combinations are
	# never rendered, but compiling/binding them can drain unrelated render work.
	_configuring_shader=true
	_stock_vertex_light=stock_vertex_light
	_stock_normal=stock_normal
	_authored_detail=authored_detail
	_diffuse_probe_supported = diffuse_probe_supported
	weather_surface=weather_surface_value
	stock_keyhole_terrain=keyhole
	standard_specular=standard; standard_quality=quality; reflection_alpha=reflection_mask
	godot_reflection=use_godot_reflection; reflection_texture=reflection_map
	named_reflection_anisotropy=reflection_anisotropy
	garment_blend=garment.get("blend",""); godot_garment_shading=garment.get("godot_shading","")
	garment_authored_transparency=garment.get("authored_transparency",false)
	Palette.ensure(); filter_mode=filter_value; scissor=transparency_value==BaseMaterial3D.TRANSPARENCY_ALPHA_SCISSOR
	transparency=transparency_value
	# Omitted policy preserves legacy reconfiguration of an existing material.
	if surface_policy is bool:native_surface_output=surface_policy
	_configuring_shader=false; refresh_shader()
	albedo_color=diffuse_value; ambient_color=Policy.linear_rgb(ambient_value)
	albedo_texture=texture_value
	emission=Color(raw_emission[0],raw_emission[1],raw_emission[2]).srgb_to_linear(); emission_enabled=raw_emission.any(func(value):return value!=0)
	if standard_quality==0 and _stock_normal.is_empty(): _bind_stock_vertex_parameters()

func set_stock_shader_quality(value: int) -> void:
	if (not _stock_vertex_light.is_empty() or not _stock_normal.is_empty()) and standard_quality!=value: standard_quality=value

func _stock_vertex_reflection() -> bool:
	return not _stock_vertex_light.is_empty() and _stock_vertex_light.part.get("program")==StockVertexReflection.PROGRAM and named_reflection() and reflection_texture is Texture2D

func _refresh_stock_vertex_shader() -> void:
	var live_scene:=_stock_vertex_light.has("scene_texture")
	var gamma: bool=live_scene or _stock_vertex_light.scene.gamma
	var alpha_discard: bool=_stock_vertex_light.part.discard>=0.0
	var filter_name:=filtering_name(filter_mode)
	var culling:="cull_disabled" if programmed_two_sided else "cull_back"
	var reflected:=_stock_vertex_reflection()
	var target_preview:=SpellTarget.loaded()
	var keyhole:=stock_keyhole_terrain and Keyhole.loaded()
	var key:="stock-quality-vertex:"+filter_name+":"+culling+":"+str(gamma)+":"+str(alpha_discard)+":"+str(live_scene)
	if reflected: key+=":2d-reflection:"+str(named_reflection_anisotropy)
	if target_preview:
		SpellTarget.ensure()
		key+="|target:"+SpellTarget.source_identity()
	if keyhole: key+="|keyhole:"+Keyhole.source_identity()
	if native_surface_output:
		preload("res://systems/native_render/native_surface_state.gd").ensure()
		key+="|native-surface:"+str(native_tile_fog_enabled)
	if weather_surface: key+="|weather-surface"
	var shader_cached := shaders.has(key)
	if not shader_cached:
		var program:=Shader.new()
		program.code=StockVertexLight.code(filter_name,culling,gamma,alpha_discard,live_scene,reflected,named_reflection_anisotropy,
			SpellTarget.code() if target_preview else "",Keyhole.code() if keyhole else "",native_surface_output,native_tile_fog_enabled,weather_surface)
		if native_surface_output:
			var keyhole_depth := keyhole and not alpha_discard and Keyhole.depth_program_verified() \
				and (not target_preview or SpellTarget.preserves_opaque_depth())
			if not keyhole or keyhole_depth:
				InstanceContract.register_program(program,program.code,native_tile_fog_enabled,false,keyhole_depth)
		shaders[key]=program
	_assign_cached_shader(key, shader_cached)
	if native_surface_output: set_shader_parameter("native_world_fog",native_world_fog)
	_bind_stock_vertex_parameters()

func _bind_stock_vertex_parameters() -> void:
	var part: Dictionary=_stock_vertex_light.part
	var live_scene:=_stock_vertex_light.has("scene_texture")
	var gamma: bool=live_scene or _stock_vertex_light.scene.gamma
	set_shader_parameter("stock_vertex_material_ambient",ambient_color if gamma else _stock_vertex_light.raw_ambient)
	set_shader_parameter("stock_vertex_material_diffuse",Policy.linear_color(albedo_color) if gamma else Vector3(albedo_color.r,albedo_color.g,albedo_color.b))
	var raw: Vector3=_stock_vertex_light.raw_emission
	set_shader_parameter("stock_vertex_material_emission",Policy.linear_vector(raw) if gamma else raw)
	set_shader_parameter("stock_vertex_static",part.static_lighting)
	set_shader_parameter("stock_vertex_uv_basis",part.uv_basis)
	set_shader_parameter("stock_vertex_discard",float(part.discard))
	if _stock_vertex_reflection(): set_shader_parameter("native_reflection_map",reflection_texture)
	if live_scene:
		set_shader_parameter("stock_vertex_scene",_stock_vertex_light.scene_texture)
		return
	var scene: Dictionary=_stock_vertex_light.scene
	set_shader_parameter("stock_vertex_area_ambient",scene.ambient)
	set_shader_parameter("stock_vertex_area_diffuse",scene.diffuse)
	set_shader_parameter("stock_vertex_area_direction_view",scene.direction_view)
	set_shader_parameter("stock_vertex_scene_color",scene.scene_color)
	set_shader_parameter("stock_vertex_falloff",scene.falloff)
	set_shader_parameter("stock_vertex_count",scene.positions.size())
	set_shader_parameter("stock_vertex_positions",scene.positions)
	set_shader_parameter("stock_vertex_colors",scene.colors)
static func filtering_name(value: int) -> String:
	return {BaseMaterial3D.TEXTURE_FILTER_NEAREST:"filter_nearest",BaseMaterial3D.TEXTURE_FILTER_LINEAR:"filter_linear",BaseMaterial3D.TEXTURE_FILTER_NEAREST_WITH_MIPMAPS:"filter_nearest_mipmap",BaseMaterial3D.TEXTURE_FILTER_LINEAR_WITH_MIPMAPS:"filter_linear_mipmap",BaseMaterial3D.TEXTURE_FILTER_NEAREST_WITH_MIPMAPS_ANISOTROPIC:"filter_nearest_mipmap_anisotropic",BaseMaterial3D.TEXTURE_FILTER_LINEAR_WITH_MIPMAPS_ANISOTROPIC:"filter_linear_mipmap_anisotropic"}.get(value,"filter_linear_mipmap")
static func variant_key(blended: bool,cutout: bool,filter_value: int,standard: bool,quality: int,surface: bool,tile_fog: bool) -> String:
	# Startup warmup and actual materials must request the same shader family.
	var key := str(blended)+str(cutout)+filtering_name(filter_value)+str(standard)+str(quality)+str(surface)+str(tile_fog)
	if surface and MaterialDetailState.hdr_pbr: key+=":hdr-pbr"
	return key
func has_material_detail() -> bool:
	return (not _authored_detail.is_empty() and standard_specular and standard_quality > 0
		and not uses_godot_surface() and _stock_legacy_actor_lights == null and garment_blend != "additive")

func uses_authored_material_probe() -> bool:
	return has_material_detail() and _authored_detail.get("probe", false) and not named_reflection()

func uses_local_material_probe() -> bool:
	if uses_authored_material_probe():
		return true
	return (_diffuse_probe_supported and standard_specular and standard_quality > 0
		and not uses_godot_surface() and _stock_legacy_actor_lights == null
		and garment_blend != "additive" and (reflection_alpha or weather_surface))

func uses_diffuse_material_probe() -> bool:
	# Stock source bindings still use fragment lighting at Performance and High Quality.
	return (_diffuse_probe_supported and standard_specular and standard_quality > 0
		and not uses_godot_surface()
		and _stock_legacy_actor_lights == null and transparency != BaseMaterial3D.TRANSPARENCY_ALPHA
		and garment_blend != "additive")

func shader_variant_key() -> String:
	var key:=variant_key(transparency==BaseMaterial3D.TRANSPARENCY_ALPHA,scissor,filter_mode,standard_specular,standard_quality,native_surface_output,native_tile_fog_enabled)
	if reflection_alpha: key+=":reflection-alpha"
	if godot_reflection: key+=":godot-lighting"
	if named_reflection():
		key+=":cube-reflection" if reflection_texture is Cubemap else ":named-reflection"
		if named_reflection_anisotropy: key+=":anisotropic"
	if not garment_blend.is_empty(): key+=":garment:"+garment_blend+":"+godot_garment_shading
	if programmed_two_sided: key+=":programmed-two-sided"
	if weather_surface: key+=":weather-surface"
	if has_material_detail(): key += ":detail:%d" % MaterialDetail.mask(_authored_detail.get("maps", {}))
	if uses_local_material_probe(): key += ":local-probe" if uses_authored_material_probe() else ":stock-probe"
	if uses_diffuse_material_probe(): key += ":diffuse-probe"
	return key

# Ordinary stock vslit/fslit without normal/environment maps, point lights,
# or target/keyhole overlays. An admitted raw surface can read live planar fog.
# Both stock gamma and fragment lighting are off.
func private_baked_vertex_material(context: Dictionary) -> ShaderMaterial:
	const StockFog := preload("res://systems/native_render/native_static_mesh_relight_fog.gd")
	const StockEarly := preload("res://systems/native_render/native_stock_legacy_vertex_light.gd")
	const MappedLight := preload("res://systems/native_render/native_static_mesh_mapped_light.gd")
	const Overlay := preload("res://systems/native_render/native_static_mesh_relight_overlay.gd")
	if uses_godot_surface() or reflection_alpha or not garment_blend.is_empty(): return null
	var cutout: bool = context.get("stock_static_cutout",false)
	if transparency == BaseMaterial3D.TRANSPARENCY_ALPHA and not cutout:return null
	var fog := context.get("stock_planar_fog") as StockFog
	if context.has("stock_planar_fog") and (fog == null or not native_surface_output or not fog.ready()): return null
	var targeting:=SpellTarget.loaded()
	var keyhole:=stock_keyhole_terrain and Keyhole.loaded()
	if (targeting or keyhole) and fog==null:return null
	var early := context.get("stock_early_vertex_lights") as StockEarly
	if context.has("stock_early_vertex_lights") and (early == null or fog == null or not early.ready): return null
	var normal: Dictionary = context.get("stock_mapped_bake_normal",_stock_normal)
	var mapped: bool = context.get("stock_mapped_bake_material",false) and not normal.is_empty()
	if cutout and (mapped or fog == null or early == null or albedo_texture == null or albedo_color.a != 1.0 \
		or transparency not in [BaseMaterial3D.TRANSPARENCY_ALPHA,BaseMaterial3D.TRANSPARENCY_ALPHA_SCISSOR]): return null
	if mapped and (fog == null or early == null or normal.source.get("program") != StockNormalDraw.Source.PROGRAM \
		or normal.source.get("hint",0) != 2 or not normal.detail is Texture2D or not native_surface_output): return null
	for name in ["area_ambient","area_diffuse","area_direction","scene_color"]:
		if not context.get(name) is Vector3 or not context[name].is_finite(): return null
	if not (context.get("discard") is float or context.get("discard") is int) or not is_finite(context.discard): return null
	var filter_name := filtering_name(filter_mode)
	var culling := "cull_disabled" if programmed_two_sided else "cull_back"
	var key := "stock-ordinary-baked-vertex:"+filter_name+":"+culling+ (":planar-display" if fog != null else "")
	if early != null: key += ":early-dynamic"
	if cutout: key += ":stock-static-cutout"
	if weather_surface: key += ":weather-surface"
	if targeting:key+="|target:"+SpellTarget.source_identity()
	if keyhole:key+="|keyhole:"+Keyhole.source_identity()
	if mapped:
		var detail_filter := filtering_name(normal.filter)
		key += ":mapped-pair8:"+detail_filter+":"+str(standard_quality)
		if not shaders.has(key):
			var code := MappedLight.code(culling,filter_name,detail_filter,standard_quality,targeting,keyhole,weather_surface)
			if code.is_empty(): return null
			var program := Shader.new()
			program.code = code
			shaders[key] = program
	elif not shaders.has(key):
		var program := Shader.new()
		var code := ("""
shader_type spatial;
render_mode unshaded,fog_disabled,%s;
uniform sampler2D native_texture : repeat_enable,%s;
uniform bool native_has_texture;
uniform vec3 stock_area_ambient;
uniform vec3 stock_area_diffuse;
uniform vec3 stock_area_direction;
uniform vec3 stock_scene_color;
uniform vec3 stock_material_ambient;
uniform vec3 stock_material_diffuse;
uniform vec3 stock_material_emission;
uniform float native_alpha;
uniform float stock_alpha_discard;
varying vec3 stock_vertex_light;
void vertex(){
 vec3 normal_world=mat3(MODEL_MATRIX)*NORMAL;
 vec3 diffuse=COLOR.rgb;
 float cosine=dot(normal_world,stock_area_direction);
 diffuse+=stock_area_diffuse*max(cosine,0.0);
 vec3 total=stock_material_emission+stock_area_ambient*stock_material_ambient+diffuse*stock_material_diffuse;
 total=max(total,min(stock_scene_color*stock_material_diffuse,vec3(1.0)));
 stock_vertex_light=clamp(total,vec3(0.0),vec3(1.0));
}
void fragment(){
 vec4 texel=native_has_texture?texture(native_texture,UV):vec4(1.0);
 float alpha=texel.a*clamp(native_alpha,0.0,1.0);
 if(stock_alpha_discard>=0.0&&alpha<=stock_alpha_discard){discard;}
 vec3 result=texel.rgb*stock_vertex_light;
 ALBEDO=OUTPUT_IS_SRGB?result:sign(result)*pow(abs(result),vec3(2.2));
}
""" % [culling,filter_name]).strip_edges()
		if weather_surface:
			var weather_code := WeatherSurface.SHADER_CODE + (WeatherSurface.CUTOUT_ALPHA_CODE if cutout else "")
			code = code.replace("void fragment(){", weather_code + "\nvoid fragment(){").replace(
				"vec3 result=texel.rgb*stock_vertex_light;", WeatherSurface.fragment("texel.rgb", true, cutout) + " vec3 result=texel.rgb*stock_vertex_light;")
		code = Overlay.apply(code,targeting,keyhole)
		if code.is_empty():return null
		if fog != null:
			code = StockFog.surface_shader(code)
			if code.is_empty(): return null
		if early != null:
			code = StockEarly.surface_shader(code)
			if code.is_empty(): return null
		if cutout:
			# Stock static bucket 1 enables SrcAlpha/OneMinusSrcAlpha and a
			# depth write after discarding texture alpha <= 0.2.
			code = code.replace("render_mode unshaded,", "render_mode blend_mix,depth_draw_always,unshaded,").replace(
				"float alpha=texel.a*clamp(native_alpha,0.0,1.0);","float alpha=texel.a*clamp(native_alpha,0.0,1.0);\n ALPHA=alpha;")
		program.code = code
		shaders[key] = program
	var view := ShaderMaterial.new()
	view.shader = shaders[key]
	if fog != null: view.set_meta("native_surface_output", true)
	if early != null: view.set_shader_parameter("stock_legacy_early_light",early.texture)
	if mapped: view.set_shader_parameter("nwn_stock_normal_slot1",normal.detail)
	view.set_shader_parameter("native_texture",albedo_texture)
	view.set_shader_parameter("native_has_texture",albedo_texture != null)
	if weather_surface and cutout:
		view.set_shader_parameter(WeatherSurface.CUTOUT_ALPHA_PARAMETER,albedo_texture)
	view.set_shader_parameter("native_alpha",albedo_color.a)
	view.set_shader_parameter("stock_material_diffuse",Vector3(albedo_color.r,albedo_color.g,albedo_color.b))
	var raw := emission.linear_to_srgb()
	view.set_shader_parameter("stock_material_emission",Vector3(raw.r,raw.g,raw.b) if emission_enabled else Vector3.ZERO)
	var raw_ambient := ambient_color
	for channel in 3:
		if raw_ambient[channel] > 0.0: raw_ambient[channel] = pow(raw_ambient[channel],1.0/2.2)
	view.set_shader_parameter("stock_material_ambient",raw_ambient)
	if not mapped:
		view.set_shader_parameter("stock_area_ambient",context.area_ambient)
		view.set_shader_parameter("stock_area_diffuse",context.area_diffuse)
		view.set_shader_parameter("stock_area_direction",context.area_direction)
		view.set_shader_parameter("stock_scene_color",context.scene_color)
	view.set_shader_parameter("stock_alpha_discard",0.2 if cutout else float(context.discard))
	return view

static func godot_surface_code(filtering: String,draw_modes: String,defines: String,alpha_code: String,reflection_anisotropy: bool=false,target_preview: bool=false,two_sided: bool=false,weather_surface_enabled: bool=false) -> String:
	var target_fragment := """
 vec3 target_weight=nwn_target_overlay((INV_VIEW_MATRIX*vec4(VERTEX,1.0)).xyz);
 if(any(notEqual(target_weight,vec3(0.0)))){
  ALBEDO=mix(ALBEDO,vec3(1.0),target_weight);
 }
""" if target_preview else ""
	var weather_code := WeatherSurface.SHADER_CODE if weather_surface_enabled else ""
	var weather_fragment := WeatherSurface.fragment("ALBEDO") + " ROUGHNESS=mix(mix(1.0-0.24*nwn_weather_amount.x*(1.0-nwn_weather_amount.y),0.22,nwn_weather_puddle),0.92,nwn_weather_amount.y);" if weather_surface_enabled else "ROUGHNESS=1.0;"
	return "shader_type spatial;\nrender_mode "+("cull_disabled" if two_sided else "cull_back")+draw_modes+";\n"+defines+weather_code+"""
global uniform sampler2D nwn_native_environment;
"""+StandardLight.reflection_code(reflection_anisotropy)+(SpellTarget.code() if target_preview else "")+"""
global uniform bool nwn_native_environment_ready;
uniform sampler2D native_texture : source_color,repeat_enable,%s;
uniform bool native_has_texture=false;
uniform vec4 native_godot_color : source_color=vec4(1.0);
uniform vec4 native_godot_emission : source_color=vec4(0.0);
uniform bool native_emission_enabled=false;
uniform float native_alpha=1.0;
void fragment(){
 vec4 texel=native_has_texture?texture(native_texture,UV):vec4(1.0);
#ifdef NWN_REFLECTION_ALPHA
 vec3 map_color=vec3(0.0);
 float reflectivity=1.0-texel.a;
#ifdef NWN_CUBE_REFLECTION
 vec3 world_reflection=mat3(INV_VIEW_MATRIX)*reflect(-VIEW,NORMAL);
 map_color=texture(native_reflection_map,nwn_cube_direction(world_reflection)).rgb;
#elif defined(NWN_NAMED_REFLECTION)
 map_color=texture(native_reflection_map,nwn_standard_environment_uv(NORMAL,VERTEX)).rgb;
#else
 if(nwn_native_environment_ready){
  map_color=nwn_sample_scene_environment(VIEW,NORMAL,mat3(INV_VIEW_MATRIX),nwn_standard_environment_uv(NORMAL,VERTEX),0.0);
 }else{
  reflectivity=0.0;
 }
#endif
 if(!OUTPUT_IS_SRGB){map_color=pow(map_color,vec3(2.2));}
 ALBEDO=mix(texel.rgb,map_color,reflectivity)*native_godot_color.rgb;
#else
 ALBEDO=texel.rgb*native_godot_color.rgb;
#endif
 %s
 if(native_emission_enabled){EMISSION=native_godot_emission.rgb;}
 %s
}
""" % [filtering,weather_fragment,alpha_code+target_fragment]
const TARGET_MODEL_VARYING:="""
varying vec3 nwn_model_target_weight;
vec3 nwn_model_target_retain(vec3 source){
 if(any(notEqual(nwn_model_target_weight,vec3(0.0)))){
  return source*(vec3(1.0)-nwn_model_target_weight);
 }
 return source;
}
"""
const TARGET_MODEL_FRAGMENT:="""
 nwn_model_target_weight=nwn_target_overlay(nwn_world_vertex);
 if(any(notEqual(nwn_model_target_weight,vec3(0.0)))){
  EMISSION=mix(EMISSION,vec3(1.0),nwn_model_target_weight);
 }
"""
const KEYHOLE_VERTEX_STAGE := """
 nwn_keyhole_offset=nwn_keyhole_begin((MODELVIEW_MATRIX*vec4(VERTEX,1.0)).xyz,MODEL_MATRIX,INV_VIEW_MATRIX,MAIN_CAM_INV_VIEW_MATRIX);
"""
const KEYHOLE_FRAGMENT_STAGE := """
 %snwn_keyhole_color_factor=nwn_keyhole_factor(VERTEX,nwn_world_vertex,FRAGCOORD.xy,VIEWPORT_SIZE);
 EMISSION*=nwn_keyhole_color_factor;
"""
const KEYHOLE_TARGET_RETAIN := """
 if(nwn_keyhole_color_factor!=1.0){
  nwn_model_target_weight=vec3(1.0)-(vec3(1.0)-nwn_model_target_weight)*nwn_keyhole_color_factor;
 }
"""
var _stock_legacy_actor_lights: Texture2D
var _stock_legacy_actor_palette: Texture2D
var _stock_legacy_actor_reflection: Texture2D
var _stock_legacy_actor_base: Texture2D

func set_stock_legacy_actor_light(texture: Texture2D, modular_palette: Texture2D=null, held_reflection: Texture2D=null) -> bool:
	const ActorLegacy := preload("res://systems/native_render/native_stock_legacy_actor_material.gd")
	if texture==null:
		modular_palette=null
		held_reflection=null
	elif held_reflection!=null:
		if modular_palette!=null or held_reflection!=reflection_texture or not HeldReflection.material_supported(self):return false
	elif not ActorLegacy.configuration_supported(self,modular_palette!=null) or (modular_palette!=null and modular_palette!=albedo_texture):
		return false
	if _stock_legacy_actor_lights==texture and _stock_legacy_actor_palette==modular_palette and _stock_legacy_actor_reflection==held_reflection:return true
	if texture==null: set_shader_parameter("stock_legacy_early_light",null)
	_stock_legacy_actor_lights=texture
	_stock_legacy_actor_palette=modular_palette
	_stock_legacy_actor_reflection=held_reflection
	_stock_legacy_actor_base=albedo_texture if held_reflection!=null else null
	refresh_shader()
	if texture==null or get_shader_parameter("stock_legacy_early_light")==texture:return true
	set_shader_parameter("stock_legacy_early_light",null)
	_stock_legacy_actor_lights=null
	_stock_legacy_actor_palette=null
	_stock_legacy_actor_reflection=null
	_stock_legacy_actor_base=null
	refresh_shader()
	return false

func _refresh_stock_legacy_actor_shader() -> bool:
	const ActorLegacy := preload("res://systems/native_render/native_stock_legacy_actor_material.gd")
	var modular:=_stock_legacy_actor_palette!=null
	var reflective:=_stock_legacy_actor_reflection!=null
	if reflective:
		if not HeldReflection.material_supported(self) or _stock_legacy_actor_base!=albedo_texture or _stock_legacy_actor_reflection!=reflection_texture:return false
	elif not ActorLegacy.configuration_supported(self,modular) or (modular and _stock_legacy_actor_palette!=albedo_texture):return false
	var filter:=filtering_name(filter_mode)
	var culling:="cull_disabled" if programmed_two_sided else "cull_back"
	# The authored layered raster enters stock alpha even when every sampled
	# texel is opaque. Leave the live Gob's normal transparency owner intact.
	var blended:=modular or transparency==BaseMaterial3D.TRANSPARENCY_ALPHA
	var target:=SpellTarget.loaded()
	var environment_filter:=""
	var key:="stock-legacy-actor:"+filter+":"+culling+":"+str(blended)
	if reflective:
		environment_filter="filter_linear_mipmap_anisotropic" if named_reflection_anisotropy else "filter_linear_mipmap"
		key+="|environment:"+environment_filter
	if target:key+="|target:"+SpellTarget.source_identity()
	var shader_cached := shaders.has(key)
	if not shader_cached:
		var code:=ActorLegacy.shader_code(filter,culling,blended,target,environment_filter)
		if code.is_empty():return false
		var program:=Shader.new()
		program.code=code
		shaders[key]=program
	_assign_cached_shader(key, shader_cached)
	set_shader_parameter("stock_legacy_early_light",_stock_legacy_actor_lights)
	if reflective: set_shader_parameter("native_reflection_map",_stock_legacy_actor_reflection)
	return true

func writes_actor_translucent_depth() -> bool:
	return false

func refresh_shader() -> void:
	if _configuring_shader:return
	if _stock_legacy_actor_lights!=null and _refresh_stock_legacy_actor_shader(): return
	if standard_quality==0 and _stock_normal.is_empty():
		_refresh_stock_vertex_shader()
		return
	if native_surface_output: preload("res://systems/native_render/native_surface_state.gd").ensure()
	var additive:=garment_blend=="additive"
	var blended:=additive or (garment_blend!="punchthrough" and transparency==BaseMaterial3D.TRANSPARENCY_ALPHA)
	# Stock draws normal translucent actor parts before emitters and writes depth
	# for fragments that pass its alpha test. Additive parts keep depth read-only.
	var stock_actor_mix := blended and garment_blend.is_empty() and writes_actor_translucent_depth()
	var draw_modes:=""
	if blended: draw_modes=",depth_draw_always" if garment_blend=="normal" or stock_actor_mix else ",depth_draw_never"
	if additive: draw_modes+=",blend_add"
	var filtering:=filtering_name(filter_mode)
	var godot_surface:=uses_godot_surface()
	var material_detail := has_material_detail()
	var diffuse_probe := uses_diffuse_material_probe()
	var local_probe := uses_local_material_probe()
	var screen_receiver := not blended and local_probe
	# The lit Godot fallback has a built-in BRDF without an RGB light seam.
	# Both normal native outputs and the unshaded Godot garment are separable.
	var target_preview:=SpellTarget.loaded() and (not godot_surface or godot_garment_shading=="unshaded")
	var keyhole:=stock_keyhole_terrain and Keyhole.loaded() and not godot_surface
	var stock_uv_matrix: bool=not _stock_vertex_light.is_empty() and _stock_vertex_light.part.uv_basis!=Vector4(1,0,0,1)
	var key:=shader_variant_key()
	if stock_actor_mix: key+="|stock-actor-alpha-depth"
	if stock_uv_matrix: key+="|stock-uv-matrix"
	var stock_normal:=not _stock_normal.is_empty()
	var combined_reflection:=stock_normal and _stock_normal.has("reflection")
	var detail_filter:=filtering_name(_stock_normal.filter) if stock_normal else ""
	if stock_normal: key+=("|stock-pair10:" if combined_reflection else "|stock-pair8:")+detail_filter
	var stock_reflection:=_stock_vertex_reflection()
	if stock_reflection: key+="|stock-quality-2d-reflection"
	if target_preview:
		SpellTarget.ensure()
		key+="|target:"+SpellTarget.source_identity()
	if keyhole:
		key+="|keyhole:"+Keyhole.source_identity()
	var shader_cached := shaders.has(key)
	if not shader_cached:
		var program_began:=Timing.begin()
		var program:=Shader.new()
		var reflection_define:="#define NWN_REFLECTION_ALPHA 1\n" if reflection_alpha else ""
		if named_reflection():
			reflection_define+="#define NWN_CUBE_REFLECTION 1\n" if reflection_texture is Cubemap else "#define NWN_NAMED_REFLECTION 1\n"
		var alpha_code:="if(texel.a<0.035)discard;" if scissor else ""
		if blended:
			var opacity_expression:="native_alpha" if reflection_alpha else "texel.a*native_alpha"
			alpha_code="ALPHA=nwn_effective_alpha;" if standard_specular and not uses_godot_surface() else "ALPHA="+opacity_expression+";"
		if additive or garment_blend=="punchthrough" or (garment_blend=="normal" and blended) or stock_actor_mix:
			# Stock's transparent buckets test effective alpha against 0.2.
			# Source replacement is an opaque write after the same rejection.
			var effective:="clamp(native_alpha,0.0,1.0)"
			if not reflection_alpha: effective="texel.a*"+effective
			alpha_code="float garment_alpha="+effective+";if(garment_alpha<=0.2)discard;"
			if blended: alpha_code+="ALPHA=garment_alpha;"
		var godot_modes:=draw_modes+(",unshaded" if godot_garment_shading=="unshaded" else "")
		var reflected_sampler := named_reflection() and named_reflection_anisotropy
		var target_source: String = SpellTarget.code()+TARGET_MODEL_VARYING if target_preview and not godot_surface else ""
		var light_source: String = Palette.shader_code()
		if material_detail or diffuse_probe or local_probe:
			MaterialDetailState.ensure()
		if material_detail or local_probe:
			light_source += MaterialDetail.declarations(MaterialDetail.mask(_authored_detail.get("maps", {})),
				local_probe, filtering, uses_authored_material_probe())
		if diffuse_probe:
			light_source += MaterialDetail.AMBIENT_PROBE
		if weather_surface:
			light_source += WeatherSurface.SHADER_CODE
			if scissor: light_source += WeatherSurface.CUTOUT_ALPHA_CODE
		var texture_matrix_vertex := ""
		if stock_normal:
			light_source+="\n#define NWN_STOCK_NORMAL_DRAW 1\n"+StockNormalDraw.shader_code(detail_filter)
			texture_matrix_vertex=StockNormalDraw.VERTEX
		if combined_reflection:
			light_source+="\n#define NWN_STOCK_MAPPED_REFLECTION 1\n"
		if stock_reflection or combined_reflection:
			light_source+="\n#define NWN_STOCK_REFLECTION_METAL 1\n"
		if stock_uv_matrix:
			light_source+="\nuniform vec4 stock_vertex_uv_basis;\n"
			texture_matrix_vertex="UV=mat2(stock_vertex_uv_basis.xy,stock_vertex_uv_basis.zw)*UV;\n"
		var keyhole_source := ""
		var keyhole_fragment := ""
		if keyhole:
			# Keep the native view offset in the unused fourth component of the
			# existing world-position payload, within Forward+'s varying limit.
			light_source=light_source.replace("varying vec3 nwn_world_vertex;", "varying vec4 nwn_world_vertex_and_keyhole;\n#define nwn_world_vertex nwn_world_vertex_and_keyhole.xyz\n#define nwn_keyhole_offset nwn_world_vertex_and_keyhole.w\n")
			keyhole_source=Keyhole.code(true)
			keyhole_fragment=KEYHOLE_FRAGMENT_STAGE % ("float " if target_preview else "")
			# Both effects multiply the retained part of the native light sum.
			# Reuse its exact per-channel weight on the composed program.
			if target_preview: keyhole_fragment+=KEYHOLE_TARGET_RETAIN
			else: keyhole_source+="\nvarying float nwn_keyhole_color_factor;\n"
		var diffuse_weight := "(1.0-nwn_environment_specularity)" if standard_specular else "1.0"
		if material_detail:
			diffuse_weight = "(nwn_detail_terms.y>=0.0?nwn_detail_terms.y:" + diffuse_weight + ")"
		var diffuse_result := "LIGHT_COLOR*(lighting.x*diffuse_cosine/PI)*response"+("*"+diffuse_weight if standard_specular else "")
		var specular_result := "LIGHT_COLOR*(lighting.x/PI)*nwn_specular_color*(diffuse_cosine*response*nwn_environment_rgb*nwn_standard_environment_scale()+(lighting.y<0.5&&cosine>0.0?cosine*nwn_standard_specular(NORMAL,LIGHT,VIEW,max(dot(NORMAL,LIGHT),0.0)):0.0))"
		var cosine_term:="nwn_standard_cosine(dot(NORMAL,LIGHT))" if standard_specular else "max(dot(NORMAL,LIGHT),0.0)"
		if stock_normal and standard_quality==2:
			cosine_term="dot(NORMAL,LIGHT)>0.0?nwn_standard_cosine(dot(NORMAL,LIGHT)):0.0"
			var geometric_fade:="(lighting.y>0.5?1.0:clamp(10.0*dot(nwn_stock_surface_normal,LIGHT),0.0,1.0))"
			diffuse_result="("+diffuse_result+")*"+geometric_fade
			specular_result="("+specular_result+")*"+geometric_fade
		if target_preview and not godot_surface:
			diffuse_result="nwn_model_target_retain("+diffuse_result+")"
			specular_result="nwn_model_target_retain("+specular_result+")"
		if keyhole and not target_preview:
			diffuse_result="("+diffuse_result+")*nwn_keyhole_color_factor"
			specular_result="("+specular_result+")*nwn_keyhole_color_factor"
		var specular_output:=("vec3 nwn_surface_specular=" if native_surface_output else "SPECULAR_LIGHT+=")+specular_result+";" if standard_specular else ("vec3 nwn_surface_specular=vec3(0.0);" if native_surface_output else "")
		var primary_reflection:="texel.rgb=mix(texel.rgb,vec3(0.666667),1.0-texel.a);" if reflection_alpha and standard_specular and (not combined_reflection or standard_quality>0) else ""
		var culling:="cull_disabled" if programmed_two_sided else "cull_back"
		var diffuse_ambient := "native_ambient*nwn_native_ambient"
		if diffuse_probe:
			diffuse_ambient += "*nwn_material_ambient_shape(normalize(mat3(INV_VIEW_MATRIX)*NORMAL),nwn_world_vertex,CAMERA_VISIBLE_LAYERS)"
		var material_ambient := "if(nwn_material_detail>0) EMISSION=ALBEDO*(%s*nwn_detail_terms.x*%s+(native_emission_enabled?native_emission:vec3(0.0)))+nwn_detail_emission;" % [diffuse_ambient, diffuse_weight] if material_detail else ""
		var ambient_light_ao := "if(nwn_material_detail>0 && lighting.y>0.5) response*=nwn_detail_terms.x;" if material_detail else ""
		var indirect: String
		var light_body: String
		var transfer: String
		var surface_code := ""
		if native_surface_output and MaterialDetailState.hdr_pbr and standard_specular:
			surface_code = SurfaceTransfer.fog_code(native_tile_fog_enabled)
			if not material_detail: light_source += "\n#define NWN_HDR_LEGACY 1\n"
			light_source += StandardLight.HDR_DECLARATIONS
			var ao := "*nwn_detail_terms.x" if material_detail else ""
			indirect = StandardLight.hdr_fragment(material_detail) % [
				diffuse_ambient, ao, "EMISSION+=nwn_detail_emission;" if material_detail else ""]
			var retain := "incident=nwn_model_target_retain(incident);" if target_preview else ("incident*=nwn_keyhole_color_factor;" if keyhole else "")
			var horizon := "incident*=clamp(10.0*dot(nwn_stock_surface_normal,LIGHT),0.0,1.0);" if stock_normal and standard_quality==2 else ""
			light_body = StandardLight.HDR_LIGHT % [retain, ao, horizon]
			transfer = SurfaceTransfer.fog_fragment_code()+"EMISSION=nwn_surface_transfer(EMISSION);"
		else:
			indirect = """ EMISSION=ALBEDO*(%s*%s+(native_emission_enabled?native_emission:vec3(0.0)));
 %s%s""" % [
				diffuse_ambient,"(1.0-nwn_environment_specularity)" if standard_specular else "1.0",
				material_ambient,"EMISSION+=nwn_specular_color*nwn_environment_rgb*nwn_native_ambient*native_ambient*nwn_standard_environment_scale();" if standard_specular else "",]
			light_body = """ vec2 lighting=nwn_local_light(ATTENUATION,SPECULAR_AMOUNT,LIGHT_IS_DIRECTIONAL);
 float cosine=lighting.y>0.5?1.0:%s;
 float diffuse_cosine=cosine%s;
 vec3 response=lighting.y>0.5?native_ambient:native_diffuse;
 %s%s%s;
 %s
 %s""" % [
				"("+cosine_term+")" if stock_normal and standard_quality==2 else cosine_term,
				"+(lighting.y>0.5?0.0:nwn_standard_translucence(dot(NORMAL,LIGHT)))" if standard_specular else "",
				ambient_light_ao,"vec3 nwn_surface_diffuse=" if native_surface_output else "DIFFUSE_LIGHT+=",diffuse_result,specular_output,
				SurfaceTransfer.light_code() if native_surface_output else "",]
			if native_surface_output:
				surface_code = SurfaceTransfer.code(native_tile_fog_enabled)
				transfer = SurfaceTransfer.fragment_code()
		var shader_code: String=godot_surface_code(filtering,godot_modes,reflection_define,alpha_code,reflected_sampler,target_preview,programmed_two_sided,weather_surface) if godot_surface else ("shader_type spatial;\nrender_mode diffuse_lambert,"+("" if standard_specular or native_surface_output else "specular_disabled,")+"ambient_light_disabled,"+culling+draw_modes+(",fog_disabled" if native_surface_output else "")+";\n"+reflection_define+light_source+(StandardLight.code(standard_quality,reflected_sampler,stock_normal,stock_normal and native_surface_output) if standard_specular else "")+surface_code+target_source+keyhole_source+"""
uniform sampler2D native_texture : repeat_enable,%s;
uniform bool native_has_texture=false;
uniform vec3 native_ambient=vec3(1.0);
uniform vec3 native_diffuse=vec3(1.0);
uniform vec3 native_emission=vec3(0.0);
uniform bool native_emission_enabled=false;
uniform float native_alpha=1.0;
void vertex(){nwn_world_vertex=(MODEL_MATRIX*vec4(VERTEX,1.0)).xyz; %s}
void fragment(){
 vec4 texel=native_has_texture?texture(native_texture,UV):vec4(1.0);
 %s
 ALBEDO=sign(texel.rgb)*pow(abs(texel.rgb),vec3(2.2));
 %s
 %s
%s
 %s
 %s
}
void light(){
%s
}
""" % [
	filtering,texture_matrix_vertex+(StandardLight.vertex_code(stock_reflection) if standard_specular else "")+(SurfaceTransfer.vertex_code() if native_surface_output else "")+(KEYHOLE_VERTEX_STAGE if keyhole else ""),
	primary_reflection, WeatherSurface.fragment("ALBEDO", false, scissor) if weather_surface else "",
	(StockNormalDraw.FRAGMENT if stock_normal else "")+(StandardLight.fragment_code(weather_surface,material_detail,local_probe) if standard_specular else "")+
		("nwn_specular_color*=1.0+0.18*nwn_weather_amount.x*(1.0-nwn_weather_amount.y);" if weather_surface and standard_specular else "")
		+(SCREEN_REFLECTION_RECEIVER if screen_receiver else ""),indirect,
	alpha_code+(TARGET_MODEL_FRAGMENT if target_preview else "")+keyhole_fragment,transfer,
	light_body,
]
		)
		var code_began:=Timing.begin()
		program.code=shader_code
		Timing.finish("publication_material_shader_code_submit_ms",code_began)
		var contract_began:=Timing.begin()
		var depth_only_material := (native_surface_output and not godot_surface and alpha_code.is_empty()
			and (not target_preview or SpellTarget.preserves_opaque_depth()))
		var keyhole_depth := keyhole and depth_only_material and Keyhole.depth_program_verified()
		if not keyhole or keyhole_depth:
			InstanceContract.register_program(program,shader_code,native_surface_output and native_tile_fog_enabled,
				depth_only_material and not keyhole,keyhole_depth)
		Timing.finish("publication_material_shader_instance_contract_ms",contract_began)
		shaders[key]=program
		Timing.finish("publication_material_shader_build_ms",program_began)
	var bind_began:=Timing.begin()
	_assign_cached_shader(key, shader_cached)
	var parameter_began:=Timing.begin()
	if named_reflection(): set_shader_parameter("native_reflection_map",reflection_texture)
	if stock_normal:set_shader_parameter("nwn_stock_normal_slot1",_stock_normal.detail)
	if stock_uv_matrix: set_shader_parameter("stock_vertex_uv_basis",_stock_vertex_light.part.uv_basis)
	if material_detail: MaterialDetail.bind(self, _authored_detail)
	if uses_godot_surface():
		set_shader_parameter("native_godot_color",albedo_color)
		set_shader_parameter("native_godot_emission",emission.linear_to_srgb())
	Timing.finish("publication_material_shader_parameters_ms",parameter_began)
	Timing.finish("publication_material_shader_bind_ms",bind_began)
func _assign_cached_shader(key: String, cache_hit: bool) -> void:
	var next_shader: Shader = shaders[key]
	# The same Shader resource already owns the material. Leave the caller's
	# parameter refresh in place, but avoid another renderer assignment.
	if shader == next_shader:
		# ShaderMaterial still sends both notifications on a same-resource set.
		var notify_began := Timing.begin()
		notify_property_list_changed()
		emit_changed()
		Timing.finish("publication_material_shader_same_notify_ms", notify_began)
		if notify_began > 0: Timing.count("count_material_shader_assignments_skipped", 1)
		return
	var began := Timing.begin()
	shader = next_shader
	if weather_surface and (scissor or not _stock_vertex_light.is_empty()) and albedo_texture != null:
		set_shader_parameter(WeatherSurface.CUTOUT_ALPHA_PARAMETER,albedo_texture)
	if began > 0: Timing.finish_material_shader_assignment(key, cache_hit, began)

# Build the optional rim only for the ordinary program actually in use.
# The stage leaves alpha, texture discard, lighting and geometry intact.
static func selection_outline_shader(base_key: String, selection_key: String) -> Shader:
	var base: Shader = shaders[base_key]
	if shaders.has(selection_key): return shaders[selection_key]
	const FRAGMENT := "\nvoid fragment(){"
	var entry := base.code.find(FRAGMENT)
	var begin := entry + FRAGMENT.length()
	var end := base.code.find("\n}", begin)
	if entry < 0 or end < 0:
		shaders[selection_key] = base
		return base
	var code := base.code.insert(end, "\n EMISSION=mix(EMISSION,nwn_selection_rim_color*1.3,nwn_selection_rim);")
	code = code.insert(begin, """
 float nwn_selection_facing=abs(dot(NORMAL,VIEW))*inversesqrt(max(dot(NORMAL,NORMAL)*dot(VIEW,VIEW),0.000001));
 float nwn_selection_rim=1.0-smoothstep(0.32,0.58,nwn_selection_facing);
""")
	code = code.insert(entry, "\nuniform vec3 nwn_selection_rim_color=vec3(0.0);\n")
	var program := Shader.new()
	program.code = code
	var contract := InstanceContract.describe(base)
	if contract.available:
		InstanceContract.register_program(program, code, contract.parameters.has(InstanceContract.TILE_FOG),
			contract.opaque_depth, contract.keyhole_depth)
	shaders[selection_key] = program
	return program

func publish_native_opacity(value: float) -> void:
	# Only a certified local shader alpha change calls this setter. Keep
	# the exported Color current for consumers and material duplication.
	_albedo_color.a = value
	set_shader_parameter(&"native_alpha", value)

func publish_native_pose(color_value: Color,emission_value: Color,blended: bool) -> void:
	albedo_color=color_value; emission=emission_value; emission_enabled=emission_value.r!=0 or emission_value.g!=0 or emission_value.b!=0
	if garment_blend=="normal": blended=garment_authored_transparency or color_value.a<1.0
	transparency=BaseMaterial3D.TRANSPARENCY_ALPHA if blended else BaseMaterial3D.TRANSPARENCY_DISABLED
