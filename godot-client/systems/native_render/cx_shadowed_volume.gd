extends RefCounted
# Renderer-owned resources for the optional shadowed atmosphere. The main
# atmosphere compositor and particles both read the integrated texture.

const Shaders = preload("res://systems/native_render/cx_shadowed_volume_shader.gd")
# Alloy Pass/VolumetricFog.cs, Levels and Grids. Quality zero bypasses the pass.
const GRIDS := [Vector3i(96, 54, 48), Vector3i(160, 90, 64), Vector3i(192, 108, 96), Vector3i(240, 135, 128)]
const Clusters = preload("res://systems/native_render/cx_fog_light_clusters.gd")
const TERMS_BYTES := 368 + 144 # lighting and temporal terms + dark tile mask
const SHADOW_TEXTURE_KEYS := ["near", "far"]

var _clusters := Clusters.new()
var volume := RID()
var error := ""
var builds := 0
var light_count := 0
var shadow_count: int:
	get: return _clusters.shadow_count
var directional := false
var _grid := Vector3i.ZERO
var _media: Array[RID] = []
var _shader: Array[RID] = []
var _pipeline: Array[RID] = []
var _sampler := RID()
var _terms := RID()
var _inject_sets: Array[RID] = []
var _integrate_sets: Array[RID] = []
var _inputs: Array[RID] = []
var _frame := 0
var _history_valid := false
var _previous_vp := Projection()
var _previous_near := 1.0
var _previous_inv_log := 0.0

# Alloy Pass/FogVolume.cs Jitter. Keep frame arithmetic in double precision.
static func jitter(frame: int) -> Vector3:
	var x := 0.5 + frame * 0.7548776662466927
	var y := 0.5 + frame * 0.5698402909980532
	var z := 0.5 + frame * 0.6180339887498949
	var sample_offset := Vector3(x - floorf(x), y - floorf(y), z - floorf(z))
	return sample_offset - Vector3(0.5, 0.5, 0.0)

func _initialize(rd: RenderingDevice, header: String, sampler: RID) -> bool:
	_sampler = sampler
	for spec in [["Shadowed atmosphere injection", Shaders.INJECT], ["Shadowed atmosphere integration", Shaders.INTEGRATE]]:
		var source := RDShaderSource.new()
		source.source_compute = header + spec[1]
		var result := rd.shader_compile_spirv_from_source(source)
		if not result.compile_error_compute.is_empty():
			error = spec[0] + ": " + result.compile_error_compute
			return false
		var shader := rd.shader_create_from_spirv(result, spec[0])
		_shader.append(shader)
		_pipeline.append(rd.compute_pipeline_create(shader) if shader.is_valid() else RID())
		if not _pipeline.back().is_valid():
			error = spec[0] + " pipeline creation failed"
			return false
	_terms = rd.uniform_buffer_create(TERMS_BYTES)
	return _terms.is_valid()

func _texture(rd: RenderingDevice, size: Vector3i) -> RID:
	var format := RDTextureFormat.new()
	format.texture_type = RenderingDevice.TEXTURE_TYPE_3D
	format.format = RenderingDevice.DATA_FORMAT_R16G16B16A16_SFLOAT
	format.width = size.x
	format.height = size.y
	format.depth = size.z
	format.usage_bits = RenderingDevice.TEXTURE_USAGE_STORAGE_BIT | RenderingDevice.TEXTURE_USAGE_SAMPLING_BIT
	return rd.texture_create(format, RDTextureView.new())

func _binding(type: int, index: int, resource: RID) -> RDUniform:
	var value := RDUniform.new()
	value.uniform_type = type
	value.binding = index
	if type == RenderingDevice.UNIFORM_TYPE_SAMPLER_WITH_TEXTURE:
		value.add_id(_sampler)
	value.add_id(resource)
	return value

func _free_sets(rd: RenderingDevice) -> void:
	for sets in [_inject_sets, _integrate_sets]:
		for handle in sets:
			if rd.uniform_set_is_valid(handle):
				rd.free_rid(handle)
		sets.clear()
	_inputs.clear()

func _allocate(rd: RenderingDevice, size: Vector3i) -> bool:
	_free_sets(rd)
	for handle in _media + [volume]:
		if handle.is_valid():
			rd.free_rid(handle)
	_media = [_texture(rd, size), _texture(rd, size)]
	volume = _texture(rd, size)
	_grid = size
	_history_valid = false
	return _media[0].is_valid() and _media[1].is_valid() and volume.is_valid()

func _bind(rd: RenderingDevice, inputs: Array[RID]) -> bool:
	if _inputs == inputs and _inject_sets.size() == 2 and _integrate_sets.size() == 2:
		return true
	_free_sets(rd)
	var parameters := inputs[0]
	var roof := inputs[1]
	for index in 2:
		var inject: Array[RDUniform] = [
			_binding(RenderingDevice.UNIFORM_TYPE_UNIFORM_BUFFER, 0, parameters),
			_binding(RenderingDevice.UNIFORM_TYPE_SAMPLER_WITH_TEXTURE, 1, roof),
			_binding(RenderingDevice.UNIFORM_TYPE_IMAGE, 2, _media[index]),
			_binding(RenderingDevice.UNIFORM_TYPE_SAMPLER_WITH_TEXTURE, 3, _media[1 - index]),
			_binding(RenderingDevice.UNIFORM_TYPE_UNIFORM_BUFFER, 4, _terms),
		]
		for texture_index in SHADOW_TEXTURE_KEYS.size():
			inject.append(_binding(RenderingDevice.UNIFORM_TYPE_SAMPLER_WITH_TEXTURE, 5 + texture_index, inputs[2 + texture_index]))
		inject.append(_binding(RenderingDevice.UNIFORM_TYPE_SAMPLER_WITH_TEXTURE, 9, inputs[2 + SHADOW_TEXTURE_KEYS.size()]))
		inject.append_array(_clusters.bindings(false))
		_inject_sets.append(rd.uniform_set_create(inject, _shader[0], 0))
		var integrate: Array[RDUniform] = [
			_binding(RenderingDevice.UNIFORM_TYPE_UNIFORM_BUFFER, 0, parameters),
			_binding(RenderingDevice.UNIFORM_TYPE_SAMPLER_WITH_TEXTURE, 1, _media[index]),
			_binding(RenderingDevice.UNIFORM_TYPE_IMAGE, 2, volume),
		]
		_integrate_sets.append(rd.uniform_set_create(integrate, _shader[1], 0))
		if not _inject_sets.back().is_valid() or not _integrate_sets.back().is_valid():
			_free_sets(rd)
			return false
	_inputs = inputs
	return true

# FogVolume.MediumFor in Alloy, adapted to the camera and area inputs.
static func medium_for(fog_state: Dictionary, far_depth: float, eye_to_player: float) -> Vector4:
	var zoom := maxf(1.0, eye_to_player / 25.0)
	var start := float(fog_state.get("begin", 0.0)) * zoom
	var end := float(fog_state.get("end", 0.0)) * zoom
	var tau := -log(0.01)
	var haze := clampf(float(fog_state.get("haze", 0.0)), 0.0, 0.9)
	if not fog_state.get("enabled", false) or end <= 0.0:
		return Vector4(haze * tau / (maxf(far_depth, 150.0) * zoom), 0.0, 0.0, 1.0)
	end = maxf(end, 0.5)
	start = clampf(start, 0.0, end - 0.5)
	return Vector4(haze * tau / end, 2.0 * (1.0 - haze) * tau / (end - start), start, end)

func render(rd: RenderingDevice, header: String, sampler: RID, parameters: RID, roof: RID,
		projection: Projection, camera: Transform3D, depth: Vector3, state: Dictionary, has_rain: bool) -> bool:
	light_count = 0
	directional = false
	if not error.is_empty():
		return false
	if not camera.is_finite() or camera.basis.determinant() == 0.0 or projection.determinant() == 0.0 \
			or not depth.is_finite() or depth.x <= 0.0 or depth.z <= 0.0:
		_history_valid = false
		return false
	var tier: int = state.quality - 1
	var lights: PackedByteArray = state.lights
	var atlas: Dictionary = state.shadows.get("omni_atlas", {})
	var fog_state: Dictionary = state.fog_state
	var origin: Vector3 = state.origin
	if not origin.is_finite():
		origin = camera.origin
	var medium := medium_for(fog_state, depth.y, camera.origin.distance_to(origin))
	if medium.x <= 0.0 and medium.y <= 0.0 and not has_rain:
		_history_valid = false
		return false
	var sun_bytes: PackedByteArray = state.shadows.get("uniforms", PackedByteArray())
	var sun_share: Vector4 = fog_state.get("sun_share", Vector4.ZERO)
	var has_sun := sun_bytes.size() == 160 and sun_share.w > 0.0
	if _pipeline.size() != 2 and not _initialize(rd, header, sampler):
		if error.is_empty():
			error = "Shadowed atmosphere uniform allocation failed"
		return false
	if _grid != GRIDS[tier] and not _allocate(rd, GRIDS[tier]):
		error = "Shadowed atmosphere texture allocation failed"
		return false
	var inputs: Array[RID] = [parameters, roof]
	for key in SHADOW_TEXTURE_KEYS:
		inputs.append(state.shadows.get(key, roof))
	var omni: RID = atlas.get("atlas", RID())
	var rows: PackedByteArray = atlas.get("omni", PackedByteArray()) if omni.is_valid() else PackedByteArray()
	if _clusters.needs_resize(lights, fog_state):
		_free_sets(rd)
	if not _clusters.upload(rd, lights, rows, fog_state, projection, camera, state.get("viewport", Vector2i.ZERO), depth.y):
		error = _clusters.error
		return false
	light_count = _clusters.light_count
	inputs.append(omni if omni.is_valid() else roof)
	if not _bind(rd, inputs):
		error = "Shadowed atmosphere binding failed"
		return false

	# FogVolume.Prepare reprojects per cell with the previous grid's depth mapping.
	# A change in selected lamps does not invalidate the world's history.
	var temporal := clampf(float(fog_state.get("temporal", 0.9)), 0.0, 0.98)
	var sample_offset := jitter(_frame) if temporal > 0.0 else Vector3(0.0, 0.0, 0.5)
	var parity := float(1 + (_frame & 1)) if _history_valid and temporal > 0.0 else 0.0
	var matrix := _previous_vp
	var packed := PackedFloat32Array([0.0, 0.0, 0.0, 0.0])
	for column: Vector4 in [matrix.x, matrix.y, matrix.z, matrix.w]:
		packed.append_array(PackedFloat32Array([column.x, column.y, column.z, column.w]))
	var sky: Vector4 = fog_state.get("sky", Vector4.ZERO)
	var drift: Vector3 = fog_state.get("drift", Vector3.ZERO)
	var lamp_strength := clampf(float(fog_state.get("lamp_strength", 0.15)), 0.0, 4.0)
	var rain := float(state.get("rain", 0.0))
	var day_dim := float(fog_state.get("day_dim", 1.0))
	packed.append_array(PackedFloat32Array([
		_previous_near, _previous_inv_log, temporal, parity,
		light_count, sample_offset.x, sample_offset.y, sample_offset.z,
		medium.x, medium.y, medium.z, medium.w,
		origin.x, origin.y, origin.z, 15.0,
		origin.y, 0.08, 0.6, 1.0 / 16.0,
		drift.x, drift.y, drift.z, 0.4,
		sky.x, sky.y, sky.z, sky.w,
		lamp_strength, rain, 1.0, day_dim,
	]))
	if sun_bytes.size() != 160:
		sun_bytes.resize(160)
	var bytes := sun_bytes + packed.to_byte_array()
	var tile_mask: PackedByteArray = fog_state.get("tile_mask", PackedByteArray())
	if tile_mask.size() != 144:
		tile_mask.resize(144)
	bytes.append_array(tile_mask)
	if rd.buffer_update(_terms, 0, TERMS_BYTES, bytes) != OK:
		error = "Shadowed atmosphere uniform upload failed"
		return false
	var index := _frame % 2
	var groups := Vector2i(ceili(_grid.x / 8.0), ceili(_grid.y / 8.0))
	var list := rd.compute_list_begin()
	_clusters.dispatch(rd, list)
	rd.compute_list_bind_compute_pipeline(list, _pipeline[0])
	rd.compute_list_bind_uniform_set(list, _inject_sets[index], 0)
	rd.compute_list_dispatch(list, groups.x, groups.y, _grid.z)
	rd.compute_list_add_barrier(list)
	rd.compute_list_bind_compute_pipeline(list, _pipeline[1])
	rd.compute_list_bind_uniform_set(list, _integrate_sets[index], 0)
	rd.compute_list_dispatch(list, groups.x, groups.y, 1)
	rd.compute_list_end()
	_previous_vp = projection * Projection(camera.affine_inverse())
	_previous_near = depth.x
	_previous_inv_log = 1.0 / depth.z
	_history_valid = true
	_frame += 1
	builds += 1
	directional = has_sun
	return true

func release(rd: RenderingDevice) -> void:
	_free_sets(rd)
	_clusters.release(rd)
	for handle in _pipeline + _shader + _media + [_terms, volume]:
		if handle.is_valid():
			rd.free_rid(handle)


func invalidate_history() -> void:
	_history_valid = false
