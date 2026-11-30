extends CompositorEffect

const Keyhole := preload("res://systems/native_render/native_keyhole_shader.gd")

const Stack := preload("res://systems/native_render/camera_effects.gd")
const Adapter := preload("res://systems/native_render/stock_second_story_forward_adapter.gd")
const StockAmbientOcclusion := preload("res://systems/native_render/native_stock_ambient_occlusion.gd")
const ActorOrderReader := preload("res://systems/native_render/stock_ambient_occlusion_actor_reader.gd")
const AmbientFrame := preload("res://systems/native_render/stock_ao_opaque_frame.gd")
const PACKET := &"nwn_stock_tile_frame_v1"
const SHADOW_OFFER := &"nwn_stock_shadow_offer_v1"

var _camera: WeakRef
var _target: RID
var _scope: Dictionary
var _pending: Dictionary
var _sent := false
var _open := false
var _actor_order: ActorOrderReader
var _stock_raw_pending: Dictionary
var _ambient_pending: Dictionary

# Read and update these on the rendering thread only.
var _buffers: RenderSceneBuffersRD
var _transport_id := 0
var _ambient_render_offer: Dictionary
var _shadow_owner := 0

func _init() -> void:
	effect_callback_type = EFFECT_CALLBACK_TYPE_POST_TRANSPARENT

func attach(camera: Camera3D, actor_order_world: int = 0, actor_order_generation: int = -1) -> bool:
	if _transport_id != 0 or not is_instance_valid(camera) or not camera.is_inside_tree() or RenderingServer.get_rendering_device() == null:
		return false
	var viewport := camera.get_viewport()
	if not is_instance_valid(viewport) or viewport.get_camera_3d() != camera:
		return false
	_target = RenderingServer.viewport_get_render_target(viewport.get_viewport_rid())
	if not _target.is_valid():
		return false
	_camera = weakref(camera)
	_transport_id = get_instance_id()
	_open = true
	Stack.install(camera, self)
	if actor_order_world != 0:
		var reader := ActorOrderReader.new()
		if reader.bind(camera,_target,_transport_id,actor_order_world,actor_order_generation):
			_actor_order = reader
			Stack.install(camera,reader)
	RenderingServer.frame_pre_draw.connect(_queue_draw)
	return true

func take_actor_order(world: int, generation: int, frame: int) -> Dictionary:
	return _actor_order.take(world,generation,frame) if _open and _actor_order != null else {}

func offer_stock_ambient_frame(scene: Dictionary, frame: int) -> bool:
	if not _open or _pending.get("frame") != frame:
		return false
	_ambient_pending = AmbientFrame.from_present(_pending,scene)
	return not _ambient_pending.is_empty()

func offer_stock_raw_ao(frame: int, effect: CompositorEffect, roles: Array[CompositorEffect]) -> bool:
	if not _open or _ambient_pending.get("frame") != frame or _pending.get("frame") != frame:
		return false
	var owners: Array[CompositorEffect] = [self]
	owners.append_array(roles)
	_stock_raw_pending = StockAmbientOcclusion.stock_4x_offer(_ambient_pending, effect, owners)
	return not _stock_raw_pending.is_empty()

# Called by that view's AO effect at the existing pre-water phase on the
# rendering thread. The offer and the native acknowledgment are single-use.
func take_stock_ambient_frame(buffers: RenderSceneBuffersRD, world: int, generation: int) -> Dictionary:
	if buffers != _buffers or buffers.get_render_target() != _target:
		return {}
	var offer := _ambient_render_offer
	_ambient_render_offer = {}
	if offer.get("world") != world or offer.get("generation") != generation \
		or not AmbientFrame.draw_receipt_matches(offer,buffers.get_meta(AmbientFrame.DRAW_RECEIPT,{})):
		return {}
	return offer

func submit(packet: Dictionary) -> bool:
	var camera := _camera.get_ref() as Camera3D if _camera != null else null
	if not _open or not is_instance_valid(camera) or not camera.is_inside_tree() or not packet.get("version") in [1, 2]:
		return false
	var scope: Dictionary = packet.get("scope", {})
	if scope.get("camera_rid") != camera.get_camera_rid() or scope.get("target") != _target:
		return false
	if packet.operation == Adapter.Operation.RETIRE:
		if _scope != scope:
			return false
		_scope = {}
		_pending = {}
		_ambient_pending = {}
		_stock_raw_pending = {}
		return true
	if camera.get_viewport().get_camera_3d() != camera or not (packet.operation in [Adapter.Operation.PRESENT, Adapter.Operation.ORDINARY]):
		return false
	if not _scope.is_empty() and _scope != scope:
		return false
	_scope = scope
	_pending = packet if packet.operation == Adapter.Operation.PRESENT else {}
	_ambient_pending = {}
	_stock_raw_pending = {}
	return true

func _queue_draw() -> void:
	if _pending.is_empty() and not _sent:
		return
	var packet := _pending
	var ambient := _ambient_pending
	var raw := _stock_raw_pending
	if ambient.has("keyhole") and not Keyhole.depth_offer_current(ambient.keyhole,packet.scope.camera_rid):
		ambient = {}
		raw = {}
	_pending = {}
	_ambient_pending = {}
	_stock_raw_pending = {}
	_sent = not packet.is_empty()
	# The renderer queues its draw after emitting frame_pre_draw. The next
	# draw replaces any unconsumed packet for this target before culling.
	RenderingServer.call_on_render_thread(_replace_packet.bind(packet,ambient,raw))

func _replace_packet(packet: Dictionary, ambient: Dictionary = {}, raw: Dictionary = {}) -> void:
	_ambient_render_offer = {}
	if _buffers == null or _buffers.get_render_target() != _target:
		return
	if _actor_order != null:
		_actor_order.replace_packet(_buffers,packet)
	if packet.has("stock_shadow_offer"):
		var offer: Dictionary = packet.stock_shadow_offer
		_buffers.set_meta(SHADOW_OFFER, offer)
		_shadow_owner = offer.owner
	elif _shadow_owner != 0:
		var stored_offer: Dictionary = _buffers.get_meta(SHADOW_OFFER, {})
		if stored_offer.get("owner") == _shadow_owner:
			_buffers.remove_meta(SHADOW_OFFER)
		_shadow_owner = 0
	if not packet.is_empty():
		if not ambient.is_empty() and ambient.scope == packet.scope and ambient.frame == packet.frame:
			if _buffers.has_meta(AmbientFrame.DRAW_RECEIPT):
				_buffers.remove_meta(AmbientFrame.DRAW_RECEIPT)
			_ambient_render_offer = ambient
		var tagged := {"transport":_transport_id,"packet":packet}
		if _ambient_render_offer.has("grass_rows"):
			tagged.stock_ambient_grass = _ambient_render_offer.grass_rows
		if _ambient_render_offer.has("keyhole"):
			tagged.stock_ambient_keyhole = _ambient_render_offer.keyhole
		if not raw.is_empty() and raw.scope == packet.scope and raw.frame == packet.frame:
			tagged.stock_raw_ao = raw
		tagged.make_read_only()
		_buffers.set_meta(PACKET, tagged)
		return
	var stored: Dictionary = _buffers.get_meta(PACKET, {})
	if stored.get("transport") == _transport_id:
		_buffers.remove_meta(PACKET)

func _render_callback(_stage: int, data: RenderData) -> void:
	var candidate := data.get_render_scene_buffers() as RenderSceneBuffersRD
	if candidate != null and candidate.get_render_target() == _target and candidate != _buffers:
		_replace_packet({})
		_buffers = candidate

func _release_buffers(_keep_alive: CompositorEffect) -> void:
	_replace_packet({})
	_buffers = null

func close() -> void:
	if not _open:
		return
	_open = false
	_pending = {}
	_ambient_pending = {}
	_stock_raw_pending = {}
	_scope = {}
	RenderingServer.frame_pre_draw.disconnect(_queue_draw)
	var camera := _camera.get_ref() as Camera3D
	if _actor_order != null:
		_actor_order.retire()
		Stack.remove(camera,_actor_order)
	if is_instance_valid(camera):
		Stack.remove(camera, self)
	_camera = null
	# The scene drops its reference after close. Retain this transport through
	# the queued cleanup and any earlier render commands for this view.
	RenderingServer.call_on_render_thread(_release_buffers.bind(self))
