extends Node3D

const AreaStream := preload("res://systems/native_render/area_stream.gd")
const Timing := preload("res://systems/native_render/frame_profile.gd")
const Bins := preload("res://systems/native_render/native_grass_bins.gd")
const SceneBins := preload("res://systems/native_render/native_grass_scene_bins.gd")
const Geometry := preload("res://systems/native_render/native_grass_geometry.gd")
const Source := preload("res://systems/native_render/native_grass_source.gd")
const GrassMaterial := preload("res://systems/native_render/native_grass_material.gd")
const Legacy := preload("res://systems/native_render/native_stock_legacy_grass_light.gd")
const Bsp := preload("res://systems/native_render/visibility/bsp_collector.gd")
const ORDER_METHOD := &"instance_geometry_set_stock_transparent_order"
const GRASS_ORDER_METHOD := &"nwn_stock_grass_set_order"
const GRASS_PHASE := 1
const FLOAT32_POSITION_BYTES := 12
const PARTING_RADIUS := 1.0
const MAX_PARTING_ROOTS := 4

var _terrain: WeakRef
var _generation := -1
var _scene_bins: SceneBins
var _bins: Bins
var _materials: Dictionary
var _legacy_materials: Dictionary
var _legacy_program: Shader
var _legacy_lights: Legacy.Early
var _legacy_uncolored := false
var _draws: Dictionary
var _lighting: Dictionary
var _order_method: StringName
var _density_scale := 1.0
var _wind_scale := 1.0
var _parting_roots: PackedVector4Array
var _parting_count := 0
var _custom_target := false
var custom_frame := -1
var custom_surfaces: Array = []

static func renderer_available() -> bool:
	return RenderingServer.get_rendering_device() != null and RenderingServer.get_current_rendering_method() == "forward_plus"

static func exact_sort_available() -> bool:
	return renderer_available() and _select_order_method() != &""

static func _select_order_method() -> StringName:
	if RenderingServer.has_method(GRASS_ORDER_METHOD):
		return GRASS_ORDER_METHOD
	return ORDER_METHOD if RenderingServer.has_method(ORDER_METHOD) else &""

func bind(terrain: AreaStream, atlases: Dictionary, baked: bool, replacement_source: Dictionary = {}) -> bool:
	if _terrain != null or not is_inside_tree() or not is_instance_valid(terrain) or not renderer_available():
		return false
	var source := replacement_source if not replacement_source.is_empty() else terrain.stock_grass_source()
	if source.is_empty() or int(source.get("generation", -1)) != terrain.generation:
		return false
	var materials := {}
	for id: int in source.materials:
		var atlas: Variant = atlases.get(id)
		if not atlas is Texture2D:
			return false
		materials[id] = GrassMaterial.create(atlas, source.materials[id], baked)
	var topology := terrain.stock_scene_bsp()
	if topology == null:
		return false
	var scene_bins := SceneBins.new()
	if not scene_bins.configure(source.bins, terrain.definition.width, terrain.definition.height, topology):
		return false
	_order_method = _select_order_method()
	_custom_target = is_instance_valid(get_tree().get("_custom_renderer"))
	_terrain = weakref(terrain)
	_generation = source.generation
	_scene_bins = scene_bins
	_bins = Bins.new()
	# stock_grass_source() publishes the sealed terrain generation.
	_bins.configure(source.bins, source.materials, true)
	_materials = materials
	_legacy_uncolored = source.get("stock_legacy_grass_uncolored", false)
	return true

func _current() -> bool:
	var terrain: AreaStream = _terrain.get_ref() if _terrain != null else null
	return is_instance_valid(terrain) and not terrain.closed and terrain.generation == _generation

func set_legacy_lighting(program: Shader, lights: Legacy.Early) -> bool:
	if program != null and (not _current() or not _legacy_uncolored or lights == null or not lights.ready):
		return false
	if program == _legacy_program and lights == _legacy_lights:
		return true
	var variants := {}
	if program != null:
		for id: int in _materials:
			var material := Legacy.receiver(_materials[id], program, lights)
			if material == null:
				return false
			GrassMaterial.set_deformation(material, _wind_scale, _parting_roots, _parting_count)
			variants[id] = material
	_legacy_materials = variants
	_legacy_program = program
	_legacy_lights = lights if program != null else null
	for row: Dictionary in _draws.values():
		var id: int = row.surface.material_id
		row.instance.material_override = _legacy_materials.get(id, _materials[id])
	return true

func set_enhancements(density_scale: float, wind_scale: float, world_roots: PackedVector3Array) -> void:
	_density_scale = density_scale
	var roots := PackedVector4Array()
	for point in world_roots:
		if point.is_finite():
			var local := to_local(point)
			roots.append(Vector4(local.x, local.y, local.z, PARTING_RADIUS))
			if roots.size() == MAX_PARTING_ROOTS:
				break
	var count := roots.size()
	_bins.set_geometry_controls(density_scale, wind_scale != 1.0 or count > 0)
	if count > 0:
		roots.resize(MAX_PARTING_ROOTS)
	if wind_scale == _wind_scale and roots == _parting_roots:
		return
	_wind_scale = wind_scale
	_parting_roots = roots
	_parting_count = count
	for material: ShaderMaterial in _materials.values():
		GrassMaterial.set_deformation(material, wind_scale, roots, count)
	for material: ShaderMaterial in _legacy_materials.values():
		GrassMaterial.set_deformation(material, wind_scale, roots, count)

func publish(camera: Dictionary, lighting: Dictionary, far_squared: float, mode: int, sort_xy: bool,
		animate: Callable = Callable(), capture_ambient: bool = false, capture_draw_rows: bool = true) -> Dictionary:
	if not _current():
		close()
		return {"available": false, "reason": "area-retired"}
	if mode == Geometry.DISABLED or _density_scale == 0.0:
		var draws := _apply([], null, capture_draw_rows)
		var result := {"available": true, "draw_count": 0}
		if capture_draw_rows:
			result.draws = draws
		if capture_ambient and _legacy_program == null:
			var rows: Array = []
			rows.make_read_only()
			result.ambient_rows = rows
		return result
	var began := Timing.begin()
	var projection := Bsp.camera_planes(camera)
	Timing.finish("stock_grass_planes_ms", began)
	if not projection.available or mode not in [Geometry.FAST, Geometry.FULL]:
		_apply([])
		return {"available": false, "reason": "grass-view-unavailable"}
	var position: Array = camera.position
	began = Timing.begin()
	var admission := _scene_bins.collect(position, projection.planes, _bins.residency_far_squared(), true)
	Timing.finish("stock_grass_bsp_ms", began)
	if not admission.available:
		_apply([])
		return admission
	if _legacy_program == null and lighting != _lighting:
		for material: ShaderMaterial in _materials.values():
			GrassMaterial.set_lighting(material, lighting)
		_lighting = lighting.duplicate()
	var eye := Vector3(position[0], position[1], position[2])
	var advance := _advance_surface.bind(animate) if animate.is_valid() else Callable()
	began = Timing.begin()
	var surfaces := _bins.prepare_frame(admission.resident_candidates, admission.visible, eye, far_squared,
		mode, sort_xy and _order_method != &"", advance, admission.get("plan"))
	Timing.finish("stock_grass_bins_inclusive_ms", began)
	Timing.count("count_stock_grass_resident_candidates", admission.resident_candidates.size())
	Timing.count("count_stock_grass_visible_bins", admission.visible.size())
	Timing.count("count_stock_grass_draw_surfaces", surfaces.size())
	var ambient_rows: Variant = [] if capture_ambient and _legacy_program == null else null
	began = Timing.begin()
	var draws := _apply(surfaces, ambient_rows, capture_draw_rows)
	Timing.finish("stock_grass_apply_ms", began)
	var draw_count := surfaces.size()
	var result := {"available": true, "draw_count": draw_count, "resident_candidates": admission.resident_candidates.size(),
		"visible_bins": admission.visible.size()}
	if capture_draw_rows:
		result.draws = draws
	if ambient_rows != null and ambient_rows.size() == draw_count:
		ambient_rows.make_read_only()
		result.ambient_rows = ambient_rows
	return result

func _apply(surfaces: Array, ambient_rows: Variant = null, capture_draw_rows: bool = true) -> Array:
	var rendered := {}
	var order := []
	for ordinal in surfaces.size():
		var surface: Bins.GrassSurface = surfaces[ordinal]
		var key := Vector3i(surface.bin_key.x, surface.bin_key.y, surface.material_id)
		var row: Dictionary = _draws.get(key, {})
		if row.is_empty() or row.surface != surface:
			if not row.is_empty():
				_withdraw(row.instance)
			row = _publish_mesh(surface)
			_draws[key] = row
		var instance: MeshInstance3D = row.instance
		if row.ordinal != ordinal and _order_method != &"":
			if _order_method == GRASS_ORDER_METHOD:
				RenderingServer.call(GRASS_ORDER_METHOD, instance.get_instance(), ordinal)
			else:
				RenderingServer.call(ORDER_METHOD, instance.get_instance(), GRASS_PHASE, ordinal)
			row.ordinal = ordinal
		if row.alpha != surface.attenuation:
			instance.set_instance_shader_parameter(&"distance_alpha", surface.attenuation)
			row.alpha = surface.attenuation
		# Keep the mesh's own visibility separate from an ancestor's draw gate.
		if not row.get("local_visible", false):
			row.local_visible = true
			instance.show()
		rendered[key] = true
		if capture_draw_rows:
			order.append({"material": surface.material_id, "bin": surface.bin_key, "ordinal": ordinal,
				"alpha": surface.attenuation, "vertices": surface.vertex_count})
		if ambient_rows != null and _order_method != &"":
			var ambient := _ambient_row(instance, _materials[surface.material_id], ordinal)
			if not ambient.is_empty():
				ambient_rows.append(ambient)
	for key: Vector3i in _draws.keys():
		if rendered.has(key):
			continue
		var row: Dictionary = _draws[key]
		if _bins.surface_resident(row.surface):
			if row.get("local_visible", true):
				row.local_visible = false
				row.instance.hide()
		else:
			_withdraw(row.instance)
			_draws.erase(key)
	# Retain the visible draw order only for the custom pass. _draws also
	# contains resident bins that were excluded by this camera's BSP walk.
	if _custom_target:
		custom_surfaces = surfaces
		custom_frame = Engine.get_process_frames()
	return order

# The existing Grass walk owns these exact ordinary alpha draws. AO uses
# the physical endpoints, preserving the one early draw per retained bin.
static func _ambient_row(instance: MeshInstance3D, expected: ShaderMaterial, ordinal: int) -> Dictionary:
	if (not is_instance_valid(instance) or not instance.is_visible_in_tree() or ordinal < 0
		or not is_instance_valid(expected) or expected.shader != GrassMaterial.Program or expected.next_pass != null
		or instance.material_override != expected or instance.material_overlay != null or instance.mesh == null
		or instance.mesh.get_surface_count() != 1 or instance.get_active_material(0) != expected):
		return {}
	var cutoff: Variant = expected.get_shader_parameter(&"alpha_minimum")
	if cutoff != null and cutoff != 0.2:
		return {}
	var geometry := instance.get_instance()
	var mesh := instance.mesh.get_rid()
	var material := expected.get_rid()
	if not geometry.is_valid() or not mesh.is_valid() or not material.is_valid():
		return {}
	var row := {"instance": instance.get_instance_id(), "geometry": geometry, "mesh": mesh,
		"material": material, "ordinal": ordinal}
	row.make_read_only()
	return row

func _advance_surface(surface: Bins.GrassSurface, mode: int, animate: Callable) -> void:
	var before_revision := surface.position_revision
	surface.wind_positions_unchanged = false
	var began := Timing.begin()
	var advanced: bool = animate.call(surface, mode)
	Timing.finish("stock_grass_wind_ms", began)
	var unchanged := surface.wind_positions_unchanged and surface.position_revision == before_revision
	var upload := surface.vertex_upload_bytes
	surface.wind_positions_unchanged = false
	surface.vertex_upload_bytes = PackedByteArray()
	if not advanced:
		return
	if not unchanged and surface.position_revision == before_revision:
		# The ordinary GDS wind callback mutates positions in place.
		surface.position_revision += 1
	Timing.count("count_stock_grass_animated_vertices", surface.vertex_count)
	began = Timing.begin()
	var vertex_count := surface.vertex_count
	var key := Vector3i(surface.bin_key.x, surface.bin_key.y, surface.material_id)
	var row: Variant = _draws.get(key)
	var mesh: ArrayMesh
	var packed_layout := false
	if row != null and row.get("surface") == surface:
		var instance: MeshInstance3D = row.instance
		if is_instance_valid(instance):
			mesh = instance.mesh as ArrayMesh
			if mesh == null:
				_withdraw(instance)
		if mesh == null:
			_draws.erase(key)
		packed_layout = mesh != null and mesh == row.mesh and row.vertex_count == vertex_count \
			and row.vertex_stride == FLOAT32_POSITION_BYTES
	if unchanged and upload.is_empty() and packed_layout and row.position_revision == surface.position_revision:
		Timing.count("count_stock_grass_uploads_avoided", 1)
		Timing.count("count_stock_grass_upload_vertices_avoided", vertex_count)
		Timing.finish("stock_grass_upload_ms", began)
		return
	if packed_layout and not upload.is_empty() and upload.size() == vertex_count * FLOAT32_POSITION_BYTES:
		# This resident mesh owns its current render vertices. The native positions
		# remain authoritative for the next wind step, and arrays stage new meshes.
		mesh.surface_update_vertex_region(0, 0, upload)
		row.position_revision = surface.position_revision
		Timing.count("count_stock_grass_uploaded_vertices", vertex_count)
	else:
		var positions := Source.positions_for_upload(surface.native_positions) if upload.is_empty() else upload.to_vector3_array()
		surface.stage_upload_positions(positions)
		if mesh != null and (packed_layout or (mesh.get_surface_count() == 1 and mesh.surface_get_array_len(0) == positions.size()
				and RenderingServer.mesh_surface_get_format_vertex_stride(mesh.surface_get_format(0), positions.size()) == FLOAT32_POSITION_BYTES)):
			mesh.surface_update_vertex_region(0, 0, positions.to_byte_array() if upload.is_empty() else upload)
			if packed_layout:
				row.position_revision = surface.position_revision
			Timing.count("count_stock_grass_uploaded_vertices", positions.size())
	Timing.finish("stock_grass_upload_ms", began)

func _publish_mesh(surface: Bins.GrassSurface) -> Dictionary:
	Timing.count("count_stock_grass_mesh_builds", 1)
	if surface.staged_position_revision != surface.position_revision:
		surface.stage_upload_positions(Source.positions_for_upload(surface.native_positions))
	var mesh := ArrayMesh.new()
	mesh.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, surface.arrays, [], {},
		Mesh.ARRAY_FLAG_USE_DYNAMIC_UPDATE | surface.array_format)
	var instance := MeshInstance3D.new()
	instance.hide()
	instance.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	# Normal Forward+ sorts these small transparent meshes using their own
	# geometry instead of the area origin shared by all grass instances.
	if _order_method == &"":
		instance.sorting_use_aabb_center = true
	if surface.array_format != 0:
		instance.extra_cull_margin = 1.0
	instance.mesh = mesh
	instance.material_override = _legacy_materials.get(surface.material_id, _materials[surface.material_id])
	add_child(instance)
	var vertex_count := surface.vertex_count
	var vertex_stride := RenderingServer.mesh_surface_get_format_vertex_stride(
		mesh.surface_get_format(0), vertex_count) if mesh.get_surface_count() == 1 else 0
	return {"surface": surface, "instance": instance, "mesh": mesh, "vertex_count": vertex_count,
		"vertex_stride": vertex_stride, "position_revision": surface.position_revision, "ordinal": -1, "alpha": -1.0,
		"local_visible": false}

func _withdraw(instance: MeshInstance3D) -> void:
	instance.hide()
	instance.queue_free()

func close() -> void:
	custom_frame = -1
	custom_surfaces = []
	for row: Dictionary in _draws.values():
		_withdraw(row.instance)
	_draws.clear()
	_legacy_materials.clear()
	_legacy_program = null
	_legacy_lights = null
	_legacy_uncolored = false
	_materials.clear()
	_lighting.clear()
	_scene_bins = null
	_bins = null
	_terrain = null
	_generation = -1

func _exit_tree() -> void:
	close()
