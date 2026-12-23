extends RefCounted
# The journal owns the subscription and the selected page. Only CX opens
# jnl_panel.gui, instantiates its header and returns the picked control.
const BACKEND := &"NwnAlloy"
const HudButton = preload("res://tools/alloy/cx_hud_strip.gd").HudButton
const Rows = preload("res://tools/alloy/cx_journal_rows.gd")
const Notes = preload("res://tools/alloy/cx_journal_notes.gd")
var rows: Rows
var notes: Notes
var view := -1
var title: HudButton
var _frame
var _buttons := {}
var _generation := -1
var _owner := -1
var _record := -1
var _lifetime := -1
var _publication := 0
var _pressed := -1
var _hover := -1
var _height := 0
var _caption := ""
var _pixel: Callable
var _failure := ""

func _init(frame) -> void:
	_frame = frame
	var panel = frame.panel
	title = HudButton.new()
	panel.alloy_inputs.add_child(title)
	title.gui_input.connect(panel._title_input)
	_buttons = {0: panel.close_button, 1: panel.tabs[0], 2: panel.tabs[1], 3: panel.tabs[2], 4: title, 7: panel.tabs[3]}
	for mode in 3:
		var radio := HudButton.new()
		radio.pressed.connect(_sort.bind(mode))
		panel.alloy_inputs.add_child(radio)
		_buttons[8 + mode] = radio
	for slot in _buttons:
		var button: HudButton = _buttons[slot]
		button.slot = slot
		button.hit = pick
		if slot != 4:
			button.button_down.connect(_down.bind(slot))
			button.button_up.connect(_up.bind(slot))
		if slot >= 7:
			button.mouse_entered.connect(_enter.bind(slot))
			button.mouse_exited.connect(_exit.bind(slot))
		if slot in [1, 2, 3, 7]: frame.desktop.owner_ui.inventory.item_tooltips.register_control(button)

func _sort(mode: int) -> void:
	if is_instance_valid(_frame) and current_record(_frame.panel.view_id): _frame.sort_by(mode)

func _enter(slot: int) -> void:
	_hover = slot

func _exit(slot: int) -> void:
	if _hover == slot: _hover = -1

func _down(slot: int) -> void:
	_pressed = slot

func _up(slot: int) -> void:
	if _pressed == slot: _pressed = -1

func cancel_input() -> void:
	if rows != null: rows.cancel_input()
	if notes != null: notes.cancel_input()
	_cancel_controls()

func _cancel_controls() -> void:
	_hover = -1
	_pressed = -1
	if is_instance_valid(_frame) and is_instance_valid(_frame.panel): _frame.panel.dragging = false
	for button: HudButton in _buttons.values():
		if is_instance_valid(button):
			var previous := button.disabled
			button.disabled = true
			button.disabled = previous

func current_record(id: int) -> bool:
	return view >= 0 and id == _record and _frame.panel.wanted and _frame.panel.journal_lifetime == _lifetime \
			and _frame.desktop.actor_id == _owner and _frame.desktop.generation == _generation

func pick(point: Vector2) -> int:
	if not _pixel.is_valid() or not is_instance_valid(_frame) or _frame.closed \
			or not is_instance_valid(_frame.desktop) or _frame.desktop.closed or not is_instance_valid(_frame.panel) \
			or not _frame.panel.is_visible_in_tree() or not current_record(_frame.panel.view_id): return -1
	var at: Vector2i = _pixel.call(point)
	if at.x < 0: return -1
	var result: Variant = ClassDB.class_call_static(BACKEND, &"journal_pick", _generation, view, at.x, at.y)
	if result is int: return result
	_failure = str(result)
	return -1

func _bounds(slot: int) -> Variant:
	return ClassDB.class_call_static(BACKEND, &"journal_bounds", _generation, view, slot)

func _clear_page() -> void:
	_pixel = Callable()
	cancel_input()
	if rows != null:
		rows.close()
		rows = null
	if notes != null:
		notes.close()
		notes = null

func _open(generation: int) -> String:
	var desktop = _frame.desktop
	var panel = _frame.panel
	_clear_page()
	_publication += 1
	var reference: Variant = ClassDB.class_call_static(BACKEND, &"journal_open", generation, _publication,
			desktop.actor_id, panel.page)
	if not reference is int: return str(reference)
	_generation = generation
	view = _publication
	_owner = desktop.actor_id
	_lifetime = panel.journal_lifetime
	_record = panel.view_id
	_frame.layout_ready = false
	_caption = "Messages" if panel.page == 3 else desktop.owner_ui.text.raw({"strRef":reference})
	panel.set_caption(_caption)
	return ""

func _activate() -> String:
	var panel = _frame.panel
	var rects := {}
	for slot in _buttons.keys() + [5, 12]:
		if slot >= 8 and slot <= 10 and panel.page >= 2:
			_buttons[slot].hide()
			continue
		var rect: Variant = _bounds(slot)
		if not rect is Rect2: return str(rect)
		if not rect.is_finite() or not rect.has_area(): return "Invalid CX journal bounds for slot " + str(slot)
		rects[slot] = rect
		if not _buttons.has(slot): continue
		var button: HudButton = _buttons[slot]
		button.position = rect.position
		button.size = rect.size
		button.show()
		if slot < 7: continue
		var label := "Messages"
		if slot >= 8:
			var ref: Variant = ClassDB.class_call_static(BACKEND, &"journal_label_ref", _generation, view, slot)
			if not ref is int: return str(ref)
			label = _frame.text_owner.raw({"strRef":ref})
		var error: String = ClassDB.class_call_static(BACKEND, &"journal_label", _generation, view, slot, label)
		if not error.is_empty(): return error
	_height = roundi(rects[5].size.y)
	var issue: String = _frame.activate_alloy(rects[12].size, rects[5].size)
	if not issue.is_empty(): return issue
	if panel.page == 2:
		notes = Notes.new(_frame, _generation, view, pick, _bounds)
		issue = notes.open()
		if not issue.is_empty(): return issue
	else:
		rows = Rows.new(_frame, _generation, view, pick, _bounds)
		issue = rows.open(_frame)
		if not issue.is_empty(): return issue
	panel.present_if_ready()
	return ""

# A quest update can replace the server record while the personal page stays
# open. Keep only the document that still belongs to this character.
func _retain_notes() -> bool:
	var panel = _frame.panel
	if notes == null or panel.page != 2 or panel.view_id < 0 or notes.identity != _frame.notes.key \
			or not current_record(_record): return false
	_record = panel.view_id
	notes.retain_record(_record)
	_frame.layout_ready = true
	return true

func minimize(generation: int, owner: int) -> String:
	if view < 0: return ""
	if generation != _generation or owner != _owner or not is_instance_valid(_frame) or _frame.closed \
			or not is_instance_valid(_frame.desktop) or _frame.desktop.closed \
			or not is_instance_valid(_frame.panel) or not _frame.panel.is_visible_in_tree() or not _retain_notes():
		return release(generation)
	if not _pixel.is_valid(): return ""
	_pixel = Callable()
	_cancel_controls()
	return notes.suspend_pointer()

func sync(generation: int, pixel: Callable) -> String:
	if not _failure.is_empty(): return _failure
	if not is_instance_valid(_frame) or _frame.closed or not is_instance_valid(_frame.desktop):
		return release(generation)
	var panel = _frame.panel
	var desktop = _frame.desktop
	if desktop.closed or desktop.generation != generation or not panel.wanted or panel.view_id < 0:
		return release(generation)
	if not _frame.failure.is_empty(): return _frame.failure
	if view >= 0 and (_lifetime != panel.journal_lifetime or _owner != desktop.actor_id):
		var error := release(generation)
		if not error.is_empty(): return error
	_retain_notes()
	if not current_record(panel.view_id) or (notes != null and notes.identity != _frame.notes.key):
		var error := _open(generation)
		if not error.is_empty(): return error
	if not _frame.layout_ready:
		var error := _activate()
		if not error.is_empty(): return error
	if not panel.is_visible_in_tree():
		if _pixel.is_valid(): return release(generation)
		return ""
	var origin: Vector2 = panel.get_global_transform_with_canvas().origin
	var bottom := roundi(panel.get_viewport().get_visible_rect().size.y) - roundi(origin.y) - _height
	var sort: int = _frame.model.modes[panel.page] if panel.page < 2 else -1
	var placed: String = ClassDB.class_call_static(BACKEND, &"journal_window", _generation, view,
			roundi(origin.x), bottom, _pressed, _hover, sort, _caption)
	if placed.is_empty() and rows != null: placed = rows.sync()
	if placed.is_empty() and notes != null: placed = notes.sync()
	if placed.is_empty(): _pixel = pixel
	return placed

func release(generation: int) -> String:
	if view < 0: return ""
	if generation != _generation: return "Stale journal generation"
	var error: String = ClassDB.class_call_static(BACKEND, &"journal_close", generation, view)
	if not error.is_empty(): return error
	_clear_page()
	view = -1
	_owner = -1
	_record = -1
	_lifetime = -1
	return ""
