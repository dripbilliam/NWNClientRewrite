extends Node3D

const Draw := preload("res://systems/native_render/native_grass_draw_receiver.gd")
const Timing := preload("res://systems/native_render/frame_profile.gd")
const Geometry := preload("res://systems/native_render/native_grass_geometry.gd")
const CameraBoundary := preload("res://systems/native_render/visibility/camera_boundary.gd")
const Tangents := preload("res://systems/native_render/visibility/camera_tangent_words.gd")
const LightScene := preload("res://systems/native_render/native_stock_vertex_scene.gd")
const Wind := preload("res://systems/native_render/scene_point_wind.gd")
const Legacy := preload("res://systems/native_render/native_stock_legacy_grass_light.gd")
const LegacyRuntime := preload("res://systems/native_render/native_stock_legacy_lighting_runtime.gd")

var _world: WeakRef
var _generation := -1
var _area := -1
var _terrain_generation := -1
var _terrain_owner_id := 0
var _atlas_jobs: Dictionary
var _atlases: Dictionary
var _source_ready := false
var _source_failed := false
var _draw: Draw
var _boundary: CameraBoundary
var _camera_ids: Array
var _scope: Dictionary
var _frame := -1
var _wind_ready := false
var _legacy_frame := -1
var _restored_legacy := false
var _enhanced_resume: Callable
var _enhanced_resume_pool: WeakRef

func watch(world) -> bool:
	if _world != null or not is_instance_valid(world) or not is_instance_valid(world.terrain) or not Draw.renderer_available():
		return false
	_world = weakref(world)
	_generation = world.generation
	_area = world.area_id
	_terrain_generation = world.terrain.generation
	_terrain_owner_id = world.terrain.get_instance_id()
	world.terrain.definition_ready.connect(_definition_ready)
	world.terrain.assets.completed.connect(_complete_atlas)
	if not world.terrain.definition.is_empty():
		_definition_ready(world.terrain.definition)
	return true

func _current_world():
	var world: Variant = _world.get_ref() if _world != null else null
	if not is_instance_valid(world) or world.closed or world.retiring or world.generation != _generation or world.area_id != _area:
		return null
	return world if is_instance_valid(world.terrain) and world.terrain.generation == _terrain_generation else null

func stock_opaque_pass_absent(owner: Node3D) -> bool:
	if (not is_instance_valid(owner) or _current_world() != owner or not _source_ready or _source_failed
		or not _atlas_jobs.is_empty() or is_instance_valid(_draw)):
		return false
	var terrain: Node3D = owner.terrain
	if terrain.get_instance_id() != _terrain_owner_id or not terrain.done or terrain.failed_tiles != 0:
		return false
	var expected_tiles: Variant = terrain.definition.get("tiles")
	if not expected_tiles is Array or terrain.instances.size() != expected_tiles.size():
		return false
	# The source seals only after all requested tile/model registrations complete.
	var source: Dictionary = terrain.stock_grass_source()
	return (source.get("generation") == _terrain_generation and source.get("bins") is Dictionary
		and source.bins.is_empty())

func stage_development_terrain_grass(source: Dictionary) -> Dictionary:
	var world: Variant = _current_world()
	if world == null or not _source_ready or _source_failed or not _atlas_jobs.is_empty(): return {}
	if source.bins.is_empty(): return {"replacement": null}
	var draw := Draw.new()
	draw.hide()
	add_child(draw)
	if not draw.bind(world.terrain, _atlases, false, source):
		draw.free()
		return {}
	return {"replacement": draw}

func commit_development_terrain_grass(prepared: Dictionary) -> void:
	_cancel_enhanced_resume()
	_restored_legacy = false
	_legacy_frame = -1
	if is_instance_valid(_draw):
		_draw.hide()
		_draw.close()
		_draw.queue_free()
	_draw = prepared.replacement
	if is_instance_valid(_draw): _draw.show()

func _definition_ready(definition: Dictionary) -> void:
	var world: Variant = _current_world()
	if world == null or _source_ready or _source_failed:
		return
	_source_ready = true
	var requests := {}
	for id: int in definition.grass_materials:
		var name := str(definition.grass_materials[id].texture).to_lower()
		if not requests.has(name):
			var location: Dictionary = world.catalog.raster_location(name)
			if location.is_empty():
				_source_failed = true
				return
			var job: int = world.terrain.assets.request(name, int(location.type), "raster")
			if job < 0:
				_source_failed = true
				return
			requests[name] = job
			_atlas_jobs[job] = []
		_atlas_jobs[requests[name]].append(id)

func _complete_atlas(id: int, result: Dictionary) -> void:
	var world: Variant = _current_world()
	if world == null or not _atlas_jobs.has(id):
		return
	var material_ids: Array = _atlas_jobs[id]
	_atlas_jobs.erase(id)
	if _source_failed or not str(result.error).is_empty():
		_source_failed = true
		return
	var texture: Texture2D = world.pool.texture(result)
	if texture == null:
		_source_failed = true
		return
	for material_id: int in material_ids:
		_atlases[material_id] = texture

func _guard(scope: Dictionary, frame: int, occurrence: int) -> bool:
	return occurrence == 0 and frame == _frame and scope == _scope and _current_world() != null

func _capture(camera: Camera3D, controller: Node, clock: RefCounted, tangents: Tangents, world_id: int) -> Dictionary:
	if not is_instance_valid(controller.follow_state) or not is_instance_valid(clock.services):
		return {}
	var scope := {"connection": clock.connection, "generation": _generation, "area_id": _area, "world_id": world_id}
	var ids := [camera.get_instance_id(), controller.follow_state.get_instance_id(), clock.services.get_instance_id(),
		tangents.get_instance_id(), clock.connection]
	if _boundary == null or ids != _camera_ids:
		if _boundary != null:
			_boundary.close()
		_boundary = CameraBoundary.new()
		var binding := _boundary.bind(camera, controller, clock, scope, _guard, tangents,
			not Draw.exact_sort_available(), is_instance_valid(_draw) and _draw._custom_target)
		if not binding.available:
			_boundary = null
			return binding
		_camera_ids = ids
	_scope = scope
	_frame = clock.current_frame
	return _boundary.capture(scope, _frame, 0)

func present(camera: Camera3D, controller: Node, clock: RefCounted, tangents: Tangents,
		mode: int, far_squared: float, sorted: bool, animating: bool, legacy: LegacyRuntime = null,
		stock_ambient_frame: int = -1, capture_draw_rows: bool = true,
		enhancements: Dictionary = {}) -> Dictionary:
	_cancel_enhanced_resume()
	var restoring := _restored_legacy
	_restored_legacy = false
	_legacy_frame = -1
	var world: Variant = _current_world()
	if world == null or _source_failed:
		return _unavailable("source-retired")
	if not _source_ready or not _atlas_jobs.is_empty() or not world.terrain.done:
		return _unavailable("asset-publication-pending")
	var began := Timing.begin()
	var source: Dictionary = world.terrain.stock_grass_source()
	Timing.finish("stock_grass_source_ms", began)
	if source.is_empty():
		return _unavailable("terrain-source-unavailable")
	# A grassless area still belongs to a valid preset and options context.
	if source.bins.is_empty():
		return {"available": true, "draw_count": 0, "draws": []} if capture_draw_rows else {"available": true, "draw_count": 0}
	if clock == null or not clock.ready or not is_instance_valid(camera):
		return _unavailable("shared-light-or-clock-unavailable")
	began = Timing.begin()
	var lighting := {}
	var early: Legacy.Early
	var program: Shader
	if is_instance_valid(legacy) and not legacy.effective:
		var context := legacy.stock_grass_lighting(world)
		early = context.get("lights")
		if early == null or not source.get("stock_legacy_grass_uncolored", false):
			return _unavailable("legacy-grass-light-unavailable")
		program = _draw._legacy_program if _draw != null and early == _draw._legacy_lights else \
			Legacy.program(world, early, context.fog, true)
		if program == null:
			return _unavailable("legacy-grass-program-unavailable")
	else:
		var lights: LightScene = world.pool.stock_water_light_scene(world.get_instance_id(), _generation)
		if lights == null or not lights.ready:
			if restoring and mode != Geometry.DISABLED and lights != null and _same_view_for_resume(camera,controller,clock,tangents):
				var frame: int = clock.current_frame
				var pose := camera.get_camera_transform()
				_enhanced_resume_pool = weakref(world.pool)
				_enhanced_resume = func(ready: bool) -> void:
					_enhanced_resume = Callable()
					_enhanced_resume_pool = null
					if ready and _current_world() == world and _same_view_for_resume(camera,controller,clock,tangents) \
						and clock.current_frame == frame and camera.get_camera_transform() == pose and lights.ready \
						and world.pool.stock_water_light_scene(world.get_instance_id(),_generation) == lights:
						present(camera,controller,clock,tangents,mode,far_squared,sorted,animating,legacy,-1,capture_draw_rows,enhancements)
				world.pool.stock_shader_quality_availability_changed.connect(_enhanced_resume,CONNECT_ONE_SHOT)
			return _unavailable("shared-light-or-clock-unavailable")
		lighting.stock_scene = lights.texture
	Timing.count("count_stock_grass_legacy_frames" if program != null else "count_stock_grass_enhanced_frames", 1)
	var wind: Wind = world.point_wind
	if not _wind_ready:
		_wind_ready = is_instance_valid(wind) and wind.grass_sampling_available()
	if not _wind_ready:
		return _unavailable("stock-ambient-and-point-wind-unavailable")
	if _draw == null:
		_draw = Draw.new()
		add_child(_draw)
		if not _draw.bind(world.terrain, _atlases, false):
			_draw.queue_free()
			_draw = null
			return _unavailable("renderer-source-unavailable")
	var density_scale := _enhancement_scale(enhancements, "density_scale", Geometry.MAX_DENSITY_SCALE)
	var wind_scale := _enhancement_scale(enhancements, "wind_scale", Geometry.MAX_WIND_SCALE)
	var parting_roots: PackedVector3Array = enhancements.get("parting_roots", PackedVector3Array())
	_draw.set_enhancements(density_scale, wind_scale, parting_roots)
	if not _draw.set_legacy_lighting(program, early):
		return _unavailable("legacy-grass-material-unavailable")
	Timing.finish("stock_grass_lighting_ms", began)
	if mode == Geometry.DISABLED:
		var capture_ambient: bool = (stock_ambient_frame >= 0 and program == null and clock.connection >= 0
			and clock.current_frame == stock_ambient_frame
			and clock.current_scope == [clock.connection, _generation, _area]
			and _current_ambient_frame(camera, stock_ambient_frame, clock.current_frame)
			and _ambient_source_complete(world.terrain, source))
		var result := _draw.publish({}, {}, far_squared, mode, sorted, Callable(), capture_ambient, capture_draw_rows)
		if capture_ambient:
			_attach_stock_ambient_receipt(result, camera, stock_ambient_frame, mode, clock.current_frame)
		return result
	began = Timing.begin()
	var view := _capture(camera, controller, clock, tangents, world.get_instance_id())
	Timing.finish("stock_grass_camera_receipt_ms", began)
	if not view.get("available", false):
		var failure := _unavailable("primary-camera-unavailable")
		failure.camera_field = view.get("field", "owner")
		failure.camera_reason = view.get("reason", "missing-camera-input")
		return failure
	var delta := CameraBoundary.Math.renderer_delta_t(view.primary_words)
	var animate := Callable()
	if animating and delta.available and wind_scale > 0.0:
		animate = _animate.bind(wind, delta.delta_t, source.materials, wind.grass_ambient_magnitude())
	# The raw stock AO pass can replay the uploaded positions only.
	var capture_ambient: bool = (stock_ambient_frame >= 0 and program == null
		and (density_scale == 0.0 or (wind_scale == 1.0 and _draw._parting_count == 0))
		and _current_ambient_frame(camera, stock_ambient_frame)
		and _ambient_source_complete(world.terrain, source))
	Timing.count("count_stock_grass_full_frames" if mode == Geometry.FULL else "count_stock_grass_fast_frames", 1)
	var result := _draw.publish(view.camera, lighting, far_squared, mode, sorted, animate, capture_ambient, capture_draw_rows)
	if result.get("available",false) and source.get("stock_legacy_grass_uncolored",false):
		_legacy_frame = _frame
	if capture_ambient:
		_attach_stock_ambient_receipt(result, camera, stock_ambient_frame, mode)
	return result

static func _enhancement_scale(enhancements: Dictionary, key: String, maximum: float) -> float:
	var value: Variant = enhancements.get(key, 1.0)
	if (value is float or value is int) and is_finite(value):
		return clampf(value, 0.0, maximum)
	return 1.0

func _ambient_source_complete(terrain: Node3D, source: Dictionary) -> bool:
	var expected_tiles: Variant = terrain.definition.get("tiles")
	return (terrain.done and terrain.failed_tiles == 0 and expected_tiles is Array
		and terrain.instances.size() == expected_tiles.size() and source.get("generation") == _terrain_generation
		and source.get("bins") is Dictionary)

func _attach_stock_ambient_receipt(result: Dictionary, camera: Camera3D, frame: int, mode: int,
		publication_frame: int = -1) -> void:
	if not result.has("ambient_rows"):
		return
	var rows: Array = result.ambient_rows
	result.erase("ambient_rows")
	if not result.get("available", false) or rows.size() != int(result.get("draw_count", -1)):
		return
	var certificate := _stock_ambient_receipt(camera, frame, rows, mode, publication_frame)
	if not certificate.is_empty():
		result.stock_ambient_grass = certificate

func _current_ambient_frame(camera: Camera3D, frame: int, publication_frame: int = -1) -> bool:
	var expected_frame := _frame if publication_frame < 0 else publication_frame
	if frame < 0 or frame != expected_frame or frame != Engine.get_process_frames():
		return false
	var world: Node3D = _current_world()
	return (world != null and world.terrain.get_instance_id() == _terrain_owner_id
		and is_instance_valid(camera) and camera.is_inside_tree()
		and camera.get_viewport().get_camera_3d() == camera)

func _stock_ambient_receipt(camera: Camera3D, frame: int, rows: Array, mode: int,
		publication_frame: int = -1) -> Dictionary:
	if (not _current_ambient_frame(camera, frame, publication_frame) or not rows.is_read_only()
		or mode not in [Geometry.DISABLED, Geometry.FAST, Geometry.FULL]
		or (mode == Geometry.DISABLED and not rows.is_empty())):
		return {}
	var world: Node3D = _current_world()
	var viewport := camera.get_viewport()
	var scenario := camera.get_world_3d().scenario
	var target := RenderingServer.viewport_get_render_target(viewport.get_viewport_rid())
	var camera_rid := camera.get_camera_rid()
	if (not scenario.is_valid() or world.get_world_3d().scenario != scenario or not target.is_valid()
		or not camera_rid.is_valid() or not viewport.get_viewport_rid().is_valid()):
		return {}
	var outcome := "disabled" if mode == Geometry.DISABLED else ("culled" if rows.is_empty() else "drawn")
	var receipt := {"policy": "stock-enhanced-grass", "outcome": outcome, "world": world.get_instance_id(),
		"generation": _generation, "terrain": _terrain_owner_id, "terrain_generation": _terrain_generation,
		"area": _area, "frame": frame, "camera": camera.get_instance_id(), "camera_rid": camera_rid,
		"viewport_rid": viewport.get_viewport_rid(), "target": target, "scenario": scenario,
		"mode": mode, "rows": rows}
	receipt.make_read_only()
	return receipt

func legacy_view_ready(world: Node3D, camera: Camera3D, phase_frame: int) -> bool:
	return phase_frame >= 0 and phase_frame == _legacy_frame and world == _current_world() \
		and is_instance_valid(camera) and camera.is_current() and camera.get_viewport().get_camera_3d() == camera \
		and not _camera_ids.is_empty() and _camera_ids[0] == camera.get_instance_id() \
		and is_instance_valid(_draw) and _draw._legacy_uncolored

func begin_legacy_light(world: Node3D, lights: Legacy.Early, fog: Legacy.Fog) -> bool:
	if world != _current_world() or not is_instance_valid(_draw) or _legacy_frame < 0:
		return false
	var program := Legacy.program(world,lights,fog,_draw._legacy_uncolored)
	return program != null and _draw.set_legacy_lighting(program,lights)

func restore_legacy_light() -> void:
	if is_instance_valid(_draw):
		if _draw._legacy_program != null:
			_restored_legacy = true
		_draw.set_legacy_lighting(null,null)

func _same_view_for_resume(camera: Camera3D, controller: Node, clock: RefCounted, tangents: Tangents) -> bool:
	if not is_instance_valid(camera) or not camera.is_current() or not is_instance_valid(controller) \
		or not is_instance_valid(controller.follow_state) or clock == null or not clock.ready \
		or not is_instance_valid(clock.services) or tangents == null or not is_instance_valid(_draw):
		return false
	return _camera_ids == [camera.get_instance_id(),controller.follow_state.get_instance_id(),
		clock.services.get_instance_id(),tangents.get_instance_id(),clock.connection] \
		and clock.current_scope == [clock.connection,_generation,_area] \
		and camera.get_viewport().get_camera_3d() == camera

func _cancel_enhanced_resume() -> void:
	if not _enhanced_resume.is_valid():
		return
	var pool: Object = _enhanced_resume_pool.get_ref() if _enhanced_resume_pool != null else null
	if is_instance_valid(pool) and pool.stock_shader_quality_availability_changed.is_connected(_enhanced_resume):
		pool.stock_shader_quality_availability_changed.disconnect(_enhanced_resume)
	_enhanced_resume = Callable()
	_enhanced_resume_pool = null

func _animate(surface, mode: int, wind: Wind, delta: float, materials: Dictionary, magnitude: float) -> bool:
	var height: float = materials[surface.material_id].height
	if wind.grass_batch_available:
		var advanced: Variant = wind.advance_grass_surface(surface.packed_native_positions(), surface.vertex_count, mode, delta, height, magnitude)
		if advanced is bool and advanced:
			surface.wind_positions_unchanged = true
			Timing.count("count_stock_grass_unchanged_native_batches", 1)
		elif advanced is Dictionary and not advanced.is_empty():
			surface.retain_advanced_positions(advanced.native_positions)
			surface.vertex_upload_bytes = advanced.scene_positions
		else:
			return false
		Timing.count("count_stock_grass_native_batches", 1)
		return true
	Geometry.wind_triangle_list(surface.native_positions, mode, delta, height,
		magnitude, wind.grass_ambient_vector, wind.grass_point_vector)
	return true

func _unavailable(reason: String) -> Dictionary:
	if is_instance_valid(_draw):
		restore_legacy_light()
		_draw.publish({}, {}, Geometry.DEFAULT_FAR_SQUARED, Geometry.DISABLED, false)
	return {"available": false, "reason": reason}

func close() -> void:
	_cancel_enhanced_resume()
	_restored_legacy = false
	var world: Variant = _world.get_ref() if _world != null else null
	if is_instance_valid(world) and is_instance_valid(world.terrain):
		if world.terrain.definition_ready.is_connected(_definition_ready):
			world.terrain.definition_ready.disconnect(_definition_ready)
		if is_instance_valid(world.terrain.assets) and world.terrain.assets.completed.is_connected(_complete_atlas):
			world.terrain.assets.completed.disconnect(_complete_atlas)
	if is_instance_valid(_draw):
		_draw.close()
		_draw.queue_free()
	_draw = null
	if _boundary != null:
		_boundary.close()
	_boundary = null
	_atlas_jobs.clear()
	_atlases.clear()
	_terrain_owner_id = 0
	_world = null

func _exit_tree() -> void:
	close()
