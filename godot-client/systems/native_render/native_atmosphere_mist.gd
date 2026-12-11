extends CompositorEffect

const HDR_FORMAT := RenderingDevice.DATA_FORMAT_R16G16B16A16_SFLOAT
const LDR_FORMAT := RenderingDevice.DATA_FORMAT_R8G8B8A8_UNORM
const GROUP_SIZE := 8
const WIND_PERIOD := 128.0
const SOURCE := """#version 450
layout(local_size_x = 8, local_size_y = 8) in;
#ifdef ATMOSPHERE_LDR
layout(rgba8, set = 0, binding = 0) uniform restrict image2D scene_color;
#else
layout(rgba16f, set = 0, binding = 0) uniform restrict image2D scene_color;
#endif
layout(set = 0, binding = 1) uniform sampler2D scene_depth;

layout(push_constant, std430) uniform Atmosphere {
	mat4 world_from_clip;
	vec4 eye_and_orthographic;
	vec4 tint_and_density;
	vec4 drift_range_and_transfer;
} atmosphere;

vec2 mist_span(vec3 start, vec3 direction, float distance) {
	const vec2 heights = vec2(-0.65, 3.2);
	if (abs(direction.y) < 0.0001) {
		return start.y > heights.x && start.y < heights.y ? vec2(0.0, distance) : vec2(0.0);
	}
	vec2 crossings = (heights - start.y) / direction.y;
	return vec2(max(0.0, min(crossings.x, crossings.y)), min(distance, max(crossings.x, crossings.y)));
}

float bank_corner(ivec2 cell, int mask) {
	vec2 p = vec2(cell & ivec2(mask));
	vec3 hash = fract(p.xyx * vec3(0.1031, 0.1099, 0.0831));
	hash += dot(hash, hash.yzx + 19.19);
	return fract((hash.x + hash.y) * hash.z);
}

float bank_noise(vec2 p, int mask) {
	ivec2 cell = ivec2(floor(p));
	vec2 weight = fract(p);
	weight = weight * weight * (3.0 - 2.0 * weight);
	float lower = mix(bank_corner(cell, mask), bank_corner(cell + ivec2(1, 0), mask), weight.x);
	float upper = mix(bank_corner(cell + ivec2(0, 1), mask), bank_corner(cell + ivec2(1, 1), mask), weight.x);
	return mix(lower, upper, weight.y);
}

float sampled_mist(vec3 position) {
	// Banks fit inside eight-metre cells with clear ground between them.
	// The lattice and fine ripples both wrap with the camera-local origin.
	vec2 field = position.xz - atmosphere.drift_range_and_transfer.xy;
	vec2 lattice = field * 0.125 + vec2(6.1, 10.6);
	ivec2 cell = ivec2(floor(lattice));
	float seed = bank_corner(cell + ivec2(3, 9), 15);
	if (seed < 0.31) return 0.0;

	vec2 centre = vec2(
		bank_corner(cell + ivec2(11, 5), 15),
		bank_corner(cell + ivec2(7, 13), 15)) * 0.16 + 0.42;
	vec2 offset = fract(lattice) - centre;
	offset.x += offset.y * (seed - 0.5) * 0.52;
	float edge = length(offset * vec2(0.83, 1.23));
	float radius = mix(0.21, 0.34, seed);
	if (edge >= radius + 0.065) return 0.0;

	float ripple = bank_noise((field + position.y * vec2(0.91, 0.54)) * 0.5 + vec2(9.3, 5.8), 63);
	float ragged_edge = edge + 0.13 * (ripple - 0.5);
	float cover = 1.0 - smoothstep(radius * 0.20, radius, ragged_edge);
	float bottom = smoothstep(-0.65, -0.11, position.y);
	float crest = 0.51 + 1.1 * cover + 0.48 * ripple;
	float low_mist = 1.0 - smoothstep(0.10, crest, position.y);
	float lifted_wisp = (1.0 - smoothstep(0.65, 3.2, position.y)) * ripple;
	return bottom * cover * ((0.70 + 0.36 * ripple) * low_mist + 0.024 * lifted_wisp);
}

void main() {
	ivec2 pixel = ivec2(gl_GlobalInvocationID.xy);
	ivec2 size = imageSize(scene_color);
	if (any(greaterThanEqual(pixel, size))) return;
	float depth = texelFetch(scene_depth, pixel, 0).r;
	// In reverse Z a zero depth belongs to the sky. Leave the sky authored.
	if (depth <= 0.0) return;
	vec2 ndc = ((vec2(pixel) + 0.5) / vec2(size)) * 2.0 - 1.0;
	vec4 end_point = atmosphere.world_from_clip * vec4(ndc, depth, 1.0);
	if (abs(end_point.w) < 0.000001) return;
	vec3 eye = atmosphere.eye_and_orthographic.xyz;
	if (atmosphere.eye_and_orthographic.w > 0.5) {
		vec4 near_point = atmosphere.world_from_clip * vec4(ndc, 1.0, 1.0);
		eye = near_point.xyz / near_point.w;
	}
	vec3 ray = end_point.xyz / end_point.w - eye;
	float ray_length = length(ray);
	if (ray_length < 0.01) return;
	vec3 direction = ray / ray_length;
	float range = atmosphere.drift_range_and_transfer.z;
	vec2 span = mist_span(eye, direction, min(ray_length, range));
	if (span.y <= span.x) return;

	// Sample along the visible ray so separate banks show real depth and parallax.
	const int steps = 5;
	float stride = (span.y - span.x) / float(steps);
	float optical_depth = 0.0;
	for (int step = 0; step < steps; ++step) {
		float along = span.x + (float(step) + 0.5) * stride;
		float far_fade = 1.0 - smoothstep(0.62 * range, range, along);
		optical_depth += sampled_mist(eye + direction * along) * far_fade;
	}
	float thickness = atmosphere.tint_and_density.a * stride * optical_depth;
	float alpha = 0.43 * (1.0 - exp(-thickness));
	if (alpha < 0.001) return;
	vec4 original = imageLoad(scene_color, pixel);
	vec3 color = original.rgb;
	bool display_encoded = atmosphere.drift_range_and_transfer.w > 0.5;
	if (display_encoded) color = pow(max(color, vec3(0.0)), vec3(2.2));
	color = mix(color, atmosphere.tint_and_density.rgb, alpha);
	if (display_encoded) color = pow(max(color, vec3(0.0)), vec3(1.0 / 2.2));
	imageStore(scene_color, pixel, vec4(color, original.a));
}
"""

var _state_lock := Mutex.new()
var _state: Dictionary = {}
var _closed := false
var _dispatches := 0
var _failure := ""

# RenderingDevice lifetime and animation time belong to the render thread.
var _device: RenderingDevice
var _sampler := RID()
var _programs: Dictionary = {}
var _bindings: Dictionary = {}
var _drift := Vector2.ZERO
var _last_draw_usec := 0


func _init() -> void:
	effect_callback_type = EFFECT_CALLBACK_TYPE_POST_TRANSPARENT
	access_resolved_color = true
	access_resolved_depth = true
	enabled = false


func set_atmosphere(density: float, distance: float, ground_height: float, tint: Color,
		wind: Vector2 = Vector2.ZERO, display_encoded: bool = false) -> void:
	var values := Vector4(density, distance, ground_height, 0.0)
	var color := Vector3(tint.r, tint.g, tint.b)
	var active := values.is_finite() and color.is_finite() and density > 0.0 and distance > 0.0
	var next: Dictionary = {}
	if active:
		next = {
			"density": clampf(density, 0.0, 1.0),
			"distance": clampf(distance, 8.0, 80.0),
			"height": ground_height,
			"tint": color.clamp(Vector3.ZERO, Vector3.ONE * 3.0),
			"wind": wind.limit_length(16.0) if wind.is_finite() else Vector2.ZERO,
			"display_encoded": display_encoded,
		}
	_state_lock.lock()
	if not _closed:
		_state = next
	_state_lock.unlock()
	enabled = active and not _closed


func snapshot() -> Dictionary:
	_state_lock.lock()
	var result := {"dispatches": _dispatches, "failure": _failure, "active": not _closed and not _state.is_empty()}
	_state_lock.unlock()
	return result


func close() -> void:
	_state_lock.lock()
	var first_close := not _closed
	_closed = true
	_state = {}
	_state_lock.unlock()
	if not first_close:
		return
	enabled = false
	if RenderingServer.get_rendering_device() != null:
		RenderingServer.call_on_render_thread(_release.bind(self))


func _render_callback(stage: int, data: RenderData) -> void:
	if stage != EFFECT_CALLBACK_TYPE_POST_TRANSPARENT:
		return
	_state_lock.lock()
	var state := _state
	_state_lock.unlock()
	if state.is_empty():
		return
	var buffers := data.get_render_scene_buffers() as RenderSceneBuffersRD
	var scene := data.get_render_scene_data()
	if buffers == null or scene == null:
		return
	if _device == null:
		_device = RenderingServer.get_rendering_device()
	if _device == null:
		return
	var camera := scene.get_cam_transform()
	var time := Time.get_ticks_usec()
	if _last_draw_usec > 0:
		var seconds := minf((time - _last_draw_usec) * 0.000001, 0.1)
		var speed: Vector2 = state.wind * 0.35 + Vector2(0.28, 0.12)
		_drift = (_drift + speed * seconds).posmod(WIND_PERIOD)
	_last_draw_usec = time
	var height: float = camera.origin.y - state.height
	var origin := Vector3(fposmod(camera.origin.x, WIND_PERIOD), height,
		fposmod(camera.origin.z, WIND_PERIOD))
	var local_camera := Projection(Transform3D(camera.basis, origin))
	var tint: Vector3 = state.tint
	var dispatched := 0
	for view in buffers.get_view_count():
		var binding := _bind_view(view, buffers.get_color_layer(view, false),
			buffers.get_depth_layer(view, false))
		if binding.is_empty():
			continue
		var projection := scene.get_view_projection(view)
		var world_from_clip := local_camera * projection.inverse()
		var bounds: Vector2i = binding.size
		var constants := PackedFloat32Array([
			world_from_clip.x.x, world_from_clip.x.y, world_from_clip.x.z, world_from_clip.x.w,
			world_from_clip.y.x, world_from_clip.y.y, world_from_clip.y.z, world_from_clip.y.w,
			world_from_clip.z.x, world_from_clip.z.y, world_from_clip.z.z, world_from_clip.z.w,
			world_from_clip.w.x, world_from_clip.w.y, world_from_clip.w.z, world_from_clip.w.w,
			origin.x, origin.y, origin.z, 1.0 if projection.is_orthogonal() else 0.0,
			tint.x, tint.y, tint.z, state.density,
			_drift.x, _drift.y, state.distance, 1.0 if state.display_encoded else 0.0,
		]).to_byte_array()
		var list := _device.compute_list_begin()
		_device.compute_list_bind_compute_pipeline(list, binding.pipeline)
		_device.compute_list_bind_uniform_set(list, binding.uniform_set, 0)
		_device.compute_list_set_push_constant(list, constants, constants.size())
		_device.compute_list_dispatch(list, ceili(float(bounds.x) / GROUP_SIZE),
			ceili(float(bounds.y) / GROUP_SIZE), 1)
		_device.compute_list_end()
		dispatched += 1
	if dispatched > 0:
		_state_lock.lock()
		_dispatches += dispatched
		_failure = ""
		_state_lock.unlock()


func _bind_view(view: int, color: RID, depth: RID) -> Dictionary:
	if not color.is_valid() or not depth.is_valid():
		return {}
	var current: Dictionary = _bindings.get(view, {})
	if not current.is_empty() and current.color == color and current.depth == depth \
			and _device.uniform_set_is_valid(current.uniform_set):
		return current
	if not current.is_empty():
		_free_binding(current)
		_bindings.erase(view)
	var format := _device.texture_get_format(color)
	var depth_format := _device.texture_get_format(depth)
	if format.width != depth_format.width or format.height != depth_format.height \
			or not format.usage_bits & RenderingDevice.TEXTURE_USAGE_STORAGE_BIT:
		_report_failure("Atmospheric haze requires matching resolved scene color and depth.")
		return {}
	var program := _program(format.format)
	if program.is_empty():
		return {}
	var output := RDUniform.new()
	output.uniform_type = RenderingDevice.UNIFORM_TYPE_IMAGE
	output.binding = 0
	output.add_id(color)
	var input := RDUniform.new()
	input.uniform_type = RenderingDevice.UNIFORM_TYPE_SAMPLER_WITH_TEXTURE
	input.binding = 1
	input.add_id(_sampler)
	input.add_id(depth)
	var uniform_set := _device.uniform_set_create([output, input], program.shader, 0)
	if not uniform_set.is_valid():
		_report_failure("Atmospheric haze could not bind its scene textures.")
		return {}
	var binding := {"uniform_set": uniform_set, "color": color, "depth": depth,
		"size": Vector2i(format.width, format.height), "pipeline": program.pipeline}
	_bindings[view] = binding
	return binding


func _program(format: int) -> Dictionary:
	if _programs.has(format):
		return _programs[format]
	_programs[format] = {}
	if format != HDR_FORMAT and format != LDR_FORMAT:
		_report_failure("Atmospheric haze does not support this scene color format.")
		return {}
	if not _sampler.is_valid():
		_sampler = _device.sampler_create(RDSamplerState.new())
	if not _sampler.is_valid():
		_report_failure("Atmospheric haze could not create its depth sampler.")
		return {}
	var source := RDShaderSource.new()
	source.source_compute = SOURCE.replace("#version 450", "#version 450\n#define ATMOSPHERE_LDR") \
		if format == LDR_FORMAT else SOURCE
	var spirv := _device.shader_compile_spirv_from_source(source)
	if not spirv.compile_error_compute.is_empty():
		_report_failure(spirv.compile_error_compute)
		return {}
	var shader := _device.shader_create_from_spirv(spirv, "NWN atmospheric haze")
	if not shader.is_valid():
		_report_failure("Atmospheric haze could not create its shader.")
		return {}
	var pipeline := _device.compute_pipeline_create(shader)
	if not pipeline.is_valid():
		_device.free_rid(shader)
		_report_failure("Atmospheric haze could not create its compute pipeline.")
		return {}
	var program := {"shader": shader, "pipeline": pipeline}
	_programs[format] = program
	return program


func _report_failure(message: String) -> void:
	_state_lock.lock()
	_failure = message
	_state_lock.unlock()


func _free_binding(binding: Dictionary) -> void:
	if _device.uniform_set_is_valid(binding.uniform_set):
		_device.free_rid(binding.uniform_set)


func _release(_held: RefCounted) -> void:
	if _device == null:
		return
	for binding: Dictionary in _bindings.values():
		_free_binding(binding)
	_bindings.clear()
	for program: Dictionary in _programs.values():
		if not program.is_empty():
			_device.free_rid(program.pipeline)
			_device.free_rid(program.shader)
	_programs.clear()
	if _sampler.is_valid():
		_device.free_rid(_sampler)
		_sampler = RID()
