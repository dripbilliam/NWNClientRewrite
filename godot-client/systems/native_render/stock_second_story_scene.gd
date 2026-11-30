extends Node

const Collection := preload("res://systems/native_render/stock_second_story_draw_collection.gd")
const DynamicParts := preload("res://systems/native_render/stock_second_story_dynamic_parts.gd")
const CameraBoundary := preload("res://tools/native_parity/visibility/camera_boundary.gd")
const Tangents := preload("res://tools/native_parity/visibility/camera_tangent_words.gd")
const Bsp := preload("res://tools/native_parity/visibility/bsp_collector.gd")
const Adapter := preload("res://systems/native_render/stock_second_story_forward_adapter.gd")
const Transport := preload("res://systems/native_render/stock_second_story_forward_transport.gd")
const AmbientFrame := preload("res://systems/native_render/stock_ao_opaque_frame.gd")
const FrameProfile := preload("res://systems/native_render/frame_profile.gd")

var _world: WeakRef
var _generation := -1
var _area := -1
var _collection: Collection
var _dynamic: DynamicParts
var _bsp: Bsp
var _placements := {}
var _by_node := {}
var _blocked := {}
var _clip_camera: Dictionary = {}
var _clip_geometry: Dictionary = {}

var _transport: Transport
var _adapter: Adapter
var _camera_boundary: CameraBoundary
var _camera: WeakRef
var _view_scope: Dictionary
var _follow_id := 0
var _services_id := 0
var _tangents_id := 0
var _frame := -1
var _guard_frame := -1
var _actor_order_requested := false
var _ambient_opaque_msaa := false
var _ambient_reader := Callable()
var _shadow_view_source: Callable
var _shadow_view_retired: Callable

func bind_shadow_view(source: Callable, retire: Callable) -> bool:
	if _world != null or not source.is_valid() or not retire.is_valid():
		return false
	_shadow_view_source = source
	_shadow_view_retired = retire
	return true

# An isolated consumer may observe this family. It is only one part of a
# complete ambient-occlusion scene policy and has no default effect.
func request_actor_order_witness() -> bool:
	if _world != null:
		return false
	_actor_order_requested = true
	return true

func take_actor_order_witness(current_frame: int) -> Dictionary:
	var world := _current_world()
	var camera: Camera3D = _camera.get_ref() if _camera != null else null
	if current_frame != _frame or world == null or _transport == null or not is_instance_valid(camera) or not camera.is_inside_tree() \
		or camera.get_viewport().get_camera_3d() != camera:
		return {}
	return _transport.take_actor_order(world.get_instance_id(),_generation,current_frame)

func stock_ambient_frame_reader(camera: Camera3D, frame: int, terrain_order: Node, placeable_order: Node = null,
		grass_offer: Dictionary = {}, water_offer: Dictionary = {}, keyhole_receiver: bool = false) -> Callable:
	var world := _current_world()
	if world == null or _transport == null or _camera == null or _camera.get_ref() != camera \
		or not is_instance_valid(camera) or not camera.is_inside_tree() \
		or camera.get_viewport().get_camera_3d() != camera or _adapter == null \
		or frame != _frame or _adapter.submitted_order_frame != frame:
		return Callable()
	var proof := AmbientFrame.scene_certificate(world,camera,terrain_order,placeable_order,
		stock_ambient_actor_population(camera.get_viewport().msaa_3d),grass_offer,water_offer,keyhole_receiver)
	if not _transport.offer_stock_ambient_frame(proof,frame):
		return Callable()
	if not _ambient_reader.is_valid():
		_ambient_reader = _transport.take_stock_ambient_frame.bind(world.get_instance_id(),_generation)
	return _ambient_reader

func stock_ambient_actor_population(mode: int) -> Vector2i:
	if _adapter == null or (mode != Viewport.MSAA_DISABLED and not (_ambient_opaque_msaa and mode == Viewport.MSAA_4X)):
		return Vector2i.ZERO
	return _adapter.submitted_opaque_population

func stock_ambient_scope_ready(camera: Camera3D, frame: int, connection: int) -> bool:
	var world := _current_world()
	return (world != null and sources_complete() and is_instance_valid(camera) and camera.is_inside_tree()
		and camera.get_viewport().get_camera_3d() == camera and _camera != null and _camera.get_ref() == camera
		and _transport != null and _adapter != null and frame >= 0 and frame == _frame and _adapter.submitted_order_frame == frame
		and _view_scope.get("world_id") == world.get_instance_id() and _view_scope.get("generation") == _generation
		and _view_scope.get("area_id") == _area and _view_scope.get("connection") == connection)

func offer_stock_raw_ao(camera: Camera3D, frame: int, effect: CompositorEffect, roles: Array[CompositorEffect]) -> bool:
	if (_current_world() == null or _transport == null or _camera == null or _camera.get_ref() != camera
		or not is_instance_valid(camera) or not camera.is_inside_tree() or camera.get_viewport().get_camera_3d() != camera
		or frame != _frame or _adapter.submitted_order_frame != frame):
		return false
	return _transport.offer_stock_raw_ao(frame,effect,roles)

func watch(world: Node3D, ambient_opaque_msaa: bool = false) -> bool:
	if _world != null or not is_instance_valid(world) or not world.is_inside_tree() or world.closed or world.retiring:
		return false
	if world.base_draw_merge_enabled or not is_instance_valid(world.terrain) or world.generation < 0 or world.area_id < 0:
		return false
	var collection := Collection.new()
	add_child(collection)
	if not collection.watch(world.terrain):
		collection.queue_free()
		return false
	var dynamic := DynamicParts.new()
	if not dynamic.watch(world):
		collection.close()
		collection.queue_free()
		return false
	_world = weakref(world)
	_ambient_opaque_msaa = ambient_opaque_msaa
	_generation = world.generation
	_area = world.area_id
	_collection = collection
	_dynamic = dynamic
	_collection.source_admitted.connect(_admit)
	_collection.source_retired.connect(_retire)
	return true

func _current_world() -> Node3D:
	var world: Node3D = _world.get_ref() if _world != null else null
	if not is_instance_valid(world) or not world.is_inside_tree() or world.closed or world.retiring:
		return null
	return world if world.generation == _generation and world.area_id == _area else null

func sources_complete() -> bool:
	var world := _current_world()
	return (world != null and world.terrain.done and world.terrain.failed_tiles == 0 and _bsp != null
		and _blocked.is_empty() and _placements.size() == world.terrain.instances.size())

func admitted_modular_player(actor: Node3D) -> Array[MeshInstance3D]:
	return _dynamic.admitted_modular_player(actor) if _dynamic!=null and sources_complete() else []

func _admit(index: int, placement_id: int, candidates: Dictionary) -> void:
	var world := _current_world()
	if world == null or world.terrain.instances.get(index) == null or world.terrain.instances[index].get_instance_id() != placement_id:
		return
	if _bsp == null:
		var area: Dictionary = world.terrain.definition
		var candidate_bsp := Bsp.new()
		if not candidate_bsp.build(area.get("width"), area.get("height"), 5, 10.0).available:
			_blocked[index] = placement_id
			return
		_bsp = candidate_bsp
	var fitted := {}
	for part_id: int in candidates:
		var bounds: PackedVector3Array = candidates[part_id]
		var low := bounds[0]
		var high := bounds[1]
		var node := _bsp.fit_part([low.x, -high.z, low.y], [high.x, -low.z, high.y])
		if node < 0:
			_blocked[index] = placement_id
			return
		fitted[part_id] = node
	for part_id: int in fitted:
		var node: int = fitted[part_id]
		var group: PackedInt64Array = _by_node.get(node, PackedInt64Array())
		group.append(part_id)
		_by_node[node] = group
	_placements[index] = {"id": placement_id, "parts": fitted}
	_clip_geometry = {}

func _retire(index: int, placement_id: int) -> void:
	if _blocked.get(index, -1) == placement_id:
		_blocked.erase(index)
	var placement: Dictionary = _placements.get(index, {})
	if placement.get("id", -1) != placement_id:
		return
	for part_id: int in placement.parts:
		var node: int = placement.parts[part_id]
		var group: PackedInt64Array = _by_node[node]
		var offset := group.find(part_id)
		if offset >= 0:
			group.remove_at(offset)
		if group.is_empty():
			_by_node.erase(node)
		else:
			_by_node[node] = group
	_placements.erase(index)
	_clip_geometry = {}

func _guard(scope: Dictionary, frame: int, occurrence: int) -> bool:
	return _current_world() != null and frame == _guard_frame and occurrence == 0 and scope == _view_scope

func _bind_view(camera: Camera3D, controller: Node, clock: RefCounted, tangents: Tangents, scope: Dictionary) -> bool:
	if not is_instance_valid(controller.follow_state) or not is_instance_valid(clock.services):
		return false
	var follow_id: int = controller.follow_state.get_instance_id()
	var services_id: int = clock.services.get_instance_id()
	var tangents_id := tangents.get_instance_id()
	var same_camera: bool = _camera != null and _camera.get_ref() == camera
	if same_camera and _view_scope == scope and _follow_id == follow_id and _services_id == services_id and _tangents_id == tangents_id:
		return true
	if same_camera:
		# Camera mode changes can replace Follow without changing the target.
		# Retire the collector lease and keep its existing render-thread buffers.
		_adapter.close()
		_camera_boundary.close()
		_clip_geometry = {}
	else:
		_release_view()
	var boundary := CameraBoundary.new()
	if not boundary.bind(camera, controller, clock, scope, _guard, tangents).available:
		_release_view()
		return false
	var transport := _transport
	if transport == null:
		transport = Transport.new()
		var actor_world: int = scope.world_id if _actor_order_requested else 0
		if not transport.attach(camera,actor_world,_generation):
			return false
	var adapter := Adapter.new()
	if not adapter.bind(_collection, boundary, camera, _generation, transport.submit, _dynamic):
		transport.close()
		_release_view()
		return false
	_camera = weakref(camera)
	_view_scope = scope
	_follow_id = follow_id
	_services_id = services_id
	_tangents_id = tangents_id
	_camera_boundary = boundary
	_transport = transport
	_adapter = adapter
	return true

# Call after CameraController's real frame update. The current Services T0
# snapshot is already published and is read by CameraBoundary without sampling.
func publish(camera: Camera3D, controller: Node, clock: RefCounted, tangents: Tangents, mode: int) -> Dictionary:
	var world := _current_world()
	if world == null or _bsp == null or not is_instance_valid(camera) or not is_instance_valid(controller) or not is_instance_valid(clock) or not is_instance_valid(tangents):
		return {"available": false, "reason": "current-world-or-view-unavailable"}
	if clock.current_frame <= _frame or not clock.ready or clock.current_scope != [clock.connection, _generation, _area]:
		return {"available": false, "reason": "current-primary-clock-unavailable"}
	var scope := {"connection": clock.connection, "generation": _generation, "area_id": _area, "world_id": world.get_instance_id()}
	if not _bind_view(camera, controller, clock, tangents, scope):
		return {"available": false, "reason": "second-story-view-unavailable"}
	_frame = clock.current_frame
	_guard_frame = _frame
	var receipt := _camera_boundary.capture(scope, _frame, 0)
	if not receipt.available:
		return receipt
	var draw := _draw(receipt, controller, camera, mode)
	var began := FrameProfile.begin()
	var submitted := _adapter.submit(receipt, draw)
	FrameProfile.finish("stock_second_story_adapter_ms", began)
	if not submitted:
		return {"available": false, "reason": "second-story-frame-rejected"}
	return {"available": draw.get("available", false), "frame": _frame, "order_frame": _adapter.submitted_order_frame,
		"caps": draw.get("caps", []).size(), "fade_groups": draw.get("fade", {}).size()}

# CameraBoundary publishes source-normalized camera words. Only their
# geometric result is reusable; the frame's time, transitions and consumers
# always run against the current receipt.
func _draw_geometry(camera_words: Dictionary) -> Dictionary:
	if not _clip_geometry.is_empty() and _clip_camera == camera_words:
		return _clip_geometry
	var projection := Bsp.camera_planes(camera_words)
	if not projection.available:
		return {}
	var visits := _bsp.collect_part_candidates(camera_words.position, projection.planes, _by_node)
	if not visits.available:
		return {}
	var converted: Array[Plane] = []
	for p: Array in projection.planes:
		converted.append(Plane(Vector3(p[0], p[2], -p[1]), -p[3]))
	var ordered: Array[Dictionary] = []
	for candidate: Dictionary in visits.candidates:
		var planes: Array[Plane] = []
		for index: int in candidate.plane_indices:
			planes.append(converted[index])
		planes.make_read_only()
		var group := {"parts": candidate.parts, "planes": planes}
		group.make_read_only()
		ordered.append(group)
	ordered.make_read_only()
	_clip_camera = camera_words.duplicate(true)
	_clip_geometry = {"visits": visits, "planes": projection.planes, "ordered": ordered}
	return _clip_geometry

func _draw(receipt: Dictionary, controller: Node, camera: Camera3D, mode: int) -> Dictionary:
	if not _blocked.is_empty() or mode not in [0, 1, 2]:
		return {"available": false}
	var began := FrameProfile.begin()
	var time := Bsp.renderer_delta_t(receipt.primary_words)
	var geometry := _draw_geometry(receipt.camera) if time.available else {}
	FrameProfile.finish("stock_second_story_frustum_ms", began)
	if geometry.is_empty():
		return {"available": false}
	began = FrameProfile.begin()
	_collection.state.mode = mode
	var draw := _collection.collect(geometry.ordered, controller.follow_state != null, camera.global_position, controller.target, time.delta_t, true)
	FrameProfile.finish("stock_second_story_collect_ms", began)
	if draw.get("available", false) and _shadow_view_source.is_valid():
		began = FrameProfile.begin()
		var offer: Variant = _shadow_view_source.call(camera, receipt, geometry.visits, geometry.planes, _bsp, _transport)
		FrameProfile.finish("stock_second_story_shadow_offer_ms", began)
		if offer is Dictionary and offer.is_read_only() and not offer.is_empty():
			draw.stock_shadow_offer = offer
	return draw

func _release_view() -> void:
	if is_instance_valid(_collection):
		_collection.release_cull_view()
	_clip_camera = {}
	_clip_geometry = {}
	if _transport != null and _shadow_view_retired.is_valid():
		_shadow_view_retired.call()
	if _adapter != null:
		_adapter.close()
	if _transport != null:
		_transport.close()
	if _camera_boundary != null:
		_camera_boundary.close()
	_adapter = null
	_transport = null
	_ambient_reader = Callable()
	_camera_boundary = null
	_camera = null
	_view_scope = {}
	_follow_id = 0
	_services_id = 0
	_tangents_id = 0
	_guard_frame = -1

func close() -> void:
	_release_view()
	if is_instance_valid(_collection):
		_collection.close()
		_collection.queue_free()
	if _dynamic != null:
		_dynamic.close()
	_collection = null
	_dynamic = null
	_world = null
	_shadow_view_source = Callable()
	_shadow_view_retired = Callable()
	_bsp = null
	_placements.clear()
	_by_node.clear()
	_blocked.clear()
	_frame = -1

func _exit_tree() -> void:
	close()
