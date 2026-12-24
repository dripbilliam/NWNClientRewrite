extends Control
# Only input lives here. CX publishes the hit bounds for both bar modes.

signal request(message: Dictionary)
signal rendered
signal quickbar_position_changed(bank: int, value: Vector2)
signal spellbook_requested
signal assignment_requested(index: int, point: Vector2)
const Bindings = preload("res://systems/native_key_bindings.gd")

class AlloySlot extends BaseButton:
	signal dropped(data: Dictionary)
	var shortcut_caption := ""
	var native_hit: Callable
	var payload: Dictionary = {}
	var accepts: Callable

	func _has_point(at: Vector2) -> bool:
		return is_visible_in_tree() and native_hit.is_valid() and native_hit.call(get_global_transform_with_canvas() * at)

	func _get_tooltip(_point: Vector2) -> String:
		return ""

	func native_tooltip_content() -> Dictionary:
		if tooltip_text.is_empty(): return {}
		var rich := preload("res://systems/native_data/rich_text.gd").parse(tooltip_text)
		return {"rich":rich,"owner":get_instance_id(),"identity":[get_instance_id(),hash(rich)],"below":false}

	func _get_drag_data(_point: Vector2) -> Variant:
		return null if payload.is_empty() or not is_visible_in_tree() else payload.duplicate(true)

	func _can_drop_data(_point: Vector2, data: Variant) -> bool:
		return is_visible_in_tree() and data is Dictionary and accepts.is_valid() and accepts.call(data)

	func _drop_data(point: Vector2, data: Variant) -> void:
		if _can_drop_data(point, data): dropped.emit(data)

var suppress_chords: Callable
var quickbar_id := -1
var shortcut_input_admitted := false
var page := 0
var shown_page := 0
var quickbar_bank_count := 1
var quickbar_side_by_side := false
var quickbar_scale := 1.0
var quickbar_lock_slots := false
var quickbar_position_locked := false
var quickbar_position := Vector2(-1, -1)
var quickbar_positions: Dictionary = {}
var quickbar_labels_always := true
var quickbar_hover_bind := false
var quickbar_spacing := 0.0
var quickbar_hidden := false
var quickbar_hidden_bindings := false
var quickbar_show_compass := false
var hud_layout_override: Dictionary = {}
var _hud_layout_base: Array = []
var _hud_layout_extras: Array = []
var rows: Array = []
var buttons: Dictionary = {}
var cells: Control
var record_valid: Callable
var native_skin
var key_bindings
# Real sessions, including DensePerf, open with the active CX preferences.
var layout_fixture := false
var _cx_flags := -1
var _placement := Vector2(-1, -1)
var _placements: Dictionary = {}
const CX_CUSTOM := 1
const CX_HIDDEN := 2
const CX_LOCK_SLOTS := 4

func set_shortcut_preferences(hover_bind: bool, hidden_bindings: bool, placement: Vector2, positions: Dictionary) -> void:
	quickbar_hover_bind = hover_bind
	quickbar_hidden_bindings = hidden_bindings
	_placement = placement
	_placements = positions.duplicate()
	if hud_layout_override.is_empty():
		quickbar_position = placement
		quickbar_positions = positions.duplicate()

func apply_cx_flags(flags: int) -> void:
	if flags == _cx_flags: return
	var was_custom := custom_quickbar()
	var locked := quickbar_lock_slots
	var was_hidden := quickbar_hidden
	_cx_flags = flags
	quickbar_hidden = bool(flags & CX_HIDDEN)
	quickbar_lock_slots = bool(flags & CX_LOCK_SLOTS)
	# Changes to the master or stock alignment also invalidate the strip origin.
	native_skin.alloy_viewport = Vector2i.ZERO
	var custom := custom_quickbar()
	if not custom and (was_custom or (was_hidden and not quickbar_hidden)):
		# Modifier releases and binding edits can happen while CX owns the
		# other bar. Publish fresh input slots before stock can be clicked.
		var focused := get_window().has_focus()
		render(Bindings.hotbar_held_page(focused and Input.is_key_pressed(KEY_CTRL),
			focused and Input.is_key_pressed(KEY_SHIFT), page))
	elif was_custom != custom or (not custom and locked != quickbar_lock_slots):
		render(shown_page)
	if quickbar_hidden: admit_shortcuts()

func custom_quickbar() -> bool:
	if _cx_flags >= 0: return bool(_cx_flags & CX_CUSTOM)
	if not quickbar_position_locked or quickbar_bank_count != 1 or quickbar_hover_bind \
			or not is_equal_approx(quickbar_scale, 1.0) or quickbar_spacing != 0.0: return true
	if quickbar_position.x >= 0.0 and quickbar_position.y >= 0.0: return true
	for value: Vector2 in quickbar_positions.values():
		if value.x >= 0.0 and value.y >= 0.0: return true
	return false

func set_key_bindings(value) -> void:
	if is_instance_valid(key_bindings):
		if key_bindings.changed.is_connected(binding_changed): key_bindings.changed.disconnect(binding_changed)
		if key_bindings.shortcut_bar == self: key_bindings.shortcut_bar = null
	key_bindings = value
	if is_instance_valid(key_bindings):
		key_bindings.changed.connect(binding_changed)
		key_bindings.shortcut_bar = self

func cx_shortcut(event: InputEventKey) -> int:
	if not is_instance_valid(native_skin) or native_skin.cx_bar == null: return -1
	return native_skin.cx_bar.shortcut(event)

func binding_changed() -> void:
	if not custom_quickbar() and visible and is_instance_valid(cells): render(shown_page)

func set_quickbar_extras(hover_bind: bool, spacing: float, hide_bar: bool, hidden_bindings: bool, show_compass: bool) -> void:
	_hud_layout_extras = [hover_bind, spacing, hide_bar, hidden_bindings, show_compass]
	if not hud_layout_override.is_empty(): hide_bar = hud_layout_override.hidden
	var gap := clampf(spacing, 0.0, 12.0) if is_finite(spacing) else 0.0
	var was_custom := custom_quickbar()
	var refresh_layout := quickbar_spacing != gap or (quickbar_hidden and not hide_bar)
	var refresh_placement := quickbar_hover_bind != hover_bind
	quickbar_hover_bind = hover_bind
	quickbar_spacing = gap
	quickbar_hidden = hide_bar
	quickbar_hidden_bindings = hidden_bindings
	quickbar_show_compass = show_compass
	if not is_instance_valid(cells): return
	if quickbar_id >= 0 and (was_custom != custom_quickbar() or (refresh_layout and not quickbar_hidden)): render(shown_page)
	elif refresh_placement: place()
	if quickbar_hidden or not is_instance_valid(native_skin): admit_shortcuts()
	else: native_skin.try_admit()

func admit_shortcuts() -> void:
	if quickbar_id < 0: return
	if get_window().mode == Window.MODE_MINIMIZED:
		shortcut_input_admitted = false
		hide()
		return
	if quickbar_hidden:
		hide()
		shortcut_input_admitted = true
	else:
		show()
		shortcut_input_admitted = is_visible_in_tree()

func hud_layout_snapshot() -> Dictionary:
	return {"banks":quickbar_bank_count, "side_by_side":quickbar_side_by_side, "scale":quickbar_scale,
		"placement":quickbar_position, "positions":quickbar_positions.duplicate(), "hidden":quickbar_hidden}

func set_hud_quickbar_layout(value: Dictionary) -> void:
	# Named HUD layouts supply desktop placement. Never replay their saved
	# appearance or visibility over a live CX profile.
	if _cx_flags >= 0:
		hud_layout_override = value.duplicate(true)
		quickbar_position = value.get("placement", _placement)
		quickbar_positions = value.get("positions", _placements).duplicate()
		return
	if _hud_layout_base.is_empty():
		_hud_layout_base = [quickbar_bank_count, quickbar_side_by_side, quickbar_scale, quickbar_lock_slots,
			quickbar_position_locked, quickbar_position, quickbar_positions.duplicate(), quickbar_labels_always]
	if _hud_layout_extras.is_empty():
		_hud_layout_extras = [quickbar_hover_bind, quickbar_spacing, quickbar_hidden, quickbar_hidden_bindings, quickbar_show_compass]
	if value.is_empty() and hud_layout_override.is_empty(): return
	hud_layout_override = value.duplicate(true)
	var base := _hud_layout_base
	var extras := _hud_layout_extras
	set_quickbar_layout(base[0], base[1], base[2], base[3], base[4], base[5], base[6], base[7])
	set_quickbar_extras(extras[0], extras[1], extras[2], extras[3], extras[4])

func commit_hud_bank_position(bank: int, value: Vector2) -> void:
	quickbar_positions[bank] = value
	if hud_layout_override.is_empty():
		quickbar_position_changed.emit(bank, value)
	else:
		hud_layout_override.positions[bank] = value

func set_quickbar_layout(banks: int, side_by_side: bool, scale_value: float, lock_slots: bool, lock_position: bool, placement: Vector2, positions: Dictionary = {}, labels_always: bool = true) -> void:
	_hud_layout_base = [banks, side_by_side, scale_value, lock_slots, lock_position, placement, positions, labels_always]
	if not hud_layout_override.is_empty():
		banks = hud_layout_override.banks
		side_by_side = hud_layout_override.side_by_side
		scale_value = hud_layout_override.scale
		placement = hud_layout_override.placement
		positions = hud_layout_override.positions
	var was_custom := custom_quickbar()
	# Only an explicit layout exercise on the isolated client can select
	# a fixture. Ordinary named layouts store the grouped bar's position.
	if OS.get_cmdline_user_args().has("--alloy-live-check"):
		layout_fixture = true
		_cx_flags = -1
	var next_count := clampi(banks, 1, 3)
	var layout_changed := quickbar_bank_count != next_count or (next_count > 1 and quickbar_side_by_side != side_by_side) or quickbar_lock_slots != lock_slots
	var placement_changed := quickbar_scale != scale_value or quickbar_position_locked != lock_position or quickbar_position != placement or quickbar_positions != positions
	quickbar_bank_count = next_count
	quickbar_side_by_side = side_by_side
	quickbar_scale = scale_value
	quickbar_lock_slots = lock_slots
	quickbar_position_locked = lock_position
	quickbar_position = placement
	quickbar_positions = positions.duplicate()
	quickbar_labels_always = labels_always
	if layout_changed or was_custom != custom_quickbar():
		if quickbar_id >= 0 and is_instance_valid(cells): render(shown_page)
	elif placement_changed and is_instance_valid(cells): place()

func set_shown_page(index: int) -> void:
	if custom_quickbar() or index == shown_page: return
	if quickbar_hidden:
		shown_page = index
	render(index)

func setup() -> void:
	mouse_filter = Control.MOUSE_FILTER_IGNORE
	cells = Control.new()
	cells.mouse_filter = Control.MOUSE_FILTER_IGNORE
	add_child(cells)
	set_process(false)
	get_viewport().size_changed.connect(place)
	visibility_changed.connect(func():
		if quickbar_id >= 0 and is_visible_in_tree(): shortcut_input_admitted = true)
	reset()

func reset() -> void:
	quickbar_id = -1
	shortcut_input_admitted = false
	page = 0
	shown_page = page
	rows.clear()
	clear_slot_buttons()
	hide()

func clear_slot_buttons() -> void:
	for button in buttons.values():
		if not is_instance_valid(button): continue
		var parent: Node = button.get_parent()
		if parent != null: parent.remove_child(button)
		button.queue_free()
	buttons.clear()

func blocks_pointer(point: Vector2) -> bool:
	return is_instance_valid(native_skin) and native_skin.blocks_pointer(point)

func place() -> void:
	if is_instance_valid(native_skin) and native_skin.layout_ready:
		native_skin.place()

func update_spell_counts(next_rows: Array) -> bool:
	if quickbar_id < 0 or next_rows.size() != rows.size(): return false
	var changed_slots: Array[int] = []
	for index in rows.size():
		var before: Dictionary = rows[index]
		var next: Dictionary = next_rows[index]
		if before == next: continue
		if before.size() != next.size() or before.get("itemIcon", false): return false
		for key in before:
			if key not in ["uses", "enabled"] and (not next.has(key) or next[key] != before[key]): return false
		changed_slots.append(index)
	for index in changed_slots:
		var next: Dictionary = next_rows[index]
		rows[index].uses = next.uses
		rows[index].enabled = next.enabled
	return true

func receive(message: Dictionary) -> void:
	if message.kind != "quickbar-view": return
	shortcut_input_admitted = false
	hide()
	quickbar_id = int(message.quickbarId)
	rows = message.rows
	render(shown_page)
	if quickbar_hidden: admit_shortcuts()
	elif is_instance_valid(native_skin): native_skin.try_admit()

func render(index: int) -> void:
	shown_page = index
	clear_slot_buttons()
	# The custom service may expose any of the 36 owners on a modifier
	# change. No button is visible or eligible until CX returns its bounds.
	var custom := custom_quickbar()
	var owners: Array = [0, 1, 2] if custom else [index]
	for bank: int in owners:
		for i in 12:
			var slot := bank * 12 + i
			var owner_view := quickbar_id
			if slot >= rows.size():
				continue
			var row: Dictionary = rows[slot]
			var button := AlloySlot.new()
			button.set_meta("quickbar_slot", slot)
			button.focus_mode = Control.FOCUS_NONE
			button.tooltip_text = "" if custom else str(row.label)
			if custom: button.hide()
			button.native_hit = native_skin.alloy_control_hit.bind(owner_view, slot)
			if not custom and not quickbar_lock_slots and not row.empty:
				button.payload = {"kind": "shortcut", "quickbarId": quickbar_id, "sourceIndex": slot}
			button.pressed.connect(func():
				if quickbar_id == owner_view: activate(slot))
			button.gui_input.connect(func(event):
				if quickbar_id != owner_view or not event is InputEventMouseButton or not event.pressed: return
				if event.button_index == MOUSE_BUTTON_RIGHT:
					assignment_requested.emit(slot, button.get_global_transform_with_canvas() * event.position)
					if is_instance_valid(button): button.accept_event()
				elif event.button_index == MOUSE_BUTTON_LEFT and event.double_click:
					button.accept_event())
			button.accepts = func(data):
				if quickbar_id != owner_view: return false
				match data.get("kind",""):
					"record-entry": return record_valid.is_valid() and record_valid.call(data)
					"shortcut": return not custom and not quickbar_lock_slots and int(data.get("quickbarId",-2)) == owner_view and data.has("sourceIndex")
				return false
			button.dropped.connect(func(data):
				if quickbar_id != owner_view:
					return
				if data.kind == "record-entry":
					request.emit({"kind": "sheet-assign", "viewId": data.viewId, "entryId": data.entryId, "index": slot})
				elif data.kind == "shortcut":
					request.emit({"kind": "quickbar-move", "quickbarId": quickbar_id, "sourceIndex": data.sourceIndex, "index": slot}))
			cells.add_child(button)
			buttons[slot] = button
	rendered.emit()

func activate(index: int) -> void:
	if quickbar_id >= 0 and index>=0 and index < rows.size() and rows[index].enabled:
		request.emit({"kind": "quickbar-activate", "quickbarId": quickbar_id, "index": index})

func _input(event: InputEvent) -> void:
	if get_window().mode == Window.MODE_MINIMIZED: return
	if event is InputEventKey and event.pressed and suppress_chords.is_valid() and suppress_chords.call():
		return
	if custom_quickbar():
		if quickbar_id >= 0 and is_instance_valid(native_skin) and native_skin.cx_bar != null:
			native_skin.cx_bar.input_event(event)
		return
	if not event is InputEventKey:
		return
	if quickbar_id < 0 or event.echo:
		return
	var focus := get_viewport().gui_get_focus_owner()
	var text_focus: bool = focus is LineEdit or focus is TextEdit or (is_instance_valid(focus) and focus.get_meta(&"alloy_edit", false))
	var blocked: bool = text_focus or (is_instance_valid(key_bindings) and key_bindings.blocked())
	var bank_modifier := Bindings.physical(event) in [KEY_SHIFT, KEY_CTRL]
	# Follow modifier releases even while chat, a modal, or artwork hides the bar.
	if bank_modifier and (not event.pressed or not blocked):
		set_shown_page(Bindings.hotbar_page(event, page))
	var host := get_parent() as CanvasItem
	if blocked or not shortcut_input_admitted or (host != null and not host.is_visible_in_tree()) or not event.pressed:
		return
	if not is_instance_valid(key_bindings) and event.ctrl_pressed and event.alt_pressed:
		return
	# Resync from the activation chord if the window missed a modifier edge.
	if not bank_modifier:
		set_shown_page(Bindings.hotbar_page(event, page))
	if is_instance_valid(key_bindings):
		var index: int=key_bindings.hotbar_index(event,page)
		if index >= 0:
			if not quickbar_hidden or quickbar_hidden_bindings:
				activate(index)
				get_viewport().set_input_as_handled()
			return
		if key_bindings.action_matches(67,event): spellbook_requested.emit(); get_viewport().set_input_as_handled()
		return
	if event.keycode == KEY_B:
		spellbook_requested.emit()
		get_viewport().set_input_as_handled()
	elif event.keycode >= KEY_F1 and event.keycode <= KEY_F12 and (not quickbar_hidden or quickbar_hidden_bindings):
		var index := Bindings.hotbar_page(event, page) * 12 + int(event.keycode - KEY_F1)
		activate(index)
		get_viewport().set_input_as_handled()

func _notification(what: int) -> void:
	if what == NOTIFICATION_WM_MOUSE_EXIT and is_instance_valid(native_skin) and native_skin.cx_bar != null:
		native_skin.cx_bar.pointer_left_window()
	if what in [NOTIFICATION_WM_WINDOW_FOCUS_OUT, NOTIFICATION_APPLICATION_FOCUS_OUT]:
		if is_instance_valid(native_skin) and native_skin.cx_bar != null: native_skin.cx_bar.lost_focus()
		if is_instance_valid(cells) and quickbar_id >= 0: set_shown_page(page)
