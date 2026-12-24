extends RefCounted

# Client inputs to CX's configurable bar. The stock GuiPass panel has a
# separate lifetime. Neither owner consumes the other owner's geometry.
const BACKEND := &"NwnAlloy"
const Icons = preload("res://tools/alloy/quickbar_icons.gd")
const Numbers = preload("res://systems/native_data/game_numbers.gd")
const Bindings = preload("res://systems/native_key_bindings.gd")
const ControlMode = preload("res://systems/native_render/stock_dm_scene_pick.gd")

var desktop
var ui
var panel
var skin
var generation := -1
var owner := -1
var view := -1
var settings: Array = []
var key_revision := -1
# Same window event stream used by the rest of the desktop. Preserve the
# raw button/modifier state between events so CX can sample it while drawing.
var _focused := false
var _typing := false
var _left := false
var _shift := false
var _ctrl := false
var _alt := false
var _drag_sent := false
var _pointer := Vector2.INF

func _init(source) -> void:
	desktop = source
	ui = desktop.owner_ui
	panel = desktop.quickbar
	skin = desktop.quickbar_frame

func _current() -> bool:
	return view >= 0 and is_instance_valid(desktop) and not desktop.closed and not ui.closed \
		and ui.presentation_enabled and desktop.generation == generation and desktop.actor_id == owner \
		and panel.quickbar_id == view and panel.custom_quickbar() and not skin.closed \
		and skin.cx_bar == self and skin.alloy_view == view and skin.failure.is_empty()

func _placement() -> Vector2:
	# CX moves the entire group. The first stored bank supplies its origin.
	for index in 3:
		var saved: Vector2 = panel.quickbar_positions.get(index, Vector2(-1, -1))
		if saved.x >= 0.0 and saved.y >= 0.0: return saved
	return panel.quickbar_position

func sync(epoch: int) -> String:
	var saved := _placement()
	var requested := [saved]
	if panel.layout_fixture:
		requested.append_array([panel.quickbar_bank_count, panel.quickbar_side_by_side, panel.quickbar_scale,
			panel.quickbar_spacing, panel.quickbar_position_locked, panel.quickbar_lock_slots,
			panel.quickbar_labels_always, panel.quickbar_hidden])
	if settings != requested:
		var first := settings.is_empty()
		generation = epoch
		owner = desktop.actor_id
		view = panel.quickbar_id
		var status: String
		if panel.layout_fixture:
			status = ClassDB.class_call_static(BACKEND, &"cx_bar_check_open", generation, owner, view,
				panel.quickbar_bank_count, int(panel.quickbar_side_by_side), panel.quickbar_scale, panel.quickbar_spacing,
				int(panel.quickbar_position_locked), int(panel.quickbar_lock_slots), int(panel.quickbar_labels_always),
				int(panel.quickbar_hidden), saved.x, saved.y)
		else:
			status = ClassDB.class_call_static(BACKEND, &"cx_bar_open", generation, owner, view, saved.x, saved.y)
		if not status.is_empty(): return status
		if first: Icons.release(desktop)
		settings = requested
		skin.alloy_generation = generation
		skin.alloy_view = view
		skin.alloy_owner = owner
		skin.alloy_page = panel.shown_page
		skin.layout_ready = false
		skin.alloy_pick = Callable()
		key_revision = -1
	if not _current(): return "Changed CX quickbar owner during admission"
	var keys = panel.key_bindings
	if not is_instance_valid(keys) or not keys.bindings_ready or keys.active.hotbar.size() != 36:
		return "Missing active client quickbar bindings"
	if key_revision != keys.revision:
		for index in 36:
			var chord: Dictionary = keys.active.hotbar[index]
			var key := int(chord.key)
			var mods := int(chord.modifiers)
			# CX handles Shift, Ctrl and Alt. Preserve Meta in Godot's native
			# Key value through publication, dispatch and the bind callback.
			if mods & Bindings.META: key |= KEY_MASK_META
			var error: String = ClassDB.class_call_static(BACKEND, &"cx_bar_binding", generation, owner, view, index, key,
				int(bool(mods & Bindings.SHIFT)), int(bool(mods & Bindings.CTRL)), int(bool(mods & Bindings.ALT)),
				OS.get_keycode_string(key) if key else "")
			if not error.is_empty(): return error
		key_revision = keys.revision
	for index in 36:
		var binding: Dictionary = desktop.quick_bindings[index] if ui.tables_ready and index < desktop.quick_bindings.size() else {}
		var status := _slot(index, binding, panel.rows[index])
		if not status.is_empty(): return status
	return _state(null)

func _slot(index: int, binding: Dictionary, row: Dictionary) -> String:
	var type := int(binding.get("type", 0))
	var item := 0
	var second := 0
	var outline := 0
	var param := int(binding.get("intParam", 0))
	if param > 0x7fffffff: param -= 0x100000000
	if type == 1:
		var tables := Icons.custom_spell_tables(desktop, generation, owner, view)
		if not tables.is_empty(): return tables
		var equipment: Array = desktop.actor().get("clientEquipmentSlots", {}).values()
		for field in ["itemId", "secondaryItemId"]:
			var id := int(binding.get(field, 0))
			if id in [0, -1, desktop.INVALID]: continue
			var status := Icons.custom_item(desktop, generation, owner, view, id)
			if not status.is_empty(): return status
			if field == "itemId":
				item = id
				if id in equipment: outline = 1
			else: second = id
	elif type == 10:
		# Received activity bits also select the active gameplay label
		# in ability_radial.activity.
		var flags: int = desktop.ability_rules.player_flags(desktop.actor())
		if flags & int({0:1, 1:2, 5:512, 10:32768}.get(param, 0)): outline = 2
	var icon := "" if type == 1 else str(row.get("icon", ""))
	if icon == "****": icon = ""
	return ClassDB.class_call_static(BACKEND, &"cx_bar_slot", generation, owner, view, index, type, item, second, param,
		int(type != 0 and not row.get("enabled", true)), outline, icon.to_lower(), Numbers.text(row.get("uses"), ""),
		str(row.get("label", "")) if type else "")

func _pixel(point: Vector2) -> Vector2i:
	return Vector2i((panel.get_viewport().get_final_transform() * point).floor())

func lost_focus() -> void:
	if not _focused or not _current(): return
	var renderer = panel.get_tree().get("_alloy_renderer")
	if is_instance_valid(renderer) and renderer.hold_focus_release(_release_focus.bind(generation, view)): return
	_release_focus(generation, view)

func _release_focus(epoch: int, original: int) -> void:
	if epoch == generation and original == view and _focused and _current():
		skin.failure = _state(null, true)

func pointer_left_window() -> void:
	_pointer = Vector2.INF

func _clear_held() -> void:
	pointer_left_window()
	_focused = false
	_left = false
	_shift = false
	_ctrl = false
	_alt = false

func _state(event: InputEvent, focus_out := false) -> String:
	var viewport: Viewport = panel.get_viewport()
	if focus_out or not panel.get_window().has_focus():
		_clear_held()
	elif not _focused:
		_focused = true
		_left = Input.is_mouse_button_pressed(MOUSE_BUTTON_LEFT)
		_shift = Input.is_key_pressed(KEY_SHIFT)
		_ctrl = Input.is_key_pressed(KEY_CTRL)
		_alt = Input.is_key_pressed(KEY_ALT)
	if event is InputEventMouse: _pointer = event.position
	# CX samples the window pointer when it records the bar. Keep the last
	# delivered event between draws, including viewport-local input.
	var point: Vector2 = _pointer if _pointer.is_finite() else viewport.get_mouse_position()
	var at := _pixel(point)
	if _focused and event is InputEventWithModifiers:
		if event is InputEventMouseButton and event.button_index == MOUSE_BUTTON_LEFT:
			_left = event.pressed
		elif event is InputEventMouseMotion:
			_left = bool(event.button_mask & MOUSE_BUTTON_MASK_LEFT)
		var key := Bindings.physical(event) if event is InputEventKey else 0
		# The Windows key event omits the modifier's own flag on its edge.
		_shift = event.pressed if key == KEY_SHIFT else event.shift_pressed
		_ctrl = event.pressed if key == KEY_CTRL else event.ctrl_pressed
		_alt = event.pressed if key == KEY_ALT else event.alt_pressed
	var focus := viewport.gui_get_focus_owner()
	_typing = ui.chat.keyboard or ui.inventory.alloy_inventory.keyboard or ui.desktop.alloy_spells.keyboard or focus is LineEdit or focus is TextEdit or (is_instance_valid(focus) and bool(focus.get_meta(&"alloy_edit", false)))
	var modal: bool = ui.modal_order.has_live_top() or not ui.presentation_admitted
	var nui: bool = is_instance_valid(ui.nui) and ui.nui.blocks_pointer(point)
	var covered: bool = not nui and desktop.quickbar_covered(point)
	var actor: Dictionary = desktop.actor()
	var creature := int(actor.get("objectType", -1)) == 5
	var raw: Dictionary = actor.get("replicated", {})
	var active := int(raw.field8D4) != 0 if raw.has("field8D4") else ControlMode.allows_control_mode(raw)
	var dragging := viewport.gui_is_dragging()
	if dragging or _drag_sent:
		var source: Variant = viewport.gui_get_drag_data() if dragging else null
		var binding: Dictionary = desktop.quickbar_drag_binding(source) if source is Dictionary else {}
		var error := _slot(36, binding, desktop.shortcut_row(binding) if not binding.is_empty() else {})
		if not error.is_empty(): return error
		_drag_sent = dragging
	return ClassDB.class_call_static(BACKEND, &"cx_bar_state", generation, owner, view, at.x, at.y,
		int(_left), int(_shift), int(_ctrl), int(_alt), int(_focused), int(_typing), int(modal),
		int(nui), int(covered), int(creature), int(active), int(ui.playing_options_active), int(dragging))

func pick(point: Vector2) -> int:
	if not _current() or not panel.shortcut_input_admitted or not skin.layout_ready \
			or not panel.is_visible_in_tree() or panel.get_window().mode == Window.MODE_MINIMIZED: return -1
	var at := _pixel(point)
	var nui: bool = is_instance_valid(ui.nui) and ui.nui.blocks_pointer(point)
	var hit: Variant = ClassDB.class_call_static(BACKEND, &"cx_bar_pick", generation, owner, view, at.x, at.y,
			int(nui), int(not nui and desktop.quickbar_covered(point)))
	if hit is int: return hit
	skin.failure = "CX quickbar pick failed: " + str(hit)
	return -1

func presented() -> String:
	if is_instance_valid(skin) and not skin.failure.is_empty(): return skin.failure
	if not _current(): return "Changed CX quickbar owner during presentation"
	var error := _receive()
	if not error.is_empty(): return error
	if panel.quickbar_hidden:
		panel.admit_shortcuts()
		return ""
	var rect: Variant = ClassDB.class_call_static(BACKEND, &"cx_bar_bounds", generation, owner, view, -1)
	if not rect is Rect2: return str(rect)
	if not rect.has_area(): return "No CX quickbar bounds after presentation"
	var canvas: Transform2D = panel.get_viewport().get_final_transform().affine_inverse()
	var parent: Transform2D = panel.get_parent().get_global_transform_with_canvas().affine_inverse()
	var area: Rect2 = parent * canvas * rect
	panel.position = area.position
	panel.custom_minimum_size = area.size
	panel.size = area.size
	var local: Transform2D = panel.cells.get_global_transform_with_canvas().affine_inverse() * canvas
	for index in panel.buttons:
		var result: Variant = ClassDB.class_call_static(BACKEND, &"cx_bar_bounds", generation, owner, view, index)
		if not result is Rect2: return str(result)
		var button = panel.buttons[index]
		button.visible = result.has_area()
		if button.visible:
			var bounds: Rect2 = local * result
			button.position = bounds.position
			button.size = bounds.size
	skin.layout_ready = true
	skin.alloy_pick = pick
	panel.admit_shortcuts()
	return ""

# UiHost dispatches the pointer once for all its windows. The bar also
# consumes its actual held state during CX's frame-polled drag handling.
func pointer_input(event: InputEventMouse) -> bool:
	if not _current() or not panel.shortcut_input_admitted: return false
	var issue := _state(event)
	if not issue.is_empty():
		skin.failure = issue
		return true
	if panel.quickbar_hover_bind and event is InputEventMouseButton and event.pressed \
			and event.button_index == MOUSE_BUTTON_RIGHT and panel.is_visible_in_tree() and skin.layout_ready:
		var index := pick(event.position)
		if index == -2 or (index >= 0 and event.shift_pressed):
			skin.failure = ClassDB.class_call_static(BACKEND, &"cx_bar_bind", generation, owner, view, 1)
			panel.get_viewport().set_input_as_handled()
			return true
	return false

func input_event(event: InputEvent) -> void:
	if not _current() or not panel.shortcut_input_admitted: return
	if event is InputEventKey:
		if event.echo: return
	else: return
	var status := _state(event)
	if not status.is_empty():
		skin.failure = status
		return
	var handled: Variant = 0
	if event is InputEventKey:
		if not event.pressed or ui.chat.keyboard or panel.key_bindings.blocked(): return
		var code := Bindings.physical(event)
		if code <= 0: return
		if not panel.quickbar_hidden or panel.quickbar_hidden_bindings:
			var key := code | (KEY_MASK_META if event.meta_pressed else 0)
			handled = ClassDB.class_call_static(BACKEND, &"cx_bar_key", generation, owner, view, key,
				OS.get_keycode_string(key), int(code in [KEY_SHIFT, KEY_CTRL, KEY_ALT, KEY_META]),
				int(code == KEY_ESCAPE), int(code == KEY_BACKSPACE), int(code == KEY_DELETE))
		# CX has resolved the hotbar already. Only test the independent
		# spellbook command here (action_matches repeats hotbar lookup).
		if handled is int and not handled and _focused and not _typing and not ui.modal_order.has_live_top() and ui.presentation_admitted \
				and Bindings._matches_normal(int(panel.key_bindings.active.normal.values.get(67, 0)), Bindings.chord(event), false):
			panel.spellbook_requested.emit()
			handled = 1
	if not handled is int:
		skin.failure = "CX quickbar input failed: " + str(handled)
		return
	if handled: panel.get_viewport().set_input_as_handled()
	if _current():
		var failure := _receive()
		if not failure.is_empty(): skin.failure = failure

func _receive() -> String:
	while _current():
		var event: Variant = ClassDB.class_call_static(BACKEND, &"cx_bar_event", generation, owner, view)
		if not event is Array: return str(event)
		if event.is_empty(): return ""
		match event[0]:
			"press":
				panel.activate(int(event[1]))
			"swap":
				panel.request.emit({"kind":"quickbar-move", "quickbarId":view,
					"sourceIndex":int(event[1]), "index":int(event[2])})
			"bind":
				var error := _binding(event)
				if not error.is_empty(): return error
			"move":
				var rect: Variant = ClassDB.class_call_static(BACKEND, &"cx_bar_bounds", generation, owner, view, -1)
				if not rect is Rect2: return str(rect)
				var extent := Vector2(panel.get_window().size)
				var travel: Vector2 = (extent - rect.size).max(Vector2.ONE)
				var origin := Vector2(float(event[1]), float(event[2]))
				panel.commit_hud_bank_position(0, (origin / travel).clamp(Vector2.ZERO, Vector2.ONE))
			_:
				return "Unknown CX quickbar event"
	return ""

func _binding(event: Array) -> String:
	var keys = panel.key_bindings
	if not keys.pending.is_empty(): return "Overlapping client key editor"
	var index := int(event[1])
	var code := int(event[2])
	var mods := (Bindings.SHIFT if event[3] else 0) | (Bindings.CTRL if event[4] else 0) | (Bindings.ALT if event[5] else 0)
	if code & KEY_MASK_META:
		mods |= Bindings.META
		code &= ~KEY_MASK_META
	var ticket: int = keys.begin()
	var assigned: bool = keys.unbind("hotbar", index, ticket) if code == 0 else keys.assign("hotbar", index,
		{"key":code, "modifiers":mods}, ticket)
	if assigned and keys.commit(ticket): return ""
	var error: String = keys.failure
	keys.retire()
	return "Unable to save CX quickbar binding" if error.is_empty() else error
