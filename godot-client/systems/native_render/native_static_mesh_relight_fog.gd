extends RefCounted

const Surface := preload("res://systems/native_render/native_surface_state.gd")
const SOURCE_TYPE := 2069
const SOURCE_HASHES := {
	"inc_fog": "ba2c4fab9fc0722b06ee90b8e925683e3b4fbf7d863649a45b7af16b1e9d1963",
	"inc_standard": "ba71b3946a52552078db408e4949075f548f4cfc40ea29a89aba138d85545148",
}
const FOG_INPUTS := """
global uniform vec3 nwn_native_fog_color;
global uniform vec3 nwn_native_fog_params;
varying float stock_baked_fog;
"""
const FOG_VERTEX := """
 float view_z=(MODELVIEW_MATRIX*vec4(VERTEX,1.0)).z;
 stock_baked_fog=nwn_native_fog_params.x==0.0 ? 0.0 : (-view_z-nwn_native_fog_params.y)*nwn_native_fog_params.z;
"""

var _world: WeakRef
var _generation := -1

static func source_matches(catalog) -> bool:
	if catalog == null:
		return false
	for name: String in SOURCE_HASHES:
		var bytes: PackedByteArray = catalog.get_resource(name, SOURCE_TYPE)
		if bytes.is_empty():
			return false
		var hash := HashingContext.new()
		hash.start(HashingContext.HASH_SHA256)
		hash.update(bytes)
		if hash.finish().hex_encode() != SOURCE_HASHES[name]:
			return false
	return true

func bind(world: Node3D, catalog) -> bool:
	if _world != null or not is_instance_valid(world) or world.generation < 0 or world.closed or world.retiring \
		or not world.get_meta("native_surface_output", false) or world.catalog != catalog or not source_matches(catalog):
		return false
	_world = weakref(world)
	_generation = world.generation
	return true

func ready(world: Node3D = null) -> bool:
	var current: Node3D = _world.get_ref() if _world != null else null
	if not is_instance_valid(current) or (world != null and current != world) or current.generation != _generation \
		or current.closed or current.retiring or not Surface.authoritative(current):
		return false
	return true

static func surface_shader(code: String) -> String:
	const VERTEX := "void vertex(){"
	const LINEAR_OUTPUT := "ALBEDO=OUTPUT_IS_SRGB?result:sign(result)*pow(abs(result),vec3(2.2));"
	if code.count(VERTEX) != 1 or code.count(LINEAR_OUTPUT) != 1:
		return ""
	# The stock vertex varying is signed and perspective-interpolated. With
	# GammaCorrection off, the final mix is already in native display space.
	# NativeSurfaceOutput carries those values unchanged to final Gamma.
	if preload("res://systems/native_render/material_detail_state.gd").hdr_pbr:
		return code.replace(VERTEX, FOG_INPUTS + VERTEX + FOG_VERTEX).replace(LINEAR_OUTPUT,
			"ALBEDO=pow(max(mix(result,nwn_native_fog_color,clamp(stock_baked_fog,0.0,1.0)),vec3(0.0)),vec3(2.2));")
	return code.replace(VERTEX, FOG_INPUTS + VERTEX + FOG_VERTEX).replace(LINEAR_OUTPUT,
		"ALBEDO=mix(result,nwn_native_fog_color,clamp(stock_baked_fog,0.0,1.0));")
