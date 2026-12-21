extends RefCounted

# One source per controlled-creature lifetime. InteractInput owns the key
# bindings and cycling state for the session, including an area load.
const BACKEND := &"NwnAlloy"
const Lifetime = preload("res://systems/native_data/entity_presentation_lifetime.gd")
const MODIFIERS := [KEY_CTRL, KEY_SHIFT, KEY_ALT, KEY_META]

class Source extends "res://tools/alloy/cx_interact_data.gd":
	func window_key(name: String) -> int:
		var key := OS.find_keycode_from_string(name)
		return 0 if key == KEY_UNKNOWN else int(key)

	func window_key_name(code: int) -> String:
		return OS.get_keycode_string(code) if code > 0 and code != KEY_UNKNOWN else ""

var session
var ui
var generation := -1
var view := 0
var _source: Source
var _player := -1
var _lifetime: Array = []
var _failure := ""
var _last_view := 0
var _active := false
var _mouse_active := false
var _target_serial := 0
var _target_desktop
var mouse = preload("res://tools/alloy/cx_mouse_look.gd").new()

func mouse_input(event: InputEvent) -> bool:
	if not _mouse_active or not _current() or not _failure.is_empty(): return false
	if session._alloy_renderer.free_active(): return false
	return mouse.event_input(self, event)

func release_mouse() -> void:
	# The window input node can survive a controlled-actor change. Discard
	# presses, double-click history and hover belonging to this mouse only.
	if _mouse_active and is_instance_valid(session.world_input) and session.world_input.alloy_mouse == mouse:
		session.world_input._clear_pointer_state()
	if mouse.target_serial != 0:
		_target_serial += 1
		mouse.target_serial = 0
	if _mouse_active and not session._alloy_renderer.free_active(): mouse.release(self)

func hide_pick(id: int) -> bool:
	if not _mouse_active or not _current() or not _failure.is_empty(): return true
	var result: Variant = ClassDB.class_call_static(BACKEND, &"cx_mouse_hide", generation, view, id)
	if result is int: return result != 0
	_failure = str(result)
	return true

func pointer_walk_allowed() -> bool:
	if not _mouse_active or not _current() or not _failure.is_empty(): return false
	var result: Variant = ClassDB.class_call_static(BACKEND, &"cx_mouse_walk", generation, view)
	if result is int: return result != 0
	_failure = str(result)
	return false

func _current() -> bool:
	return _source != null and is_instance_valid(ui) and not ui.closed and is_instance_valid(ui.desktop) \
		and not ui.desktop.closed and _player == ui.controlled_id and _player == ui.desktop.actor_id \
		and generation == ui.desktop.generation and Lifetime.matches(ui.desktop.actor(), _lifetime)

func _target_changed(active: bool) -> void:
	if not active and mouse.target_serial == 0: return
	_target_serial += 1
	mouse.target_serial = _target_serial if active else 0
	if active and _active and _current() and _target_desktop == ui.desktop:
		# Prompt creation can run in another CX callback. Do not enter the
		# native dispatcher until it has returned. Never reuse a new prompt.
		_activate_target.call_deferred(view, _target_serial, ui.desktop.target)

func _owns_target(owner: int, serial: int, binding: Dictionary) -> bool:
	if owner != view or serial != _target_serial or not _active or not _failure.is_empty() or not _current() \
			or _target_desktop != ui.desktop or not is_same(binding, ui.desktop.target) \
			or not ui.desktop._target_input_current() or not ui.presentation_enabled or ui.gui_suspended \
			or _source._interaction_scope().is_empty() or not session.world.ready_for_control() \
			or session.peer.get_status() != StreamPeerTCP.STATUS_CONNECTED: return false
	var order = ui.desktop.action_pointer_order()
	var lease = ui.desktop.script_pointer if int(binding.get("type", 0)) == 45 else ui.desktop
	return is_instance_valid(order) and order.has_pointer_owner(lease)

func _activate_target(owner: int, serial: int, binding: Dictionary) -> void:
	if not _owns_target(owner, serial, binding): return
	var pointer = session.world_input
	if not is_instance_valid(pointer) or pointer.registry != ui.world_registry: return
	var hovered := int(pointer.presented_hover)
	var object: Dictionary = ui.desktop.objects.get(hovered, {})
	if hovered <= 0 or pointer.last_hit.get("id") != hovered or object.is_empty() \
			or not _source._interaction_visible(object, hovered, int(object.objectType), Lifetime.token(object)):
		hovered = Source.INTERACT_INVALID
	var result: Variant = ClassDB.class_call_static(BACKEND, &"cx_mouse_activate",
			generation, owner, serial, hovered, ui.desktop.target_allowed_types())
	if not result is int:
		_failure = str(result)
		return
	if result == -1: return
	if result != 0:
		_failure = "Unexpected CX forced object without a target lock owner"
		return
	if not _owns_target(owner, serial, binding) or not ui.get_window().has_focus(): return
	var pick: Dictionary = pointer.alloy_target_click()
	if pick.has("hit") and _owns_target(owner, serial, binding):
		ui.desktop.world_click(pick.hit)

func retire() -> String:
	release_mouse()
	_active = false
	_mouse_active = false
	if is_instance_valid(_target_desktop) and _target_desktop.target_changed.is_connected(_target_changed):
		_target_desktop.target_changed.disconnect(_target_changed)
	_target_desktop = null
	if _source != null:
		var error: String = ClassDB.class_call_static(BACKEND, &"cx_interact_end", generation, view)
		if not error.is_empty(): return error
		_source = null
		view = 0
		generation = -1
		_player = -1
		_lifetime = []
	return _failure

func close() -> String:
	var error := retire()
	if _last_view != 0 and _source == null:
		var issue: String = ClassDB.class_call_static(BACKEND, &"cx_interact_close", _last_view)
		if not issue.is_empty(): return issue
		_last_view = 0
	return error

func suspend(epoch: int, world) -> String:
	# Hiding the HUD leaves the world live. Keep the same mouse admission
	# and let CX gate action capture and free camera independently of Interact.
	if is_instance_valid(world) and is_instance_valid(ui) and ui.gui_suspended and ui.presentation_admitted \
			and not ui.playing_options_active and is_instance_valid(ui.desktop) and ui.controlled_id == world.controlled_id \
			and world.ready_for_control() and world.desired.has(world.controlled_id):
		return sync(epoch, false)
	release_mouse()
	_active = false
	_mouse_active = false
	if not _current() or epoch != generation or not is_instance_valid(world) \
			or _player != world.controlled_id or not world.desired.has(_player):
		return retire()
	return _failure

func sync(epoch: int, visible := true) -> String:
	if not _failure.is_empty(): return _failure
	if _source != null and (generation != epoch or not _current() or _target_desktop != ui.desktop):
		var error := retire()
		if not error.is_empty(): return error
	if _source == null:
		var actor: Dictionary = ui.desktop.actor()
		if actor.is_empty() or ui.desktop.actor_id != ui.controlled_id or ui.desktop.generation != epoch: return ""
		var source := Source.new()
		source.ui = ui
		source.session = session
		var id := source.get_instance_id()
		var error: String = ClassDB.class_call_static(BACKEND, &"cx_interact_begin", epoch, id, source,
				ui.controlled_id, PackedInt32Array(MODIFIERS))
		if not error.is_empty(): return error
		view = id
		generation = epoch
		_source = source
		_player = ui.controlled_id
		_lifetime = Lifetime.token(actor)
		_last_view = id
		_target_desktop = ui.desktop
		_target_desktop.target_changed.connect(_target_changed)
	_active = visible
	_mouse_active = true
	if not session._alloy_renderer.free_active(): mouse.sync(self)
	return _failure

func player_input(connection: int, message: Dictionary) -> void:
	if not _current() or not _failure.is_empty() or session.session_connection != connection \
			or message.get("generation") != generation or message.get("actorId") != _player \
			or message.get("areaId") != ui.desktop.area_id or _source._interaction_scope().is_empty() \
			or message.get("lifetime") != ui.desktop.actor().get("clientKnownLifetime"): return
	var bytes := Marshalls.base64_to_raw(message.data)
	_failure = ClassDB.class_call_static(BACKEND, &"cx_mouse_request", generation, view, bytes)

func release(code: int) -> void:
	if _last_view == 0 or code == 0 or not _failure.is_empty(): return
	_failure = ClassDB.class_call_static(BACKEND, &"cx_interact_up", code)

func press(code: int, repeated: bool) -> bool:
	if not _mouse_active or not _current() or code == 0 or not _failure.is_empty(): return false
	var input = session.world_input
	var free: bool = (ui.presentation_enabled or ui.gui_suspended) and ui.get_window().has_focus() and not ui.chat.keyboard \
			and is_instance_valid(input) and input.can_process() and not input.smoke_locked \
			and not input.is_detached_camera_active() and not ui.key_bindings.blocked() \
			and session.enhancement_world_input_allowed()
	var taken: Variant = ClassDB.class_call_static(BACKEND, &"cx_interact_key", generation, view,
			code, 1, int(repeated), int(free))
	if taken is int: return taken != 0
	_failure = str(taken)
	return true
