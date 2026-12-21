extends Node
## Gameplay state for the installed in-game menu. Both surfaces are real
## Alloy GUI scenes. Only the active modal owner may submit a button action.
const BACKEND := &"NwnAlloy"
const Lease = preload("res://systems/native_data/modal_lease.gd")
const Layout = preload("res://systems/native_data/entry_menu_layout.gd")
const PARENT := ["resumegamebutton", "gamebutton", "videooptionsbutton", "controlsbutton",
	"exitbutton", "loadbutton", "savebutton", "savecharbutton", "xbutton", "tguilabel", "buildnumber"]
const CONFIRM := ["okbutton", "cancelbutton", "messagelabel"]
const PANEL := 11
static var _serial := 0

var menu
var _text
var _scope: Array = []
var _available := {}
var _order
var confirmation_lease := Lease.new()
var visible := false
var confirming := false
var save_local := false
var generation := -1
var player_id := -1
var view := -1
var kind := -1
var presented := false
var pressed := -1
var hover := -1
var _captured := -1
var _point := Vector2.ZERO
var _drag_offset := Vector2.ZERO
var _size := Vector2.ZERO
var _origin := Vector2.ZERO
var _parent_size := Vector2.ZERO
var _parent_origin := Vector2.ZERO
var _failure := ""
var _retiring := false

func configure(parent, text) -> void:
	menu = parent
	_text = text

func set_modal_order(order, surfaces, canvas, _admission) -> void:
	_order = order
	confirmation_lease.configure(self, order, surfaces, canvas)
	if not confirmation_lease.admission_changed.is_connected(_confirmation_focus):
		confirmation_lease.admission_changed.connect(_confirmation_focus)

func _confirmation_focus(admitted: bool) -> void:
	if not admitted: cancel_input()

func set_context(scope: Array, enabled: Dictionary) -> void:
	if _scope != scope:
		dismiss()
		_scope = scope.duplicate()
	_available = enabled
	if _captured >= 0 and not _enabled(_captured): cancel_input()

func open() -> void:
	visible = true
	cancel_confirmation()

func ask_exit(local := false) -> void:
	if not visible or not menu.modal_lease.admits() or not _available.get("exitbutton", false): return
	cancel_input()
	confirming = true
	save_local = local
	presented = false
	confirmation_lease.activate(_scope)

func confirmation_admitted() -> bool:
	return visible and confirming and confirmation_lease.active and confirmation_lease.admits()

func cancel_confirmation() -> void:
	if confirming: _retiring = true
	cancel_input()
	confirmation_lease.retire()
	confirming = false
	save_local = false
	presented = false

func confirm_result(accepted: bool) -> void:
	# Escape can arrive between the two questions. Only answer a question
	# that has actually reached CX's current presented view.
	if not confirming or not _admitted(): return
	var local := save_local
	var valid: bool = menu.native_scope == _scope and _available.get("exitbutton", false)
	cancel_confirmation()
	if not valid: return
	if local: menu.native_action("exit-save-local" if accepted else "exit-without-save")
	elif accepted: menu.native_action("exit-confirmed")

func _enabled(slot: int) -> bool:
	if slot < 0: return false
	if confirming: return slot < 2 and _available.get("exitbutton", false)
	return slot < 9 and _available.get(PARENT[slot], false)

func _admitted() -> bool:
	if not visible or not presented or _scope != menu.native_scope or view < 0: return false
	if confirming: return kind == 1 and confirmation_admitted()
	return kind == 0 and menu.modal_lease.active and menu.modal_lease.admits()

func button_admitted(tag: String) -> bool:
	return _admitted() and _enabled((CONFIRM if confirming else PARENT).find(tag))

func _failed(message: String) -> void:
	if _failure.is_empty(): _failure = message
	menu.alloy_renderer._accept(message)

func _create(epoch: int, player: int) -> String:
	_serial += 1
	var version := _serial
	var surface := int(confirming)
	_retiring = false
	var error: String = ClassDB.class_call_static(BACKEND, &"options_open", epoch, version, player, surface)
	if not error.is_empty(): return error
	generation = epoch
	player_id = player
	view = version
	kind = surface
	var panel: Variant = ClassDB.class_call_static(BACKEND, &"options_bounds", epoch, view, PANEL)
	if not panel is Rect2: return str(panel)
	if not panel.is_finite() or not panel.has_area(): return "CX Options has no panel bounds"
	_size = panel.size
	if not confirming: _parent_size = _size
	var tags: Array = CONFIRM if confirming else PARENT
	for slot in tags.size():
		var label: String
		if confirming and slot == 2:
			label = _text.raw({"strRef":0xe393 if save_local else 0x2844})
		elif slot == 10:
			label = "NWN · Native Alloy"
		elif slot == 8:
			continue
		else:
			var reference: Variant = ClassDB.class_call_static(BACKEND, &"options_ref", epoch, view, slot)
			if not reference is int: return str(reference)
			if reference < 0: continue
			label = _text.raw({"strRef":reference})
		error = ClassDB.class_call_static(BACKEND, &"options_label", epoch, view, slot, label)
		if not error.is_empty(): return error
	place()
	return ""

func place() -> void:
	if not visible or view < 0: return
	var maximum := (get_viewport().get_visible_rect().size - _parent_size).max(Vector2.ZERO)
	if _captured != 9:
		_parent_origin = menu.retained_position if menu.retained_position.is_finite() else maximum * 0.5
	_parent_origin = _parent_origin.clamp(Vector2.ZERO, maximum).round()
	_origin = (_parent_origin + (_parent_size - _size) * 0.5).round()

func sync(epoch: int, player: int) -> String:
	if not _failure.is_empty(): return _failure
	if not visible: return release()
	if _scope.size() != 4 or _scope[1] != epoch or _scope[3] != player or _scope != menu.native_scope:
		return "Stale Options session"
	if view >= 0 and (_retiring or kind != int(confirming) or player_id != player or generation != epoch):
		var issue := release()
		if not issue.is_empty(): return issue
	if view < 0:
		var error := _create(epoch, player)
		if not error.is_empty():
			var cleanup := release()
			return error if cleanup.is_empty() else error + " " + cleanup
	var mask := 0
	for i in (2 if confirming else 9):
		if _enabled(i): mask |= 1 << i
	var bottom := roundi(get_viewport().get_visible_rect().size.y - _origin.y - _size.y)
	return ClassDB.class_call_static(BACKEND, &"options_window", epoch, view, roundi(_origin.x), bottom,
		pressed, hover, mask)

func bounds(tag: String) -> Rect2:
	if view < 0: return Rect2()
	var slot: int = (CONFIRM if confirming else PARENT).find(tag)
	if slot < 0: return Rect2()
	var box: Variant = ClassDB.class_call_static(BACKEND, &"options_bounds", generation, view, slot)
	if not box is Rect2:
		_failed(str(box))
		return Rect2()
	return Rect2(_origin + box.position, box.size)

func pick(point: Vector2) -> int:
	if not _admitted(): return -1
	var at: Vector2i = menu.alloy_renderer._hud_pixel(point)
	if at.x < 0: return -1
	var hit: Variant = ClassDB.class_call_static(BACKEND, &"options_pick", generation, view, at.x, at.y)
	if hit is int: return hit
	_failed(str(hit))
	return -1

func has_pointer_capture() -> bool:
	return _captured >= 0 and is_instance_valid(_order) and _order.has_pointer_owner(self)

func cancel_input() -> void:
	if is_instance_valid(_order): _order.release_pointer(self)
	_captured = -1
	pressed = -1
	hover = -1

func pointer(event: InputEventMouse, hit: int, button: int, down: bool) -> bool:
	if not _admitted(): return false
	_point = event.position
	hover = hit if hit >= 0 and hit < (2 if confirming else 9) else -1
	if event is InputEventMouseMotion:
		if _captured == 9:
			_parent_origin = event.position - _drag_offset
			place()
		elif _captured >= 0:
			pressed = _captured if hit == _captured else -1
		return has_pointer_capture() or hit >= 0
	if button != 1: return hit >= 0
	if down:
		if not _enabled(hit) and (confirming or hit != 9): return hit >= 0
		var lease = confirmation_lease if confirming else menu.modal_lease
		if not _order.acquire_pointer(self, cancel_input, lease): return false
		_captured = hit
		if hit == 9: _drag_offset = event.position - _parent_origin
		else:
			pressed = hit
			menu.play_menu_click()
		return true
	if not has_pointer_capture(): return false
	var target := _captured
	cancel_input()
	if target == 9:
		menu.save_position(_parent_origin)
	elif hit == target and _enabled(target):
		if confirming: confirm_result(target == 0)
		else: menu.native_action(PARENT[target])
	return true

func tooltip() -> Dictionary:
	if not _admitted() or confirming or hover not in [5,6] or _captured >= 0: return {}
	return {"point":_point, "below":true, "model":"options", "primary":Layout.HOST_ONLY.to_ascii_buffer(),
		"secondary":PackedByteArray()}

func release() -> String:
	presented = false
	if view < 0: return ""
	var error: String = ClassDB.class_call_static(BACKEND, &"options_close", generation, view)
	if not error.is_empty(): return error
	view = -1
	generation = -1
	player_id = -1
	kind = -1
	return ""

func dismiss() -> void:
	_retiring = true
	visible = false
	cancel_confirmation()

func close() -> void:
	dismiss()
	var error := release()
	if not error.is_empty(): _failed(error)
	confirmation_lease.close()
	_text = null
