extends RefCounted

const Source := preload("res://systems/native_render/native_stock_water_source.gd")
const CameraEffects := preload("res://systems/native_render/camera_effects.gd")
const DrawPhase := preload("res://systems/native_render/native_stock_draw_phase.gd")
const CopyEffect := preload("res://systems/native_render/stock_water_copy_effect.gd")
const CopyOffer := preload("res://systems/native_render/stock_water_copy_offer.gd")
const LightScene := preload("res://systems/native_render/native_stock_vertex_scene.gd")
const PHASE := &"EFFECT_CALLBACK_TYPE_STOCK_PRE_WATER"
const SET_PHASE := &"instance_geometry_set_stock_transparent_order"
const SET_WATER_PHASE := &"nwn_stock_water_set_order"
const SET_TEXTURE_HOLD := &"nwn_stock_water_set_texture_hold"
const PART_OWNER := &"native_stock_water_part_owner"
const PREPARE_COMPANIONS := &"native_stock_water_prepare_companions"
const SpatialRenderExtent := preload("res://systems/native_render/spatial_render_extent.gd")
const POINT_LIMIT := 128

class FrameInputs extends RefCounted:
	var texture: ImageTexture
	var light_scene: LightScene
	var world_id := 0
	var generation := -1
	var ready := false
	var writes := 0
	var _frame := -1
	var _required_light_revision := 0
	var _image: Image
	var _last: Dictionary

	func bind(id: int, epoch: int, lights: LightScene, defer_texture: bool = false) -> void:
		if id == world_id and epoch == generation and lights == light_scene:
			return
		light_scene = lights
		world_id = id
		generation = epoch
		ready = false
		_frame = -1
		_required_light_revision = 0
		_last.clear()
		if texture == null and not defer_texture:
			_image = Image.create_empty(2, POINT_LIMIT + 1, false, Image.FORMAT_RGBAF)
			texture = ImageTexture.create_from_image(_image)

	func receive(id: int, epoch: int, current_clock: Dictionary, wind_input: Variant, points: Array = []) -> bool:
		if epoch < 0 or id != world_id or epoch != generation:
			return false
		if (light_scene == null or not light_scene.ready or light_scene.world_id != id or light_scene.generation != epoch
			or light_scene.revision < _required_light_revision):
			ready = false
			return false
		var frame: Variant = current_clock.get("frame")
		var now_ms: Variant = current_clock.get("now_ms")
		if (not current_clock.get("ready", false) or current_clock.get("source") != "native-primary-world-snapshot-v1"
			or not frame is int or not now_ms is int):
			ready = false
			return false
		if frame <= _frame:
			return frame == _frame and ready
		var packed: Dictionary = {}
		if wind_input is PackedByteArray:
			packed = prepare_packet(wind_input, now_ms)
		elif wind_input is Vector3:
			packed = prepare_inputs(wind_input, now_ms, points)
		if packed.is_empty():
			ready = false
			return false
		if packed != _last:
			_publish(packed)
			_last = packed
		_frame = frame
		ready = true
		return true

	func require_new_camera_light() -> void:
		ready = false
		if light_scene != null:
			_required_light_revision = light_scene.revision + 1

	func _publish(packed: Dictionary) -> void:
		var wind: Dictionary = packed.wind
		var direction: Vector3 = wind.direction
		var points: PackedVector4Array = packed.points
		var clocks: PackedVector4Array = packed.clocks
		if _image == null:
			_image = Image.create_empty(2, POINT_LIMIT + 1, false, Image.FORMAT_RGBAF)
		_image.set_pixel(0, 0, Color(direction.x, direction.y, direction.z, wind.force))
		_image.set_pixel(1, 0, Color(wind.time, points.size(), 0.0, 0.0))
		for index in points.size():
			var shape := points[index]
			var clock := clocks[index]
			_image.set_pixel(0, index + 1, Color(shape.x, shape.y, shape.z, shape.w))
			_image.set_pixel(1, index + 1, Color(clock.x, clock.y, clock.z, 0.0))
		var image := Image.create_from_data(2, _image.get_height(), false, Image.FORMAT_RGBAF, _image.get_data())
		if texture == null:
			texture = ImageTexture.create_from_image(image)
		else:
			texture.update(image)
		writes += 1

	static func prepare_inputs(raw_wind: Vector3, world_time_ms: int, points: Array) -> Dictionary:
		if not raw_wind.is_finite() or world_time_ms < 0:
			return {}
		var shapes := PackedVector4Array()
		var clocks := PackedVector4Array()
		for index in mini(points.size(), POINT_LIMIT):
			var row: Variant = points[index]
			if not row is Dictionary:
				return {}
			var position: Variant = row.get("position")
			if not position is Array or position.size() != 3:
				return {}
			for value in position:
				if not (value is int or value is float) or not is_finite(value):
					return {}
			for field in ["radius", "duration", "remaining", "strength"]:
				var value: Variant = row.get(field)
				if not (value is int or value is float) or not is_finite(value):
					return {}
			var shape := Vector4(position[0], position[1], position[2], row.radius)
			var clock := Vector4(row.duration, row.strength, maxf(0.0, row.remaining), 0.0)
			if not shape.is_finite() or not clock.is_finite():
				return {}
			shapes.append(shape)
			clocks.append(clock)
		var wind := Source.vertex_wind(raw_wind, world_time_ms)
		if not is_finite(wind.force) or not wind.direction.is_finite() or not is_finite(wind.time):
			return {}
		return {"wind": wind, "points": shapes, "clocks": clocks}

	static func prepare_packet(packet: PackedByteArray, world_time_ms: int) -> Dictionary:
		if packet.size() < 16 or world_time_ms < 0:
			return {}
		var count := packet.decode_u32(12)
		if count > POINT_LIMIT or packet.size() != 16 + count * 28:
			return {}
		var raw_wind := Vector3(packet.decode_float(0), packet.decode_float(4), packet.decode_float(8))
		var wind := Source.vertex_wind(raw_wind, world_time_ms)
		if not is_finite(wind.force) or not wind.direction.is_finite() or not is_finite(wind.time):
			return {}
		var shapes := PackedVector4Array()
		var clocks := PackedVector4Array()
		shapes.resize(count)
		clocks.resize(count)
		for index in count:
			var cursor := 16 + index * 28
			var shape := Vector4(packet.decode_float(cursor), packet.decode_float(cursor + 4),
				packet.decode_float(cursor + 8), packet.decode_float(cursor + 12))
			var timing := Vector4(packet.decode_float(cursor + 16), packet.decode_float(cursor + 20),
				packet.decode_float(cursor + 24), 0.0)
			if not shape.is_finite() or not timing.is_finite() or timing.z < 0.0:
				return {}
			shapes[index] = shape
			clocks[index] = timing
		return {"wind": wind, "points": shapes, "clocks": clocks}

static var _set_phase_method := SET_WATER_PHASE if RenderingServer.has_method(SET_WATER_PHASE) else SET_PHASE
static var _texture_hold_supported := RenderingServer.has_method(SET_TEXTURE_HOLD)

var _effect: CompositorEffect
var _camera: Camera3D
var _scope: Array
var _parts: Dictionary
var _requested := false
var _active_parts := 0
var _texture_holds: Dictionary[RID, int]
var _factory: Callable
var _frame_inputs: FrameInputs
var _pending_parts: Dictionary
var _copy_world: WeakRef
var _copy_verified := false
var _copy_parts: Array
var _copy_failed_samples := 0
var _ordinary_material := false

static func _forward_vulkan() -> bool:
	return (RenderingServer.get_current_rendering_method() == "forward_plus"
		and RenderingServer.get_current_rendering_driver_name() == "vulkan")

static func _ordered_phase_supported() -> bool:
	return ClassDB.class_has_integer_constant(&"CompositorEffect", PHASE) and RenderingServer.has_method(_set_phase_method)

static func renderer_supported(allow_ordinary: bool = false) -> bool:
	return _forward_vulkan() and (allow_ordinary or _ordered_phase_supported())

static func uses_ordinary_renderer(allow_ordinary: bool) -> bool:
	return allow_ordinary and _forward_vulkan() and not _ordered_phase_supported()

static func viewport_supported(viewport: Viewport, copy_verified: bool = false, allow_ordinary: bool = false) -> bool:
	if uses_ordinary_renderer(allow_ordinary):
		return (is_instance_valid(viewport)
			and viewport.vrs_mode == Viewport.VRS_DISABLED and viewport.screen_space_aa == Viewport.SCREEN_SPACE_AA_DISABLED
			and SpatialRenderExtent.viewport_mode_supported(viewport, true)
			and SpatialRenderExtent.viewport_internal_size(viewport, true) != Vector2i.ZERO)
	return (renderer_supported() and is_instance_valid(viewport) and not viewport.use_xr and not viewport.use_taa and
		(viewport.msaa_3d == Viewport.MSAA_DISABLED or CopyOffer.supports_viewport(viewport,copy_verified) > 0)
		and viewport.scaling_3d_scale == 1.0)

static func current_perspective_camera(camera: Camera3D) -> bool:
	return (is_instance_valid(camera) and camera.is_inside_tree() and camera.projection == Camera3D.PROJECTION_PERSPECTIVE
		and camera.get_viewport().get_camera_3d() == camera)

static func supported(camera: Camera3D, copy_verified: bool = false, allow_ordinary: bool = false) -> bool:
	return current_perspective_camera(camera) and viewport_supported(camera.get_viewport(), copy_verified, allow_ordinary)

func attach_scope(camera: Camera3D, world_id: int, generation: int, copy_world: Node3D = null,
		copy_verified: bool = false, allow_ordinary: bool = false) -> bool:
	var ordinary_material := uses_ordinary_renderer(allow_ordinary)
	var multi := not ordinary_material and copy_verified and is_instance_valid(copy_world) and copy_world.get_instance_id() == world_id
	# Keep the installed area inputs while an unsupported sample layout
	# temporarily prevents publishing a physical Water draw.
	if world_id < 0 or generation < 0 or not renderer_supported(allow_ordinary) or not current_perspective_camera(camera):
		retire()
		return false
	if _camera == camera and _scope == [world_id, generation] and _ordinary_material == ordinary_material:
		return true
	retire()
	_camera = camera
	_scope = [world_id, generation]
	_ordinary_material = ordinary_material
	_copy_verified = multi
	_copy_world = weakref(copy_world) if multi else null
	return true

func bind_publication(lights: LightScene, factory: Callable) -> bool:
	if _scope.is_empty() or not factory.is_valid() or lights == null:
		return false
	if lights.world_id != _scope[0] or lights.generation != _scope[1] or _frame_inputs != null:
		return false
	_factory = factory
	_frame_inputs = FrameInputs.new()
	_frame_inputs.bind(_scope[0], _scope[1], lights, _ordinary_material)
	return true

func needs_frame_inputs(requested: bool, active_camera: Camera3D) -> bool:
	return (not _ordinary_material or (requested and (not _parts.is_empty() or not _pending_parts.is_empty())
		and supported(active_camera, false, true)))

func receive_frame(id: int, epoch: int, clock: Dictionary, wind: PackedByteArray, requested: bool, active_camera: Camera3D) -> bool:
	if _frame_inputs == null or _scope != [id, epoch]:
		return false
	if _ordinary_material and (not requested or (_parts.is_empty() and _pending_parts.is_empty())):
		_frame_inputs.ready = false
		set_requested(false)
		return not requested and not _parts.is_empty()
	if not supported(active_camera, _copy_verified, _ordinary_material):
		if _ordinary_material:
			_frame_inputs.ready = false
		set_requested(false)
		return false
	if active_camera != _camera:
		set_requested(false)
		if not is_instance_valid(_camera) or active_camera.get_viewport() != _camera.get_viewport():
			return false
		_close_effect()
		_camera = active_camera
		_frame_inputs.require_new_camera_light()
	var received := _frame_inputs.receive(id, epoch, clock, wind)
	if requested and received and not _pending_parts.is_empty():
		var pending := _pending_parts
		_pending_parts = {}
		for row: Dictionary in pending.values():
			var geometry: MeshInstance3D = row.geometry.get_ref()
			if is_instance_valid(geometry):
				offer_part(geometry, row.ordinary, row.part, row.orientation)
	set_requested(requested and _frame_inputs.ready)
	if not received:
		return false
	if _requested and _copy_verified:
		var samples := CopyOffer.supports_viewport(_camera.get_viewport(),true)
		if not _parts.is_empty() and (_effect == null or (samples > 0) != (_effect is CopyEffect)
			or (_effect is CopyEffect and _effect.sample_count != samples)):
			_sync_effect()
		if _effect is CopyEffect:
			if _effect.last_failure() >= 0:
				_copy_failed_samples = _effect.sample_count
				set_requested(false)
			elif _effect.ready():
				if _active_parts == 0:
					for part: Dictionary in _parts.values():
						_apply_part(part,true)
					_sync_effect()
				if _effect is CopyEffect:
					_effect.offer(clock.frame,_copy_parts)
	return _active_parts > 0 if requested else not _parts.is_empty()

func offer_part(geometry: MeshInstance3D, ordinary: Material, part: Dictionary, orientation: int) -> bool:
	if (not _factory.is_valid() or _frame_inputs == null or not is_instance_valid(geometry)
		or not geometry.is_inside_tree() or geometry.material_override != ordinary):
		return false
	# The installed one-Part profile leaves native bucket-5 materials,
	# additional receiver ordering and tile-cap/fade ownership to their own gates.
	if not part.has("stock_bumpy_shiny_identity"):
		return false
	if not _frame_inputs.ready or not supported(_camera, _copy_verified, _ordinary_material):
		_pending_parts[geometry.get_instance_id()] = {"geometry": weakref(geometry), "ordinary": ordinary,
			"part": part, "orientation": orientation}
		return true
	var variant: Variant = _factory.call(geometry, ordinary, part, float(orientation * 90), _frame_inputs)
	if not variant is ShaderMaterial:
		return false
	return register_part(geometry, ordinary, variant, int(part.get("stock_water_ordinal", 0)))

func register_part(geometry: MeshInstance3D, ordinary: Material, shiny: ShaderMaterial, ordinal: int,
		ordinary_phase: Vector2i = Vector2i.ZERO) -> bool:
	if (_scope.is_empty() or not supported(_camera, _copy_verified, _ordinary_material) or not is_instance_valid(geometry) or not geometry.is_inside_tree()
		or geometry.get_viewport() != _camera.get_viewport() or ordinal < 0 or not is_instance_valid(ordinary)
		or not is_instance_valid(shiny) or shiny.shader == null):
		return false
	var binding: Dictionary = ordinary.get_meta("stock_bumpy_shiny_binding", {})
	if binding.is_empty() or not binding.get("cube") is Cubemap or shiny.get_meta("stock_water_identity", "") != binding.get("identity"):
		return false
	var id := geometry.get_instance_id()
	var existing: Dictionary = _parts.get(id, {})
	if ((existing.is_empty() and geometry.material_override != ordinary)
		or (not existing.is_empty() and (existing.ordinary != ordinary or existing.ordinal != ordinal
			or existing.ordinary_phase != ordinary_phase))):
		return false
	if existing.is_empty():
		var retired := _part_exiting.bind(id)
		geometry.tree_exiting.connect(retired, CONNECT_ONE_SHOT)
		_parts[id] = {"geometry": weakref(geometry), "ordinary": ordinary, "shiny": shiny, "active": null,
			"release": retired, "ordinal": ordinal, "ordinary_phase": ordinary_phase}
	else:
		existing.shiny = shiny
	_apply_part(_parts[id], _requested and _selected_copy_ready())
	_sync_effect()
	return true

func current_effect(world_id: int, generation: int, eye: Camera3D) -> CompositorEffect:
	if (_ordinary_material or _scope != [world_id, generation] or not _requested or not is_instance_valid(eye) or eye != _camera
		or not supported(eye, _copy_verified)):
		return null
	return _effect

func current_copy_offer(world_id: int, generation: int, eye: Camera3D, frame: int) -> Dictionary:
	var current := current_effect(world_id, generation, eye) as CopyEffect
	return current.current_main_thread_offer(frame) if current != null else {}

func set_preview_requested(enabled: bool) -> void:
	# On retries only through the next admitted world clock and copy receipt.
	if enabled:
		_copy_failed_samples = 0
	else:
		set_requested(false)

func set_requested(enabled: bool) -> void:
	var requested := enabled and supported(_camera, _copy_verified, _ordinary_material)
	if requested and _copy_verified:
		var samples := CopyOffer.supports_viewport(_camera.get_viewport(),true)
		requested = samples == 0 or samples != _copy_failed_samples
	if requested == _requested:
		return
	_requested = requested
	if requested and _copy_verified and CopyOffer.supports_viewport(_camera.get_viewport(),true) > 0:
		_sync_effect()
	for part: Dictionary in _parts.values():
		_apply_part(part, _requested and _selected_copy_ready())
	_sync_effect()

func snapshot() -> Dictionary:
	var copy := _effect as CopyEffect
	return {
		"requested": _requested,
		"route": "forward_material" if _ordinary_material else "ordered_copy",
		"frame_input_writes": _frame_inputs.writes if _frame_inputs != null else 0,
		"registered_parts": _parts.size(),
		"active_parts": _active_parts,
		"pending_parts": _pending_parts.size(),
		"frame_inputs_ready": _frame_inputs != null and _frame_inputs.ready,
		"phase_installed": _effect != null,
		"copy_samples": copy.sample_count if copy != null else 0,
		"copy_failed_samples": _copy_failed_samples,
	}

func update_material_quality(apply: Callable) -> void:
	for part: Dictionary in _parts.values():
		apply.call(part.shiny)

func _set_part_texture_hold(part: Dictionary, texture: RID) -> void:
	if not _texture_hold_supported:
		return
	var previous: RID = part.get("held_texture", RID())
	if previous == texture:
		return
	# Several Parts can sample the same native Basic texture. Hold its
	# controller once for this Water owner, for as long as any Part uses it.
	if texture.is_valid():
		var users: int = _texture_holds.get(texture, 0)
		if users == 0:
			RenderingServer.call(SET_TEXTURE_HOLD, texture, get_instance_id(), true)
		_texture_holds[texture] = users + 1
	if previous.is_valid():
		var users: int = _texture_holds[previous] - 1
		if users == 0:
			RenderingServer.call(SET_TEXTURE_HOLD, previous, get_instance_id(), false)
			_texture_holds.erase(previous)
		else:
			_texture_holds[previous] = users
	part.held_texture = texture

func _release_active_part(part: Dictionary) -> void:
	if part.active == null:
		return
	_set_part_texture_hold(part, RID())
	_active_parts -= 1
	part.active = null

func _apply_part(part: Dictionary, enable: bool) -> void:
	var was_active: bool = part.active != null
	var geometry: MeshInstance3D = part.geometry.get_ref()
	if not is_instance_valid(geometry):
		_release_active_part(part)
		return
	var previous: Material = part.active if was_active else part.ordinary
	if geometry.material_override != previous:
		if was_active:
			if not _ordinary_material:
				var restored: Vector2i = part.ordinary_phase
				RenderingServer.call(_set_phase_method, geometry.get_instance(), restored.x, restored.y)
			_release_active_part(part)
		return
	var next: Material = part.shiny if enable else part.ordinary
	if geometry.material_override == next:
		return
	if enable and _texture_hold_supported:
		var primary := (next as ShaderMaterial).get_shader_parameter("nwn_water_primary") as Texture2D
		_set_part_texture_hold(part, primary.get_rid() if primary != null else RID())
	if not _ordinary_material:
		var phase: Vector2i = Vector2i(DrawPhase.PHASE_WATER, part.ordinal) if enable else part.ordinary_phase
		RenderingServer.call(_set_phase_method, geometry.get_instance(), phase.x, phase.y)
	geometry.material_override = next
	if enable:
		part.active = next
		if not was_active:
			_active_parts += 1
	else:
		_release_active_part(part)

func _selected_copy_ready() -> bool:
	if not _copy_verified or CopyOffer.supports_viewport(_camera.get_viewport(),true) == 0:
		return true
	return _effect is CopyEffect and _effect.ready()

func _close_effect() -> void:
	if _effect is CopyEffect:
		_effect.close()
	elif _effect != null:
		CameraEffects.remove(_camera,_effect)
	_effect = null
	_copy_parts = []

func _sync_effect() -> void:
	if _ordinary_material:
		return
	if not _requested or _parts.is_empty():
		_close_effect()
		return
	var samples := CopyOffer.supports_viewport(_camera.get_viewport(),_copy_verified)
	var multisampled := samples > 0
	if not multisampled and _active_parts == 0:
		_close_effect()
		return
	if _effect != null and ((_effect is CopyEffect) != multisampled
		or (_effect is CopyEffect and _effect.sample_count != samples)):
		_close_effect()
	if _effect == null:
		if multisampled:
			for part: Dictionary in _parts.values():
				_apply_part(part,false)
			var next := CopyEffect.new()
			var owner := _copy_world.get_ref() as Node3D if _copy_world != null else null
			if not next.attach(owner,_scope[1],_camera,_copy_verified):
				set_requested(false)
				return
			_effect = next
		else:
			_effect = CompositorEffect.new()
			_effect.effect_callback_type = ClassDB.class_get_integer_constant(&"CompositorEffect", PHASE)
			CameraEffects.install(_camera,_effect)
	if _effect is CopyEffect:
		var rows: Array = []
		for part: Dictionary in _parts.values():
			if part.active == part.shiny:
				var row := CopyOffer.capture_part(part.geometry.get_ref(),part.shiny,part.ordinary,part.ordinal)
				if row.is_empty():
					set_requested(false)
					return
				rows.append(row)
		rows.make_read_only()
		_copy_parts = rows
		_effect.set_current_parts(rows)

func _part_exiting(id: int) -> void:
	if not _parts.has(id):
		return
	_apply_part(_parts[id], false)
	_parts.erase(id)
	_sync_effect()

func retire() -> void:
	_requested = false
	for part: Dictionary in _parts.values():
		var geometry: MeshInstance3D = part.geometry.get_ref()
		if is_instance_valid(geometry) and geometry.tree_exiting.is_connected(part.release):
			geometry.tree_exiting.disconnect(part.release)
		_apply_part(part, false)
	_parts.clear()
	_pending_parts.clear()
	_active_parts = 0
	_close_effect()
	_copy_verified = false
	_copy_failed_samples = 0
	_ordinary_material = false
	_copy_world = null
	_camera = null
	_factory = Callable()
	_frame_inputs = null
	_scope.clear()

