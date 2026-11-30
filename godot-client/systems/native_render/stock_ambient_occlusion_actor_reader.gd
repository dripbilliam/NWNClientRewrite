extends CompositorEffect

const Order := preload("res://systems/native_render/stock_ambient_occlusion_actor_order.gd")
const PHASE := &"EFFECT_CALLBACK_TYPE_STOCK_PRE_WATER"

var _view: Dictionary
var _transport := 0
var _world := 0
var _generation := -1
var _mutex := Mutex.new()
var _closed := false
var _latest: Dictionary
# Used only on the rendering thread. The transport stages the lease, then
# this camera's current pre-water callback takes its exact renderer receipt.
var _pending: Dictionary

func bind(camera: Camera3D, target: RID, transport: int, world: int, generation: int) -> bool:
	if _transport != 0 or not ClassDB.class_has_integer_constant(&"CompositorEffect",PHASE) \
		or not is_instance_valid(camera) or not camera.is_inside_tree() or not target.is_valid() \
		or transport == 0 or world == 0 or generation < 0:
		return false
	var viewport := camera.get_viewport()
	if viewport.get_camera_3d() != camera or RenderingServer.viewport_get_render_target(viewport.get_viewport_rid()) != target:
		return false
	var phase := ClassDB.class_get_integer_constant(&"CompositorEffect",PHASE)
	effect_callback_type = phase as CompositorEffect.EffectCallbackType
	_view = {"target":target,"viewport":viewport.get_instance_id(),"viewport_rid":viewport.get_viewport_rid(),
		"scenario":camera.get_world_3d().scenario,"camera":camera.get_instance_id(),"camera_rid":camera.get_camera_rid()}
	_view.make_read_only()
	_world = world
	_generation = generation
	_transport = transport
	return true

func replace_packet(buffers: RenderSceneBuffersRD, packet: Dictionary) -> void:
	_pending = {}
	_mutex.lock()
	_latest = {}
	var open := not _closed
	_mutex.unlock()
	var scope: Dictionary = packet.get("scope",{})
	if not open or scope.get("generation") != _generation or not _same_view(scope):
		Order.withdraw(buffers,_transport)
		return
	var lease := Order.packet_lease(packet,_transport,_world,_view.target)
	if Order.stage_lease(buffers,lease,_transport):
		_pending = lease

func _same_view(scope: Dictionary) -> bool:
	for key in _view:
		if scope.get(key) != _view[key]:
			return false
	return true

func _render_callback(stage: int, data: RenderData) -> void:
	if stage != effect_callback_type or _pending.is_empty():
		return
	var buffers := data.get_render_scene_buffers() as RenderSceneBuffersRD
	if buffers == null or buffers.get_render_target() != _view.target:
		return
	var proof := Order.consume(buffers,_pending)
	_pending = {}
	_mutex.lock()
	if not _closed:
		_latest = proof
	_mutex.unlock()

func take(world: int, generation: int, frame: int) -> Dictionary:
	_mutex.lock()
	var result := {}
	if not _closed and world == _world and generation == _generation and _latest.get("frame") == frame:
		result = _latest
		_latest = {}
	_mutex.unlock()
	return result

func retire() -> void:
	_mutex.lock()
	_closed = true
	_latest = {}
	_mutex.unlock()
