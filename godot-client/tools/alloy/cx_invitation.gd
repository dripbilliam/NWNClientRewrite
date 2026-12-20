extends RefCounted
## The invitation is independent of the Players window. The server notice
## and replicated inviter own the reply. CX owns art, text, bounds and hits.
const BACKEND := &"NwnAlloy"
const HudButton = preload("res://tools/alloy/cx_hud_strip.gd").HudButton
const Draggable = preload("res://systems/draggable_panel.gd")
const ACTIONS := ["accept","ignore","reject"]

class InputPanel extends Draggable:
	var hit: Callable

	func _has_point(local: Vector2) -> bool:
		return hit.is_valid() and hit.call(get_global_transform_with_canvas() * local) >= 0

var panel: InputPanel
var view := -1
var _popup
var _buttons := {}
var _generation := -1
var _publication := 0
var _notice := -1
var _pressed := -1
var _hover := -1
var _captured := -1
var _pixel: Callable
var _failure := ""

func _init(popup) -> void:
	_popup = popup

func _current(id: int) -> bool:
	if id < 0 or id != view or not is_instance_valid(panel) or not panel.is_visible_in_tree() \
			or not _pixel.is_valid() or not _popup.current_notice() or _popup.state.notice != _notice: return false
	var ui = _popup.owner_frame.desktop.owner_ui
	return ui.presentation_admitted and ui.presentation_enabled and not ui.playing_options_active and not ui.modal_order.has_live_top()

func pick(point: Vector2) -> int:
	if not _current(view): return -1
	var at: Vector2i = _pixel.call(point)
	if at.x < 0: return -1
	var hit: Variant = ClassDB.class_call_static(BACKEND, &"invite_pick", _generation, view, at.x, at.y)
	if hit is int: return hit
	_failure = str(hit)
	return -1

func _bounds(slot: int) -> Variant:
	return ClassDB.class_call_static(BACKEND, &"invite_bounds", _generation, view, slot)

func _drag(event: InputEvent, id: int) -> void:
	if not event is InputEventMouseButton or event.button_index != MOUSE_BUTTON_LEFT or not _current(id): return
	if pick(panel.get_global_transform_with_canvas() * event.position) == 6:
		panel._title_input(event)

func _down(slot: int, id: int) -> void:
	if not _current(id): return
	_pressed = slot
	_captured = slot

func _up(slot: int, id: int) -> void:
	if view == id and _pressed == slot: _pressed = -1

func _enter(slot: int, id: int) -> void:
	if _current(id): _hover = slot

func _exit(slot: int, id: int) -> void:
	if view == id and _hover == slot: _hover = -1

func _invoke(slot: int, id: int) -> void:
	if _captured != slot or not _current(id): return
	_captured = -1
	if slot == 3:
		_popup.set_enabled(not _popup.enabled)
	else:
		_popup.reply(ACTIONS[slot])

func _ignore(id: int) -> void:
	# The desktop already routes Escape to the topmost window after editor and targeting input.
	if not _current(id): return
	var ui = _popup.owner_frame.desktop.owner_ui
	if ui.inventory.alloy_inventory.keyboard or ui.desktop.alloy_spells.keyboard or ui.chat.keyboard: return
	_popup.reply("ignore")

func cancel_input() -> void:
	_pressed = -1
	_hover = -1
	_captured = -1
	_pixel = Callable()
	if not is_instance_valid(panel): return
	panel.dragging = false
	panel.hide()
	for button in _buttons.values():
		if is_instance_valid(button): button.disabled = true

func _open(generation: int) -> String:
	var owner = _popup.owner_frame
	var desktop = owner.desktop
	var ui = desktop.owner_ui
	_publication += 1
	var reason: String = ClassDB.class_call_static(BACKEND, &"invite_open", generation, _publication,
			desktop.actor_id, _popup.state.inviter, _popup.state.notice)
	if not reason.is_empty(): return reason
	view = _publication
	_generation = generation
	_notice = _popup.state.notice
	for slot in [0,1,2,4,5]:
		var ref: Variant = ClassDB.class_call_static(BACKEND, &"invite_ref", generation, view, slot)
		if not ref is int: return str(ref)
		var caption: String
		if slot == 4:
			var notice: Dictionary = desktop.state.partyInviteNotice
			caption = ui.text.resolve({"strRef":ref}, desktop.actor_id, {"localCustomTokens":{0:notice.name}})
		else:
			caption = ui.text.raw({"strRef":ref})
		reason = ClassDB.class_call_static(BACKEND, &"invite_label", generation, view, slot, caption)
		if not reason.is_empty(): return reason
	panel = InputPanel.new()
	panel.hide()
	panel.configure_placement("Party invitation", "party-invitation", Vector2(260,180), owner.panel.settings_path)
	panel.add_theme_stylebox_override("panel", StyleBoxEmpty.new())
	panel.close_hides = false
	panel.hit = pick
	panel.close_requested.connect(_ignore.bind(view))
	panel.gui_input.connect(_drag.bind(view))
	ui.controls.add_child(panel)
	var inputs := Control.new()
	inputs.mouse_filter = Control.MOUSE_FILTER_IGNORE
	panel.add_child(inputs)
	for slot in [6,0,1,2,3]:
		var rect: Variant = _bounds(slot)
		if not rect is Rect2: return str(rect)
		if not rect.is_finite() or not rect.has_area(): return "Missing CX party invitation bounds " + str(slot)
		if slot == 6:
			panel.custom_minimum_size = rect.size
			panel.size = rect.size
			continue
		var button := HudButton.new()
		_buttons[slot] = button
		inputs.add_child(button)
		button.position = rect.position
		button.size = rect.size
		button.slot = slot
		button.hit = pick
		button.button_down.connect(_down.bind(slot,view))
		button.button_up.connect(_up.bind(slot,view))
		button.mouse_entered.connect(_enter.bind(slot,view))
		button.mouse_exited.connect(_exit.bind(slot,view))
		button.pressed.connect(_invoke.bind(slot,view))
	panel.show()
	panel.move_to_front()
	panel._clamp()
	return ""

func sync(generation: int, pixel: Callable) -> String:
	if not _failure.is_empty(): return _failure
	if not is_instance_valid(_popup) or not is_instance_valid(_popup.owner_frame) or _popup.owner_frame.closed:
		return release(generation)
	var desktop = _popup.owner_frame.desktop
	if not is_instance_valid(desktop) or desktop.closed or desktop.generation != generation \
			or desktop.actor().get("replicationRemoved", false):
		_popup.reset_view()
		return release(generation)
	_popup.observe()
	if not _popup.current_notice(): return release(generation)
	if view >= 0 and _notice != _popup.state.notice:
		var reason := release(generation)
		if not reason.is_empty(): return reason
	if view < 0:
		if not desktop.owner_ui.panel_ready("pvp"): return ""
		var issue := _open(generation)
		if not issue.is_empty():
			var cleanup := release(generation)
			return issue if cleanup.is_empty() else issue + " " + cleanup
	if not panel.is_visible_in_tree(): return release(generation)
	var pending: bool = _popup.pending_id >= 0
	for slot in ACTIONS.size(): _buttons[slot].disabled = pending
	var origin := panel.get_global_transform_with_canvas().origin
	var bottom := roundi(panel.get_viewport().get_visible_rect().size.y) - roundi(origin.y) - roundi(panel.size.y)
	var problem: String = ClassDB.class_call_static(BACKEND, &"invite_window", generation, view, roundi(origin.x),
			bottom, _pressed, _hover, int(not _popup.enabled), int(pending))
	if problem.is_empty(): _pixel = pixel
	return problem

func release(generation: int) -> String:
	if view < 0: return ""
	if generation != _generation: return "Stale party invitation generation on release"
	cancel_input()
	if is_instance_valid(panel): panel.queue_free()
	panel = null
	_buttons.clear()
	var issue: String = ClassDB.class_call_static(BACKEND, &"invite_close", generation, view)
	if not issue.is_empty(): return issue
	view = -1
	_generation = -1
	_notice = -1
	return ""

func close() -> void:
	var issue := release(_generation)
	if not issue.is_empty(): _popup.owner_frame.fail(issue)
