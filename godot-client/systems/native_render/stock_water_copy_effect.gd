extends CompositorEffect

const Offer := preload("stock_water_copy_offer.gd")
const Stack := preload("res://systems/native_render/camera_effects.gd")
const PHASE := &"EFFECT_CALLBACK_TYPE_STOCK_PRE_WATER"
const RECEIPT := &"nwn_stock_water_copy_receipt_v1"

var _world: WeakRef
var _eye: WeakRef
var _scope: Dictionary
var _pending: Dictionary
var _last_frame := -1
var _owner_rid := RID()
var _sent := false
var _state_lock := Mutex.new()
var _captured_current := false
var _last_failure := -1

# Accessed on the render thread only.
var _buffers: RenderSceneBuffersRD

func attach(world: Node3D, generation: int, eye: Camera3D, verified: bool) -> bool:
	if _owner_rid.is_valid() or not verified or not ClassDB.class_has_integer_constant(&"CompositorEffect", PHASE):
		return false
	var scope := Offer.from_view(world,generation,eye)
	if scope.is_empty() or Offer.supports_viewport(eye.get_viewport(),verified) == 0:
		return false
	var rid := get_rid()
	if not rid.is_valid():
		return false
	_scope = scope
	_world = weakref(world)
	_eye = weakref(eye)
	_owner_rid = rid
	effect_callback_type = ClassDB.class_get_integer_constant(&"CompositorEffect",PHASE)
	Stack.install(eye,self)
	RenderingServer.frame_pre_draw.connect(_queue_draw)
	return true

func offer(frame: int, parts: Array) -> bool:
	if (not _owner_rid.is_valid() or not ready() or frame <= _last_frame or frame != Engine.get_process_frames()):
		return false
	var owner := _world.get_ref() as Node3D
	var eye := _eye.get_ref() as Camera3D
	if Offer.from_view(owner,_scope.generation,eye) != _scope:
		_pending = {}
		return false
	var sample_count := Offer.supports_viewport(eye.get_viewport(),true)
	_pending = Offer.stamp(_scope,frame,sample_count,_owner_rid,parts)
	if _pending.is_empty():
		return false
	_last_frame = frame
	return true

func current_main_thread_offer(frame: int) -> Dictionary:
	if frame != Engine.get_process_frames() or frame != _last_frame or _pending.is_empty():
		return {}
	return _pending

func ready() -> bool:
	_state_lock.lock()
	var captured := _captured_current
	_state_lock.unlock()
	return captured

func last_failure() -> int:
	_state_lock.lock()
	var frame := _last_failure
	_state_lock.unlock()
	return frame

func _queue_draw() -> void:
	if _pending.is_empty() and not _sent:
		return
	var packet := _pending
	_pending = {}
	_sent = not packet.is_empty()
	RenderingServer.call_on_render_thread(_replace.bind(packet,_owner_rid,_scope.target))

func _replace(packet: Dictionary, owner: RID, target: RID) -> void:
	if _buffers == null or _buffers.get_render_target() != target:
		return
	if not packet.is_empty():
		_buffers.set_meta(Offer.PACKET,packet)
		return
	var old: Dictionary = _buffers.get_meta(Offer.PACKET,{})
	if old.get("effect") == owner:
		_buffers.remove_meta(Offer.PACKET)

func _render_callback(_stage: int, data: RenderData) -> void:
	var candidate := data.get_render_scene_buffers() as RenderSceneBuffersRD
	if candidate != null and candidate.get_render_target() == _scope.target:
		if _buffers != candidate and _buffers != null:
			_replace({},get_rid(),_scope.target)
		_buffers = candidate
		var receipt: Dictionary = candidate.get_meta(RECEIPT,{})
		_state_lock.lock()
		_captured_current = true
		if (receipt.get("effect") == get_rid() and receipt.get("target") == _scope.target
			and receipt.get("frame") is int and receipt.get("ready") == false):
			_last_failure = maxi(_last_failure,receipt.frame)
		_state_lock.unlock()

func _clear(owner: RID, target: RID) -> void:
	_replace({},owner,target)
	_buffers = null

func close() -> void:
	if not _owner_rid.is_valid():
		return
	RenderingServer.frame_pre_draw.disconnect(_queue_draw)
	var eye := _eye.get_ref() as Camera3D
	Stack.remove(eye,self)
	RenderingServer.call_on_render_thread(_clear.bind(_owner_rid,_scope.target))
	_pending = {}
	_sent = false
	_owner_rid = RID()
	_state_lock.lock()
	_captured_current = false
	_state_lock.unlock()
