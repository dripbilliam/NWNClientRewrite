extends RefCounted

const GrassMaterial := preload("res://systems/native_render/native_grass_material.gd")
const Early := preload("res://systems/native_render/native_stock_legacy_vertex_light.gd")
const Fog := preload("res://systems/native_render/native_static_mesh_relight_fog.gd")
const Cache := preload("res://systems/native_data/prepared_cache.gd")
const Target := preload("res://systems/native_render/native_target_preview_shader.gd")
const SOURCE_HASHES := {
	"vsgrass": "8f83f8739975547cd315add78fb092dabc34a9e43cb6dbc7d355236839adabdf",
	"fsgrass": "e2efa8cec5e8a6bcdb64fdcdad32bb6c0dbd8017b3408613f924cd4f89cfde70",
}
const SOURCE := """
shader_type spatial;
render_mode unshaded, blend_mix, cull_disabled, depth_draw_always, fog_disabled;

#include "res://systems/native_render/native_grass_deformation.gdshaderinc"
#include "res://systems/native_render/cx_fog_surface.gdshaderinc"

uniform sampler2D grass_atlas : repeat_enable, filter_linear_mipmap;
uniform vec3 grass_ambient;
uniform vec3 grass_diffuse;
uniform sampler2D stock_legacy_early_light : repeat_disable, filter_nearest;
global uniform vec3 nwn_native_fog_color;
global uniform vec3 nwn_native_fog_params;
instance uniform float distance_alpha = 1.0;

varying vec3 grass_vertex_light;
varying float grass_distance_fog;

void vertex() {
	VERTEX = grass_deform(VERTEX, CUSTOM0, UV2);
	vec3 view_position = (MODELVIEW_MATRIX * vec4(VERTEX, 1.0)).xyz;
	vec4 area = texelFetch(stock_legacy_early_light, ivec2(0, 0), 0);
	vec3 ambient = area.rgb;
	vec3 diffuse = texelFetch(stock_legacy_early_light, ivec2(1, 0), 0).rgb;
	vec3 floor_color = texelFetch(stock_legacy_early_light, ivec2(1, 1), 0).rgb;
	for (int i = 0; i < int(area.a); i++) {
		vec4 light_position = texelFetch(stock_legacy_early_light, ivec2(0, i + 2), 0);
		vec4 light = texelFetch(stock_legacy_early_light, ivec2(1, i + 2), 0);
		vec3 offset = light_position.xyz - view_position;
		float attenuation = 1.0 / (1.0 + light_position.w * dot(offset, offset));
		if (light.w > 0.0) {
			ambient += light.rgb * attenuation;
		} else {
			diffuse += light.rgb * attenuation;
		}
	}
	vec3 result = ambient * grass_ambient + ((1.0 / PI) * diffuse) * grass_diffuse;
	grass_vertex_light = clamp(max(result, min(floor_color * grass_diffuse, vec3(1.0))), vec3(0.0), vec3(1.0));
	grass_distance_fog = nwn_native_fog_params.x == 0.0 ? 0.0 :
		(-view_position.z - nwn_native_fog_params.y) * nwn_native_fog_params.z;
}

void fragment() {
	vec4 texel = texture(grass_atlas, UV);
	float opacity = texel.a * clamp(distance_alpha, 0.0, 1.0);
	if (opacity <= 0.2) {
		discard;
	}
	vec3 result = texel.rgb * grass_vertex_light;
	ALBEDO = mix(result, nwn_native_fog_color, clamp(grass_distance_fog, 0.0, 1.0));
	if (nwn_vfog.x > 0.0) ALBEDO = CxFogDisplay(result, CxVFogAt(SCREEN_UV, -VERTEX.z));
	ALPHA = opacity;
}
"""

static var _programs: Dictionary[String, Shader] = {}

static func source_matches(catalog) -> bool:
	if not Early.source_matches(catalog):
		return false
	for name: String in SOURCE_HASHES:
		if Cache.digest(catalog.get_resource(name, 2069)) != SOURCE_HASHES[name]:
			return false
	return true

# Every participating original Grass source must lack a generated color pool.
# Stock RenderDrawBucket(1) clears dissolve before DoBinBucket always runs.
static func program(world: Node3D, lights: Early, fog: Fog, uncolored: bool) -> Shader:
	if not uncolored or lights == null or lights.phase != Early.PHASE \
		or fog == null or not lights.render_ready(world) or not fog.ready(world) or not source_matches(world.catalog):
		return null
	var identity := Target.source_identity() if Target.loaded() else ""
	if not _programs.has(identity):
		var shader := Shader.new()
		shader.code = SOURCE
		if not identity.is_empty():
			Target.ensure()
			shader.code = SOURCE.replace("void fragment()", Target.code() + "\nvoid fragment()").replace(
				"ALBEDO = mix(result", "result = mix(result, vec3(1.0), nwn_target_overlay((INV_VIEW_MATRIX * vec4(VERTEX, 1.0)).xyz));\n\tALBEDO = mix(result")
		_programs[identity] = shader
	return _programs[identity]

static func receiver(original: ShaderMaterial, shader: Shader, lights: Early) -> ShaderMaterial:
	if original == null or original.shader != GrassMaterial.Program or original.get_shader_parameter("baked_vertex_light") \
		or shader == null or lights == null or not lights.ready or lights.phase != Early.PHASE:
		return null
	var atlas := original.get_shader_parameter("grass_atlas") as Texture2D
	if atlas == null:
		return null
	var material := ShaderMaterial.new()
	material.shader = shader
	material.set_shader_parameter("grass_atlas", atlas)
	material.set_shader_parameter("grass_ambient", original.get_shader_parameter("grass_ambient"))
	material.set_shader_parameter("grass_diffuse", original.get_shader_parameter("grass_diffuse"))
	material.set_shader_parameter("stock_legacy_early_light", lights.texture)
	return material
