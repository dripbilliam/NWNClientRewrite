extends CompositorEffect

const Offer := preload("stock_water_copy_offer.gd")
const Stack := preload("res://systems/native_render/camera_effects.gd")
const PHASE := &"EFFECT_CALLBACK_TYPE_STOCK_PRE_WATER"
const RECEIPT := &"nwn_stock_water_copy_receipt_v1"

var _world: WeakRef
var _eye: WeakRef
var _scope: Dictionary
var _pending: Dictionary
var _retained_offer: Dictionary
var sample_count := 0
var _last_frame := -1
var _owner_rid := RID()
var _sent := false
var _state_lock := Mutex.new()
var _captured_current := false
var _last_failure := -1

# Accessed on the render thread only.
var _buffers: RenderSceneBuffersRD
var _expected_frame := -1
var _submitted_frame := -1

func attach(world: Node3D, generation: int, eye: Camera3D, verified: bool) -> bool:
	if _owner_rid.is_valid() or not verified or not ClassDB.class_has_integer_constant(&"CompositorEffect", PHASE):
		return false
	var scope := Offer.from_view(world,generation,eye)
	if scope.is_empty():
		return false
	var samples := Offer.supports_viewport(eye.get_viewport(),verified)
	if samples == 0:
		return false
	var rid := get_rid()
	if not rid.is_valid():
		return false
	sample_count = samples
	_scope = scope
	_world = weakref(world)
	_eye = weakref(eye)
	_owner_rid = rid
	effect_callback_type = ClassDB.class_get_integer_constant(&"CompositorEffect",PHASE)
	Stack.install(eye,self)
	RenderingServer.frame_pre_draw.connect(_queue_draw)
	return true

func _can_submit() -> bool:
	if not _owner_rid.is_valid() or not enabled:
		return false
	_state_lock.lock()
	var captured := _captured_current and _last_failure < 0
	_state_lock.unlock()
	if not captured:
		return false
	var owner := _world.get_ref() as Node3D
	var eye := _eye.get_ref() as Camera3D
	return Offer.matches_view(_scope, owner, eye) and Offer.supports_viewport(eye.get_viewport(), true) == sample_count

func offer(frame: int, parts: Array) -> bool:
	if frame <= _last_frame or frame != Engine.get_process_frames():
		return false
	_pending = Offer.stamp(_scope, frame, sample_count, _owner_rid, parts) if _can_submit() else {}
	_retained_offer = _pending
	if _pending.is_empty():
		return false
	_last_frame = frame
	return true

func set_current_parts(parts: Array) -> void:
	if _retained_offer.is_empty() or parts == _retained_offer.parts:
		return
	# A roster change can happen between clock offers, after the owner changed
	# material bindings. Never carry the old roster into the next draw.
	_pending = {}
	_retained_offer = Offer.stamp(_scope, _retained_offer.frame, sample_count, _owner_rid, parts)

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
	var packet := _retained_offer
	_pending = {}
	if not packet.is_empty():
		if not _can_submit():
			packet = {}
			_retained_offer = {}
		else:
			var frame := Engine.get_process_frames()
			if packet.frame != frame:
				packet = Offer.stamp(_scope, frame, sample_count, _owner_rid, packet.parts)
	if packet.is_empty() and not _sent:
		return
	_sent = not packet.is_empty()
	# Keep the effect alive until the render command has finished.
	RenderingServer.call_on_render_thread(_replace.bind(packet, _owner_rid, _scope.target, self))

func _replace(packet: Dictionary, owner: RID, target: RID, _keep_alive: RefCounted = null) -> void:
	if _buffers == null or _buffers.get_render_target() != target:
		return
	if not packet.is_empty():
		if packet.frame == _submitted_frame:
			# A repeated draw in the same process frame must earn its own receipt.
			_clear_metadata(RECEIPT, owner, target)
		_submitted_frame = packet.frame
		_expected_frame = packet.frame
		_buffers.set_meta(Offer.PACKET, packet)
		return
	_expected_frame = -1
	_submitted_frame = -1
	_clear_metadata(Offer.PACKET, owner, target)
	_clear_metadata(RECEIPT, owner, target)

func _clear_metadata(key: StringName, owner: RID, target: RID) -> void:
	var old: Dictionary = _buffers.get_meta(key, {})
	if old.get("effect") == owner and old.get("target") == target:
		_buffers.remove_meta(key)

func _render_callback(_stage: int, data: RenderData) -> void:
	var candidate := data.get_render_scene_buffers() as RenderSceneBuffersRD
	if candidate != null and candidate.get_render_target() == _scope.target:
		if _buffers != candidate and _buffers != null:
			_replace({},get_rid(),_scope.target)
		_buffers = candidate
		var expected := _expected_frame
		_expected_frame = -1
		var receipt: Dictionary = candidate.get_meta(RECEIPT,{}) if expected >= 0 else {}
		_state_lock.lock()
		_captured_current = true
		if expected >= 0 and (receipt.get("effect") != get_rid() or receipt.get("target") != _scope.target
			or receipt.get("frame") != expected or receipt.get("samples") != sample_count or receipt.get("ready") != true):
			_last_failure = maxi(_last_failure,expected)
		_state_lock.unlock()

func _clear(owner: RID, target: RID, _keep_alive: RefCounted) -> void:
	_replace({},owner,target)
	_buffers = null
	_expected_frame = -1

func close() -> void:
	if not _owner_rid.is_valid():
		return
	RenderingServer.frame_pre_draw.disconnect(_queue_draw)
	var eye := _eye.get_ref() as Camera3D
	Stack.remove(eye,self)
	RenderingServer.call_on_render_thread(_clear.bind(_owner_rid,_scope.target,self))
	_pending = {}
	_retained_offer = {}
	_sent = false
	_owner_rid = RID()
	_state_lock.lock()
	_captured_current = false
	_state_lock.unlock()
