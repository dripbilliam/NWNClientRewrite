extends Node3D

const CameraEffects := preload("res://systems/native_render/camera_effects.gd")
const LightPolicy := preload("res://systems/native_render/native_light_policy.gd")
const Mist := preload("res://systems/native_render/native_atmosphere_mist.gd")
const Profile := preload("res://systems/native_render/frame_profile.gd")
const DustShader := preload("res://systems/native_render/native_atmosphere_dust.gdshader")
const ParticleFog := preload("res://systems/native_render/particle_stream_fog.gd")
const ActorInstance := preload("res://systems/native_render/actor_instance.gd")
const ParticleKernel := preload("res://systems/native_render/particle_kernel.gd")
const DustFloor := preload("res://systems/native_render/native_torch_dust_floor.gd")

const GRID := 11
const PARTICLE_COUNT := GRID * GRID * 2
const LIGHT_COUNT := 16
const DUST_CAPACITY := 640
const DUST_DENSITY_PRESETS := [0.0, 0.875, 1.0, 1.0]
const DUST_OPACITY_PRESETS := [0.0, 1.4, 1.8, 2.1]
const DUST_VISIBILITY_PRESETS := [0.0, 0.45, 1.0, 1.32]
const DUST_EMITTER_REACH := 3.5
const TILE_LAMP_MIN_HEIGHT := 0.20
const LIGHT_REFRESH_SECONDS := 0.18
const DUST_CANDIDATE_LIMIT := 24
const MOTE_SHADER := """
shader_type spatial;
render_mode unshaded, cull_disabled, depth_draw_never, shadows_disabled, fog_disabled;

uniform vec3 anchor;
uniform vec2 wind;
uniform vec3 ambient;
uniform float density;
uniform float reach;
uniform bool display_encoded;

varying float opacity;
varying vec3 tint;

float hash(vec3 x) {
	x = fract(x * vec3(0.1031, 0.1099, 0.0847));
	x += dot(x, x.yzx + 19.19);
	return fract((x.x + x.y) * x.z);
}

void vertex() {
	int id = INSTANCE_ID;
	float spacing = reach / 5.0;
	vec2 offset = vec2(float(id % 11), float((id / 11) % 11)) - 5.0;
	vec2 cell = floor(anchor.xz / spacing) + offset;
	float band = float(id / 121);
	vec3 key = vec3(cell, band);
	float seed = hash(key + 11.0);
	vec2 jitter = vec2(hash(key + 41.0), hash(key + 27.0)) * 0.74 + 0.13;
	float age = fract(TIME * mix(0.055, 0.12, seed) + hash(key + 74.0));
	float sway = sin(age * 6.283185 + seed * 6.0);
	vec2 drift = clamp(wind, vec2(-1.0), vec2(1.0)) * 0.75;
	vec2 centre = (cell + jitter) * spacing + drift * (age - 0.5) + vec2(sway, -sway) * 0.16;
	float height = mix(0.30, 2.80, hash(key + 51.0)) + sway * 0.21;
	vec3 position = vec3(centre.x, anchor.y + height, centre.y);

	float outer = 1.0 - smoothstep(reach * 0.66, reach, distance(position.xz, anchor.xz));
	float lifetime = smoothstep(0.0, 0.19, age) * (1.0 - smoothstep(0.77, 1.0, age));
	float selection = smoothstep(seed - 0.067, seed + 0.023, density);
	float lit = max(ambient.r, max(ambient.g, ambient.b));
	vec3 mote_color = clamp(ambient * vec3(1.0, 0.92, 0.72), vec3(0.0), vec3(1.0));
	tint = display_encoded ? pow(mote_color, vec3(0.454545)) : mote_color;
	opacity = outer * lifetime * selection * smoothstep(0.015, 0.24, lit) * 0.42;
	float size = mix(0.028, 0.076, hash(key + 8.0));

	vec3 eye = (VIEW_MATRIX * vec4(position, 1.0)).xyz;
	opacity *= smoothstep(0.7, 2.5, -eye.z);
	eye.xy += VERTEX.xy * size * step(0.002, opacity);
	POSITION = PROJECTION_MATRIX * vec4(eye, 1.0);
}

void fragment() {
	vec2 point = UV * 2.0 - 1.0;
	float centre = dot(point, point);
	float edge = 1.0 - smoothstep(0.07, 1.0, centre);
	ALBEDO = tint;
	ALPHA = opacity * edge * edge;
}
"""

var area
var density := 0.5
var _dust_density_preset := 1
var distance_metres := 36.0
var _camera: Camera3D
var _mist: Mist
var _motes: MultiMeshInstance3D
var _mote_material: ShaderMaterial
var _outdoor_material: ShaderMaterial
var _outdoor_batch: MultiMesh
var _dust_batch: MultiMesh
var _dust_material: ShaderMaterial
var _dust_sim: Object
var _dust_floor: DustFloor
var _dust_world: Node3D
var _dust_failed := false
var _dust_lamps := PackedByteArray()
var _dust_walkers := PackedFloat32Array()
var _dust_dark := PackedByteArray()
var _dust_exploration: Array = []
var _dust_fog: Array = []
var _mote_anchor := Vector3.INF
var _lights_due := 0.0
var _closed := false

static func supported() -> bool:
	return RenderingServer.get_current_rendering_method() == "forward_plus" and RenderingServer.get_rendering_device() != null

func configure(environment_owner: WorldEnvironment) -> void:
	area = environment_owner
	process_priority = 95

func set_quality(amount: float, reach: float, torch_dust_density: int = 1) -> void:
	density = clampf(amount, 0.0, 1.0)
	distance_metres = clampf(reach, 8.0, 80.0)
	var next_preset := clampi(torch_dust_density, 0, DUST_DENSITY_PRESETS.size() - 1)
	if _dust_density_preset != next_preset:
		_dust_density_preset = next_preset
		_apply_dust_draw_preset()
	if density <= 0.0 and _dust_density_preset == 0:
		_suspend()

func _apply_dust_draw_preset() -> void:
	if not is_instance_valid(_dust_material):
		return
	_dust_material.set_shader_parameter(&"dust_opacity_scale", DUST_OPACITY_PRESETS[_dust_density_preset])
	_dust_material.set_shader_parameter(&"dust_visibility_boost", DUST_VISIBILITY_PRESETS[_dust_density_preset])

func _process(delta: float) -> void:
	if _closed or (density <= 0.0 and _dust_density_preset == 0) or not is_instance_valid(area):
		return
	var began := Profile.begin()
	_update(delta)
	Profile.finish("atmosphere_update_ms", began)

func _update(delta: float) -> void:
	var world: Node3D = area.lighting_world.get_ref() if area.lighting_world != null else null
	var view: Camera3D = area.camera
	if (not is_instance_valid(world) or world.closed or world.retiring or not is_instance_valid(view)
			or area.sample.is_empty() or area.source.is_empty()):
		_suspend()
		return
	var focus: Dictionary = world.shadow_focus()
	var position: Vector3 = focus.get("position", Vector3.INF)
	if not position.is_finite() or int(focus.get("only_owner", 0)) != 0:
		_suspend()
		return

	if not _mote_anchor.is_finite() or _mote_anchor.distance_squared_to(position) > 100.0:
		_mote_anchor = position
	else:
		_mote_anchor = Vector3(position.x, lerpf(_mote_anchor.y, position.y, 1.0 - exp(-delta * 7.0)), position.z)

	var indoors: bool = (int(area.source.fields.get("8", 0)) & 1) != 0
	if (_dust_density_preset == 0 if indoors else density <= 0.0):
		_suspend()
		return
	var encoded: bool = area.native_surface_output
	var wind := Vector2.ZERO
	if is_instance_valid(world.point_wind):
		var direction: Array = world.point_wind.parameters.get("wind", [0.0, 0.0, 0.0])
		wind = Vector2(direction[0], -direction[1])

	var ambient := LightPolicy.linear_rgb(area.sample.ambient)
	var fog := LightPolicy.linear_rgb(area.sample.fog)
	_update_mist(view, indoors, encoded, ambient, fog, wind)
	_update_motes(world, view, indoors, encoded, ambient, wind, delta)

func _update_mist(view: Camera3D, indoors: bool, encoded: bool, ambient: Vector3, fog: Vector3, wind: Vector2) -> void:
	if indoors:
		_detach_mist()
		return
	if _mist == null:
		_mist = Mist.new()
		_mist.set_meta(CameraEffects.ROLE, CameraEffects.ATMOSPHERE)
	if view != _camera:
		_detach_mist()
		_camera = view
		CameraEffects.install(_camera, _mist)
	var scatter := ambient.lerp(fog, 0.45) * Vector3(0.88, 0.96, 1.03)
	var tint := Color(scatter.x, scatter.y, scatter.z)
	_mist.set_atmosphere(density, distance_metres, _mote_anchor.y, tint, wind, encoded)

func _update_motes(world: Node3D, view: Camera3D, indoors: bool, encoded: bool, ambient: Vector3, wind: Vector2, delta: float) -> void:
	if not is_instance_valid(_motes):
		_create_motes()
	var material := _dust_material if indoors else _outdoor_material
	if material != _mote_material:
		_mote_material = material
		_motes.material_override = material
		_motes.multimesh = _dust_batch if indoors else _outdoor_batch
		_motes.multimesh.visible_instance_count = 0 if indoors else PARTICLE_COUNT
	_motes.show()
	_motes.global_transform = Transform3D(Basis.IDENTITY, _mote_anchor)
	var reach := minf(distance_metres, 24.0 if indoors else 38.0)
	var bounds := Vector3(reach + 1.0, 4.0, reach + 1.0)
	_motes.custom_aabb = AABB(-bounds, bounds * 2.0)
	material.set_shader_parameter(&"ambient", ambient)
	material.set_shader_parameter(&"display_encoded", encoded)
	_bind_dust_world(world if indoors else null)
	if not indoors:
		material.set_shader_parameter(&"anchor", _mote_anchor)
		material.set_shader_parameter(&"density", density)
		material.set_shader_parameter(&"reach", reach)
		material.set_shader_parameter(&"wind", wind)
		return

	_motes.global_basis = world.global_basis
	if not _ready_dust_sim(world):
		return
	_lights_due -= delta
	if _lights_due <= 0.0:
		_refresh_dust_lights(world, reach)
		_refresh_tile_dark(world)
		_lights_due = LIGHT_REFRESH_SECONDS
	var fog := ParticleFog.sample(view, encoded, world)
	if fog != _dust_fog:
		_dust_fog = fog
		material.set_shader_parameter(&"dust_fog_color_density", Vector4(fog[0], fog[1], fog[2], fog[3]))
		material.set_shader_parameter(&"dust_fog_range", Vector4(fog[4], fog[5], fog[6], fog[7]))

	var anchor := world.to_local(_mote_anchor)
	var quality: float = DUST_DENSITY_PRESETS[_dust_density_preset]
	var frame: Dictionary = _dust_sim.call("dispatch", 1, {
		"delta": delta, "density": quality, "anchor": [anchor.x, anchor.y, anchor.z],
		"lamps": _dust_lamps, "walkers": _dust_walkers.to_byte_array(), "tile_dark": _dust_dark,
		"wind": [wind.x, wind.y],
	})
	_dust_walkers.clear()
	if frame.has("error"):
		_fail_dust(str(frame.error))
		return
	var count: int = frame.count
	if count > 0:
		var positions: PackedByteArray = frame.buffer
		_motes.multimesh.buffer = positions.to_float32_array()
	_motes.multimesh.visible_instance_count = count
	material.set_shader_parameter(&"dust_clock", frame.clock)

func _ready_dust_sim(world: Node3D) -> bool:
	if _dust_failed:
		return false
	if is_instance_valid(_dust_sim):
		return true
	var surface: Variant = world.get("surface")
	if not is_instance_valid(surface) or not surface.ready():
		return false
	if not ParticleKernel.available() or not ClassDB.class_exists(&"NwnTorchDust"):
		_fail_dust("The native torch dust kernel is unavailable.")
		return false
	if _dust_floor == null:
		_dust_floor = DustFloor.new(surface)
	if not _dust_floor.step():
		return false
	var kernel: Object = ClassDB.instantiate(&"NwnTorchDust")
	var setup: Dictionary = kernel.call("dispatch", 0, _dust_floor.packet())
	_dust_floor = null
	if setup.has("error"):
		_fail_dust(str(setup.error))
		return false
	_dust_sim = kernel
	return true

func _fail_dust(reason: String) -> void:
	_dust_failed = true
	_dust_walkers.clear()
	_motes.multimesh.visible_instance_count = 0
	push_warning(reason)

func _bind_dust_world(world: Node3D) -> void:
	if world == _dust_world:
		return
	if is_instance_valid(_dust_world):
		_dust_world.clear_atmosphere_dust_observer(_observe_dust_motion)
	_dust_world = world
	_dust_sim = null
	_dust_floor = null
	_dust_failed = false
	_dust_lamps.clear()
	_dust_walkers.clear()
	_dust_dark.clear()
	_dust_exploration = []
	_dust_fog.clear()
	_lights_due = 0.0
	if is_instance_valid(world):
		_motes.multimesh.visible_instance_count = 0
		world.set_atmosphere_dust_observer(_observe_dust_motion)

func _observe_dust_motion(world: Node3D, ids: PackedInt64Array, delta: float) -> void:
	if world != _dust_world or not is_instance_valid(_dust_sim) or _dust_failed or delta <= 0.0:
		return
	var reach := minf(distance_metres, 24.0) + 1.5
	var controlled: int = world.controlled_id
	_append_dust_walker(world, controlled, reach)
	for index in mini(ids.size(), DUST_CANDIDATE_LIMIT):
		var id := ids[index]
		if id != controlled:
			_append_dust_walker(world, id, reach)

func _append_dust_walker(world: Node3D, id: int, reach: float) -> void:
	var sample: Dictionary = world.atmosphere_dust_motion(id, _mote_anchor, reach)
	if sample.is_empty():
		return
	var position := world.to_local(sample.position)
	var displacement: Vector2 = sample.displacement
	var step := world.global_basis.inverse() * Vector3(displacement.x, 0.0, displacement.y)
	_dust_walkers.append_array(PackedFloat32Array([position.x, position.y, position.z, step.x, step.z]))

func _refresh_tile_dark(world: Node3D) -> void:
	var object: Dictionary = world.desired.get(world.controlled_id, {}).get("object", {})
	var exploration: Array = object.get("playerState", {}).get("mapExploration", {}).get(str(world.area_id), [])
	if is_same(exploration, _dust_exploration) or exploration == _dust_exploration:
		return
	_dust_exploration = exploration
	var definition: Dictionary = world.surface.definition
	_dust_dark.clear()
	if exploration.size() != int(definition.width) * int(definition.height):
		return
	_dust_dark.resize(exploration.size())
	for index in exploration.size():
		_dust_dark[index] = 0 if int(exploration[index]) == 1 else 1

func _refresh_dust_lights(world: Node3D, reach: float) -> void:
	var lamps := PackedFloat32Array()
	var nearest: Array[Dictionary] = []
	var lighting: Node = world.focus_lighting
	if is_instance_valid(lighting):
		for reference: WeakRef in _lamp_candidates(lighting):
			var light: Node3D = reference.get_ref()
			if not is_instance_valid(light) or not light.is_visible_in_tree():
				continue
			var state: Variant = light.get("native_state")
			var properties: Dictionary = light.get_meta("native_model_light_properties", {})
			if not state is Dictionary or state.is_empty():
				if not properties.is_empty():
					var curve: Vector3 = lighting.enhanced_curve
					state = LightPolicy.point(properties, curve.x, curve.y, curve.z,
						float(light.get_meta("native_light_fade", 1.0)))
				elif light is OmniLight3D:
					state = {"enabled": light.light_energy > 0.0, "range": light.omni_range,
						"color": LightPolicy.linear_color(light.light_color) * light.light_energy,
						"inverse": 1.0, "factor": 0.0}
			if not state is Dictionary or not state.get("enabled", false) or state.get("ambient", false):
				continue
			var lamp_reach: float = state.range
			var position := light.global_position
			var horizontal := Vector2(position.x - _mote_anchor.x, position.z - _mote_anchor.z)
			var distance_squared := horizontal.length_squared()
			if lamp_reach <= 0.0 or lamp_reach >= 1000.0 or distance_squared > (reach + lamp_reach) ** 2:
				continue
			var emitter_reach := minf(lamp_reach, DUST_EMITTER_REACH)
			var emission_distance := reach + emitter_reach
			var emits_dust := distance_squared <= emission_distance * emission_distance and _can_seed_dust(light, world)
			if emits_dust:
				var local := world.to_local(position)
				lamps.append_array(PackedFloat32Array([local.x, local.y, local.z, emitter_reach]))
			# Reserve lighting slots for lamps that supply grains, then fill with other lights.
			if nearest.size() == LIGHT_COUNT:
				var farthest := nearest[-1]
				if (not emits_dust and farthest.emits_dust) or (emits_dust == farthest.emits_dust and distance_squared >= farthest.distance_squared):
					continue
			nearest.append({"position": position, "distance_squared": distance_squared,
				"emits_dust": emits_dust, "state": state})
			nearest.sort_custom(func(a: Dictionary, b: Dictionary) -> bool:
				if a.emits_dust != b.emits_dust:
					return a.emits_dust
				return a.distance_squared < b.distance_squared)
			if nearest.size() > LIGHT_COUNT:
				nearest.pop_back()

	_dust_lamps = lamps.to_byte_array()
	var positions := PackedVector4Array()
	var colors := PackedVector3Array()
	var attenuation := PackedVector2Array()
	positions.resize(LIGHT_COUNT)
	colors.resize(LIGHT_COUNT)
	attenuation.resize(LIGHT_COUNT)
	for index in nearest.size():
		var point: Vector3 = nearest[index].position
		var state: Dictionary = nearest[index].state
		positions[index] = Vector4(point.x, point.y, point.z, state.range)
		colors[index] = state.color
		attenuation[index] = Vector2(state.get("inverse", 1.0), state.get("factor", 0.0))
	_dust_material.set_shader_parameter(&"lamps", positions)
	_dust_material.set_shader_parameter(&"lamp_colors", colors)
	_dust_material.set_shader_parameter(&"lamp_attenuation", attenuation)

func _can_seed_dust(light: Node3D, world: Node3D) -> bool:
	var source: Node = light
	var remaining_attachments := 8
	while is_instance_valid(source) and source != world:
		if source.get_script() == ActorInstance:
			return false
		if source is Node3D and source.has_meta(&"native_tile_index"):
			# The bottom of a tile can carry lighting for a recess or water channel.
			# Those lights still shade the room and existing dust.
			return source.to_local(light.global_position).y >= TILE_LAMP_MIN_HEIGHT
		var anchor: Variant = source.get_meta(&"native_light_anchor") if source.has_meta(&"native_light_anchor") else null
		if anchor is WeakRef and anchor.get_ref() is Node3D and remaining_attachments > 0:
			# Attached spells can live under the world effect owner, outside the creature tree.
			source = anchor.get_ref()
			remaining_attachments -= 1
		else:
			source = source.get_parent()
	return true

func _lamp_candidates(lighting: Node) -> Array[WeakRef]:
	var members: Variant = lighting.get("members")
	if not members is Dictionary:
		return lighting.admitted_render_light_sources()
	# The draw-history list can omit active authored lamps. Use the live
	# registry, then apply source visibility and finite-lamp checks above.
	var sources: Array[WeakRef] = []
	for entry: Dictionary in members.values():
		sources.append(entry.light)
	return sources

func _create_motes() -> void:
	var mesh := QuadMesh.new()
	mesh.size = Vector2.ONE
	_outdoor_batch = MultiMesh.new()
	_outdoor_batch.transform_format = MultiMesh.TRANSFORM_3D
	_outdoor_batch.mesh = mesh
	_outdoor_batch.instance_count = PARTICLE_COUNT
	for index in PARTICLE_COUNT:
		_outdoor_batch.set_instance_transform(index, Transform3D.IDENTITY)

	_dust_batch = MultiMesh.new()
	_dust_batch.transform_format = MultiMesh.TRANSFORM_3D
	_dust_batch.use_custom_data = true
	_dust_batch.mesh = mesh
	_dust_batch.instance_count = DUST_CAPACITY
	_dust_batch.visible_instance_count = 0
	_outdoor_material = ShaderMaterial.new()
	_outdoor_material.shader = Shader.new()
	_outdoor_material.shader.code = MOTE_SHADER
	_dust_material = ShaderMaterial.new()
	_dust_material.shader = DustShader
	_apply_dust_draw_preset()
	_motes = MultiMeshInstance3D.new()
	_motes.name = "AmbientMotes"
	_motes.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	_motes.set_meta(&"native_nonblocking_effect", true)
	add_child(_motes)

func _detach_mist() -> void:
	if _mist != null and is_instance_valid(_camera):
		CameraEffects.remove(_camera, _mist)
	_camera = null

func _suspend() -> void:
	_bind_dust_world(null)
	_detach_mist()
	if is_instance_valid(_motes):
		_motes.hide()
	_mote_anchor = Vector3.INF

func close() -> void:
	if _closed:
		return
	_closed = true
	set_process(false)
	_suspend()
	if _mist != null:
		_mist.close()
		_mist = null
	area = null

func _exit_tree() -> void:
	close()
