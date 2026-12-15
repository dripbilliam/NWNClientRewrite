extends RefCounted
# NWNCX Alloy f95ec922b75d9b34d6577016e6deb6f0a8e84281
# DbLights.Admit/Adjust, AlloyLights.Upload/Build/FillDraw.
# Copyright (c) 2026 Michał Piasecki. MIT license in godot-client/native/CX-LICENSE.txt.
const ShaderCode = preload("res://systems/native_render/cx_fog_light_shader.gd")
const CLUSTERS := 32 * 18 * 24
const CAP := 64
const GROUP_SIZE := 64
const FRAME_BYTES := 112 # view + projection/Z + curve + pixel padding/count/shadow distance
const LAMP_BYTES := 32
const SHADOW_BYTES := 96
const CUBE_DIST := 30.0 # Shadows.CubeDist default
const INITIAL_LIGHTS := 256

var error := ""
var light_count := 0
var shadow_count := 0
var _shader := RID()
var _pipeline := RID()
var _build_set := RID()
var _lights := RID()
var _counts := RID()
var _indices := RID()
var _shadows := RID()
var _stats := RID()
var _capacity := 0
var _shadow_capacity := 0

# The native particle reader still uses its own admitted, linear-light packet.
# Alloy takes the authored world lights before finite particle/shadow selection.
# The display RGB stays signed until CxLightLinear in the fog walk.
static func stage(members: Dictionary, only_owner: int, curve: Vector3, atlas_available: bool,
		fog_state: Dictionary) -> PackedByteArray:
	var data := PackedFloat32Array()
	data.resize(FRAME_BYTES / 4 + members.size() * 8)
	# AlloyLights.LatchAtten
	data[20] = pow(curve.z, -2.2)
	data[21] = curve.x * curve.x * (pow(curve.y, -2.2) - data[20])
	var slots := {}
	var at := FRAME_BYTES / 4
	for id in members:
		var entry: Dictionary = members[id]
		if only_owner != 0 and entry.owner_id != only_owner:
			continue
		var lamp: Node3D = entry.light.get_ref()
		if not is_instance_valid(lamp) or not lamp.is_inside_tree():
			continue
		# A native draw-slot rejection hides only the Godot light. Its source
		# still owns visibility, including parent and tile cutaways.
		if not lamp.is_visible_in_tree():
			if lamp.get("native_admitted") != false:
				continue
			var parent: Node3D = entry.parent.get_ref() if entry.parent != null else null
			if is_instance_valid(parent) and not parent.is_visible_in_tree():
				continue
		var props: Dictionary = lamp.get_meta("native_model_light_properties", {})
		var radius := float(props.get("radius", 0.0))
		var multiplier := float(props.get("multiplier", 1.0))
		if radius <= 0.0 or radius >= 1000.0 or multiplier <= 0.0:
			continue
		var color: Array = props.get("color", [1.0, 1.0, 1.0])
		var rgb := Vector3(color[0], color[1], color[2])
		if rgb == Vector3.ZERO:
			continue
		var adjusted := radius * multiplier * curve.x
		var maxc := maxf(rgb.x, maxf(rgb.y, rgb.z))
		if maxc > 1.0:
			adjusted *= maxc
			rgb *= 1.0 / maxc # AlloyLights.OverbrightK at the default boost of zero
		var source: Node = entry.source.get_ref() if entry.source != null else null
		var ambient := bool(props.get("ambientonly", false)) or (is_instance_valid(source) and source.has_meta("native_tile_index"))
		var pos := lamp.global_position
		data[at] = pos.x
		data[at + 1] = pos.y
		data[at + 2] = pos.z
		data[at + 3] = adjusted
		data[at + 4] = rgb.x
		data[at + 5] = rgb.y
		data[at + 6] = rgb.z
		data[at + 7] = -2.0 if ambient else -1.0
		if atlas_available and not ambient and lamp is OmniLight3D and lamp.shadow_enabled \
				and minf(rgb.x, minf(rgb.y, rgb.z)) >= 0.0:
			var rid: int = ClassDB.class_call_static(&"NwnParticleShadowAtlas", &"light_resource_id", lamp)
			if rid != 0:
				slots[rid] = (at + 7) * 4
		at += 8
	fog_state["lamp_slots"] = slots
	if at * 4 == FRAME_BYTES:
		return PackedByteArray()
	data.resize(at)
	return data.to_byte_array()

func _binding(index: int, buffer: RID) -> RDUniform:
	var value := RDUniform.new()
	value.uniform_type = RenderingDevice.UNIFORM_TYPE_STORAGE_BUFFER
	value.binding = index
	value.add_id(buffer)
	return value

func bindings(build: bool) -> Array[RDUniform]:
	return [_binding(10, _lights), _binding(11, _counts), _binding(12, _indices),
		_binding(14, _stats) if build else _binding(13, _shadows)]

func _initialize(rd: RenderingDevice) -> bool:
	var source := RDShaderSource.new()
	source.source_compute = ShaderCode.BUILD
	var result := rd.shader_compile_spirv_from_source(source)
	if not result.compile_error_compute.is_empty():
		error = "Alloy fog cluster build: " + result.compile_error_compute
		return false
	_shader = rd.shader_create_from_spirv(result, "Alloy fog cluster build")
	if _shader.is_valid():
		_pipeline = rd.compute_pipeline_create(_shader)
	_counts = rd.storage_buffer_create(CLUSTERS * 3 * 4)
	_indices = rd.storage_buffer_create(CLUSTERS * CAP * 4)
	_stats = rd.storage_buffer_create(16, PackedInt32Array([0, 0, 0, 0]).to_byte_array())
	if not _pipeline.is_valid() or not _counts.is_valid() or not _indices.is_valid() or not _stats.is_valid():
		error = "Alloy fog cluster allocation failed"
		return false
	return true

func needs_resize(packet: PackedByteArray, fog_state: Dictionary) -> bool:
	var slots: Dictionary = fog_state.get("lamp_slots", {})
	return _capacity == 0 or packet.size() > FRAME_BYTES + _capacity * LAMP_BYTES or slots.size() > _shadow_capacity

func _allocate(rd: RenderingDevice, count: int, shadow_rows: int) -> bool:
	if not _pipeline.is_valid() and not _initialize(rd):
		return false
	if maxi(count, 1) > _capacity:
		if _build_set.is_valid() and rd.uniform_set_is_valid(_build_set):
			rd.free_rid(_build_set)
		if _lights.is_valid():
			rd.free_rid(_lights)
		_capacity = maxi(INITIAL_LIGHTS, count)
		_lights = rd.storage_buffer_create(FRAME_BYTES + _capacity * LAMP_BYTES)
		if _lights.is_valid():
			_build_set = rd.uniform_set_create(bindings(true), _shader, 0)
	if maxi(shadow_rows, 1) > _shadow_capacity:
		if _shadows.is_valid():
			rd.free_rid(_shadows)
		_shadow_capacity = maxi(4, shadow_rows)
		_shadows = rd.storage_buffer_create(_shadow_capacity * SHADOW_BYTES)
	if not _lights.is_valid() or not _build_set.is_valid() or not _shadows.is_valid():
		error = "Alloy fog light buffers or bindings unavailable"
		return false
	return true

# Godot supplies reverse-Z projection coefficients. Cluster depth spans the
# camera clip interval, independently of the volume's zoomed first slice.
func upload(rd: RenderingDevice, packet: PackedByteArray, rows: PackedByteArray, fog_state: Dictionary,
		projection: Projection, camera: Transform3D, viewport: Vector2i, far_z: float) -> bool:
	light_count = maxi(0, packet.size() - FRAME_BYTES) >> 5
	var slots: Dictionary = fog_state.get("lamp_slots", {})
	if not _allocate(rd, light_count, slots.size()):
		return false
	var view := Projection(camera.affine_inverse())
	var near_z := maxf(0.1, projection.w.z / (1.0 + projection.z.z))
	var header := PackedFloat32Array()
	for column: Vector4 in [view.x, view.y, view.z, view.w]:
		header.append_array(PackedFloat32Array([column.x, column.y, column.z, column.w]))
	header.append_array(PackedFloat32Array([projection.x.x, projection.y.y, near_z, far_z]))
	var bytes := header.to_byte_array()
	if light_count > 0:
		bytes.append_array(packet.slice(80))
	else:
		bytes.resize(FRAME_BYTES)
	bytes.encode_float(88, float(fog_state.get("day_dim", 1.0)))
	bytes.encode_float(92, 1.0 if viewport.x >= 32 and viewport.y >= 18 else 0.0)
	bytes.encode_float(96, 2.0 / maxi(1, viewport.x))
	bytes.encode_float(100, 2.0 / maxi(1, viewport.y))
	bytes.encode_float(104, light_count)
	bytes.encode_float(108, CUBE_DIST)
	# Match only the shadow sample by its renderer identity. A missing map
	# leaves the authored lamp's -1 slot in the light table.
	shadow_count = 0
	var shadow_data := PackedByteArray()
	for offset in range(0, rows.size() - SHADOW_BYTES + 1, SHADOW_BYTES):
		var rid := rows.decode_u64(offset)
		if not slots.has(rid):
			continue
		var address: int = slots[rid]
		if address < FRAME_BYTES or address + 4 > bytes.size():
			continue
		bytes.encode_float(address, shadow_count)
		shadow_data.append_array(rows.slice(offset + 8, offset + SHADOW_BYTES))
		shadow_count += 1
		shadow_data.resize(shadow_count * SHADOW_BYTES)
	if rd.buffer_update(_lights, 0, bytes.size(), bytes) != OK or (shadow_count > 0 and \
			rd.buffer_update(_shadows, 0, shadow_data.size(), shadow_data) != OK):
		error = "Alloy fog light upload failed"
		return false
	return true

func dispatch(rd: RenderingDevice, list: int) -> void:
	rd.compute_list_bind_compute_pipeline(list, _pipeline)
	rd.compute_list_bind_uniform_set(list, _build_set, 0)
	rd.compute_list_dispatch(list, CLUSTERS / GROUP_SIZE, 1, 1)
	rd.compute_list_add_barrier(list)

func release(rd: RenderingDevice) -> void:
	if _build_set.is_valid() and rd.uniform_set_is_valid(_build_set):
		rd.free_rid(_build_set)
	for handle in [_pipeline, _shader, _lights, _counts, _indices, _shadows, _stats]:
		if handle.is_valid():
			rd.free_rid(handle)
