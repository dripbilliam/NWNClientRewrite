extends RefCounted
## The desktop provides player records and requests. CX supplies the panel,
## control bounds and hits. A roster change retires every previous row hit.
const BACKEND := &"NwnAlloy"
const HudButton = preload("res://tools/alloy/cx_hud_strip.gd").HudButton
const Rows = preload("res://tools/alloy/cx_players_rows.gd")
const ACTIONS := {2:"invitebutton", 3:"leavebutton", 4:"transferbutton", 5:"tellbutton"}

var view := -1
var title: HudButton
var rows: Rows
var _frame
var _buttons := {}
var _states := {}
var _labels := {}
var _offsets := {}
var _generation := -1
var _owner: Array = []
var _record := -1
var _lifetime := -1
var _publication := 0
var _height := 0
var _pressed := -1
var _hover := -1
var _pixel: Callable
var _failure := ""

func _init(frame) -> void:
	_frame = frame
	var panel = frame.panel
	title = HudButton.new()
	panel.alloy_inputs.add_child(title)
	title.gui_input.connect(panel._title_input)
	_buttons = {0:panel.close_button, 1:title}
	for slot in ACTIONS:
		var action := HudButton.new()
		panel.alloy_inputs.add_child(action)
		action.pressed.connect(_invoke.bind(slot))
		frame.desktop.owner_ui.inventory.item_tooltips.register_control(action)
		_buttons[slot] = action
	for slot in _buttons:
		var button: HudButton = _buttons[slot]
		button.slot = slot
		button.hit = pick
		if slot == 1: continue
		button.button_down.connect(_down.bind(slot))
		button.button_up.connect(_up.bind(slot))
		button.mouse_entered.connect(_enter.bind(slot))
		button.mouse_exited.connect(_exit.bind(slot))

func _owner_scope() -> Array:
	var desktop = _frame.desktop
	var actor: Dictionary = desktop.actor()
	return [desktop.actor_id, desktop.area_id, actor.get("nativeLifetime"), actor.get("clientKnownLifetime")]

func current_record(id: int) -> bool:
	return view >= 0 and id == _record and is_instance_valid(_frame) and not _frame.closed \
			and is_instance_valid(_frame.panel) and _frame.panel.wanted and _frame.panel.view_id == id \
			and _frame.panel.players_lifetime == _lifetime and is_instance_valid(_frame.desktop) \
			and not _frame.desktop.closed and _frame.desktop.generation == _generation and _owner_scope() == _owner \
			and not _frame.desktop.actor().get("replicationRemoved", false)

func _down(slot: int) -> void:
	if not current_record(_record): return
	_pressed = slot
	if ACTIONS.has(slot): _frame.captured[ACTIONS[slot]] = _frame.action_context()

func _up(slot: int) -> void:
	if _pressed == slot: _pressed = -1

func _enter(slot: int) -> void: _hover = slot
func _exit(slot: int) -> void:
	if _hover == slot: _hover = -1

func _invoke(slot: int) -> void:
	if current_record(_record): _frame.invoke(ACTIONS[slot])

func cancel_input() -> void:
	_pressed = -1
	_hover = -1
	if rows != null: rows.cancel_input()
	if is_instance_valid(_frame):
		_frame.captured.clear()
		if is_instance_valid(_frame.panel): _frame.panel.dragging = false
	for button: HudButton in _buttons.values():
		if is_instance_valid(button):
			var previous := button.disabled
			button.disabled = true
			button.disabled = previous

func pick(point: Vector2) -> int:
	if not _pixel.is_valid() or not current_record(_record) or not _frame.panel.is_visible_in_tree(): return -1
	var at: Vector2i = _pixel.call(point)
	if at.x < 0: return -1
	var hit: Variant = ClassDB.class_call_static(BACKEND, &"pvp_pick", _generation, view, at.x, at.y)
	if hit is int: return hit
	_failure = str(hit)
	return -1

func _bounds(slot: int) -> Variant:
	return ClassDB.class_call_static(BACKEND, &"pvp_bounds", _generation, view, slot)

func _clear_view() -> void:
	_pixel = Callable()
	cancel_input()
	if rows != null:
		rows.close()
		rows = null
	_states.clear()
	_labels.clear()
	if is_instance_valid(_frame): _frame.layout_ready = false

func _label(slot: int, value: String) -> String:
	if _labels.get(slot) == value: return ""
	var problem: String = ClassDB.class_call_static(BACKEND, &"pvp_label", _generation, view, slot, value)
	if problem.is_empty(): _labels[slot] = value
	return problem

func _update() -> String:
	var states: Dictionary = _frame.action_states()
	for slot in ACTIONS:
		var state: Dictionary = states[ACTIONS[slot]]
		if _states.get(slot) == state: continue
		var problem: String = ClassDB.class_call_static(BACKEND, &"pvp_action", _generation, view, slot,
				state.icon, int(state.enabled))
		if not problem.is_empty(): return problem
		var button: HudButton = _buttons[slot]
		button.tooltip_text = _frame.desktop.owner_ui.text.raw({"strRef":state.tooltip})
		button.disabled = not state.enabled
		_states[slot] = state
	var issue := _label(6, _frame.pvp_caption())
	if not issue.is_empty(): return issue
	return _label(10, _frame.help_text)

func _open(generation: int) -> String:
	var panel = _frame.panel
	var desktop = _frame.desktop
	_clear_view()
	_publication += 1
	var error: String = ClassDB.class_call_static(BACKEND, &"pvp_open", generation, _publication, desktop.actor_id)
	if not error.is_empty(): return error
	_generation = generation
	view = _publication
	_owner = _owner_scope()
	_record = panel.view_id
	_lifetime = panel.players_lifetime
	for slot in [1, 7, 8, 9]:
		var reference: Variant = ClassDB.class_call_static(BACKEND, &"pvp_ref", generation, view, slot)
		if not reference is int: return str(reference)
		var caption: String = desktop.owner_ui.text.raw({"strRef":reference})
		error = _label(slot, caption)
		if not error.is_empty(): return error
		if slot == 1: panel.set_caption(caption)
	for slot in _buttons.keys() + [12, 13]:
		var rect: Variant = _bounds(slot)
		if not rect is Rect2: return str(rect)
		if not rect.is_finite() or not rect.has_area(): return "Invalid CX Players bounds " + str(slot)
		if slot == 12:
			panel.custom_minimum_size = rect.size
			panel.size = rect.size
		elif slot == 13:
			panel.visual_extent = rect.size
			_height = roundi(rect.size.y)
		else:
			_buttons[slot].position = rect.position
			_buttons[slot].size = rect.size
	rows = Rows.new(_frame, generation, view, pick, _bounds, _offsets)
	error = rows.open()
	if not error.is_empty(): return error
	_frame.layout_ready = true
	if not panel.visible:
		panel.show()
		panel.move_to_front()
	panel._clamp()
	return ""

func sync(generation: int, pixel: Callable) -> String:
	if not _failure.is_empty(): return _failure
	if not is_instance_valid(_frame) or _frame.closed or not is_instance_valid(_frame.desktop):
		return release(generation)
	var panel = _frame.panel
	var desktop = _frame.desktop
	if desktop.closed or desktop.generation != generation or not panel.wanted or panel.view_id < 0 \
			or desktop.actor().get("replicationRemoved", false):
		return release(generation)
	if not _frame.failure.is_empty(): return _frame.failure
	if view >= 0 and (_lifetime != panel.players_lifetime or _owner != _owner_scope()):
		var reason := release(generation)
		if not reason.is_empty(): return reason
	if not current_record(panel.view_id):
		var reason := _open(generation)
		if not reason.is_empty(): return reason
	if not panel.is_visible_in_tree(): return release(generation)
	var issue := _update()
	if not issue.is_empty(): return issue
	var origin: Vector2 = panel.get_global_transform_with_canvas().origin
	var bottom := roundi(panel.get_viewport().get_visible_rect().size.y) - roundi(origin.y) - _height
	issue = ClassDB.class_call_static(BACKEND, &"pvp_window", _generation, view,
			roundi(origin.x), bottom, _pressed, _hover)
	if issue.is_empty(): issue = rows.sync()
	if issue.is_empty(): _pixel = pixel
	return issue

func release(generation: int) -> String:
	if view < 0: return ""
	if generation != _generation: return "Stale Players generation"
	_clear_view()
	var issue: String = ClassDB.class_call_static(BACKEND, &"pvp_close", generation, view)
	if not issue.is_empty(): return issue
	_offsets.clear()
	view = -1
	_owner.clear()
	_lifetime = -1
	_record = -1
	return ""
