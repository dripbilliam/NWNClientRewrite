extends Node3D

const SurfaceState := preload("res://systems/native_render/native_weather_surface_state.gd")
const CAPACITY := 16
const DROPLETS := 6
const RADIUS := 10.0
const FOLLOW_MARGIN := 4.0
const SHADER_CODE := """
shader_type spatial;
render_mode unshaded, cull_disabled, depth_draw_never, shadows_disabled, skip_vertex_transform;

global uniform bool native_weather_surface_cover_valid;
global uniform mat4 native_weather_surface_cover_matrix;
global uniform sampler2D native_weather_surface_cover_depth : filter_nearest, repeat_disable;
global uniform vec3 native_weather_surface_sky;
uniform float splash_clock;
varying float glint;

bool exposed(vec3 origin) {
	if (!native_weather_surface_cover_valid) {
		return false;
	}
	vec4 projected = native_weather_surface_cover_matrix * vec4(origin, 1.0);
	if (projected.w <= 0.0) {
		return false;
	}
	vec3 clip = projected.xyz / projected.w;
	if (any(greaterThanEqual(abs(clip.xy), vec2(0.96))) || clip.z < 0.0 || clip.z > 1.0) {
		return false;
	}
	float roof = textureLod(native_weather_surface_cover_depth, clip.xy * 0.5 + 0.5, 0.0).r;
	return roof - clip.z <= 0.0008;
}

void vertex() {
	vec3 origin = MODEL_MATRIX[3].xyz;
	vec3 point = origin;
	glint = 0.0;
	float age = splash_clock - INSTANCE_CUSTOM.x;
	float lifetime = INSTANCE_CUSTOM.z;
	if (age >= 0.0 && age < lifetime && exposed(origin)) {
		float variation = fract(INSTANCE_CUSTOM.y * 17.0 + UV2.x * 4.73);
		float phase = clamp((age / lifetime - variation * 0.11) / 0.89, 0.0, 1.0);
		float angle = TAU * (INSTANCE_CUSTOM.y + UV2.x + (variation - 0.5) * 0.14);
		vec3 radial = MODEL_MATRIX[0].xyz * cos(angle) + MODEL_MATRIX[2].xyz * sin(angle);
		vec3 up = MODEL_MATRIX[1].xyz;
		float speed = mix(0.06, 0.16, variation);
		float rise = mix(0.18, 0.42, variation);
		float height = rise * phase * (1.0 - phase);
		vec3 travel = radial * speed + up * rise * (1.0 - 2.0 * phase);
		vec3 right = INV_VIEW_MATRIX[0].xyz;
		vec3 camera_up = INV_VIEW_MATRIX[1].xyz;
		vec2 projected_travel = vec2(dot(travel, right), dot(travel, camera_up));
		vec2 screen_travel = dot(projected_travel, projected_travel) > 0.000001 ? normalize(projected_travel) : vec2(0.0, 1.0);
		vec3 long_axis = right * screen_travel.x + camera_up * screen_travel.y;
		vec3 short_axis = right * -screen_travel.y + camera_up * screen_travel.x;
		point += radial * (0.012 + speed * phase) + up * height;
		point += long_axis * (UV.y - 0.5) * mix(0.024, 0.052, variation);
		point += short_axis * (UV.x - 0.5) * mix(0.012, 0.022, variation);
		glint = smoothstep(0.0, 0.16, phase) * (1.0 - smoothstep(0.68, 1.0, phase));
		glint *= mix(0.4, 0.7, INSTANCE_CUSTOM.a);
	}
	VERTEX = (VIEW_MATRIX * vec4(point, 1.0)).xyz;
}

void fragment() {
	float droplet = 1.0 - smoothstep(0.28, 1.0, length((UV - 0.5) * 2.0));
	ALBEDO = vec3(0.72, 0.83, 0.92) * clamp(native_weather_surface_sky + 0.28, vec3(0.4), vec3(1.0));
	ALPHA = droplet * glint;
}
"""

var _world: Node3D
var _instance: MultiMeshInstance3D
var _batch: MultiMesh
var _material: ShaderMaterial
var _random := RandomNumberGenerator.new()
var _closed := false
var _clock := 0.0
var _spawn_credit := 0.0
var _next_slot := 0
var _bounds_focus := Vector3.INF

func configure(world: Node3D) -> void:
	clear()
	_world = world
	_random.seed = 0x2EB48C
	top_level = true
	transform = Transform3D.IDENTITY

func advance(delta: float, focus: Vector3, rain_intensity: float) -> void:
	if _closed:
		return
	if not is_instance_valid(_world) or not SurfaceState.cover_depth.is_valid() \
			or not focus.is_finite() or not is_finite(rain_intensity) or rain_intensity <= 0.0:
		if _clock > 0.0:
			clear()
		return
	if not is_finite(delta) or delta <= 0.0:
		return
	if _clock > 1024.0 or (_bounds_focus.is_finite() and _bounds_focus.distance_squared_to(focus) > RADIUS * RADIUS * 4.0):
		clear()
	var elapsed := minf(delta, 0.4)
	var intensity := minf(rain_intensity, 1.0)
	_clock += elapsed
	if is_instance_valid(_material):
		_material.set_shader_parameter(&"splash_clock", _clock)
	_spawn_credit = minf(1.95, _spawn_credit + elapsed * lerpf(3.0, 33.0, intensity))
	if _spawn_credit < 1.0:
		return
	_spawn_credit -= 1.0
	_spawn(focus, intensity)

func _spawn(focus: Vector3, intensity: float) -> void:
	var angle := _random.randf() * TAU
	var radius := RADIUS * sqrt(_random.randf())
	var point := focus + Vector3(cos(angle), 0.0, sin(angle)) * radius
	var hit: Dictionary = _world._foot_placement_support(Vector3(point.x, -point.z, focus.y), focus.y)
	if not hit.get("available", false) or hit.get("branch", "") in ["missing_area", "missing_scene", "missing_tile", "no_hit"]:
		return
	var support: Variant = hit.get("position")
	var normal: Variant = hit.get("normal")
	if not support is Vector3 or not support.is_finite() or not normal is Vector3 or not normal.is_finite():
		return
	if absf(support.z - focus.y) > FOLLOW_MARGIN:
		return
	var up := Vector3.UP if normal == Vector3.ZERO else Vector3(normal.x, normal.z, -normal.y).normalized()
	if up.y < 0.68:
		return
	var ground := Vector3(point.x, support.z, point.z) + up * 0.018
	var right := up.cross(Vector3.BACK).normalized()
	if _batch == null:
		_create_batch()
	if not _bounds_focus.is_finite() or _bounds_focus.distance_squared_to(focus) > FOLLOW_MARGIN * FOLLOW_MARGIN:
		_bounds_focus = focus
		var extents := Vector3(RADIUS + FOLLOW_MARGIN + 1.0, FOLLOW_MARGIN * 2.0 + 1.0, RADIUS + FOLLOW_MARGIN + 1.0)
		_batch.custom_aabb = AABB(focus - extents, extents * 2.0)
	_batch.set_instance_transform(_next_slot, Transform3D(Basis(right, up, right.cross(up)), ground))
	_batch.set_instance_custom_data(_next_slot, Color(_clock, _random.randf(), _random.randf_range(0.17, 0.25), intensity))
	_batch.visible_instance_count = maxi(_batch.visible_instance_count, _next_slot + 1)
	_next_slot = (_next_slot + 1) % CAPACITY
	_instance.show()

func _create_batch() -> void:
	var mesh := SurfaceTool.new()
	mesh.begin(Mesh.PRIMITIVE_TRIANGLES)
	var corners := [Vector2(0.0, 0.0), Vector2(1.0, 0.0), Vector2(1.0, 1.0), Vector2(0.0, 1.0)]
	for index in DROPLETS:
		for corner_index in [0, 1, 2, 0, 2, 3]:
			var corner: Vector2 = corners[corner_index]
			mesh.set_uv(corner)
			mesh.set_uv2(Vector2(float(index) / DROPLETS, 0.0))
			mesh.add_vertex(Vector3(corner.x - 0.5, corner.y - 0.5, 0.0))
	mesh.index()
	var shader := Shader.new()
	shader.code = SHADER_CODE
	_material = ShaderMaterial.new()
	_material.shader = shader
	_material.set_shader_parameter(&"splash_clock", _clock)
	_batch = MultiMesh.new()
	_batch.transform_format = MultiMesh.TRANSFORM_3D
	_batch.use_custom_data = true
	_batch.mesh = mesh.commit()
	_batch.instance_count = CAPACITY
	_batch.visible_instance_count = 0
	_instance = MultiMeshInstance3D.new()
	_instance.name = "RainGroundSplashes"
	_instance.multimesh = _batch
	_instance.material_override = _material
	_instance.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	_instance.set_meta(&"native_nonblocking_effect", true)
	add_child(_instance)

func clear() -> void:
	_clock = 0.0
	_spawn_credit = 0.0
	_next_slot = 0
	_bounds_focus = Vector3.INF
	if is_instance_valid(_instance):
		_instance.hide()
		_batch.visible_instance_count = 0

func close() -> void:
	if _closed:
		return
	clear()
	_world = null
	_closed = true
