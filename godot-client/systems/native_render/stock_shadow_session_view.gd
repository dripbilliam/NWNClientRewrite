extends RefCounted

const Binding := preload("res://systems/native_render/stock_shadow_world_binding.gd")
const Runtime := preload("res://systems/native_render/stock_shadow_view_runtime.gd")
const Clock := preload("res://systems/native_render/stock_shadow_area_clock.gd")
const AreaLight := preload("res://systems/native_render/stock_shadow_area_light.gd")
const Bsp := preload("res://systems/native_render/visibility/bsp_collector.gd")
const STOCK_SHADOW_ALPHA := 0.5

var _binding := Binding.new()
var _world: WeakRef
var _area: WeakRef
var _area_clock: Clock
var _generation := -1
var _scope_parts := PackedInt32Array()
var _scope_source
var _scope_revision := -1
var _scope_tile_by_placement: Dictionary = {}
var _selected: AreaLight.FrameInput
var _selected_frame := -1
var _registration := true
var _area_lamps: Dictionary = {}
var _initial_build := true
var _camera: WeakRef
var _roles: Array[CompositorEffect] = []
var _roles_from := Callable()
var _dynamic_from := Callable()
var _acknowledged := Callable()
var _offered := -1
var _dynamic_offered := false
var _dynamic_presented := false

static func renderer_supported(arguments: Dictionary) -> bool:
	return (arguments.get("stock-second-story-receiver", "") == "2"
		and Runtime.retained_source_available() and RenderingServer.get_rendering_device() != null
		and RenderingServer.get_current_rendering_method() == "forward_plus"
		and RenderingServer.get_current_rendering_driver_name() == "vulkan")

func bind_world(owner: Node3D, enabled: bool, effects: Callable, notify_ack: Callable) -> bool:
	if _world != null or not effects.is_valid() or not notify_ack.is_valid() or not _binding.watch(owner, enabled):
		return false
	_world = weakref(owner)
	_generation = owner.get("generation")
	_roles_from = effects
	_acknowledged = notify_ack
	return true

func owns(owner: Node3D) -> bool:
	return (_world != null and is_instance_valid(owner) and _world.get_ref() == owner and owner.is_inside_tree()
		and not owner.get("closed") and not owner.get("retiring") and owner.get("generation") == _generation)

func bind_dynamic_source(owner: Node3D, source: Callable) -> bool:
	if not owns(owner) or _dynamic_from.is_valid() or not source.is_valid():
		return false
	_dynamic_from = source
	return true

func bind_area(owner: Node3D, area: Node, limit: int) -> bool:
	if not owns(owner) or not is_instance_valid(area) or _area != null or _scope_parts.is_empty():
		return false
	var focus: Node = owner.get("focus_lighting")
	if not focus.enable_stock_shadow_history(_generation):
		return false
	var clock: Clock = area.create_stock_shadow_area_clock(owner.get_instance_id(), _generation, limit)
	if clock == null:
		focus.disable_stock_shadow_history()
		return false
	_area = weakref(area)
	_area_clock = clock
	return true

# A missing Part or incomplete authored topology keeps the normal renderer.
func _topology(owner: Node3D):
	var casters: Variant = owner.get("_environment_shadow_casters")
	var terrain: Node = owner.get("terrain")
	var borders: Node = owner.get("borders")
	if (casters == null or not terrain.done or terrain.instances.is_empty()
			or (is_instance_valid(borders) and (not borders.done or not borders.instances.is_empty()))):
		return null
	return casters._retained_source

func take_topology(owner: Node3D) -> bool:
	if not owns(owner):
		return false
	var source = _topology(owner)
	if source == null:
		return false
	if source == _scope_source and source.placement_revision == _scope_revision:
		return true
	var placements: Dictionary = source.placement_ids()
	if placements.size() != owner.terrain.instances.size():
		return false
	var tiles := PackedInt32Array(placements.keys())
	tiles.sort()
	var by_placement := {}
	for index in tiles:
		var placement: Node = owner.terrain.instances.get(index)
		if not is_instance_valid(placement) or placements[index] != placement.get_instance_id():
			return false
		by_placement[placements[index]] = index
	_scope_source = source
	_scope_revision = source.placement_revision
	_scope_parts = tiles
	_scope_tile_by_placement = by_placement
	_initial_build = true
	_registration = true
	return true

func _registered_tile_lights(owner: Node3D, focus: Node) -> Variant:
	# ClientArea tile creation 0x1407dd119 precedes the Sun's physical
	# attachment 0x1407de249. Retain each tile's native publication order
	# within original TileData index order even if a worker finished later.
	var grouped := {}
	for id: int in focus.members:
		var current: Node = focus.members[id].light.get_ref()
		while is_instance_valid(current) and current != owner and not _scope_tile_by_placement.has(current.get_instance_id()):
			current = current.get_parent()
		if not is_instance_valid(current) or current == owner:
			return null
		var index: int = _scope_tile_by_placement[current.get_instance_id()]
		if not grouped.has(index):
			grouped[index] = []
		grouped[index].append(id)
	var ordered := []
	for index in _scope_parts:
		if grouped.has(index):
			ordered.append_array(grouped[index])
	return ordered

func stage_frame(owner: Node3D, generation: int, frame: int) -> bool:
	_selected = null
	_selected_frame = -1
	var area: Node = _area.get_ref() if _area != null else null
	if not owns(owner) or generation != _generation or not is_instance_valid(area) or not _area_clock.matches(owner.get_instance_id(), generation):
		return false
	var focus: Node = owner.get("focus_lighting")
	if focus._stock_shadow_ingress == null or focus.only_light_owner() != 0:
		return false
	if not take_topology(owner):
		return false
	var effects: Variant = owner.get("effects")
	if is_instance_valid(effects) and not effects.stock_shadow_records_ready():
		return false
	var registered: Variant = null
	if _registration or focus._stock_shadow_ingress._registration_needed:
		var sun: AreaLight.FrameInput = area.stock_shadow_sun_input(owner.get_instance_id(), generation,
			_area_clock.active_direction(), _area_clock.projection_night(), null, null)
		if sun == null:
			return false
		registered = _registered_tile_lights(owner, focus)
		if registered == null:
			return false
		_area_lamps.clear()
		for part in sun.lights:
			registered.append(part.id)
			_area_lamps[part.id] = true
	_selected = area.stage_stock_shadow_selection(owner.get_instance_id(), generation, frame, _initial_build, null, null, registered)
	if _selected != null:
		_selected_frame = frame
	return _selected != null

func offer(camera: Camera3D, receipt: Dictionary, visits: Dictionary, planes: Array, bsp: Bsp, transport: CompositorEffect) -> Dictionary:
	var owner: Node3D = _world.get_ref() if _world != null else null
	var area: Node = _area.get_ref() if _area != null else null
	if not owns(owner) or not is_instance_valid(area) or _selected_frame != receipt.frame or _selected == null:
		return {}
	var focus: Node = owner.get("focus_lighting")
	var selection: Dictionary = focus.stock_shadow_frame(receipt.frame)
	if selection.is_empty():
		return {}
	_registration = false
	var view := Runtime.ViewInput.new()
	view.serial = receipt.frame
	view.pose = camera.global_transform
	view.near = receipt.camera.near
	view.far = receipt.camera.far
	view.near_plane = Plane(Vector3(planes[0][0], planes[0][1], planes[0][2]), -planes[0][3])
	view.far_plane = Plane(Vector3(planes[1][0], planes[1][1], planes[1][2]), -planes[1][3])
	var controller: Node = area.get("controller")
	if not is_instance_valid(controller) or controller.follow_state == null:
		return {}
	view.focus_z = controller.target.y
	view.pitch = controller.follow_state.state.pitch
	view.level = STOCK_SHADOW_ALPHA
	var fog: Dictionary = area.get("range_state")
	if not fog.has("start") or not fog.has("end") or float(fog.end) <= float(fog.start):
		return {}
	view.fog = Vector2(fog.start, fog.end)
	view.fog_enabled = true
	var dynamic := _selected_dynamic_buckets(owner, camera, receipt, visits, planes, bsp, selection)
	if dynamic.is_empty():
		return {}
	var build: AreaLight.FrameInput = area.stock_shadow_retained_rebuild_input(owner.get_instance_id(), _generation, receipt.frame)
	if build != null:
		var winner: int = selection.get("retained_builder_winner", 0)
		var packet: Dictionary = owner.retained_environment_shadow_packet(build, winner, winner, _scope_parts,
			view.near_plane, view.far_plane, view.far_order)
		if not _binding.accept_retained_build(receipt.frame, build, packet, bsp):
			return {}
		_initial_build = false
	if _initial_build:
		return {}
	var roles: Array[CompositorEffect] = [transport]
	roles.append_array(_roles_from.call(camera, owner.get_instance_id(), _generation))
	if _camera == null or _camera.get_ref() != camera or roles != _roles:
		detach_view()
		if not _binding.attach(camera, roles):
			return {}
		_camera = weakref(camera)
		_roles = roles
	var prepared := _binding.capture_neutral_or_current(view, _selected, visits, planes, dynamic.buckets)
	if prepared == null or not _supports_projected_environment(prepared):
		return {}
	var payload := _binding.offer(prepared)
	if not payload.is_empty():
		_offered = receipt.frame
		_dynamic_offered = dynamic.get("available") == true and not prepared.probe
	return payload

func _selected_dynamic_buckets(owner: Node3D, camera: Camera3D, receipt: Dictionary, visits: Dictionary,
		planes: Array, bsp: Bsp, selection: Dictionary) -> Dictionary:
	if (not owns(owner) or _selected_frame != receipt.get("frame") or selection.get("frame_id") != receipt.get("frame")
			or selection.get("available") != true or selection.get("world_id") != owner.get_instance_id()
			or selection.get("generation") != _generation or not selection.get("dynamic") is Array):
		return {}
	if _dynamic_from.is_valid():
		var packet: Variant = _dynamic_from.call(camera, receipt, visits, planes, bsp, selection)
		if not owns(owner) or _selected_frame != receipt.frame:
			return {}
		if (packet is Dictionary and packet.get("available") == true
				and packet.get("serial") == receipt.frame and packet.get("buckets") is Dictionary):
			for id in packet.buckets:
				if not id is int or not selection.dynamic.any(func(row: Dictionary) -> bool: return row.id == id):
					return {}
			return packet
	for lamp: Dictionary in selection.dynamic:
		if not _area_lamps.has(lamp.id):
			return {}
	return {"available": false, "buckets": {}}

static func _supports_projected_environment(frame: Runtime.Frame) -> bool:
	if not frame.environment or frame.projection_light == 0 or frame.projection_light == frame.builder:
		return true
	for light in frame.dynamic:
		if light.identity == frame.projection_light:
			return light.volumes.has(11) and light.volumes.has(12)
	return true

func stock_light_limit_available() -> bool:
	return _dynamic_presented and _binding.available()

func stock_cast_all_types_available() -> bool:
	return _dynamic_from.is_valid() and stock_light_limit_available()

func observe_previous(frame: int) -> void:
	var owner: Node3D = _world.get_ref() if _world != null else null
	if not owns(owner) or not _acknowledged.is_valid() or _offered < 0:
		return
	if _offered == frame - 1:
		var ready := _binding.observe(_offered)
		_dynamic_presented = ready and _dynamic_offered
		_acknowledged.call(self, ready)
	elif _offered < frame - 1 and _binding.available():
		_dynamic_presented = false
		_binding.revoke_observation()
		_acknowledged.call(self, false)

func set_environment_shadows(enabled: bool) -> bool:
	return _binding.set_environment_shadows(enabled)

func set_shadow_light_limit(limit: int) -> bool:
	var owner: Node3D = _world.get_ref() if _world != null else null
	var area: Node = _area.get_ref() if _area != null else null
	return (owns(owner) and is_instance_valid(area) and stock_light_limit_available()
		and area.request_stock_shadow_limit(owner.get_instance_id(), _generation, limit))

func detach_view() -> void:
	_offered = -1
	_dynamic_offered = false
	_dynamic_presented = false
	_camera = null
	_roles.clear()
	_binding.detach_view()
	if _acknowledged.is_valid():
		_acknowledged.call(self, false)

func close() -> void:
	detach_view()
	var owner: Node3D = _world.get_ref() if _world != null else null
	if owns(owner) and _area != null:
		owner.focus_lighting.disable_stock_shadow_history()
	_binding.close()
	_world = null
	_scope_source = null
	_scope_tile_by_placement.clear()
	_area = null
	_area_clock = null
	_roles_from = Callable()
	_dynamic_from = Callable()
	_acknowledged = Callable()
