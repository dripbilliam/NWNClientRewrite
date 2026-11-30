extends SceneTree

const Keyhole = preload("res://systems/native_render/native_keyhole_shader.gd")
const Policy = preload("res://systems/native_render/native_keyhole_policy.gd")
const Catalog = preload("res://systems/native_data/resource_catalog.gd")
const Pool = preload("res://systems/native_render/resource_pool.gd")
const Template = preload("res://systems/native_render/model_template.gd")
const NativeMaterial = preload("res://systems/native_render/native_model_material.gd")
const LightPalette = preload("res://systems/native_render/native_light_palette.gd")
const Target = preload("res://systems/native_render/native_target_preview_shader.gd")
const PIN := "3b7cb1252e0edb2ce22d7971f333aade027039ae30a45b4bc64732c3e6bec73a"

var failed: Array[String] = []
var stats: Dictionary = {}
var checks := 0
var view: SubViewport
var camera: Camera3D
var wall: MeshInstance3D
var focus := Vector3(0.0, 2.25, 0.0)
var viewport_size := Vector2i(256, 192)

class ChangedCatalog extends RefCounted:
	var base
	func get_resource(name: String, type: int) -> PackedByteArray:
		var result: PackedByteArray = base.get_resource(name, type)
		if name == "inc_keyhole" and type == 2069:
			result.append_array("\n// Owned catalog profile identity fixture\n".to_utf8_buffer())
		return result

func _initialize() -> void:
	root.set_flag(Window.FLAG_NO_FOCUS, true)
	root.mode = Window.MODE_MINIMIZED
	run.call_deferred()

func check(value: bool, label: String) -> void:
	checks += 1
	if not value:
		failed.append(label)

func check_original_bounds(path: String) -> void:
	var oracle: Dictionary = JSON.parse_string(FileAccess.get_file_as_string(path))
	check(oracle.target == PIN and oracle.rows.size() == 756, "Original PE oracle was pinned")
	for row: Dictionary in oracle.rows:
		var sample: Dictionary = row.case
		var a: Array = sample.min
		var b: Array = sample.max
		var p: Array = sample.plane
		var lo := Vector3(a[0], a[1], a[2])
		var hi := Vector3(b[0], b[1], b[2])
		var plane := Vector4(p[0], p[1], p[2], p[3])
		check(Policy.signed_box_distance(lo, hi, plane) == float(row.distance), "Original least-plane box distance")
		check(Policy.mesh_eligible(sample.enabled, bool(sample.owner), lo, hi, plane, sample.height) == bool(row.value), "Original mesh eligibility gate")

func check_config() -> void:
	var policy = Policy.new()
	check(policy.active() and not policy.values["with-tooltip"] and policy.values["disables-camera-collisions"], "Normal config callback default")
	policy.toggle()
	check(not policy.active(), "Action108 toggles off on its pressed edge")
	policy.tooltip_edge(true)
	check(not policy.active(), "Tooltip cannot override a disabled with-tooltip setting")
	policy.toggle()
	policy.configure({"enabled": false})
	check(not policy.active() and policy.draw_requested, "Slot 8 does not clear independent slot 9")
	policy.configure({"enabled": true, "with-tooltip": true})
	check(not policy.active(), "With Tooltip configuration clears slot 9")
	policy.tooltip_edge(true)
	check(policy.active(), "Instant-tooltip down enables active keyhole")
	policy.tooltip_edge(false)
	check(not policy.active(), "Instant-tooltip up removes active keyhole")
	policy.configure({"with-tooltip": false, "min-diameter": 0.92, "max-diameter": 0.12, "min-z-offset": 30.0})
	check(policy.active() and policy.sorted_diameters() == Vector2(0.12, 0.92) and policy.values["min-z-offset"] == 10.0, "Render upload sorts diameters while persistence retains which changed")
	policy.configure({"with-tooltip": true, "enabled": false, "min-diameter": 0.0, "max-diameter": 2.0, "min-z-offset": -10.0})
	policy.tooltip_edge(true)
	check(not policy.draw_requested and policy.sorted_diameters() == Vector2(0.1, 1.0) and policy.values["min-z-offset"] == 0.0, "With-tooltip edge obeys master switch and registered numeric bounds")
	var parts := [{"name":"room","parent":-1},{"name":"floor","parent":0},{"name":"rOoMa","parent":0},{"name":"sconce","parent":2},{"name":"wall","parent":0}]
	check(Policy.gob_owned_tile_parts("Room", parts) == PackedByteArray([1, 0, 1, 1, 0]), "Animated tile Gob retains only its root and animation subtree")
	check(Policy.gob_owned_tile_parts("Other", parts) == PackedByteArray([0, 0, 0, 0, 0]), "Static tile Parts remain ownerless")

func fixture(camera_pose: Transform3D) -> void:
	view = SubViewport.new()
	view.size = viewport_size
	view.own_world_3d = true
	view.render_target_update_mode = SubViewport.UPDATE_ALWAYS
	root.add_child(view)
	var env := WorldEnvironment.new()
	env.environment = Environment.new()
	env.environment.background_mode = Environment.BG_COLOR
	env.environment.background_color = Color.BLUE
	view.add_child(env)
	camera = Camera3D.new()
	view.add_child(camera)
	camera.transform = camera_pose
	camera.fov = 45.0
	camera.make_current()
	var source := Shader.new()
	source.code = "shader_type spatial;\nrender_mode unshaded,cull_disabled;\n" + Keyhole.code() + """
varying vec3 fragment_view;
varying vec3 fragment_world;
void vertex() {
	fragment_view = (MODELVIEW_MATRIX * vec4(VERTEX, 1.0)).xyz;
	fragment_world = (MODEL_MATRIX * vec4(VERTEX, 1.0)).xyz;
	nwn_keyhole_offset = nwn_keyhole_begin(fragment_view, MODEL_MATRIX, INV_VIEW_MATRIX, MAIN_CAM_INV_VIEW_MATRIX);
}
void fragment() {
	float factor = nwn_keyhole_factor(fragment_view, fragment_world, FRAGCOORD.xy, VIEWPORT_SIZE);
	ALBEDO = vec3(0.78, 0.0, 0.0) * factor;
}
"""
	wall = MeshInstance3D.new()
	var cube := BoxMesh.new()
	cube.size = Vector3(20.0, 12.0, 0.2)
	wall.mesh = cube
	wall.position = Vector3(0.0, 6.0, 6.0)
	var shader := ShaderMaterial.new()
	shader.shader = source
	wall.material_override = shader
	view.add_child(wall)
	Keyhole.bind_terrain_part(wall)
	var actor := MeshInstance3D.new()
	var sphere := SphereMesh.new()
	actor.mesh = sphere
	actor.position = focus
	var green := StandardMaterial3D.new()
	green.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	green.albedo_color = Color.GREEN
	actor.material_override = green
	view.add_child(actor)

func capture() -> Image:
	for frame in range(4):
		await process_frame
	RenderingServer.force_draw(false, 0.0)
	return view.get_texture().get_image()

func count_green(image: Image) -> int:
	var count := 0
	for y in image.get_height():
		for x in image.get_width():
			var pixel := image.get_pixel(x, y)
			if pixel.g > 0.6 and pixel.r < 0.1:
				count += 1
	return count

func pixel_span(before: Image, after: Image) -> int:
	var count := 0
	for y in before.get_height():
		for x in before.get_width():
			if before.get_pixel(x, y) != after.get_pixel(x, y):
				count += 1
	return count

func check_gpu() -> void:
	var pose := Transform3D(Basis.IDENTITY, Vector3(0.0, 9.0, 15.0)).looking_at(focus)
	fixture(pose)
	var policy = Policy.new()
	var pitch := rad_to_deg((-pose.basis.z).angle_to(Vector3.DOWN))
	var distance := pose.origin.distance_to(focus)
	Keyhole.reset()
	var baseline := await capture()
	Keyhole.present(policy, pose, focus, focus, pitch, distance)
	var wide := await capture()
	var base_green := count_green(baseline)
	var wide_green := count_green(wide)
	var wide_span := pixel_span(wide, baseline)
	check(base_green == 0 and wide_green > 25 and wide_span > 100, "Eligible wall opens a center hole and preserves occluded actor")
	policy.configure({"min-diameter": 0.12, "max-diameter": 0.19})
	Keyhole.present(policy, pose, focus, focus, pitch, distance)
	var small := await capture()
	var small_span := pixel_span(small, baseline)
	check(small_span > 0 and small_span < wide_span, "Minimum and maximum diameter change the pixel coverage")
	policy.configure({"min-z-offset": 10.0})
	Keyhole.present(policy, pose, focus, focus, pitch, distance)
	var blocked := await capture()
	check(blocked.get_data() == baseline.get_data(), "Raised threshold preserves the original wall bytes")
	policy.configure({"min-z-offset": 1.0, "with-tooltip": true})
	Keyhole.present(policy, pose, focus, focus, pitch, distance)
	var before_tooltip := await capture()
	check(before_tooltip.get_data() == baseline.get_data(), "Tooltip setting begins with a full wall")
	policy.tooltip_edge(true)
	Keyhole.present(policy, pose, focus, focus, pitch, distance)
	var tooltip := await capture()
	check(tooltip.get_data() == small.get_data(), "Instant tooltip produces the same active geometry effect")
	policy.tooltip_edge(false)
	Keyhole.present(policy, pose, focus, focus, pitch, distance)
	var restored := await capture()
	check(restored.get_data() == baseline.get_data(), "Releasing tooltips restores original pixels")
	policy.configure({"with-tooltip": false, "min-diameter": 0.4, "max-diameter": 0.9})
	wall.set_instance_shader_parameter("nwn_keyhole_bounds_min", Vector4.ZERO)
	Keyhole.present(policy, pose, focus, focus, pitch, distance)
	var unadmitted := await capture()
	check(unadmitted.get_data() == baseline.get_data(), "Disabled instance leaves default geometry untouched")
	stats.pixels = {"visible_actor": wide_green, "default_changed": wide_span, "narrow_changed": small_span}

func check_production(catalog) -> void:
	check(Target.load_profile(catalog), "The installed target preview profile can coexist with keyhole")
	var pool = Pool.new()
	pool.native_lighting = true
	pool.native_standard = true
	pool.native_surface_output = true
	var part := {"mesh": {"diffuse": [0.85, 0.08, 0.06]}, "selfillum": [0.25, 0.18, 0.18]}
	var ordinary: Material = pool.material(part)
	var terrain: Material = pool.material(part, {}, true)
	check(terrain is NativeMaterial and terrain != ordinary and terrain.shader.code.contains("nwn_keyhole_factor") and terrain.shader.code.contains("nwn_target_overlay") and not ordinary.shader.code.contains("nwn_keyhole_factor"), "Only terrain gets the composed production shader")
	check(terrain == pool.material(part, {}, true) and ordinary == pool.material(part), "Materials reuse the separate ordinary and terrain cache entries")
	var bundle := {"sha256": "fixture", "value": {"name": "fixture", "nodes": []}}
	var keyhole_bundle := bundle.merged({"stock_keyhole_terrain": true})
	var ordinary_key := Template.identity(bundle, pool)
	var initial_key := Template.identity(keyhole_bundle, pool)
	check(initial_key != ordinary_key, "Terrain and owned object template cache entries are separate")
	if DisplayServer.get_name() != "headless":
		LightPalette.ambient(Vector3.ONE)
		wall.material_override = ordinary
		var previous := await capture()
		wall.material_override = terrain
		Keyhole.bind_terrain_part(wall)
		Keyhole.reset()
		var disabled := await capture()
		check(disabled.get_data() == previous.get_data(), "Disabled composed shader matches the production material including fog and targeting")
		var pose := camera.global_transform
		var pitch := rad_to_deg((-pose.basis.z).angle_to(Vector3.DOWN))
		Keyhole.present(Policy.new(), pose, focus, focus - Vector3.UP, pitch, pose.origin.distance_to(focus))
		var active := await capture()
		check(count_green(active) > 25 and count_green(disabled) == 0, "Only the normal terrain material can reveal the occluded actor")
		stats.production = {"changed_pixels": pixel_span(active, disabled), "revealed_actor": count_green(active)}
	var replacement := ChangedCatalog.new()
	replacement.base = catalog
	check(Keyhole.load_profile(replacement) and not Keyhole.source_identity().is_empty(), "Catalog replacement translates the installed program")
	check(initial_key != Template.identity(keyhole_bundle, pool) and ordinary_key == Template.identity(bundle, pool), "Only terrain template identity changes when the keyhole program changes")
	check(terrain != pool.material(part, {}, true) and ordinary == pool.material(part), "Terrain cache selects the replacement shader without churning ordinary materials")

func run() -> void:
	var arguments := OS.get_cmdline_user_args()
	if arguments.size() != 3:
		push_error("Expected install, original bounds fixture and report")
		quit(1)
		return
	check_config()
	check_original_bounds(arguments[1])
	var catalog = Catalog.new()
	var mounted: bool = catalog.mount_install(arguments[0])
	check(mounted and Keyhole.load_profile(catalog), "Installed shader expanded into renderer source")
	stats.source = Keyhole.source_identity()
	stats.input_resources = Keyhole.profile.get("resources", [])
	if DisplayServer.get_name() != "headless" and Keyhole.loaded():
		await check_gpu()
	if Keyhole.loaded():
		await check_production(catalog)
	var report := FileAccess.open(arguments[2], FileAccess.WRITE)
	report.store_string(JSON.stringify({"checks": checks, "failure": failed, "stats": stats, "display": DisplayServer.get_name()}, "\t"))
	report.close()
	quit(0 if failed.is_empty() else 1)
