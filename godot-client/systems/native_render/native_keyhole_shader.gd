extends RefCounted
const Shd = preload("res://systems/native_render/native_shd_source.gd")
const Policy = preload("res://systems/native_render/native_keyhole_policy.gd")
const GEOMETRY_ORIGIN := &"stock_keyhole_geometry"
const INSTALLED_DEPTH_PROGRAM := "c354fd683fc7563b60c93cb496c8283317a51581ac95815d5ce85b0b2c9a6cbf"

const UNIFORMS := """
global uniform bool nwn_keyhole_active;
global uniform vec4 nwn_keyhole_plane;
global uniform vec4 nwn_keyhole_view; // pitch, distance, actor height, min Z
global uniform float nwn_keyhole_world_height;
global uniform vec2 nwn_keyhole_diameters;
instance uniform vec4 nwn_keyhole_bounds_min = vec4(0.0);
instance uniform vec4 nwn_keyhole_bounds_max = vec4(0.0);
varying float nwn_keyhole_offset;
"""
const VERTEX_STAGE := """
float nwn_keyhole_begin(vec3 view_pos, mat4 model, mat4 inverse_view, mat4 main_inverse_view) {
	if (!nwn_keyhole_active || nwn_keyhole_bounds_min.w == 0.0) {
		return 0.0;
	}
	// Godot also evaluates this material in light-space shadow views.
	// Stock applies the cutaway from the main camera only.
	if (any(notEqual(inverse_view[3].xyz, main_inverse_view[3].xyz))
			|| any(notEqual(inverse_view[2].xyz, main_inverse_view[2].xyz))) {
		return 0.0;
	}
	vec3 half_bounds = (nwn_keyhole_bounds_max.xyz - nwn_keyhole_bounds_min.xyz) * 0.5;
	vec3 middle = (nwn_keyhole_bounds_min.xyz + nwn_keyhole_bounds_max.xyz) * 0.5;
	vec3 center = (model * vec4(middle, 1.0)).xyz;
	vec3 extent = abs(model[0].xyz) * half_bounds.x + abs(model[1].xyz) * half_bounds.y + abs(model[2].xyz) * half_bounds.z;
	if (center.y + extent.y <= nwn_keyhole_world_height) {
		return 0.0;
	}
	vec3 normal = nwn_keyhole_plane.xyz;
	vec3 lowest = mix(center + extent, center - extent, greaterThan(normal, vec3(0.0)));
	if (dot(lowest, normal) + nwn_keyhole_plane.w >= 0.0) {
		return 0.0;
	}
	return nwn_keyhole_setup(view_pos);
}
"""

static var profile: Dictionary = {}
static var _depth_program_verified := false
static var _registered := false
static var _last_uniforms: Dictionary = {}
static var _view_frame := -1
static var _view_camera := RID()

static func _function(source: String, signature: String) -> String:
	var start := source.find(signature)
	if start < 0:
		return ""
	var body_begin := source.find("{", start + signature.length())
	if body_begin < 0:
		return ""
	var depth := 1
	for offset in range(body_begin + 1, source.length()):
		var token := source.unicode_at(offset)
		if token == 123:
			depth += 1
		elif token == 125:
			depth -= 1
			if depth == 0:
				return source.substr(start, offset - start + 1)
	return ""

static func _strip_comments(source: String) -> String:
	var matcher := RegEx.create_from_string("(?s)/\\*.*?\\*/|//[^\\r\\n]*")
	return matcher.sub(source, "", true)

static func _rename(source: String, symbols: Dictionary) -> String:
	var matcher := RegEx.create_from_string("\\b[A-Za-z_]\\w*\\b")
	var previous := 0
	var result := ""
	for token in matcher.search_all(source):
		result += source.substr(previous, token.get_start() - previous)
		result += str(symbols.get(token.get_string(), token.get_string()))
		previous = token.get_end()
	return result + source.substr(previous)

static func _adapt(source: String) -> Dictionary:
	source = _strip_comments(source)
	var sqr := _function(source, "float sqr(float ")
	var permutation := _function(source, "vec4 permute(vec4 ")
	var noise := _function(source, "float NoiseSimplex3D(vec3 ")
	var setup := _function(source, "void SetupKeyholeFactors()")
	var apply := _function(source, "void ApplyKeyhole(inout vec4 ColorIO)")
	if sqr.is_empty() or permutation.is_empty() or noise.is_empty() or setup.is_empty() or apply.is_empty():
		return {"error": "Installed keyhole or noise functions are unavailable"}
	var constants := ""
	for name in ["fKeyholeBlackness", "fKeyholeNoiseModifier", "fKeyholePunchthroughPoint", "fKeyholeSizeBase"]:
		var start := source.find("const float " + name + " ")
		var finish := source.find(";", start)
		if start < 0 or finish < 0:
			return {"error": "Installed keyhole constant unavailable: " + name}
		constants += source.substr(start, finish - start + 1) + "\n"
	var world_read := "highp vec3 vPosWorld = (m_view_inv * vec4(vPosView, 1.0)).xyz;"
	const admitted_gate := "keyholeCanDissolve == 1 && "
	if not apply.contains(world_read) or not apply.contains("ColorIO.rgb *=") or not apply.contains("#if NO_DISCARD != 1") or not apply.contains(admitted_gate):
		return {"error": "Installed keyhole fragment stages have changed"}
	apply = apply.replace("void ApplyKeyhole(inout vec4 ColorIO)", "float nwn_keyhole_factor(vec3 vPosView, vec3 godot_world, vec2 gl_FragCoord, vec2 screen_size)")
	apply = apply.replace(world_read, "highp vec3 vPosWorld = vec3(godot_world.x, -godot_world.z, godot_world.y);")
	# Non-admitted draws supply offset zero. Stock already skips offset >= 0.
	apply = apply.replace(admitted_gate, "")
	apply = apply.replace("#if NO_DISCARD != 1", "").replace("#endif", "").replace("ColorIO.rgb *=", "return ")
	apply = apply.insert(apply.rfind("}"), "\treturn 1.0;\n")
	const offset_assignment := "fFragCamOffset = "
	var assignment := setup.find(offset_assignment)
	var end_assignment := setup.find(";", assignment)
	if assignment < 0 or end_assignment <= assignment:
		return {"error": "Installed keyhole vertex offset is unavailable"}
	var expression_start := assignment + offset_assignment.length()
	var offset_formula := setup.substr(expression_start, end_assignment - expression_start)
	setup = "float nwn_keyhole_setup(vec3 vPosView) { return " + offset_formula + "; }"
	var values := {
		"sqr": "nwn_keyhole_square", "permute": "nwn_keyhole_perm", "NoiseSimplex3D": "nwn_keyhole_noise",
		"fFragCamOffset": "nwn_keyhole_offset",
		"playerCameraDist": "nwn_keyhole_view.y", "cameraPitch": "nwn_keyhole_view.x",
		"keyholeDiameterMin": "nwn_keyhole_diameters.x", "keyholeDiameterMax": "nwn_keyhole_diameters.y",
		"keyholeMinZOffset": "nwn_keyhole_view.w",
		"invScreenWidth": "(1.0 / screen_size.x)", "invScreenHeight": "(1.0 / screen_size.y)",
		"fAspectRatio": "(screen_size.x / screen_size.y)",
		"fKeyholeBlackness": "nwn_keyhole_blackness", "fKeyholeNoiseModifier": "nwn_keyhole_noise_modifier",
		"fKeyholePunchthroughPoint": "nwn_keyhole_cutoff", "fKeyholeSizeBase": "nwn_keyhole_size_base",
	}
	apply = apply.replace("playerPosition.z", "nwn_keyhole_view.z")
	var functions := _rename(constants + sqr + "\n" + permutation + "\n" + noise + "\n" + setup + "\n" + apply, values)
	return {"code": UNIFORMS + functions + VERTEX_STAGE}

static func load_profile(catalog) -> bool:
	reset()
	_depth_program_verified = false
	profile = Shd.load(catalog, "inc_keyhole", ["SetupKeyholeFactors", "ApplyKeyhole", "NoiseSimplex3D"])
	if profile.has("error"):
		return false
	var adapter := _adapt(str(profile.source))
	profile.erase("source")
	if adapter.has("error"):
		profile.error = adapter.error
		return false
	profile.code = adapter.code
	_depth_program_verified = str(profile.code).sha256_text() == INSTALLED_DEPTH_PROGRAM
	_register()
	return true

static func loaded() -> bool:
	return profile.has("code")

static func depth_program_verified() -> bool:
	return _depth_program_verified

static func draw_active() -> bool:
	return _last_uniforms.get("nwn_keyhole_active", false)

static func depth_offer(frame: int, camera: RID, rows: Dictionary) -> Dictionary:
	if not _depth_program_verified or not draw_active() or frame < 0 or frame != _view_frame \
			or not camera.is_valid() or camera != _view_camera or rows.is_empty() or not rows.is_read_only():
		return {}
	var plane: Vector4 = _last_uniforms.nwn_keyhole_plane
	var height: float = Policy._f32(_last_uniforms.nwn_keyhole_world_height)
	if not plane.is_finite() or Vector3(plane.x,plane.y,plane.z).is_zero_approx() or not is_finite(height):
		return {}
	var current := {"version":1,"frame":frame,"plane":plane,"world_height":height,"rows":rows}
	current.make_read_only()
	return current

static func depth_offer_current(offer: Dictionary, camera: RID) -> bool:
	return (_depth_program_verified and draw_active() and camera == _view_camera
		and _view_frame == Engine.get_process_frames() and offer.get("frame") == _view_frame
		and offer.get("plane") == _last_uniforms.nwn_keyhole_plane
		and offer.get("world_height") == Policy._f32(_last_uniforms.nwn_keyhole_world_height))

static func renderer_available(pool) -> bool:
	if not loaded() or pool == null or not pool.native_lighting or pool.unshaded:
		return false
	# The opt-in scenery combiners do not retain individual Part bounds.
	var args := OS.get_cmdline_user_args()
	return not args.has("--static-scenery=merged") and not args.has("--static-scenery=batched") and not args.has("--base-scenery-draw=merged")

static func source_identity() -> String:
	return "inc_keyhole:2069:" + str(profile.sha256) if loaded() else ""

static func code(embedded_offset: bool = false) -> String:
	var program := str(profile.get("code", ""))
	return program.replace("varying float nwn_keyhole_offset;\n", "") if embedded_offset else program

static func _register() -> void:
	if _registered:
		return
	RenderingServer.global_shader_parameter_add("nwn_keyhole_active", RenderingServer.GLOBAL_VAR_TYPE_BOOL, false)
	RenderingServer.global_shader_parameter_add("nwn_keyhole_plane", RenderingServer.GLOBAL_VAR_TYPE_VEC4, Vector4.ZERO)
	RenderingServer.global_shader_parameter_add("nwn_keyhole_view", RenderingServer.GLOBAL_VAR_TYPE_VEC4, Vector4.ZERO)
	RenderingServer.global_shader_parameter_add("nwn_keyhole_world_height", RenderingServer.GLOBAL_VAR_TYPE_FLOAT, 0.0)
	RenderingServer.global_shader_parameter_add("nwn_keyhole_diameters", RenderingServer.GLOBAL_VAR_TYPE_VEC2, Vector2.ZERO)
	_registered = true

static func _publish(name: String, value: Variant) -> void:
	if _last_uniforms.get(name) == value:
		return
	RenderingServer.global_shader_parameter_set(name, value)
	_last_uniforms[name] = value

static func reset() -> void:
	_view_frame = -1
	_view_camera = RID()
	if _registered:
		_publish("nwn_keyhole_active", false)

static func present(policy, pose: Transform3D, focus: Vector3, player_position: Vector3, pitch: float, distance: float,
		camera: RID = RID()) -> void:
	if not loaded() or not policy.active() or not focus.is_finite() or not player_position.is_finite() or not pose.is_finite() or not is_finite(pitch) or not is_finite(distance):
		reset()
		return
	var plane := Policy.camera_plane(pose.origin, -pose.basis.z, focus)
	_publish("nwn_keyhole_plane", plane)
	var offset := float(policy.values["min-z-offset"])
	_publish("nwn_keyhole_view", Vector4(pitch, distance, player_position.y, offset))
	_publish("nwn_keyhole_world_height", focus.y + offset)
	_publish("nwn_keyhole_diameters", policy.sorted_diameters())
	_publish("nwn_keyhole_active", true)
	_view_frame = Engine.get_process_frames()
	_view_camera = camera

static func bind_terrain_part(mesh: MeshInstance3D) -> void:
	if not loaded() or mesh.mesh == null:
		return
	var bounds := mesh.get_aabb()
	mesh.set_instance_shader_parameter("nwn_keyhole_bounds_min", Vector4(bounds.position.x, bounds.position.y, bounds.position.z, 1.0))
	mesh.set_instance_shader_parameter("nwn_keyhole_bounds_max", Vector4(bounds.end.x, bounds.end.y, bounds.end.z, 0.0))

static func bind_placement(node: Node3D, meshes: Array) -> void:
	node.set_meta(GEOMETRY_ORIGIN, true)
	for mesh: MeshInstance3D in meshes:
		var material: Material = mesh.material_override
		if material is ShaderMaterial and material.get("stock_keyhole_terrain") == true:
			bind_terrain_part(mesh)
