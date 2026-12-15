extends RefCounted

const Geometry := preload("res://systems/native_render/native_grass_geometry.gd")
const Source := preload("res://systems/native_render/native_grass_source.gd")
const Timing := preload("res://systems/native_render/frame_profile.gd")

class GrassSurface extends RefCounted:
	var bin_key: Vector2i
	var material_id: int
	var material_slot: int
	var _native_position_data: Variant = PackedVector3Array()
	var vertex_count := 0
	var position_revision := 0
	var staged_position_revision := -1
	var native_positions: PackedVector3Array:
		get:
			if _native_position_data is PackedByteArray:
				_native_position_data = _native_position_data.to_vector3_array()
			return _native_position_data
		set(value):
			_native_position_data = value
			vertex_count = value.size()
			position_revision += 1
	var vertex_upload_bytes: PackedByteArray
	var wind_positions_unchanged := false
	var arrays: Array
	var array_format := 0
	var attenuation: float

	func packed_native_positions() -> PackedByteArray:
		if not _native_position_data is PackedByteArray:
			_native_position_data = native_positions.to_byte_array()
		return _native_position_data

	func retain_advanced_positions(positions: PackedByteArray) -> void:
		_native_position_data = positions
		position_revision += 1

	func stage_upload_positions(positions: PackedVector3Array) -> void:
		arrays[Mesh.ARRAY_VERTEX] = positions
		staged_position_revision = position_revision

class ResidentBin extends RefCounted:
	var surfaces: Dictionary
	var grid_center: Vector2
	var wind_surfaces: Array[GrassSurface] = []

var _bins: Dictionary
var _materials: Dictionary
var _material_ids: Array[int]
var _material_slots: Dictionary
var _centers: Dictionary
var _resident: Dictionary
var _residency_far_squared := Geometry.DEFAULT_FAR_SQUARED
var _sealed_source := false
var _density_scale := 1.0
var _deformation := false
var _view_residents: Array
var _view_visible: Array
var _view_eye: Vector3
var _view_radius: float
var _view_far: float
var _view_mode := Geometry.DISABLED
var _view_sorted := false
var _plan_ready := false
var _plan_wind_groups: Array[Array] = []
var _plan_attenuations := PackedFloat32Array()
var _plan_draw: Array[GrassSurface] = []
var _native_residents: PackedByteArray
var _native_residents_current := false

# The caller publishes a complete authored generation. Residency belongs to
# that generation even while the option is disabled.
func configure(bins: Dictionary, materials: Dictionary, sealed_source: bool = false) -> void:
	_clear_plan()
	_sealed_source = sealed_source
	_bins = bins
	_materials = materials
	_material_ids.assign(materials.keys())
	_material_ids.sort()
	_material_slots.clear()
	for slot in _material_ids.size():
		_material_slots[_material_ids[slot]] = slot
	_centers.clear()
	for key in bins:
		var bounds: AABB = bins[key].bounds
		_centers[key] = (bounds.position + bounds.end) * 0.5
	_resident.clear()
	_native_residents.clear()
	_native_residents_current = false
	_residency_far_squared = Geometry.DEFAULT_FAR_SQUARED

func set_geometry_controls(density_scale: float, deformation: bool) -> void:
	# Once a bin has deformation attributes, keep using that same layout
	# until area retirement. Removing a player's influence needs no rebake.
	if density_scale == _density_scale and (_deformation or not deformation):
		return
	_density_scale = density_scale
	_deformation = _deformation or deformation
	_clear_plan()
	_resident.clear()
	_native_residents_current = false

func residency_far_squared() -> float:
	return _residency_far_squared

func surface_resident(surface: GrassSurface) -> bool:
	var bin: ResidentBin = _resident.get(surface.bin_key)
	return bin != null and bin.surfaces.get(surface.material_id) == surface

func _clear_plan() -> void:
	_view_residents = []
	_view_visible = []
	_plan_ready = false
	_plan_wind_groups.clear()
	_plan_attenuations.clear()
	_plan_draw = []

func _replay_plan(mode: int, animate_surface: Callable) -> Array[GrassSurface]:
	for index in _plan_wind_groups.size():
		var surfaces := _plan_wind_groups[index]
		if animate_surface.is_valid():
			for surface: GrassSurface in surfaces:
				animate_surface.call(surface, mode)
		var attenuation := _plan_attenuations[index]
		if attenuation != 0.0:
			for surface: GrassSurface in surfaces:
				if surface.attenuation != attenuation:
					surface.attenuation = attenuation
	Timing.count("count_stock_grass_draw_plan_reused", 1)
	Timing.count("count_stock_grass_plan_resident_visits_avoided", _view_residents.size())
	Timing.count("count_stock_grass_plan_visible_visits_avoided", _view_visible.size())
	return _plan_draw

func _apply_native_residency(plan: Dictionary) -> void:
	var encoded: PackedByteArray = plan.resident
	if _native_residents_current and encoded == _native_residents:
		Timing.count("count_stock_grass_native_residency_reused", 1)
		return
	var keys: Array[Vector2i] = plan.bin_keys
	var present: Dictionary = {}
	for index in encoded.size() >> 2:
		var key := keys[encoded.decode_s32(index << 2)]
		present[key] = true
		if not _resident.has(key):
			_resident[key] = _build_bin(key, _bins[key])
	for key in _resident.keys():
		if not present.has(key):
			_resident.erase(key)
	_native_residents = encoded
	_native_residents_current = true

# These arrays follow separate stock BSP walks. The distance walk builds or
# retires geometry. The visible walk controls which resident bins are drawn.
func prepare_frame(resident_candidates: Array, visible_draw_bins: Array, eye: Vector3,
		far_squared: float, mode: int, sort_xy: bool, animate_surface: Callable = Callable(),
		native_plan: Variant = null) -> Array[GrassSurface]:
	var draw: Array[GrassSurface] = []
	if mode == Geometry.DISABLED:
		if not _view_residents.is_empty() or not _view_visible.is_empty() or _plan_ready:
			_clear_plan()
		return draw
	var far := Geometry.f32(clampf(far_squared, Geometry.MIN_FAR_SQUARED, Geometry.MAX_FAR_SQUARED))
	# Only cache a repeated immutable view within the receiver's sealed area.
	# Changing views keep the ordinary walk and allocate no replay groups.
	var repeated := false
	if _sealed_source and resident_candidates.is_read_only() and visible_draw_bins.is_read_only():
		repeated = is_same(resident_candidates, _view_residents) and is_same(visible_draw_bins, _view_visible) \
			and eye == _view_eye and far == _view_far and _residency_far_squared == _view_radius \
			and mode == _view_mode and sort_xy == _view_sorted
		if repeated and _plan_ready:
			return _replay_plan(mode, animate_surface)
		if not repeated:
			if _plan_ready:
				_clear_plan()
			_view_residents = resident_candidates
			_view_visible = visible_draw_bins
			_view_eye = eye
			_view_radius = _residency_far_squared
			_view_far = far
			_view_mode = mode
			_view_sorted = sort_xy
	elif _plan_ready or not _view_residents.is_empty() or not _view_visible.is_empty():
		_clear_plan()
	var use_native_plan := _sealed_source and native_plan != null and not repeated
	var distance_by_bin: Dictionary = {}
	var active_rows: PackedByteArray
	var active_keys: Array[Vector2i]
	if use_native_plan:
		_apply_native_residency(native_plan)
		active_rows = native_plan.visible
		active_keys = native_plan.bin_keys
		Timing.count("count_stock_grass_native_draw_plan", 1)
		# All full visible entries came from this generation's authored bins.
		if not _material_ids.is_empty() and not visible_draw_bins.is_empty():
			_residency_far_squared = far
	else:
		_native_residents_current = false
		for key in resident_candidates:
			if distance_by_bin.has(key) or not _bins.has(key):
				continue
			var distance := eye.distance_squared_to(_centers[key])
			if distance >= _residency_far_squared:
				continue
			distance_by_bin[key] = distance
			if not _resident.has(key):
				_resident[key] = _build_bin(key, _bins[key])
		for key in _resident.keys():
			if not distance_by_bin.has(key):
				_resident.erase(key)
	var visible: Array[Vector2i] = []
	var sort_distances := PackedFloat64Array()
	var draw_order: Array[int] = []
	var eye_xy := Vector2(eye.x, eye.y)
	var draw_index: Dictionary = {}
	var draw_count := (active_rows.size() >> 3) if use_native_plan else visible_draw_bins.size()
	for index in draw_count:
		var offset := index << 3
		var key: Vector2i = active_keys[active_rows.decode_s32(offset)] if use_native_plan else visible_draw_bins[index]
		if not use_native_plan:
			if not _bins.has(key):
				continue
			# An authored visible bin can advance the next radius even if
			# its geometry is not resident this frame.
			if not _material_ids.is_empty():
				_residency_far_squared = far
		var bin: ResidentBin = _resident.get(key)
		if bin == null:
			continue
		var surfaces := bin.wind_surfaces
		if animate_surface.is_valid():
			for surface: GrassSurface in surfaces:
				animate_surface.call(surface, mode)
		var distance: float = active_rows.decode_float(offset + 4) if use_native_plan else distance_by_bin[key]
		var attenuation := Geometry.attenuation(distance, far)
		if repeated:
			_plan_wind_groups.append(surfaces)
			_plan_attenuations.append(attenuation)
		if attenuation == 0.0:
			continue
		if sort_xy:
			draw_index[key] = visible.size()
			draw_order.append(visible.size())
			sort_distances.append(bin.grid_center.distance_squared_to(eye_xy))
		for surface: GrassSurface in surfaces:
			surface.attenuation = attenuation
		visible.append(key)
	if sort_xy:
		draw_order.sort_custom(func(left: int, right: int) -> bool:
			var left_distance := sort_distances[left]
			var right_distance := sort_distances[right]
			if left_distance == right_distance:
				return draw_index[visible[left]] < draw_index[visible[right]]
			return left_distance > right_distance)
	if _material_ids.size() == 1:
		for index in visible.size():
			var bin: ResidentBin = _resident[visible[draw_order[index] if sort_xy else index]]
			draw.append_array(bin.wind_surfaces)
	elif not _material_ids.is_empty():
		var by_material: Array[Array] = []
		for id in _material_ids:
			by_material.append([])
		for index in visible.size():
			var bin: ResidentBin = _resident[visible[draw_order[index] if sort_xy else index]]
			for surface: GrassSurface in bin.wind_surfaces:
				by_material[surface.material_slot].append(surface)
		for surfaces in by_material:
			draw.append_array(surfaces)
	if repeated:
		if _residency_far_squared == _view_radius:
			draw.make_read_only()
			_plan_draw = draw
			_plan_ready = true
		else:
			_clear_plan()
	return draw

func _build_bin(key: Vector2i, bin: Dictionary) -> ResidentBin:
	var result := ResidentBin.new()
	result.grid_center = (Vector2(key) + Vector2(0.5, 0.5)) * Source.BIN_SIZE
	for id in bin.materials:
		if not _materials.has(id):
			continue
		var geometry := Source.build_blades(bin.materials[id], _materials[id], _density_scale, _deformation)
		if geometry.native_positions.is_empty():
			continue
		var surface := GrassSurface.new()
		surface.bin_key = key
		surface.material_id = id
		surface.material_slot = _material_slots[id]
		surface.native_positions = geometry.native_positions
		surface.arrays = geometry.arrays
		surface.array_format = Source.DEFORMATION_FORMAT if _deformation else 0
		surface.staged_position_revision = surface.position_revision
		result.surfaces[id] = surface
		result.wind_surfaces.append(surface)
	# Geometry replacement retires the whole bin. Keep the authored order
	# for wind but allow each retained surface to advance independently.
	result.wind_surfaces.make_read_only()
	return result
