extends RefCounted
# Authored material channels on the ordinary native fragment-lit path.
# Data maps are sampled raw. Emissive and environment maps follow the native
# 2.2 color transfer, while a renderer-captured cube is already linear.

const MAPS := [&"spec", &"roughness", &"emissive", &"orm"]

# The cube stores reciprocal distance in alpha. Two projection steps account
# for the surface's offset from the capture position.
const LOCAL_PROBE_SAMPLING := """
vec3 nwn_material_probe_sample(vec3 relative, vec3 direction, float lod) {
	vec3 lookup = direction;
	float along = -dot(relative, direction);
	float radius_squared = dot(relative, relative);
	for (int step_index = 0; step_index < 2; ++step_index) {
		float reciprocal_depth = textureLod(nwn_material_local_probe, lookup, lod).a;
		if (reciprocal_depth <= 0.0001) break;
		float distance_to_scene = 1.0 / reciprocal_depth;
		float exit_distance = along + sqrt(max(along * along - radius_squared + distance_to_scene * distance_to_scene, 0.0));
		vec3 corrected = relative + direction * exit_distance;
		if (dot(corrected, corrected) <= 0.00000001) break;
		lookup = corrected;
	}
	return textureLod(nwn_material_local_probe, lookup, lod).rgb;
}
"""

# Match the authored area ambient level while deriving its angle and tint
# from the probe. A weak or distant capture leaves the stock ambient intact.
const AMBIENT_PROBE := """
global uniform sampler2D nwn_material_diffuse_probe : filter_nearest;
global uniform vec3 nwn_material_diffuse_probe_origin;
global uniform bool nwn_material_diffuse_probe_ready;
vec3 nwn_probe_coefficient(int index) {
	return texelFetch(nwn_material_diffuse_probe, ivec2(index, 0), 0).rgb;
}
vec3 nwn_material_ambient_shape(vec3 normal, vec3 world_position, uint camera_layers) {
	if(!nwn_material_diffuse_probe_ready || camera_layers == 262145u) return vec3(1.0);
	float influence = 1.0 - smoothstep(12.0, 26.0, distance(world_position, nwn_material_diffuse_probe_origin));
	if(influence <= 0.0) return vec3(1.0);
	vec3 even = nwn_probe_coefficient(0)
		+ nwn_probe_coefficient(4) * (normal.x * normal.y)
		+ nwn_probe_coefficient(5) * (normal.y * normal.z)
		+ nwn_probe_coefficient(6) * (3.0 * normal.z * normal.z - 1.0)
		+ nwn_probe_coefficient(7) * (normal.x * normal.z)
		+ nwn_probe_coefficient(8) * (normal.x * normal.x - normal.y * normal.y);
	vec3 odd = nwn_probe_coefficient(1) * normal.y
		+ nwn_probe_coefficient(2) * normal.z + nwn_probe_coefficient(3) * normal.x;
	vec3 front = max(even + odd, vec3(0.0));
	vec3 back = max(even - odd, vec3(0.0));
	const vec3 luma = vec3(0.2126, 0.7152, 0.0722);
	float front_luma = dot(front, luma);
	float total_luma = front_luma + dot(back, luma);
	if(total_luma < 0.0001) return vec3(1.0);
	vec3 tint = min(front / max(front_luma, 0.0001), vec3(2.0));
	vec3 shaped = tint * (2.0 * front_luma / total_luma);
	return mix(vec3(1.0), max(shaped, vec3(0.15)), influence);
}
"""

static func mask(maps: Dictionary) -> int:
	var value := 0
	for index in MAPS.size():
		if maps.has(MAPS[index]):
			value |= 1 << index
	return value

static func declarations(maps: int, probe: bool, sampler: String, authored_probe := false) -> String:
	var code := """
global uniform int nwn_material_detail;
global uniform bool nwn_native_environment_ready;
uniform vec4 nwn_detail_stock=vec4(-1.0);
uniform vec4 nwn_detail_physical=vec4(-1.0,-1.0,0.0,1.0);
uniform vec4 nwn_detail_spec_color=vec4(0.0);
varying vec2 nwn_detail_terms;
"""
	for index in MAPS.size():
		if maps & (1 << index):
			code += "#define NWN_DETAIL_%s\nuniform sampler2D nwn_detail_map_%s : repeat_enable,%s;\n" % [
				str(MAPS[index]).to_upper(), MAPS[index], sampler]
	if probe:
		code += """
#define NWN_DETAIL_PROBE
global uniform samplerCube nwn_material_local_probe : filter_linear_mipmap;
global uniform vec3 nwn_material_local_probe_origin;
global uniform bool nwn_material_local_probe_ready;
""" + LOCAL_PROBE_SAMPLING
		if authored_probe: code += "\n#define NWN_AUTHORED_PROBE\n"
	return code

const SURFACE := """
 nwn_detail_terms=vec2(1.0,-1.0);
 float nwn_detail_metal=-1.0;
 vec3 nwn_detail_f0=vec3(0.04);
 vec3 nwn_detail_emission=vec3(0.0);
 bool nwn_detail_is_physical=false;
 if(nwn_material_detail>0){
  float spec=nwn_detail_stock.x;
  float rough=nwn_detail_stock.y;
  float metal=nwn_detail_stock.z;
  vec3 orm=vec3(1.0);
  bool packed_orm=false;
#ifdef NWN_DETAIL_ORM
  orm=texture(nwn_detail_map_orm,UV).rgb;
  nwn_detail_terms.x=orm.r;
  packed_orm=nwn_detail_physical.z>0.5;
#endif
#ifdef NWN_DETAIL_SPEC
  if(spec<=0.0)spec=texture(nwn_detail_map_spec,UV).r;
#endif
  if(spec>0.0)nwn_specularity=clamp(spec,0.0,1.0);
#ifdef NWN_DETAIL_ROUGHNESS
  if(rough<=0.0)rough=texture(nwn_detail_map_roughness,UV).r;
#elif defined(NWN_DETAIL_SPEC)
  if(rough<=0.0){
   float unshiny=1.0-nwn_specularity;
   rough=min(nwn_roughness,mix(0.125,0.55,unshiny*unshiny));
  }
#endif
  if(rough>=0.0)nwn_roughness=max(clamp(rough,0.0,1.0),0.02);
  if(metal>0.0)nwn_detail_metal=clamp(metal,0.0,1.0);
  else if(spec>0.0){
#ifdef NWN_DETAIL_SPEC
   float spec_sq=nwn_specularity*nwn_specularity;
   nwn_detail_metal=clamp(spec_sq/(0.04+0.96*spec_sq),0.0,1.0);
#else
   nwn_detail_metal=clamp(10.0*(nwn_specularity-0.04),0.0,1.0);
#endif
  }
  nwn_detail_is_physical=nwn_detail_physical.x>=0.0||nwn_detail_physical.y>=0.0||packed_orm;
  if(nwn_detail_is_physical){
   nwn_detail_metal=clamp((nwn_detail_physical.x>=0.0?nwn_detail_physical.x:(packed_orm?1.0:0.0))*(packed_orm?orm.b:1.0),0.0,1.0);
   if(nwn_detail_physical.y>=0.0||packed_orm){
    float perceptual=clamp((nwn_detail_physical.y>=0.0?nwn_detail_physical.y:1.0)*(packed_orm?orm.g:1.0),0.0,1.0);
    nwn_roughness=max(perceptual*perceptual,0.02);
   }
   nwn_detail_f0=mix(vec3(0.04),ALBEDO*native_diffuse,nwn_detail_metal);
   nwn_specularity=max(max(nwn_detail_f0.r,nwn_detail_f0.g),max(nwn_detail_f0.b,0.0001));
   nwn_detail_terms.y=(1.0-nwn_detail_metal)*(1.0-max(nwn_specularity*(1.0-nwn_detail_metal),0.04));
  }
#ifdef NWN_DETAIL_EMISSIVE
  vec3 emissive=texture(nwn_detail_map_emissive,UV).rgb;
  nwn_detail_emission=pow(max(emissive,vec3(0.0)),vec3(2.2))*nwn_detail_physical.w;
#endif
 }
"""

const SPECULAR := """
 if(nwn_material_detail>0){
  if(nwn_detail_is_physical){
   nwn_specular_color=nwn_detail_f0/nwn_specularity;
  }else if(nwn_detail_spec_color.w>0.0){
   nwn_specular_color=pow(max(nwn_detail_spec_color.rgb,vec3(0.0)),vec3(2.2));
  }else if(nwn_detail_metal>=0.0){
   float dielectric=min(1.0,max(nwn_albedo.r,max(nwn_albedo.g,nwn_albedo.b))/pow(0.5,2.2));
   nwn_specular_color=mix(vec3(dielectric),nwn_albedo,nwn_detail_metal);
  }
 }
"""

const ENVIRONMENT := """
 if(nwn_material_detail>0){
  vec3 direction=mat3(INV_VIEW_MATRIX)*reflect(-VIEW,NORMAL);
  float roughness=sqrt(clamp(nwn_roughness,0.0,1.0));
#ifdef NWN_CUBE_REFLECTION
  float levels=log2(float(max(1,textureSize(native_reflection_map,0).x)));
  vec3 env=textureLod(native_reflection_map,nwn_cube_direction(direction),roughness*levels).rgb;
#elif defined(NWN_NAMED_REFLECTION)
  float levels=log2(float(max(1,textureSize(native_reflection_map,0).x)));
  vec3 env=textureLod(native_reflection_map,nwn_sample_uv,roughness*levels).rgb;
#else
  vec3 env=vec3(0.0);
  if(nwn_native_environment_ready){
   if(nwn_native_environment_is_cube){
    float levels=log2(float(max(1,textureSize(nwn_native_environment_cube,0).x)));
    env=textureLod(nwn_native_environment_cube,nwn_cube_direction(direction),roughness*levels).rgb;
   }else{
    float levels=log2(float(max(1,textureSize(nwn_native_environment,0).x)));
    env=textureLod(nwn_native_environment,nwn_sample_uv,roughness*levels).rgb;
   }
  }
#endif
  nwn_environment_rgb=pow(max(env,vec3(0.0)),vec3(2.2));
 }else{
"""

const LOCAL_ENVIRONMENT := """
 float nwn_local_probe_share=0.0;
 if(nwn_material_detail>=2 && nwn_material_local_probe_ready && CAMERA_VISIBLE_LAYERS!=262145u){
  float influence=1.0-smoothstep(12.0,26.0,distance(nwn_world_vertex,nwn_material_local_probe_origin));
  float local_share=1.0;
#ifndef NWN_AUTHORED_PROBE
  // Stock materials follow the legacy environment/roughness balance.
  float legacy_weight=smoothstep(0.1,0.35,nwn_roughness);
#if defined(NWN_CUBE_REFLECTION) || defined(NWN_NAMED_REFLECTION)
  legacy_weight=max(legacy_weight,min((1.0-texel.a)*8.0,1.0));
#endif
  local_share=1.0-legacy_weight;
#endif
  if(influence*local_share>0.0){
   vec3 direction=mat3(INV_VIEW_MATRIX)*reflect(-VIEW,NORMAL);
   float levels=log2(float(max(1,textureSize(nwn_material_local_probe,0).x)));
   float roughness=sqrt(clamp(nwn_roughness,0.0,1.0));
   vec3 local_radiance=nwn_material_probe_sample(nwn_world_vertex-nwn_material_local_probe_origin,direction,roughness*levels);
   nwn_environment_rgb=mix(nwn_environment_rgb,local_radiance,influence*local_share);
   nwn_local_probe_share=local_share;
  }
 }
"""

static func bind(material: ShaderMaterial, binding: Dictionary) -> void:
	var factors: Dictionary = binding.get("factors", {})
	var color: Vector3 = factors.get("specular_color", Vector3.ZERO)
	material.set_shader_parameter(&"nwn_detail_stock", Vector4(
		factors.get("specularity", -1.0), factors.get("roughness", -1.0),
		factors.get("metallicness", -1.0), 0.0))
	material.set_shader_parameter(&"nwn_detail_physical", Vector4(
		factors.get("cx_metallic", -1.0), factors.get("cx_roughness", -1.0),
		float(factors.get("cx_orm", false)), clampf(factors.get("cx_emissive_strength", 1.0), 0.0, 100.0)))
	material.set_shader_parameter(&"nwn_detail_spec_color", Vector4(color.x, color.y, color.z,
		1.0 if color != Vector3.ZERO else 0.0))
	var maps: Dictionary = binding.get("maps", {})
	for role in maps:
		material.set_shader_parameter(&"nwn_detail_map_" + str(role), maps[role])

