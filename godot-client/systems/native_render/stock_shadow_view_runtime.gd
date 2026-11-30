extends RefCounted

const Raster := preload("stock_shadow_raster.gd")
const Rows := preload("stock_shadow_volume_rows.gd")
const AreaLight := preload("res://systems/native_render/stock_shadow_area_light.gd")
const RetainedSource := preload("res://systems/native_render/stock_retained_shadow_source.gd")
const VERSION := 1
const DYNAMIC := 0
const RETAINED := 1
const ACTIVE := &"nwn_stock_shadow_active_v1"
const NativeToGodot := Transform3D(Basis(Vector3.RIGHT, Vector3.FORWARD, Vector3.UP), Vector3.ZERO)

class Selection extends RefCounted:
	var identity: int
	var light: Raster.Light
	var volumes: Dictionary = {}

class Frame extends RefCounted:
	var world: int
	var generation: int
	var serial: int
	var camera := Transform3D.IDENTITY
	var near: float
	var far: float
	var focus_z: float
	var pitch: float
	var fog := Vector2.ZERO
	var fog_enabled := false
	var level: float
	var environment := true
	var probe := false
	var builder: int
	var projection_light: int
	var dynamic: Array[Selection] = []
	var retained: Selection
	var retained_packet: Dictionary = {}

class ViewInput extends RefCounted:
	var serial := -1
	var pose := Transform3D.IDENTITY
	var near: float
	var far: float
	var near_plane: Plane
	var far_plane: Plane
	var far_order := false
	var focus_z: float
	var pitch: float
	var fog := Vector2.ZERO
	var fog_enabled := false
	var level: float
	var visible_tiles := PackedInt32Array()

var _world_ref: WeakRef
var _prepared_serial := -1
var _projection_light := 0
var _compatible_rids: Array[RID] = []
var _applied_frame := -1
var _camera: WeakRef
var _target := RID()
var _world := 0
var _generation := -1
var _lock := Mutex.new()
var _closed := false
var _frame: Frame
var _last_submission := -1

# The physical attachment, upload buffers and paired callback are render-thread-only.
var _raster := Raster.new()
var _rows := Rows.new()
var _attachment: Array[RID] = []
var _pair: Dictionary = {}

static func retained_source_available() -> bool:
	return RetainedSource.supported()

func watch(world: Node3D) -> bool:
	if _closed or _world_ref != null or not is_instance_valid(world) or not world.is_inside_tree() \
		or world.get("closed") or world.get("retiring") or int(world.get("generation")) < 0:
		return false
	_world_ref = weakref(world)
	_world = world.get_instance_id()
	_generation = int(world.get("generation"))
	return true

func _live_world() -> Node3D:
	var world: Node3D = _world_ref.get_ref() if _world_ref != null else null
	return world if not _closed and is_instance_valid(world) and world.is_inside_tree() \
		and not world.get("closed") and not world.get("retiring") and world.get("generation") == _generation else null

func prepare(view: ViewInput, light_input: AreaLight.FrameInput, environment: bool,
		retained: Dictionary, receipt: Dictionary, dynamic_buckets: Dictionary = {}) -> Frame:
	var world := _live_world()
	if world == null or view == null or view.serial <= _prepared_serial or light_input == null \
		or light_input.world_id != _world or light_input.generation != _generation \
		or not view.near_plane.is_finite() or view.near_plane.normal.is_zero_approx() \
		or not view.far_plane.is_finite() or view.far_plane.normal.is_zero_approx():
		return null
	var frame := Frame.new()
	frame.world = _world
	frame.generation = _generation
	frame.serial = view.serial
	frame.camera = view.pose
	frame.near = view.near
	frame.far = view.far
	frame.focus_z = view.focus_z
	frame.pitch = view.pitch
	frame.fog = view.fog
	frame.fog_enabled = view.fog_enabled
	frame.level = view.level
	frame.environment = environment
	if not receive_selection(frame, receipt):
		return null
	var projection_light := _projection_light
	match light_input.projection_edit:
		AreaLight.ProjectionEdit.CLEAR:
			projection_light = 0
		AreaLight.ProjectionEdit.SELECT:
			if light_input.projection_id == 0:
				return null
			projection_light = light_input.projection_id
		AreaLight.ProjectionEdit.RETAIN:
			pass
		_:
			return null
	frame.projection_light = projection_light
	for selection in frame.dynamic:
		selection.volumes = dynamic_buckets.get(selection.identity, {})
	frame.retained_packet = retained if environment else {}
	if not validate(frame, _world, _generation):
		return null
	_projection_light = projection_light
	_prepared_serial = view.serial
	return frame

func attach(camera: Camera3D, compatible_effects: Array[CompositorEffect]) -> bool:
	if _camera != null or _live_world() == null or RenderingServer.get_rendering_device() == null \
		or RenderingServer.get_current_rendering_method() != "forward_plus" \
		or RenderingServer.get_current_rendering_driver_name() != "vulkan" \
		or not is_instance_valid(camera) or not camera.is_inside_tree():
		return false
	var viewport := camera.get_viewport()
	if viewport.get_camera_3d() != camera or viewport.use_xr:
		return false
	var target := RenderingServer.viewport_get_render_target(viewport.get_viewport_rid())
	if not target.is_valid():
		return false
	var rids: Array[RID] = []
	for effect in compatible_effects:
		if not is_instance_valid(effect) or not effect.get_rid().is_valid():
			return false
		rids.append(effect.get_rid())
	rids.make_read_only()
	_compatible_rids = rids
	_camera = weakref(camera)
	_target = target
	return true

func publish_offer(frame: Frame) -> Dictionary:
	if not publish(frame):
		return {}
	var result := {"version": VERSION, "owner": get_instance_id(), "frame": frame.serial, "target": _target,
		"ordinary_effects": _compatible_rids, "draw": Callable(self, &"receive_stock_shadow_phase_v1")}
	result.make_read_only()
	return result

func presented(frame: int) -> bool:
	_lock.lock()
	var result := _applied_frame == frame
	_lock.unlock()
	return result and _live_world() != null

static func validate(frame: Frame, world: int, generation: int) -> bool:
	if frame == null or world <= 0 or generation < 0 or frame.world != world or frame.generation != generation or frame.serial < 0 \
		or not frame.camera.is_finite() or not (frame.near > 0.0 and frame.far > frame.near and is_finite(frame.far)) \
		or not is_finite(frame.focus_z) or not is_finite(frame.pitch) or not is_finite(frame.level) \
		or (frame.fog_enabled and (not frame.fog.is_finite() or frame.fog.y <= frame.fog.x)) or frame.dynamic.size() > 3:
		return false
	var ids := {}
	for selection in frame.dynamic:
		if not _valid_light(selection) or ids.has(selection.identity) or not Rows.valid_buckets(selection.volumes, [11, 12, 13, 14]):
			return false
		ids[selection.identity] = true
	if frame.retained != null and not _valid_light(frame.retained):
		return false
	if not frame.retained_packet.is_empty():
		return frame.retained != null and Rows.matches_retained(frame.retained_packet, world, generation, frame.builder, frame.retained.identity)
	return true

static func _valid_light(selection: Selection) -> bool:
	# Engine light IDs preserve uint64 bits through a signed Godot integer.
	return selection != null and selection.identity != 0 and selection.light != null \
		and selection.light.position.is_finite() and is_finite(selection.light.radius) and selection.light.radius > 0.0 \
		and is_finite(selection.light.shadow_radius) and is_finite(selection.light.vertical_displacement) \
		and is_finite(selection.light.fade) and selection.light.fade >= 0.0 and selection.light.fade <= 1.0

static func receive_selection(frame: Frame, receipt: Dictionary, retained_packet: Dictionary = {}) -> bool:
	if frame == null or receipt.get("available") != true or receipt.get("world_id") != frame.world \
		or receipt.get("generation") != frame.generation or receipt.get("frame_id") != frame.serial \
		or not receipt.get("dynamic") is Array or not receipt.get("retained") is Array \
		or receipt.dynamic.size() > 3 or receipt.retained.size() > 3 or not receipt.get("retained_builder_light") is int:
		return false
	var dynamic: Array[Selection] = []
	var ids := {}
	for row in receipt.dynamic:
		var light := _decode_light(row)
		if light == null or ids.has(light.identity):
			return false
		ids[light.identity] = true
		dynamic.append(light)
	var first: Selection
	if not receipt.retained.is_empty():
		first = _decode_light(receipt.retained[0])
		if first == null:
			return false
	var builder: int = receipt.retained_builder_light
	if not retained_packet.is_empty() and (first == null or not Rows.matches_retained(retained_packet, frame.world, frame.generation, builder, first.identity)):
		return false
	frame.builder = builder
	frame.dynamic = dynamic
	frame.retained = first
	frame.retained_packet = retained_packet
	return true

static func _decode_light(row: Variant) -> Selection:
	if not row is Dictionary or not row.get("id") is int or not row.get("position") is Vector3:
		return null
	for name in ["radius", "shadow_radius", "vertical_displacement", "fade"]:
		if not row.get(name) is float:
			return null
	var selection := Selection.new()
	selection.identity = row.id
	selection.light = Raster.Light.new()
	selection.light.position = row.position
	selection.light.radius = row.radius
	selection.light.shadow_radius = row.shadow_radius
	selection.light.vertical_displacement = row.vertical_displacement
	selection.light.fade = row.fade
	return selection if _valid_light(selection) else null

func publish(frame: Frame) -> bool:
	var camera: Camera3D = _camera.get_ref() if _camera != null else null
	if _live_world() == null or not is_instance_valid(camera) or not camera.is_inside_tree() or camera.get_viewport().get_camera_3d() != camera \
		or not validate(frame, _world, _generation):
		return false
	_lock.lock()
	var accepted := not _closed and frame.serial > _last_submission
	if accepted:
		# The normal producer transfers a detached frame, with no Nodes or RIDs.
		_frame = frame
		_last_submission = frame.serial
	_lock.unlock()
	return accepted

static func matching_lease(lease: Dictionary, owner: int, target: RID, serial: int) -> bool:
	if lease.get("version") != VERSION or lease.get("owner") != owner or lease.get("target") != target or lease.get("frame") != serial:
		return false
	var color: Variant = lease.get("color")
	var depth: Variant = lease.get("depth")
	return color is RID and depth is RID and color.is_valid() and depth.is_valid() and color != depth

static func plan(frame: Frame) -> Dictionary:
	var selection: Dictionary[int, Array] = {}
	for light in frame.dynamic:
		var projected := frame.environment and light.identity == frame.projection_light and light.identity != frame.builder
		selection[light.identity] = [11, 12, 13, 14] if projected else [13, 14]
	var buckets: Dictionary = frame.retained_packet.get("buckets", {})
	var retained: bool = not buckets.get(9, []).is_empty() or not buckets.get(10, []).is_empty()
	return {"dynamic": selection, "draw_retained": frame.environment and retained,
		"draw_directional_plane": frame.retained != null}

func receive_stock_shadow_phase_v1(phase: int, data: RenderData) -> bool:
	if data == null or (phase != DYNAMIC and phase != RETAINED):
		return false
	if phase == DYNAMIC:
		_pair.clear()
	var pair := _pair
	_pair = {}
	var buffers := data.get_render_scene_buffers() as RenderSceneBuffersRD
	var scene := data.get_render_scene_data()
	var rd := RenderingServer.get_rendering_device()
	if buffers == null or scene == null or rd == null or scene.get_view_count() != 1 or buffers.get_render_target() != _target:
		return false
	var lease: Dictionary = buffers.get_meta(ACTIVE, {})
	var current: Frame
	_lock.lock()
	if not _closed:
		current = _frame if phase == DYNAMIC else pair.get("frame")
	_lock.unlock()
	if current == null or not matching_lease(lease, get_instance_id(), _target, current.serial) \
		or not scene.get_cam_transform().is_equal_approx(current.camera):
		return false
	var projection := scene.get_cam_projection()
	if projection.y.y >= 0.0:
		return false
	if current.probe:
		if phase == DYNAMIC:
			_pair = {"frame": current, "lease": lease, "projection": projection}
			return true
		if pair.get("lease") == lease and pair.get("projection") == projection:
			_record_presented(current.serial)
			return true
		return false
	var world_to_view := scene.get_cam_transform().affine_inverse() * NativeToGodot
	var camera := world_to_view.affine_inverse().origin
	if phase == DYNAMIC:
		_begin(current, lease, rd, world_to_view, projection, camera)
		return not _pair.is_empty()
	elif phase == RETAINED:
		if pair.get("lease") == lease and pair.get("projection") == projection:
			var forward := world_to_view.basis.inverse() * Vector3.FORWARD
			var status := _raster.draw_static(pair.get("retained"), pair.draw_volume, camera, current.focus_z,
				Vector2(forward.x, forward.y).normalized(), current.fog.y if current.fog_enabled else 0.0, current.level)
			if status == OK:
				_record_presented(current.serial)
				return true
	return false

func _record_presented(serial: int) -> void:
	_lock.lock()
	if not _closed:
		_applied_frame = serial
	_lock.unlock()

func _begin(current: Frame, lease: Dictionary, rd: RenderingDevice, view: Transform3D, projection: Projection, camera: Vector3) -> void:
	_rows.clear_frame(rd)
	var target: Array[RID] = [lease.color, lease.depth]
	if target != _attachment:
		_rows.release(rd)
		if not _raster.attach(rd, lease.color, lease.depth, RenderingDevice.POLYGON_FRONT_FACE_COUNTER_CLOCKWISE):
			_attachment.clear()
			return
		_attachment = target
	var passes := plan(current)
	var dynamic: Array[Raster.Light] = []
	var vertex_format := _raster.volume_vertex_format()
	for selection in current.dynamic:
		var light := _light(selection)
		var rows := {}
		for bucket in passes.dynamic[selection.identity]:
			if selection.volumes.has(bucket):
				rows[bucket] = selection.volumes[bucket]
		var result := _rows.dynamic(rd, vertex_format, rows)
		if not result.available:
			return
		light.dynamic_projection_light = passes.dynamic[selection.identity].size() == 4
		light.buckets = result.buckets
		dynamic.append(light)
	var retained: Raster.Light = _light(current.retained) if passes.draw_directional_plane else null
	if passes.draw_retained:
		var rows := current.retained_packet.buckets as Dictionary
		var result := _rows.retained(rd, vertex_format, current.builder, rows)
		if not result.available:
			return
		retained.buckets = result.buckets
	if _raster.begin_frame(view, projection, current.near, current.far, camera.z, current.focus_z, current.pitch, current.fog, current.fog_enabled) != OK \
		or _raster.draw_local(dynamic, camera, current.focus_z, current.level) != OK:
		return
	_pair = {"frame": current, "lease": lease, "projection": projection, "retained": retained, "draw_volume": passes.draw_retained}

static func _light(selection: Selection) -> Raster.Light:
	var light := Raster.Light.new()
	light.position = selection.light.position
	light.radius = selection.light.radius
	light.shadow_radius = selection.light.shadow_radius
	light.vertical_displacement = selection.light.vertical_displacement
	light.fade = selection.light.fade
	return light

func detach_view() -> void:
	if _camera == null:
		return
	_lock.lock()
	_frame = null
	_applied_frame = -1
	_lock.unlock()
	_camera = null
	_target = RID()
	_compatible_rids = []
	if RenderingServer.get_rendering_device() != null:
		RenderingServer.call_on_render_thread(_retire.bind(self))

func close() -> void:
	_lock.lock()
	_closed = true
	_frame = null
	_lock.unlock()
	_world_ref = null
	_camera = null
	if RenderingServer.get_rendering_device() != null:
		RenderingServer.call_on_render_thread(_retire.bind(self))

func _retire(_keep_alive: RefCounted) -> void:
	_rows.release(RenderingServer.get_rendering_device())
	_raster.release()
	_pair.clear()
	_attachment.clear()
