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
var mouse = preload("res://tools/alloy/cx_mouse_look.gd").new()

func mouse_input(event: InputEvent) -> bool:
	if not _active or not _current() or not _failure.is_empty(): return false
	if session._alloy_renderer.free_active(): return false
	return mouse.event_input(self, event)

func release_mouse() -> void:
	if _active and not session._alloy_renderer.free_active(): mouse.release(self)

func hide_pick(id: int) -> bool:
	if not _active or not _current() or not _failure.is_empty(): return true
	var result: Variant = ClassDB.class_call_static(BACKEND, &"cx_mouse_hide", generation, view, id)
	if result is int: return result != 0
	_failure = str(result)
	return true

func pointer_walk_allowed() -> bool:
	if not _active or not _current() or not _failure.is_empty(): return false
	var result: Variant = ClassDB.class_call_static(BACKEND, &"cx_mouse_walk", generation, view)
	if result is int: return result != 0
	_failure = str(result)
	return false

func _current() -> bool:
	return _source != null and is_instance_valid(ui) and not ui.closed and is_instance_valid(ui.desktop) \
		and not ui.desktop.closed and _player == ui.controlled_id and _player == ui.desktop.actor_id \
		and generation == ui.desktop.generation and Lifetime.matches(ui.desktop.actor(), _lifetime)

func retire() -> String:
	release_mouse()
	_active = false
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
	release_mouse()
	_active = false
	# A hidden HUD can be carried into an area. Retain the native window
	# source for free camera without routing ordinary HUD input to it.
	if is_instance_valid(world) and is_instance_valid(ui) and ui.gui_suspended and ui.presentation_admitted \
			and is_instance_valid(ui.desktop) and ui.controlled_id == world.controlled_id \
			and world.ready_for_control() and world.desired.has(world.controlled_id):
		return sync(epoch, false)
	if not _current() or epoch != generation or not is_instance_valid(world) \
			or _player != world.controlled_id or not world.desired.has(_player):
		return retire()
	return _failure

func sync(epoch: int, visible := true) -> String:
	if not _failure.is_empty(): return _failure
	if _source != null and (generation != epoch or not _current()):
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
	_active = visible
	if visible and not session._alloy_renderer.free_active(): mouse.sync(self)
	return _failure

func conversation_opened(owner: int) -> void:
	if not _current() or not _failure.is_empty(): return
	_failure = ClassDB.class_call_static(BACKEND, &"cx_interact_conversation", generation, view, owner)

func release(code: int) -> void:
	if _last_view == 0 or code == 0 or not _failure.is_empty(): return
	_failure = ClassDB.class_call_static(BACKEND, &"cx_interact_up", code)

func press(code: int, repeated: bool) -> bool:
	if not _active or not _current() or code == 0 or not _failure.is_empty(): return false
	var input = session.world_input
	var free: bool = ui.presentation_enabled and ui.get_window().has_focus() and not ui.chat.keyboard \
			and is_instance_valid(input) and input.can_process() and not input.smoke_locked \
			and not input.is_detached_camera_active() and not ui.key_bindings.blocked() \
			and session.enhancement_world_input_allowed()
	var taken: Variant = ClassDB.class_call_static(BACKEND, &"cx_interact_key", generation, view,
			code, 1, int(repeated), int(free))
	if taken is int: return taken != 0
	_failure = str(taken)
	return true
