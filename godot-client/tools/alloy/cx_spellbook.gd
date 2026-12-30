extends Node

const BACKEND := &"NwnAlloy"
const Inputs = preload("res://tools/alloy/cx_spell_data.gd")
const Lifetime = preload("res://systems/native_data/entity_presentation_lifetime.gd")
const KEYS := [KEY_ESCAPE, KEY_ENTER, KEY_KP_ENTER, KEY_BACKSPACE, KEY_DELETE, KEY_TAB, KEY_LEFT,
	KEY_RIGHT, KEY_UP, KEY_DOWN, KEY_HOME, KEY_END, KEY_F2, KEY_A, KEY_C, KEY_E, KEY_Q, KEY_V, KEY_X, KEY_F1, KEY_F12,
	KEY_CTRL, KEY_SHIFT, KEY_ALT, KEY_META]
const BOOK := 1
const QUICKCAST := 2
const RADIAL := 3
const HIT := 4

var generation := -1
var view := 0
var installed := false
var opened := false
var keyboard := false
var desktop
var ui
var _data
var _failure := ""
var _lifetime := []
var _character := ""
var _player := -1
var _pending_toggle := false
var _suspended := false
# Server popups and panel restrictions address this same book, including a
# request received while the first player snapshot is still arriving.
var wanted: bool:
	get: return opened or _pending_toggle
var _cursor := {}

func setup(owner_desktop) -> void:
	desktop = owner_desktop
	ui = desktop.owner_ui

func _current() -> bool:
	return view != 0 and is_instance_valid(desktop) and not desktop.closed and is_instance_valid(ui) \
		and not ui.closed and generation == desktop.generation and _player == desktop.actor_id \
		and _player == ui.controlled_id and Lifetime.matches(desktop.actor(), _lifetime)

func retire() -> String:
	if not _cursor.is_empty() and is_instance_valid(desktop) and is_same(_cursor, desktop.target):
		desktop.cancel_target()
	_cursor = {}
	if view != 0:
		var error: String = ClassDB.class_call_static(BACKEND, &"cx_spell_end", generation, view)
		if not error.is_empty(): return error
		_data.clear()
		_data = null
	generation = -1
	view = 0
	_player = -1
	_lifetime = []
	_character = ""
	installed = false
	opened = false
	keyboard = false
	_pending_toggle = false
	return ""

func close() -> void:
	var error := retire()
	if not error.is_empty(): push_error(error)

func suspend(epoch: int, world) -> String:
	if view == 0: return ""
	if not _current() or epoch != generation or not ui.presentation_admitted or not _data._current() \
			or world.controlled_id != _player or not world.desired.has(_player) or world.area_id != desktop.area_id:
		return retire()
	_suspended = true
	if not installed: return ""
	var issue := _state(get_viewport().get_mouse_position())
	if not issue.is_empty(): return issue
	window(0)
	return _failure

func sync(epoch: int, session) -> String:
	_suspended = false
	if not _failure.is_empty(): return _failure
	var identity: String = session.current_character_profile()
	if view != 0 and (not _current() or epoch != generation or identity != _character):
		var released := retire()
		if not released.is_empty(): return released
	var actor: Dictionary = desktop.actor()
	if identity.is_empty() or actor.is_empty() or desktop.actor_id != ui.controlled_id: return ""
	if view == 0:
		# Each admission has its own object ID, including control changes in one area.
		var source := Inputs.new()
		source.setup(desktop)
		var issue: String = ClassDB.class_call_static(BACKEND, &"cx_spell_begin", epoch,
			source.get_instance_id(), source, desktop.actor_id, identity, PackedInt32Array(KEYS))
		if not issue.is_empty(): return issue
		_data = source
		_lifetime = Lifetime.token(actor)
		_player = desktop.actor_id
		_character = identity
		generation = epoch
		view = source.get_instance_id()
	_data.world_input = session.world_input
	var issue: String = _data.sync(epoch, view, actor)
	if not issue.is_empty(): return issue
	if not _data.ready:
		if installed: return retire()
		return ""
	issue = _state(get_viewport().get_mouse_position())
	if not issue.is_empty(): return issue
	installed = true
	if _pending_toggle:
		_pending_toggle = false
		window(BOOK)
	if not _failure.is_empty(): return _failure
	return receive()

func _state(point: Vector2, event: InputEventWithModifiers = null, covered := false) -> String:
	var at := Vector2i((get_viewport().get_final_transform() * point).floor())
	var frame = desktop.quickbar_frame
	var slot := -1
	if event is InputEventMouseButton and not event.pressed and frame.cx_bar == null and frame.alloy_pick.is_valid():
		slot = frame.alloy_pick.call(point)
	var modal: bool = _suspended or ui.playing_options_active or ui.modal_order.has_live_top() or ui.gui_suspended
	var state := PackedInt32Array([int(get_window().has_focus()), int(modal), int(is_instance_valid(ui.nui) and ui.nui.blocks_pointer(point)),
		int(covered), int(event.shift_pressed if event != null else Input.is_key_pressed(KEY_SHIFT)),
		int(event.ctrl_pressed if event != null else Input.is_key_pressed(KEY_CTRL)),
		int(event.alt_pressed if event != null else Input.is_key_pressed(KEY_ALT)), at.x, at.y,
		2 if event is InputEventMouseButton and event.double_click else 1, slot])
	if ClassDB.class_has_method(BACKEND, &"cx_spell_catalog"):
		state.append(int(ui.alloy_keyboard_mode(get_viewport())))
	if ui.alloy_interact != null:
		var issue: String = ui.alloy_interact.sync_target_owner()
		if not issue.is_empty(): return issue
	return ClassDB.class_call_static(BACKEND, &"cx_spell_state", generation, view, _data.hovered_id(),
		_data.player_position(), state)

func _result(value: Variant) -> int:
	if not value is int:
		_failure = str(value)
		return 0
	keyboard = bool(value & 2)
	opened = bool(value & 8)
	return value

func window(command: int, at := Vector2i.ZERO) -> int:
	if not installed or not _current() or not _failure.is_empty(): return 0
	return _result(ClassDB.class_call_static(BACKEND, &"cx_spell_window", generation, view, command, at.x, at.y))

func open() -> void:
	if not wanted: toggle_book()

func toggle_book() -> void:
	if not installed:
		_pending_toggle = not _pending_toggle
		return
	window(BOOK)

func blocks_pointer(point: Vector2) -> bool:
	var at := Vector2i((get_viewport().get_final_transform() * point).floor())
	return bool(window(HIT, at) & 1)

func held_key(key: int) -> void:
	if key <= 0 or not installed or not _current() or not _failure.is_empty(): return
	if ClassDB.class_has_method(BACKEND, &"cx_spell_catalog"):
		_failure = ClassDB.class_call_static(BACKEND, &"cx_spell_key_held", generation, view, key)

func key_input(event: InputEventKey, key: int, entered: String) -> bool:
	if not installed or not _current(): return false
	_failure = _state(get_viewport().get_mouse_position(), event)
	if not _failure.is_empty(): return true
	var paste := DisplayServer.clipboard_get() if keyboard and event.ctrl_pressed and key == KEY_V else ""
	var flags := _result(ClassDB.class_call_static(BACKEND, &"cx_spell_key", generation, view, key,
			"" if event.ctrl_pressed or event.alt_pressed or event.meta_pressed else entered, paste))
	if _failure.is_empty(): _failure = receive()
	return bool(flags & 1) or keyboard or not _failure.is_empty()

# A spell view is valid for this pointer dispatch only after its state was accepted.
func pointer_state(event: InputEventMouse, stock: bool) -> Variant:
	if not installed or not _current(): return 0
	var issue := _state(event.position, event, stock)
	if not issue.is_empty(): return issue
	return view

func legacy_mouse_chord(button: int, at: Vector2i) -> bool:
	return bool(window(4 + button, at) & 1)

func receive() -> String:
	if not installed or not _current(): return ""
	window(0)
	while _failure.is_empty() and _current():
		var row: Variant = ClassDB.class_call_static(BACKEND, &"cx_spell_event", generation, view)
		if not row is Array: return str(row)
		if row.is_empty(): break
		if row.size() != 10: return "Malformed spell command"
		var error := _dispatch(row)
		if not error.is_empty(): return error
	return _failure

func _dispatch(row: Array) -> String:
	var spell := int(row[1])
	var target := int(row[2])
	var index := int(row[3])
	var domain := int(row[4])
	var meta := int(row[5])
	var spontaneous := int(row[6])
	var slot := int(row[7])
	match row[0]:
		"sound":
			if ClassDB.class_has_method(BACKEND, &"cx_spell_catalog"):
				return "Unexpected legacy spell sound command"
			ui.gui_sound_requested.emit(row[9])
		"copy": DisplayServer.clipboard_set(row[9])
		"examine":
			ui.examine.present_spell(spell)
		"memorize":
			desktop.command({"kind":"native-prepare","classIndex":index,"spellId":spell,
				"slot":slot,"domainLevel":domain,"metamagic":meta})
		"unmemorize":
			desktop.command({"kind":"native-prepare","classIndex":index,"level":domain,"slot":slot,"clear":true})
		"cast":
			if target != _player and _data.target(target).is_empty(): return ""
			var point: Vector3 = row[8]
			desktop.command({"kind":"native-cast","classIndex":index,"spellId":spell,"domainLevel":domain,
				"metamagic":meta,"spontaneous":spontaneous,"targetId":target,"position":[point.x,point.y,point.z]})
		"cursor", "bind":
			var binding := {"type":44 if row[9] == "sla" else 2,"intParam":spell,"classIndex":index,
				"domainLevel":domain,"metamagic":meta,"spontaneous":spontaneous}
			if row[0] == "cursor":
				desktop.begin_target(binding, true)
				_cursor = desktop.target
			else: desktop.assign(slot, binding)
		_: return "Unknown spell action " + str(row[0])
	return ""
