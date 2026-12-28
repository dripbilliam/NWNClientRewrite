extends RefCounted

# One controlled player's window. CX owns the drag, aim point, cursor key,
# action mode and camera impulses. Retain only the OS capture lease and
# pending native event required to deliver the original accepted press.
const BACKEND := &"NwnAlloy"
const Bindings = preload("res://systems/native_key_bindings.gd")
const Cursor = preload("res://systems/native_data/mouse_cursor.gd")
enum { SYNC, KEY_DOWN, KEY_UP, PRESS, RELEASE, MOTION, LOST }

var owns_look := false
var action := false
var target_serial := 0
var point := Vector2.ZERO
var _previous_mode := -1
var _pending: InputEventMouseButton
var _forwarding := false
var _size := Vector2i.ZERO

func _restore() -> void:
	if _previous_mode >= 0 and Input.mouse_mode == Input.MOUSE_MODE_CAPTURED:
		Input.mouse_mode = _previous_mode
	_previous_mode = -1

func release(owner) -> void:
	if owner.view != 0 and _size.x > 0 and _size.y > 0 and owner._failure.is_empty():
		_send(owner, LOST)
	_restore()
	_pending = null
	owns_look = false
	action = false

func sync(owner) -> void:
	_send(owner, SYNC)

static func window_event(event: InputEvent) -> Vector2i:
	if event is InputEventKey:
		return Vector2i(KEY_DOWN if event.pressed else KEY_UP, Bindings.physical(event))
	if event is InputEventMouseMotion: return Vector2i(MOTION, 0)
	if event is InputEventMouseButton:
		var button := 0
		match event.button_index:
			MOUSE_BUTTON_LEFT: button = 1
			MOUSE_BUTTON_MIDDLE: button = 2
			MOUSE_BUTTON_RIGHT: button = 3
			MOUSE_BUTTON_XBUTTON1: button = 4
			MOUSE_BUTTON_XBUTTON2: button = 5
			_: return Vector2i(-1, 0)
		return Vector2i(PRESS if event.pressed else RELEASE, button)
	return Vector2i(-1, 0)

static func window_fields(kind: int, code: int, event: InputEvent, transform: Transform2D, pos: Vector2,
		size: Vector2i, focused: bool, blocked: bool, covered: bool, cursor_id: int) -> PackedInt32Array:
	var delta := Vector2.ZERO
	if event is InputEventMouseMotion:
		delta = event.screen_relative
		if delta == Vector2.ZERO: delta = transform.basis_xform(event.relative)
	var pixel := Vector2i((transform * pos).floor())
	return PackedInt32Array([kind, code, int(event is InputEventKey and event.echo),
		int(event is InputEventKey and code in [KEY_CTRL, KEY_SHIFT, KEY_ALT, KEY_META]),
		pixel.x, pixel.y, roundi(delta.x), roundi(delta.y), size.x, size.y,
		int(focused), int(blocked), int(covered), cursor_id])

func event_input(owner, event: InputEvent) -> bool:
	if _forwarding: return false
	var input := window_event(event)
	return input.x >= 0 and _send(owner, input.x, event, input.y)

func _send(owner, kind: int, event: InputEvent = null, code := 0) -> bool:
	var session = owner.session
	var window: Window = session.root
	var ui = owner.ui
	var pointer = session.world_input
	var controller = session.controller
	var transform := window.get_final_transform()
	var pos := Vector2.ZERO
	var cursor_id := 0
	var focused := kind != LOST and window.has_focus()
	var blocked := true
	var covered := false
	if kind != LOST:
		if window.size.x <= 0 or window.size.y <= 0:
			release(owner)
			return false
		_size = window.size
		pos = event.position if event is InputEventMouse else window.get_mouse_position()
		if is_instance_valid(ui.mouse_cursor):
			var cursor = ui.mouse_cursor
			cursor_id = Cursor.variant(cursor.desired.id, cursor.desired.allow_pressed, cursor.pressed)
		blocked = not focused or not ui.presentation_admitted or ui.playing_options_active \
			or (not ui.presentation_enabled and not ui.gui_suspended) \
			or ui.modal_order.has_live_top() or session.camera_cutscene or session.snapshot_transition_waiting() \
			or not is_instance_valid(controller) or controller.gameplay_input_blocked or controller.follow_state == null \
			or not is_instance_valid(pointer) or not pointer.can_process() \
			or ui.key_bindings.blocked() or window.gui_is_dragging() \
			or (_previous_mode < 0 and Input.mouse_mode == Input.MOUSE_MODE_CAPTURED)
		covered = kind == PRESS and not blocked and pointer._pointer_surface_blocked(pos)
	var fields := window_fields(kind, code, event, transform, pos, _size, focused, blocked, covered, cursor_id)
	var pixel := Vector2i(fields[4], fields[5])
	var result: Variant = ClassDB.class_call_static(BACKEND, &"cx_mouse_window", owner.generation, owner.view, fields)
	if not result is Array:
		owner._failure = str(result)
		_pending = null
		_restore()
		return true
	owns_look = bool(result[0] & 2)
	action = bool(result[10])
	# The mode can change while the stock middle drag has the OS capture.
	# Release that drag before taking a new lease, keeping held keys intact.
	if owns_look and is_instance_valid(controller) and controller.alloy_mouse == self and controller.dragging:
		controller.cancel_pointer_drag()
	if result[3]:
		if _previous_mode < 0:
			_previous_mode = Input.mouse_mode
			Input.mouse_mode = Input.MOUSE_MODE_CAPTURED
		if Input.mouse_mode != Input.MOUSE_MODE_CAPTURED:
			owner._failure = "CX mouse capture was refused by the window"
			return true
	else:
		_restore()
	if result[4] and focused:
		window.warp_mouse(transform.affine_inverse() * Vector2(result[5], result[6]))
	if result[11] != 0.0 or result[12] != 0.0:
		controller.follow_state.input({"yaw":result[11], "pitch":result[12]})
	var forwarded := bool(result[0] & 1)
	if action or (event is InputEventMouse and (pixel.x != result[1] or pixel.y != result[2])):
		point = transform.affine_inverse() * Vector2(result[1], result[2])
		if event is InputEventMouse: event.position = point
	# CX clears relative motion in the event handler. Subpixel motion can
	# round to zero even when the original window event must pass through.
	if event is InputEventMouseMotion and (bool(result[0] & 4) if session._alloy_renderer.area_clock_version == 18 else action):
		event.relative = Vector2.ZERO
		event.screen_relative = Vector2.ZERO
	if kind == PRESS and code == 3 and not forwarded: _pending = event
	if result[7]:
		var press := _pending
		_pending = null
		if press == null:
			owner._failure = "CX released a pointer press outside its window lifetime"
			return true
		press.position = transform.affine_inverse() * Vector2(result[8], result[9])
		_forwarding = true
		window.push_input(press, true)
		_forwarding = false
	if (kind == RELEASE and code == 3) or result[3] or blocked or not focused: _pending = null
	return not forwarded
