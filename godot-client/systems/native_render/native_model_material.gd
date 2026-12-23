extends ShaderMaterial

# Render caches observe a revision without consuming another stream's update.
# The notification only marks work. Read values after the setter has finished.
signal surface_revised(material: ShaderMaterial)

const Policy=preload("res://systems/native_render/native_light_policy.gd")
const Palette=preload("res://systems/native_render/native_light_palette.gd")
const StandardLight=preload("res://systems/native_render/native_standard_light.gd")
const SurfaceTransfer=preload("res://systems/native_render/native_surface_transfer.gd")
const InstanceContract=preload("res://systems/native_render/native_material_contract.gd")
const Timing=preload("res://systems/native_render/frame_profile.gd")
const Keyhole=preload("res://systems/native_render/native_keyhole_shader.gd")
static var shaders: Dictionary={}
var _configuring_shader:=false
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
		standard_quality=clampi(value,1,2)
		refresh_shader()
# Keep this independent of albedo_revision, which certifies the native
# alpha batch. Its direct Color.a writes must invalidate every reader,
# including two streams sharing a material, without revoking that batch.
var surface_revision := 0:
	set(value):
		surface_revision = value
		surface_revised.emit(self)
var albedo_revision := 0
var _albedo_color := Color.WHITE:
	set(value):
		if value != _albedo_color:
			surface_revision += 1
		_albedo_color = value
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
	set(value):
		emission_enabled=value
		surface_revision += 1
		set_shader_parameter("native_emission_enabled",value)
@export var transparency:=BaseMaterial3D.TRANSPARENCY_DISABLED:
	set(value):
		if transparency==value: return
		transparency=value; refresh_shader()
@export var albedo_texture: Texture2D:
	set(value):
		albedo_texture=value
		surface_revision += 1
		set_shader_parameter("native_texture",value)
		set_shader_parameter("native_has_texture",value!=null)
@export var ambient_color:=Vector3.ONE:
	set(value):
		ambient_color=value
		surface_revision += 1
		set_shader_parameter("native_ambient",value)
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
		if has_map_changed: refresh_shader()
		elif named_reflection(): set_shader_parameter("native_reflection_map",value)
func named_reflection() -> bool:
	return reflection_alpha and (standard_specular or uses_godot_surface()) and reflection_texture!=null
func uses_godot_surface() -> bool:
	return godot_reflection or not godot_garment_shading.is_empty()
func configure(source: StandardMaterial3D,ambient_value: Array,raw_emission: Array,standard: bool=false,quality: int=2,surface_policy: Variant=null,reflection_mask: bool=false,keyhole: bool=false) -> void:
	configure_values(source.albedo_color,source.albedo_texture,source.texture_filter,source.transparency,ambient_value,raw_emission,standard,quality,surface_policy,reflection_mask,false,null,{},false,keyhole)
func configure_values(diffuse_value: Color,texture_value: Texture2D,filter_value: int,transparency_value: int,ambient_value: Array,raw_emission: Array,standard: bool=false,quality: int=2,surface_policy: Variant=null,reflection_mask: bool=false,use_godot_reflection: bool=false,reflection_map: Texture=null,garment: Dictionary={},reflection_anisotropy: bool=false,keyhole: bool=false) -> void:
	# Configure one final shader variant. Intermediate setter combinations are
	# never rendered, but compiling/binding them can drain unrelated render work.
	_configuring_shader=true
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

static func filtering_name(value: int) -> String:
	return {BaseMaterial3D.TEXTURE_FILTER_NEAREST:"filter_nearest",BaseMaterial3D.TEXTURE_FILTER_LINEAR:"filter_linear",BaseMaterial3D.TEXTURE_FILTER_NEAREST_WITH_MIPMAPS:"filter_nearest_mipmap",BaseMaterial3D.TEXTURE_FILTER_LINEAR_WITH_MIPMAPS:"filter_linear_mipmap",BaseMaterial3D.TEXTURE_FILTER_NEAREST_WITH_MIPMAPS_ANISOTROPIC:"filter_nearest_mipmap_anisotropic",BaseMaterial3D.TEXTURE_FILTER_LINEAR_WITH_MIPMAPS_ANISOTROPIC:"filter_linear_mipmap_anisotropic"}.get(value,"filter_linear_mipmap")
static func variant_key(blended: bool,cutout: bool,filter_value: int,standard: bool,quality: int,surface: bool,tile_fog: bool) -> String:
	# Pure final-policy identity shared with the bounded startup warmup. Preserve
	# the existing key bytes and every filtering/quality/surface combination.
	return str(blended)+str(cutout)+filtering_name(filter_value)+str(standard)+str(quality)+str(surface)+str(tile_fog)
func shader_variant_key() -> String:
	var key:=variant_key(transparency==BaseMaterial3D.TRANSPARENCY_ALPHA,scissor,filter_mode,standard_specular,standard_quality,native_surface_output,native_tile_fog_enabled)
	if reflection_alpha: key+=":reflection-alpha"
	if godot_reflection: key+=":godot-lighting"
	if named_reflection():
		key+=":cube-reflection" if reflection_texture is Cubemap else ":named-reflection"
		if named_reflection_anisotropy: key+=":anisotropic"
	if not garment_blend.is_empty(): key+=":garment:"+garment_blend+":"+godot_garment_shading
	if programmed_two_sided: key+=":programmed-two-sided"
	return key

static func godot_surface_code(filtering: String,draw_modes: String,defines: String,alpha_code: String,reflection_anisotropy: bool=false,two_sided: bool=false) -> String:
	return "shader_type spatial;\nrender_mode "+("cull_disabled" if two_sided else "cull_back")+draw_modes+";\n"+defines+"""
global uniform sampler2D nwn_native_environment;
"""+StandardLight.reflection_code(reflection_anisotropy)+"""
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
 ROUGHNESS=1.0;
 if(native_emission_enabled){EMISSION=native_godot_emission.rgb;}
 %s
}
""" % [filtering,alpha_code]
const KEYHOLE_VERTEX_STAGE := """
 nwn_keyhole_offset=nwn_keyhole_begin((MODELVIEW_MATRIX*vec4(VERTEX,1.0)).xyz,MODEL_MATRIX,INV_VIEW_MATRIX,MAIN_CAM_INV_VIEW_MATRIX);
"""
const KEYHOLE_FRAGMENT_STAGE := """
 nwn_keyhole_color_factor=nwn_keyhole_factor(VERTEX,nwn_world_vertex,FRAGCOORD.xy,VIEWPORT_SIZE);
 EMISSION*=nwn_keyhole_color_factor;
"""
func writes_actor_translucent_depth() -> bool:
	return false

func refresh_shader() -> void:
	surface_revision += 1
	if _configuring_shader:return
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
	var keyhole:=stock_keyhole_terrain and Keyhole.loaded() and not godot_surface
	var key:=shader_variant_key()
	if stock_actor_mix: key+="|stock-actor-alpha-depth"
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
		var light_source: String = Palette.shader_code()
		var keyhole_source := ""
		var keyhole_fragment := ""
		if keyhole:
			# Keep the native view offset in the unused fourth component of the
			# existing world-position payload, within Forward+'s varying limit.
			light_source=light_source.replace("varying vec3 nwn_world_vertex;", "varying vec4 nwn_world_vertex_and_keyhole;\n#define nwn_world_vertex nwn_world_vertex_and_keyhole.xyz\n#define nwn_keyhole_offset nwn_world_vertex_and_keyhole.w\n")
			keyhole_source=Keyhole.code(true)
			keyhole_fragment=KEYHOLE_FRAGMENT_STAGE
			keyhole_source+="\nvarying float nwn_keyhole_color_factor;\n"
		var diffuse_weight := "(1.0-nwn_environment_specularity)" if standard_specular else "1.0"
		var diffuse_result := "LIGHT_COLOR*(lighting.x*diffuse_cosine/PI)*response"+("*"+diffuse_weight if standard_specular else "")
		var specular_result := "LIGHT_COLOR*(lighting.x/PI)*nwn_specular_color*(diffuse_cosine*response*nwn_environment_rgb*nwn_standard_environment_scale()+(lighting.y<0.5&&cosine>0.0?cosine*nwn_standard_specular(NORMAL,LIGHT,VIEW,max(dot(NORMAL,LIGHT),0.0)):0.0))"
		var cosine_term:="nwn_standard_cosine(dot(NORMAL,LIGHT))" if standard_specular else "max(dot(NORMAL,LIGHT),0.0)"
		if keyhole:
			diffuse_result="("+diffuse_result+")*nwn_keyhole_color_factor"
			specular_result="("+specular_result+")*nwn_keyhole_color_factor"
		var specular_output:=("vec3 nwn_surface_specular=" if native_surface_output else "SPECULAR_LIGHT+=")+specular_result+";" if standard_specular else ("vec3 nwn_surface_specular=vec3(0.0);" if native_surface_output else "")
		var primary_reflection:="texel.rgb=mix(texel.rgb,vec3(0.666667),1.0-texel.a);" if reflection_alpha and standard_specular else ""
		var culling:="cull_disabled" if programmed_two_sided else "cull_back"
		var shader_code: String=godot_surface_code(filtering,godot_modes,reflection_define,alpha_code,reflected_sampler,programmed_two_sided) if godot_surface else ("shader_type spatial;\nrender_mode diffuse_lambert,"+("" if standard_specular or native_surface_output else "specular_disabled,")+"ambient_light_disabled,"+culling+draw_modes+(",fog_disabled" if native_surface_output else "")+";\n"+reflection_define+light_source+(StandardLight.code(standard_quality,reflected_sampler) if standard_specular else "")+(SurfaceTransfer.code(native_tile_fog_enabled) if native_surface_output else "")+keyhole_source+"""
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
 EMISSION=ALBEDO*(native_ambient*nwn_native_ambient*%s+(native_emission_enabled?native_emission:vec3(0.0)));
 %s
 %s
 %s
}
void light(){
 vec2 lighting=nwn_local_light(ATTENUATION,SPECULAR_AMOUNT,LIGHT_IS_DIRECTIONAL);
 float cosine=lighting.y>0.5?1.0:%s;
 float diffuse_cosine=cosine%s;
 vec3 response=lighting.y>0.5?native_ambient:native_diffuse;
 %s%s;
 %s
 %s
}
""" % [
	filtering,(StandardLight.vertex_code() if standard_specular else "")+(SurfaceTransfer.vertex_code() if native_surface_output else "")+(KEYHOLE_VERTEX_STAGE if keyhole else ""),
	primary_reflection,
	StandardLight.fragment_code() if standard_specular else "",
	diffuse_weight,
	"EMISSION+=nwn_specular_color*nwn_environment_rgb*nwn_native_ambient*native_ambient*nwn_standard_environment_scale();" if standard_specular else "",
	alpha_code+keyhole_fragment,SurfaceTransfer.fragment_code() if native_surface_output else "",
	cosine_term,
	"+(lighting.y>0.5?0.0:nwn_standard_translucence(dot(NORMAL,LIGHT)))" if standard_specular else "",
	"vec3 nwn_surface_diffuse=" if native_surface_output else "DIFFUSE_LIGHT+=",diffuse_result,specular_output,
	SurfaceTransfer.light_code() if native_surface_output else "",
]
		)
		var code_began:=Timing.begin()
		program.code=shader_code
		Timing.finish("publication_material_shader_code_submit_ms",code_began)
		var contract_began:=Timing.begin()
		var depth_only_material := native_surface_output and not godot_surface and alpha_code.is_empty()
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
